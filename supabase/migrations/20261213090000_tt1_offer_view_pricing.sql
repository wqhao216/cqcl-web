-- Batch TT1 (tăng trưởng, mục a): đếm đúng số người đã thấy lời chào Gói Tăng tốc sau khi mở thu tiền.
--
-- Vấn đề: từ 06/12 (mở thu tiền) giao diện không còn chỗ nào ghi offer_view. Sự kiện này chỉ được ghi trong thẻ
-- "Gói Tăng tốc sắp mở" (chỉ hiện khi CHƯA mở thu tiền), nên KPI H8 gần như không có mẫu số.
-- Giao diện TT1 ghi offer_view ở mọi chỗ hiện lời chào bản trả phí:
--   * thẻ chào bán ở thời điểm (b) và (c), link bảng giá ở thời điểm (a): dùng moment 'a', 'b', 'c' như cũ;
--   * trang /pricing có hộp mua, khi người dùng có ít nhất 1 form mua được: moment MỚI 'pricing'.
--
-- Migration này chỉ đổi fn_track để nhận moment 'pricing' cho offer_view:
--   * không bắt buộc gắn form (vào /pricing từ thanh bên thì chưa chọn form); có gắn thì phải là form của người gọi;
--   * chống ghi trùng như cũ: cùng người, cùng form (hoặc cùng "không có form"), cùng thời điểm, trong 1 giờ chỉ ghi 1 lần.
-- offer_interest và offer_blocked vẫn chỉ nhận a, b, c và vẫn bắt buộc form của chính người gọi.
--
-- KHÔNG đổi công thức KPI: H8 và cột c26_thay_loi_chao (ex1_admin_export) vẫn đếm số người KHÁC NHAU có offer_view,
-- nên mỗi người chỉ được tính 1 lần dù thấy lời chào nhiều chỗ. Sự kiện không gắn form vẫn được file xuất đếm
-- (điều kiện lọc form test và form seed dùng coalesce(..., true)). Bảng events không đổi cấu trúc hay ràng buộc.
-- Không đụng xu, tiền hay trạng thái lượt. Chạy lại nhiều lần không lỗi.
--
-- Đã kiểm tra trước khi chép: không migration nào sau 20261210170000_fl1_explore_filters.sql định nghĩa lại fn_track.


-- ============================================================================
-- Phần 1. fn_track
-- ============================================================================
-- Chép NGUYÊN VĂN từ 20261210170000_fl1_explore_filters.sql (Phần 5b, bản mới nhất). Chỉ đổi 2 chỗ, có ghi "TT1":
--   (1) kiểm tra đầu vào của offer_view với moment 'pricing';
--   (2) chống ghi trùng offer_view so form bằng "is not distinct from" và khóa tư vấn dùng '-' khi không có form
--       (với form khác null, hai cách so này cho đúng kết quả như cũ).
create or replace function public.fn_track(p_name text, p_survey_id uuid, p_props jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid    uuid := auth.uid();
  v_props  jsonb := coalesce(p_props, '{}'::jsonb);
  v_moment text;
  v_n      integer := 0;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;
  if p_name is null or p_name not in ('offer_view', 'offer_interest', 'offer_blocked', 'visit', 'fill_mode_choice', 'explore_filter') then
    raise exception 'MISSING_FIELDS: tên sự kiện không hợp lệ' using errcode = 'FB004';
  end if;
  if jsonb_typeof(v_props) <> 'object' or char_length(v_props::text) > 2000 then
    raise exception 'MISSING_FIELDS: props phải là object, tối đa 2000 ký tự' using errcode = 'FB004';
  end if;

  if p_name like 'offer\_%' then
    v_moment := v_props ->> 'moment';
    if p_name = 'offer_view' and v_moment = 'pricing' then
      -- TT1 (1): trang /pricing bản trả phí. Không bắt buộc gắn form; có gắn thì phải là form của người gọi.
      if p_survey_id is not null
         and not exists (select 1 from public.surveys s where s.id = p_survey_id and s.poster_id = v_uid) then
        raise exception 'NOT_OWNER: không tìm thấy form' using errcode = 'FB003';
      end if;
    else
      if v_moment is null or v_moment not in ('a', 'b', 'c') then
        raise exception 'MISSING_FIELDS: thiếu thời điểm chào (a, b hoặc c)' using errcode = 'FB004';
      end if;
      if p_survey_id is null or not exists (select 1 from public.surveys s where s.id = p_survey_id and s.poster_id = v_uid) then
        raise exception 'NOT_OWNER: không tìm thấy form' using errcode = 'FB003';
      end if;
    end if;
  elsif p_name = 'fill_mode_choice' then
    -- Batch FM1: cách điền người đăng chọn khi gửi duyệt. Form của chính người gọi, props.chosen là 'relay' hoặc 'link'.
    if p_survey_id is null or not exists (select 1 from public.surveys s where s.id = p_survey_id and s.poster_id = v_uid) then
      raise exception 'NOT_OWNER: không tìm thấy form' using errcode = 'FB003';
    end if;
    if coalesce(v_props ->> 'chosen', '') not in ('relay', 'link') then
      raise exception 'MISSING_FIELDS: thiếu cách điền đã chọn (relay hoặc link)' using errcode = 'FB004';
    end if;
  elsif p_name = 'explore_filter' then
    -- Batch FL1: người điền dùng bộ lọc Khám phá. Không gắn form; props chỉ có lựa chọn lọc, không có chữ tìm kiếm.
    if p_survey_id is not null then
      raise exception 'MISSING_FIELDS: sự kiện explore_filter không gắn form' using errcode = 'FB004';
    end if;
    if coalesce(v_props ->> 'sort', '') not in ('goi_y', 'gap', 'xu', 'nhanh')
       or (v_props ? 'q')
       or exists (select 1 from pg_catalog.jsonb_object_keys(v_props) k
                  where k not in ('topic', 'chips', 'sort', 'q_len', 'shown', 'total')) then
      raise exception 'MISSING_FIELDS: props của explore_filter không hợp lệ' using errcode = 'FB004';
    end if;
  elsif p_survey_id is not null and not exists (select 1 from public.surveys s where s.id = p_survey_id) then
    raise exception 'NOT_OWNER: không tìm thấy form' using errcode = 'FB003';
  end if;

  if p_name = 'offer_view' then
    -- Xếp hàng các lần gọi cùng người, cùng form, cùng thời điểm để không ghi trùng khi gọi đồng thời
    -- TT1 (2): không có form (moment 'pricing') thì khóa theo '-' và so form bằng "is not distinct from".
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext(
      'offer_view:' || v_uid::text || ':' || coalesce(p_survey_id::text, '-') || ':' || v_moment));
    if not exists (select 1 from public.events e
                   where e.name = 'offer_view' and e.user_id = v_uid and e.survey_id is not distinct from p_survey_id
                     and e.props ->> 'moment' = v_moment and e.created_at > now() - interval '1 hour') then
      insert into public.events (name, user_id, survey_id, props) values (p_name, v_uid, p_survey_id, v_props);
      v_n := 1;
    end if;
  elsif p_name = 'offer_interest' then
    insert into public.events (name, user_id, survey_id, props) values (p_name, v_uid, p_survey_id, v_props)
    on conflict (user_id, survey_id) where name = 'offer_interest' do nothing;
    get diagnostics v_n = row_count;
  elsif p_name = 'explore_filter' then
    -- Batch FL1: tối đa 60 sự kiện mỗi người mỗi giờ; quá thì bỏ qua, không báo lỗi.
    -- Xếp hàng các lần gọi cùng người để hai lần gọi đồng thời không cùng lọt qua mốc 60.
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext('explore_filter:' || v_uid::text));
    if (select count(*) from public.events e
         where e.name = 'explore_filter' and e.user_id = v_uid and e.created_at > now() - interval '1 hour') < 60 then
      insert into public.events (name, user_id, survey_id, props) values (p_name, v_uid, null, v_props);
      v_n := 1;
    end if;
  else
    insert into public.events (name, user_id, survey_id, props) values (p_name, v_uid, p_survey_id, v_props);
    v_n := 1;
  end if;

  return jsonb_build_object(
    'recorded', v_n > 0,
    'interested', p_survey_id is not null and exists (
      select 1 from public.events e where e.name = 'offer_interest' and e.user_id = v_uid and e.survey_id = p_survey_id));
end;
$$;


-- ============================================================================
-- Phần 2. Quyền (ghi lại y như bản cũ cho rõ; create or replace không đổi quyền)
-- ============================================================================
revoke all on function public.fn_track(text, uuid, jsonb) from public, anon, authenticated;
grant execute on function public.fn_track(text, uuid, jsonb) to authenticated;
