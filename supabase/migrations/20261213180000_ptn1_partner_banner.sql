-- Batch PTN1 · 13/12/2026 · Banner đối tác (Between Us) ở trang Khám phá: ghi 3 sự kiện xem, bấm, ẩn.
-- Không đụng xu, ví, quỹ, lượt, đơn. Không thêm bảng. Client vẫn không đọc, không ghi bảng events trực tiếp.
--
-- Cách mở rộng fn_track: THÊM một bản fn_track cùng tên, có tham số p_partner_slug bắt buộc, thay vì đổi chữ ký
-- fn_track(text, uuid, jsonb) đang có.
--   - Bản 3 tham số (TT3, 20261213120000_tt3_offer_moments.sql) GIỮ NGUYÊN, không chạy lại: các nhánh offer_*, visit,
--     fill_mode_choice, explore_filter không đổi một chữ. Các test cũ và docs/sql/free-go-checks.sql kiểm quyền đúng
--     chữ ký fn_track(text, uuid, jsonb) vẫn đúng.
--   - Bản mới fn_track(p_name text, p_partner_slug text, p_survey_id uuid default null) chỉ nhận 3 tên partner_banner_*.
--     Client gọi rpc("fn_track", { p_name, p_partner_slug }): PostgREST chọn hàm theo tên tham số, có p_partner_slug thì
--     chỉ khớp bản mới; các lời gọi cũ { p_name, p_survey_id, p_props } chỉ khớp bản cũ. Không có lời gọi nào khớp cả hai.
--   - Bản 3 tham số không biết 3 tên mới, nên gọi partner_banner_* qua bản cũ vẫn bị FB004.
--
-- Đã kiểm tra trước khi viết: không migration nào sau TT3 định nghĩa lại fn_track hay events_name_check.

-- ============================================================================
-- Phần 1. Ràng buộc tên sự kiện: danh sách TT3 cộng thêm 3 tên (drop rồi tạo lại, chạy lại không lỗi)
-- ============================================================================
alter table public.events drop constraint if exists events_name_check;
alter table public.events add constraint events_name_check
  check (name in ('offer_view', 'offer_interest', 'offer_blocked', 'visit', 'fill_mode_choice', 'explore_filter',
                  'offer_card_view', 'offer_supply_wait',
                  'partner_banner_view', 'partner_banner_click', 'partner_banner_dismiss'));

-- ============================================================================
-- Phần 2. fn_track(p_name, p_partner_slug, p_survey_id) → jsonb {recorded}
-- - Phải đăng nhập (FB003). Tên chỉ là partner_banner_view, partner_banner_click, partner_banner_dismiss (FB004).
-- - p_partner_slug bắt buộc, 1 đến 40 ký tự, chỉ chữ thường, số, gạch ngang (FB004). Lưu ở props.partner_slug.
-- - p_survey_id không bắt buộc. Có thì form phải tồn tại (FB003), không kiểm form của ai (banner không gắn form nào).
-- - Chống ghi rác: mỗi người tối đa 60 sự kiện đối tác mỗi giờ (cả 3 tên cộng lại); quá thì bỏ qua, không báo lỗi,
--   trả recorded = false (giống explore_filter của FL1).
-- ============================================================================
create or replace function public.fn_track(p_name text, p_partner_slug text, p_survey_id uuid default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_n   integer := 0;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;
  if p_name is null or p_name not in ('partner_banner_view', 'partner_banner_click', 'partner_banner_dismiss') then
    raise exception 'MISSING_FIELDS: tên sự kiện đối tác không hợp lệ' using errcode = 'FB004';
  end if;
  if p_partner_slug is null or p_partner_slug !~ '^[a-z0-9-]{1,40}$' then
    raise exception 'MISSING_FIELDS: mã đối tác chỉ gồm chữ thường, số, gạch ngang (tối đa 40 ký tự)' using errcode = 'FB004';
  end if;
  if p_survey_id is not null and not exists (select 1 from public.surveys s where s.id = p_survey_id) then
    raise exception 'NOT_OWNER: không tìm thấy form' using errcode = 'FB003';
  end if;

  -- Xếp hàng các lần gọi cùng người để hai lần gọi đồng thời không cùng lọt qua mốc 60
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext('partner_banner:' || v_uid::text));
  if (select count(*) from public.events e
       where e.name in ('partner_banner_view', 'partner_banner_click', 'partner_banner_dismiss')
         and e.user_id = v_uid and e.created_at > now() - interval '1 hour') < 60 then
    insert into public.events (name, user_id, survey_id, props)
    values (p_name, v_uid, p_survey_id, jsonb_build_object('partner_slug', p_partner_slug));
    v_n := 1;
  end if;

  return jsonb_build_object('recorded', v_n > 0);
end;
$$;

revoke all on function public.fn_track(text, text, uuid) from public, anon, authenticated;
grant execute on function public.fn_track(text, text, uuid) to authenticated;
