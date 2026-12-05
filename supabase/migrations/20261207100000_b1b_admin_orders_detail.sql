-- Batch B1b: hàng chờ đơn Gói Tăng tốc trên /admin cần thấy form của đơn để quyết bước kiểm tra cung.
-- RLS bảng surveys chỉ cho chủ form đọc, nên quản trị không tự đọc được câu sàng lọc và tiêu chí của form người khác.
-- Migration này CHỈ create or replace fn_admin_list_orders (bản B1a), trả thêm 5 khóa của form:
--   screening_questions, target_criteria, share_slug, survey_status, deadline.
-- Không đổi dữ liệu, không đổi bảng, quyền giữ nguyên: chỉ authenticated gọi được, dòng đầu fn__require_admin (FB015).
-- Thu tiền vẫn TẮT: không đụng app_settings.paid_enabled.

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
             'share_slug', x.share_slug, 'survey_status', x.survey_status, 'deadline', x.deadline)
           order by x.created_at desc), '[]'::jsonb)
    from (select o.id, o.buyer_id, o.created_at, o.paid_marked_at, o.bank_ref, o.received_vnd, o.mismatch_note,
                 o.refund_ref, o.transfer_code, p.email,
                 s.screening_questions, s.target_criteria, s.share_slug, s.status::text as survey_status, s.deadline
          from public.boost_orders o
          join public.profiles p on p.id = o.buyer_id
          join public.surveys s on s.id = o.survey_id
          order by o.created_at desc limit least(greatest(coalesce(p_limit, 100), 1), 500)) x
  );
end;
$$;

revoke all on function public.fn_admin_list_orders(integer) from public, anon, authenticated;
grant execute on function public.fn_admin_list_orders(integer) to authenticated;
