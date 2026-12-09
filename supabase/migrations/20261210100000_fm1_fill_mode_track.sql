-- Batch FM1 · Chọn cách điền khi đăng form (10/12/2026).
-- Chỉ mở rộng public.fn_track nhận thêm sự kiện 'fill_mode_choice' (ghi lại Fillback gợi ý cách điền nào và người đăng
-- chọn cách nào, để đếm bao nhiêu người làm theo gợi ý). Không đổi bảng, không đổi quyền, không đụng xu hay lượt.
--
-- Thân hàm chép NGUYÊN VĂN từ 20261206110000_a6_coming_soon.sql (bản fn_track mới nhất), chỉ thêm:
--   1. 'fill_mode_choice' vào danh sách tên hợp lệ;
--   2. nhánh fill_mode_choice: p_survey_id bắt buộc và phải là form của chính người gọi (FB003, giống nhánh offer_),
--      props.chosen phải là 'relay' hoặc 'link' (FB004). Ghi 1 dòng mỗi lần gọi (nhánh else cuối, như 'visit').
-- create or replace: chạy lại không lỗi. Quyền giữ nguyên (authenticated), vẫn revoke/grant lại cho chắc.
-- Thêm: ràng buộc events_name_check của bảng events (Batch A6) cũng chỉ cho 4 tên, nên phải mở rộng cùng danh sách
-- với fn_track, không thì ghi fill_mode_choice bị lỗi 23514.

-- ============================================================================
-- Phần 1. Bảng events: cho phép tên 'fill_mode_choice' (drop rồi tạo lại, chạy lại không lỗi)
-- ============================================================================
alter table public.events drop constraint if exists events_name_check;
alter table public.events add constraint events_name_check
  check (name in ('offer_view', 'offer_interest', 'offer_blocked', 'visit', 'fill_mode_choice'));

-- ============================================================================
-- Phần 2. fn_track
-- ============================================================================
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
  if p_name is null or p_name not in ('offer_view', 'offer_interest', 'offer_blocked', 'visit', 'fill_mode_choice') then
    raise exception 'MISSING_FIELDS: tên sự kiện không hợp lệ' using errcode = 'FB004';
  end if;
  if jsonb_typeof(v_props) <> 'object' or char_length(v_props::text) > 2000 then
    raise exception 'MISSING_FIELDS: props phải là object, tối đa 2000 ký tự' using errcode = 'FB004';
  end if;

  if p_name like 'offer\_%' then
    v_moment := v_props ->> 'moment';
    if v_moment is null or v_moment not in ('a', 'b', 'c') then
      raise exception 'MISSING_FIELDS: thiếu thời điểm chào (a, b hoặc c)' using errcode = 'FB004';
    end if;
    if p_survey_id is null or not exists (select 1 from public.surveys s where s.id = p_survey_id and s.poster_id = v_uid) then
      raise exception 'NOT_OWNER: không tìm thấy form' using errcode = 'FB003';
    end if;
  elsif p_name = 'fill_mode_choice' then
    -- Batch FM1: cách điền người đăng chọn khi gửi duyệt. Form của chính người gọi, props.chosen là 'relay' hoặc 'link'.
    if p_survey_id is null or not exists (select 1 from public.surveys s where s.id = p_survey_id and s.poster_id = v_uid) then
      raise exception 'NOT_OWNER: không tìm thấy form' using errcode = 'FB003';
    end if;
    if coalesce(v_props ->> 'chosen', '') not in ('relay', 'link') then
      raise exception 'MISSING_FIELDS: thiếu cách điền đã chọn (relay hoặc link)' using errcode = 'FB004';
    end if;
  elsif p_survey_id is not null and not exists (select 1 from public.surveys s where s.id = p_survey_id) then
    raise exception 'NOT_OWNER: không tìm thấy form' using errcode = 'FB003';
  end if;

  if p_name = 'offer_view' then
    -- Xếp hàng các lần gọi cùng người, cùng form, cùng thời điểm để không ghi trùng khi gọi đồng thời
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext('offer_view:' || v_uid::text || ':' || p_survey_id::text || ':' || v_moment));
    if not exists (select 1 from public.events e
                   where e.name = 'offer_view' and e.user_id = v_uid and e.survey_id = p_survey_id
                     and e.props ->> 'moment' = v_moment and e.created_at > now() - interval '1 hour') then
      insert into public.events (name, user_id, survey_id, props) values (p_name, v_uid, p_survey_id, v_props);
      v_n := 1;
    end if;
  elsif p_name = 'offer_interest' then
    insert into public.events (name, user_id, survey_id, props) values (p_name, v_uid, p_survey_id, v_props)
    on conflict (user_id, survey_id) where name = 'offer_interest' do nothing;
    get diagnostics v_n = row_count;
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

revoke all on function public.fn_track(text, uuid, jsonb) from public, anon, authenticated;
grant execute on function public.fn_track(text, uuid, jsonb) to authenticated;
