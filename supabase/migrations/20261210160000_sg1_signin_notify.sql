-- Batch SG1: báo người đăng khi Google Form bắt người điền đăng nhập lúc bấm Gửi.
--
-- Bối cảnh (10/12): người đăng bật "Giới hạn ở 1 câu trả lời" hoặc "Thu thập địa chỉ email: Đã xác minh" trong
-- Google Form. Form vẫn mở được không cần đăng nhập nên Fillback đọc được, nhưng lúc gửi Google bắt đăng nhập, nên
-- câu trả lời Fillback gửi hộ (không đăng nhập) bị từ chối. Người điền bị kẹt ở nút "Gửi câu trả lời".
-- Phần code (lib/gform-public.ts, app/api/form/relay/route.ts) nhận ra trường hợp này và gọi hàm dưới đây.
--
-- fn_relay_signin_blocked(p_secret, p_survey_id, p_user):
--   - Chỉ server gọi (kiểm PLUGIN_SECRET như các hàm điền trên Fillback khác).
--   - Chỉ khi form điền trên Fillback, đang mở hoặc tạm dừng, và p_user đã bắt đầu lượt trên form đó
--     (không cho dùng hàm để gửi thông báo bừa tới người đăng).
--   - Báo người đăng tối đa 1 lần mỗi ngày (giờ Việt Nam) mỗi form: dedupe_key theo form và ngày.
--   - Dùng loại thông báo có sẵn 'survey_returned' ("form cần sửa"), KHÔNG đổi ràng buộc notifications_kind_check
--     để không xung đột với batch khác đang thêm loại thông báo.
--   - Ghi 1 dòng audit_log (actor_id null = hệ thống) khi vừa tạo thông báo.
--   - Không đổi trạng thái lượt hay form, không ghi sổ xu.
-- Chạy lại file nhiều lần không lỗi (create or replace).

create or replace function public.fn_relay_signin_blocked(p_secret text, p_survey_id uuid, p_user uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  s      public.surveys%rowtype;
  v_day  text := to_char(now() at time zone 'Asia/Ho_Chi_Minh', 'YYYY-MM-DD');
  v_new  boolean;
begin
  perform public.fn__check_plugin_secret(p_secret);

  select * into s from public.surveys x where x.id = p_survey_id;
  if not found or s.fill_mode <> 'relay' or s.status not in ('open', 'paused') then
    return jsonb_build_object('result', 'skipped');
  end if;
  if p_user is null or not exists (
       select 1 from public.turns t where t.survey_id = s.id and t.filler_id = p_user) then
    return jsonb_build_object('result', 'skipped');
  end if;

  v_new := public.fn__notify(
    s.poster_id,
    'survey_returned',
    'Người điền chưa gửi được câu trả lời cho form của bạn',
    format('Google Form của form "%s" đang bắt người điền đăng nhập tài khoản Google lúc bấm Gửi, nên Fillback không '
        || 'gửi hộ được câu trả lời và người điền đang bị kẹt. '
        || 'Cách sửa (khoảng 1 phút): vào Google Form → Cài đặt → Câu trả lời: tắt "Giới hạn ở 1 câu trả lời"; '
        || 'ở "Thu thập địa chỉ email" chọn "Không thu thập"; nếu form chỉ cho người trong trường hoặc tổ chức trả lời '
        || 'thì tắt giới hạn đó. Đổi xong thì người điền gửi được ngay, bạn không cần sửa gì trên Fillback.',
        left(coalesce(s.title, 'Chưa đặt tên'), 80)),
    '/poster/surveys/' || s.id,
    'relay_signin:' || s.id || ':' || v_day);

  if v_new then
    insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
    values (null, 'relay_signin_blocked', 'survey', s.id,
            'Google Form bắt đăng nhập lúc gửi, đã báo người đăng',
            jsonb_build_object('day', v_day));
  end if;

  return jsonb_build_object('result', case when v_new then 'notified' else 'already' end);
end;
$$;

revoke all on function public.fn_relay_signin_blocked(text, uuid, uuid) from public, anon, authenticated;
-- Route /api/form/relay gọi bằng phiên của người điền (đã đăng nhập) kèm PLUGIN_SECRET
grant execute on function public.fn_relay_signin_blocked(text, uuid, uuid) to authenticated;
