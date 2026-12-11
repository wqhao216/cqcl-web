-- Batch QR1 (Hạo chốt 12/12): mã QR đơn Gói Tăng tốc còn 25 phút, người mua và quản trị hủy được đơn chưa báo chuyển khoản.
--
-- Bối cảnh: bấm "Tăng tốc" khi form đã có đơn chờ chuyển khoản thì fn__create_boost_order trả lại đơn đó (cờ existing),
-- giữ nguyên thiết kế này. Nhưng QR 24 giờ giữ chỗ trong trần 5 gói toàn hệ thống (fn__boost_cap_used) quá lâu, và
-- không có cách nào bỏ đơn để chọn lại số gói.
--
-- Migration này:
--   Phần 1. app_config.boost_qr_minutes = 25 (khóa mới). boost_qr_hours giữ nguyên dòng, ghi chú "Bỏ dùng từ QR1".
--           fn__issue_qr tính hạn QR theo phút. Đây là chỗ DUY NHẤT tính qr_expires_at (đã grep boost_qr_hours,
--           make_interval(hours ...) ở mọi migration). Hoàn tác: update public.app_config set value = 1440 where key = 'boost_qr_minutes';
--   Phần 2. Trạng thái đơn mới 'cancelled' (kết thúc) và cột boost_orders.cancelled_at.
--   Phần 3. fn_cancel_boost_order (người mua) và fn_admin_cancel_order (quản trị): chỉ đơn supply_check, awaiting_payment
--           (kể cả awaiting_payment đã quá hạn QR mà cron chưa chuyển). Không đụng xu, ví, quỹ, lượt, form; không gọi ledger_post.
--   Phần 4. fn_admin_payment_mismatch nhận thêm đơn 'cancelled' (người mua hủy rồi vẫn lỡ chuyển khoản: ghi số đã nhận, hoàn đủ).
--   Phần 5. fn_admin_list_orders trả thêm cancelled_at (dòng "Đã hủy {ngày}" ở /admin).
--
-- Các chỗ KHÔNG phải sửa vì chỉ liệt kê trạng thái đang hoạt động (đơn 'cancelled' tự nằm ngoài):
--   fn__boost_cap_used (awaiting_payment còn hạn, awaiting_confirm, delivering);
--   fn__create_boost_order bước trả lại đơn (supply_check, awaiting_confirm, awaiting_payment còn hạn), FB033 (delivering),
--   FB034 (supply_failed); fn__boost_offer_for của TT3 (supply_check, awaiting_confirm, delivering, awaiting_payment còn hạn)
--   và hạn chờ (supply_failed); fn__run_boost_orders_core (chỉ đổi awaiting_payment quá hạn, delivering, awaiting_settlement);
--   fn_mark_order_paid, fn_admin_confirm_order, fn_admin_review_supply (đơn 'cancelled' rơi vào nhánh báo sai trạng thái
--   hoặc already_decided); fn__order_json (transfer_code vẫn chỉ trả cho awaiting_payment và awaiting_confirm);
--   tg_notify_admin_order (không có nhánh cho 'cancelled', không báo quản trị).
-- Chạy lại nhiều lần không lỗi.

-- ============================================================================
-- Phần 1. Hạn QR theo phút
-- ============================================================================
-- Chạy lại chỉ cập nhật ghi chú, KHÔNG đặt lại giá trị: Hạo đã hoàn tác về 1440 thì chạy lại migration không ghi đè.
insert into public.app_config (key, value, note) values
  ('boost_qr_minutes', 25, 'Mã QR của đơn gói có hiệu lực (phút). Quá hạn chưa báo chuyển khoản thì Hết hạn thanh toán. Hoàn tác về 24 giờ: 1440.')
on conflict (key) do update set note = excluded.note;

update public.app_config
   set note = 'Bỏ dùng từ QR1 (thay bằng boost_qr_minutes). Giữ dòng để không làm lệch kiểm tra cũ.'
 where key = 'boost_qr_hours';

-- Chép từ 20261207090000_b1a_paid_turns.sql, chỉ đổi dòng qr_expires_at sang phút.
create or replace function public.fn__issue_qr(p_order_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  o public.boost_orders%rowtype;
begin
  perform pg_advisory_xact_lock(hashtext('fillback:boost_cap'));
  select * into o from public.boost_orders where id = p_order_id for update;
  if public.fn__boost_cap_used() + o.packs > public.fn__config('boost_system_cap') then
    raise exception 'BOOST_CAP_REACHED: Hệ thống đang giao đủ % gói, chưa nhận thêm đơn. Thử lại sau.',
      public.fn__config('boost_system_cap') using errcode = 'FB023';
  end if;
  update public.boost_orders
     set status = 'awaiting_payment', transfer_code = public.fn__new_transfer_code(),
         qr_expires_at = now() + make_interval(mins => public.fn__config('boost_qr_minutes'))
   where id = p_order_id;
end;
$$;

-- ============================================================================
-- Phần 2. Trạng thái 'cancelled'
-- ============================================================================
-- Ràng buộc danh sách trạng thái tạo ở B1a không đặt tên nên tên do Postgres sinh: tìm theo nội dung rồi drop,
-- tạo lại với tên cố định boost_orders_status_check. Chỉ ràng buộc này chứa 'supply_failed'.
do $$
declare
  r record;
begin
  for r in
    select c.conname
    from pg_catalog.pg_constraint c
    where c.conrelid = 'public.boost_orders'::regclass
      and c.contype = 'c'
      and pg_catalog.pg_get_constraintdef(c.oid) ~ 'supply_failed'
  loop
    execute format('alter table public.boost_orders drop constraint %I', r.conname);
  end loop;
end;
$$;

alter table public.boost_orders add constraint boost_orders_status_check check (status in (
  'supply_check', 'supply_failed', 'awaiting_payment', 'payment_expired', 'awaiting_confirm',
  'payment_mismatch', 'delivering', 'awaiting_settlement', 'refund_due', 'completed', 'cancelled'));

alter table public.boost_orders add column if not exists cancelled_at timestamptz;

-- ============================================================================
-- Phần 3. Hủy đơn
-- ============================================================================
-- Người mua hủy đơn của mình. Khóa form rồi khóa đơn (cùng thứ tự fn_mark_order_paid). Hủy lần hai trả lại đơn, không ghi gì thêm.
-- Giữ transfer_code để đối chiếu nếu người mua lỡ chuyển khoản sau khi hủy (quản trị thấy ở transfer_code_admin).
create or replace function public.fn_cancel_boost_order(p_order_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  o public.boost_orders%rowtype;
begin
  select * into o from public.boost_orders where id = p_order_id;
  if not found or o.buyer_id is distinct from auth.uid() then
    raise exception 'NOT_OWNER: không tìm thấy đơn' using errcode = 'FB003';
  end if;
  perform 1 from public.surveys where id = o.survey_id for update;
  select * into o from public.boost_orders where id = p_order_id for update;
  if o.status = 'cancelled' then
    return public.fn__order_json(p_order_id);
  end if;
  if o.status not in ('supply_check', 'awaiting_payment') then
    if o.paid_marked_at is not null
       or o.status in ('awaiting_confirm', 'delivering', 'awaiting_settlement', 'refund_due', 'completed') then
      raise exception 'INVALID_STATE: Bạn đã báo chuyển khoản nên không hủy được đơn này. Liên hệ % để được hỗ trợ.',
        'fillback.team@gmail.com' using errcode = 'FB002';
    end if;
    raise exception 'INVALID_STATE: Đơn này đã kết thúc, không cần hủy.' using errcode = 'FB002';
  end if;
  update public.boost_orders set status = 'cancelled', cancelled_at = now() where id = p_order_id;
  insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
  values (o.buyer_id, 'boost_order_cancelled', 'boost_orders', p_order_id, 'Người mua hủy đơn',
          jsonb_build_object('by', 'buyer', 'from_status', o.status, 'packs', o.packs, 'amount_vnd', o.amount_vnd,
                             'transfer_code', o.transfer_code, 'qr_expires_at', o.qr_expires_at));
  return public.fn__order_json(p_order_id);
end;
$$;

-- Quản trị hủy đơn chưa báo chuyển khoản (ví dụ đơn treo giữ trần 5 gói). Hủy không phải duyệt nên không có luật SELF_REVIEW:
-- người mua tự hủy được đơn của mình, quản trị cũng vậy. Không báo người mua: chưa có loại thông báo dành cho đơn gói
-- (admin_order chỉ dành cho quản trị), batch này không thêm loại mới.
create or replace function public.fn_admin_cancel_order(p_order_id uuid, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
  o       public.boost_orders%rowtype;
  v_note  text := btrim(coalesce(p_reason, ''));
begin
  select * into o from public.boost_orders where id = p_order_id;
  if not found then
    raise exception 'INVALID_STATE: không tìm thấy đơn' using errcode = 'FB002';
  end if;
  if char_length(v_note) not between 5 and 500 then
    raise exception 'MISSING_FIELDS: cần lý do hủy 5 đến 500 ký tự' using errcode = 'FB004';
  end if;
  perform 1 from public.surveys where id = o.survey_id for update;
  select * into o from public.boost_orders where id = p_order_id for update;
  if o.status = 'cancelled' then
    return jsonb_build_object('result', 'already_cancelled') || public.fn__order_json(p_order_id);
  end if;
  if o.status not in ('supply_check', 'awaiting_payment') then
    raise exception 'INVALID_STATE: chỉ hủy được đơn chưa báo chuyển khoản, đơn đang ở trạng thái %', o.status
      using errcode = 'FB002';
  end if;
  update public.boost_orders set status = 'cancelled', cancelled_at = now() where id = p_order_id;
  insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
  values (v_admin, 'boost_order_cancelled', 'boost_orders', p_order_id, v_note,
          jsonb_build_object('by', 'admin', 'from_status', o.status, 'packs', o.packs, 'amount_vnd', o.amount_vnd,
                             'transfer_code', o.transfer_code, 'qr_expires_at', o.qr_expires_at,
                             'self', o.buyer_id = v_admin));
  return jsonb_build_object('result', 'cancelled') || public.fn__order_json(p_order_id);
end;
$$;

-- ============================================================================
-- Phần 4. Sai lệch thanh toán: nhận thêm đơn đã hủy
-- ============================================================================
-- Chép NGUYÊN VĂN từ 20261207090000_b1a_paid_turns.sql (không migration nào sau đó định nghĩa lại), chỉ thêm 'cancelled'
-- vào danh sách trạng thái được ghi nhận.
create or replace function public.fn_admin_payment_mismatch(p_order_id uuid, p_received_vnd integer, p_note text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
  o       public.boost_orders%rowtype;
  v_note  text := btrim(coalesce(p_note, ''));
begin
  select * into o from public.boost_orders where id = p_order_id;
  if not found then
    raise exception 'INVALID_STATE: không tìm thấy đơn' using errcode = 'FB002';
  end if;
  if o.buyer_id = v_admin then
    raise exception 'SELF_REVIEW: không xử lý đơn của chính mình' using errcode = 'FB016';
  end if;
  perform 1 from public.surveys where id = o.survey_id for update;
  select * into o from public.boost_orders where id = p_order_id for update;
  if o.status = 'payment_mismatch' then
    return jsonb_build_object('result', 'already_decided') || public.fn__order_json(p_order_id);
  end if;
  if o.status not in ('awaiting_payment', 'awaiting_confirm', 'payment_expired', 'cancelled') then
    raise exception 'INVALID_STATE: đơn đang ở trạng thái %', o.status using errcode = 'FB002';
  end if;
  if p_received_vnd is null or p_received_vnd < 0 or char_length(v_note) not between 5 and 500 then
    raise exception 'MISSING_FIELDS: cần số tiền đã nhận (từ 0) và ghi chú 5 đến 500 ký tự' using errcode = 'FB004';
  end if;
  update public.boost_orders
     set status = 'payment_mismatch', received_vnd = p_received_vnd, refund_vnd = p_received_vnd,
         mismatch_note = v_note, confirmed_by = v_admin, confirmed_at = now()
   where id = p_order_id;
  insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
  values (v_admin, 'boost_payment_mismatch', 'boost_orders', p_order_id, v_note,
          jsonb_build_object('received_vnd', p_received_vnd, 'amount_vnd', o.amount_vnd));
  return jsonb_build_object('result', 'payment_mismatch') || public.fn__order_json(p_order_id);
end;
$$;

-- ============================================================================
-- Phần 5. Danh sách đơn cho quản trị: thêm cancelled_at
-- ============================================================================
-- Chép NGUYÊN VĂN từ 20261207100000_b1b_admin_orders_detail.sql, chỉ thêm khóa cancelled_at.
create or replace function public.fn_admin_list_orders(p_limit integer default 100)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
begin
  return (
    select coalesce(jsonb_agg(public.fn__order_json(x.id) || jsonb_build_object(
             'buyer_email', x.email, 'is_self', x.buyer_id = v_admin, 'paid_marked_at', x.paid_marked_at,
             'bank_ref', x.bank_ref, 'received_vnd', x.received_vnd, 'mismatch_note', x.mismatch_note,
             'refund_ref', x.refund_ref, 'transfer_code_admin', x.transfer_code,
             -- B1b: thông tin form để quản trị quyết kiểm tra cung và xác nhận chuyển khoản
             'screening_questions', coalesce(x.screening_questions, '[]'::jsonb),
             'target_criteria', coalesce(x.target_criteria, '{}'::jsonb),
             'share_slug', x.share_slug, 'survey_status', x.survey_status, 'deadline', x.deadline,
             -- QR1: lúc hủy đơn
             'cancelled_at', x.cancelled_at)
           order by x.created_at desc), '[]'::jsonb)
    from (select o.id, o.buyer_id, o.created_at, o.paid_marked_at, o.bank_ref, o.received_vnd, o.mismatch_note,
                 o.refund_ref, o.transfer_code, p.email, o.cancelled_at,
                 s.screening_questions, s.target_criteria, s.share_slug, s.status::text as survey_status, s.deadline
          from public.boost_orders o
          join public.profiles p on p.id = o.buyer_id
          join public.surveys s on s.id = o.survey_id
          order by o.created_at desc limit least(greatest(coalesce(p_limit, 100), 1), 500)) x
  );
end;
$$;

-- ============================================================================
-- Phần 6. Quyền
-- ============================================================================
revoke all on function public.fn__issue_qr(uuid) from public, anon, authenticated;
revoke all on function public.fn_cancel_boost_order(uuid) from public, anon, authenticated;
grant execute on function public.fn_cancel_boost_order(uuid) to authenticated;
revoke all on function public.fn_admin_cancel_order(uuid, text) from public, anon, authenticated;
grant execute on function public.fn_admin_cancel_order(uuid, text) to authenticated;
-- Ghi lại quyền cũ cho rõ (create or replace không đổi quyền)
revoke all on function public.fn_admin_payment_mismatch(uuid, integer, text) from public, anon, authenticated;
grant execute on function public.fn_admin_payment_mismatch(uuid, integer, text) to authenticated;
revoke all on function public.fn_admin_list_orders(integer) from public, anon, authenticated;
grant execute on function public.fn_admin_list_orders(integer) to authenticated;
