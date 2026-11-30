-- Migration · Uyên · hàm đọc cho trang Lượt đã điền (M5-06) và Ví (M6-04)
-- Chỉ đọc, không đổi điểm. Security definer để không phụ thuộc quyền cột/RLS của từng bảng.

-- Phần 1. fn_my_turns: các lượt của người điền, kèm tên bài
create or replace function public.fn_my_turns()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(to_jsonb(x) order by x.started_at desc), '[]'::jsonb)
  from (
    select t.id, t.code, t.points, t.started_at, t.hold_until, t.submitted_at,
           t.reject_reason, t.reject_note,
           -- Lượt filling đã quá giờ giữ chỗ coi như hết giờ ngay lúc đọc (chưa có M9)
           case when t.status = 'filling' and t.hold_until < now() then 'hold_expired'
                else t.status::text end as status,
           s.id as survey_id, s.title, s.share_slug, s.approved_minutes as minutes,
           -- Link điền sẵn có mã chỉ trả cho lượt đang điền còn giờ, để mở lại form
           case when t.status = 'filling' and t.hold_until >= now()
                then replace(coalesce(s.prefill_url, s.form_url), 'CQCLCODE', t.code) end as form_url
    from public.turns t
    join public.surveys s on s.id = t.survey_id
    where t.filler_id = auth.uid()
  ) x;
$$;

-- Phần 2. fn_my_wallet: số dư, các lô điểm và 50 giao dịch gần nhất
create or replace function public.fn_my_wallet()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    return null;
  end if;
  return jsonb_build_object(
    'available', public.wallet_available(v_uid),
    'locked', (select coalesce(sum(b.remaining), 0) from public.point_batches b
                where b.user_id = v_uid and b.is_locked),
    'in_funds', (select coalesce(sum(f.points_remaining), 0) from public.fund_allocations f
                  where f.contributor_id = v_uid),
    'batches', (select coalesce(jsonb_agg(jsonb_build_object(
                  'source', b.source, 'remaining', b.remaining, 'amount_original', b.amount_original,
                  'is_locked', b.is_locked, 'expires_at', b.expires_at) order by b.expires_at nulls last), '[]'::jsonb)
                from public.point_batches b where b.user_id = v_uid and b.remaining > 0),
    'transactions', (select coalesce(jsonb_agg(to_jsonb(y) order by y.created_at desc), '[]'::jsonb)
                     from (select pt.type, pt.amount, pt.reference_code, pt.created_at
                           from public.point_transactions pt
                           where pt.user_id = v_uid
                           order by pt.created_at desc limit 50) y)
  );
end;
$$;

revoke all on function public.fn_my_turns() from public, anon, authenticated;
revoke all on function public.fn_my_wallet() from public, anon, authenticated;
grant execute on function public.fn_my_turns() to authenticated;
grant execute on function public.fn_my_wallet() to authenticated;
