-- Batch ED1 · 09/12/2026 · Người đăng rút form đang chờ duyệt về Nháp để sửa (cả nút "Hoàn tác" ngay sau khi gửi).
--
-- Vì sao an toàn với xu: fn_submit_survey (bản 20261204090000_a1_survey_rules.sql) chỉ KIỂM TRA số dư, không khóa xu.
-- Xu chỉ vào quỹ form lúc nhóm Fillback duyệt (fn_review_survey → hold_to_fund). Vậy đưa form từ pending_review về
-- draft không đụng ví, sổ xu, point_transactions hay ledger_post.
--
-- Chạy đua với người duyệt: hàm này khóa dòng form (for update) giống fn_review_survey. Bên đến sau thấy trạng thái
-- đã đổi: người đăng rút form đã được duyệt nhận FB002 "Form đã được duyệt nên không rút lại được.", người duyệt
-- bấm duyệt form vừa bị rút nhận FB002 từ fn_review_survey (giao diện admin-review-card báo riêng).
--
-- Không làm ở batch này: sửa form đã được duyệt (open, paused). Form đã được duyệt thì không sửa được thời lượng,
-- số lượt hay tiêu chí (đụng lượt đang điền, quỹ xu và cam kết với người điền).
--
-- Chạy lại nhiều lần: create or replace, mã lỗi FB024 chỉ là chữ trong thân hàm.

-- ============================================================================
-- fn_withdraw_survey(p_survey_id) → { result: 'draft' }
--
-- Cột liên quan tới duyệt khi rút về Nháp:
--   submitted_at  → null. Form không còn trong hàng chờ; gửi lại thì fn_submit_survey ghi submitted_at mới, nên
--                   hàng chờ tính lại từ đầu và trigger AD1 (khóa chống trùng theo epoch submitted_at) tạo thông báo mới.
--   review_note, reviewed_by, reviewed_at → GIỮ NGUYÊN. Form đang chờ duyệt chỉ có các cột này khi trước đó từng bị
--                   trả về; đó là lịch sử lần trả về trước (giao diện chỉ hiện review_note khi form ở returned/rejected
--                   nên bản Nháp không hiện chữ cũ). Xóa thì mất lý do trả về mà người đăng có thể còn cần.
--   approved_minutes không đổi: chỉ có giá trị sau khi duyệt, form chờ duyệt chưa có.
--   Mọi trường người đăng đã nhập giữ nguyên.
--
-- Giới hạn chống bấm liên tục: tối đa 5 lần rút mỗi form trong 24 giờ, đếm từ audit_log (action 'survey_withdraw',
-- bảng chỉ thêm, không sửa xóa), nên không cần bảng hay cột mới. Đếm khi đang khóa dòng form nên 2 lần bấm song song
-- không vượt giới hạn.
-- ============================================================================
create or replace function public.fn_withdraw_survey(p_survey_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  s     public.surveys%rowtype;
  v_n   integer;
  v_del integer;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;

  select * into s from public.surveys x where x.id = p_survey_id for update;
  if not found or s.poster_id <> v_uid then
    raise exception 'NOT_OWNER: không tìm thấy form' using errcode = 'FB003';
  end if;

  if s.status <> 'pending_review' then
    raise exception '%', case s.status
        when 'open'     then 'INVALID_STATE: Form đã được duyệt nên không rút lại được.'
        when 'paused'   then 'INVALID_STATE: Form đã được duyệt nên không rút lại được.'
        when 'closed'   then 'INVALID_STATE: Form đã đóng nên không rút lại được.'
        when 'draft'    then 'INVALID_STATE: Form đang là Nháp, bạn sửa được ngay.'
        when 'returned' then 'INVALID_STATE: Form đã được trả về, bạn sửa được ngay.'
        when 'rejected' then 'INVALID_STATE: Form đã bị từ chối duyệt nên không rút lại được.'
        else 'INVALID_STATE: Form không ở trạng thái chờ duyệt.'
      end
      using errcode = 'FB002';
  end if;

  select count(*) into v_n
  from public.audit_log a
  where a.entity = 'survey' and a.entity_id = s.id and a.action = 'survey_withdraw'
    and a.created_at > now() - interval '24 hours';
  if v_n >= 5 then
    raise exception 'WITHDRAW_LIMIT: Bạn đã rút lại form này 5 lần trong 24 giờ. Vui lòng chờ nhóm Fillback duyệt hoặc trả về.'
      using errcode = 'FB024';
  end if;

  update public.surveys set status = 'draft', submitted_at = null where id = s.id;

  -- Thông báo "Form mới chờ duyệt" (trigger AD1) chưa đọc của lần gửi này: xóa để quản trị không mở form đã rút.
  -- Thông báo đã đọc giữ nguyên.
  delete from public.notifications n
  where n.kind = 'admin_survey_pending'
    and n.dedupe_key like 'admin:survey:' || s.id || ':pending:%'
    and n.read_at is null;
  get diagnostics v_del = row_count;

  insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
  values (v_uid, 'survey_withdraw', 'survey', s.id, 'Người đăng rút form về Nháp để sửa',
          jsonb_build_object('submitted_at', s.submitted_at, 'admin_notifications_removed', v_del));

  return jsonb_build_object('result', 'draft');
end;
$$;

revoke all on function public.fn_withdraw_survey(uuid) from public, anon, authenticated;
grant execute on function public.fn_withdraw_survey(uuid) to authenticated;
