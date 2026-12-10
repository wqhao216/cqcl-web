-- Batch EX1 · Xuất CSV dữ liệu quản trị (realtime)
-- 1 hàm fn_admin_export(p_kind) trả mảng jsonb (1 phần tử = 1 dòng CSV). Trả 1 giá trị jsonb thay vì
-- setof để không bị giới hạn 1.000 dòng của API Supabase.
--   p_kind = 'users'        : mỗi tài khoản 1 dòng, số xu hiện tại + tổng hoạt động điền/đăng form
--   p_kind = 'surveys'      : mỗi form 1 dòng, số lượt theo trạng thái, còn thiếu bao nhiêu, đã đủ lượt chưa
--   p_kind = 'turns'        : mỗi lượt điền 1 dòng
--   p_kind = 'transactions' : sổ xu, mỗi giao dịch 1 dòng
--   p_kind = 'disputes'     : khiếu nại
--   p_kind = 'orders'       : đơn Gói Tăng tốc
--   p_kind = 'feedback'     : góp ý
--   p_kind = 'audit'        : nhật ký quản trị (audit_log: duyệt form, gắn nhãn, điều chỉnh xu, đơn...)
-- Số liệu tổng (ô Số liệu, H8, seed, Có qua có lại) route lấy từ fn_admin_metrics + fn_admin_reciprocity_stats có sẵn.
-- Cột queue của 'turns' tính đúng như hàng chờ A5 (mốc 120 giờ, cờ quá 72 giờ, chưa khớp mã quá 72 giờ, khiếu nại).
-- Chỉ đọc, không đổi xu hay trạng thái. Chỉ quản trị gọi được (fn__require_admin).

create or replace function public.fn_admin_export(p_kind text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
  v_out   jsonb;
  v_wait  interval := make_interval(hours => public.fn__config('auto_accept_hours'));
begin
  if p_kind = 'users' then
    select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at), '[]'::jsonb) into v_out from (
      select
        p.email,
        coalesce(nullif(p.school_other, ''), p.school) as school,
        p.year_of_study, p.major_group,
        p.created_at, p.onboarded_at,
        case when p.restricted then 'Bị hạn chế'
             when p.onboarded_at is null then 'Chưa xong hồ sơ'
             when p.is_test then 'Tài khoản test'
             when p.is_team_member then 'Thành viên nhóm'
             else 'Hoạt động' end as account_status,
        p.is_admin, p.is_team_member, p.is_test, p.restricted,
        public.wallet_available(p.id) as xu_available,
        (select coalesce(sum(b.remaining), 0) from public.point_batches b
          where b.user_id = p.id and b.is_locked) as xu_locked,
        (select coalesce(sum(f.points_remaining), 0) from public.fund_allocations f
          where f.contributor_id = p.id) as xu_in_funds,
        (select coalesce(sum(b.remaining), 0) from public.point_batches b
          where b.user_id = p.id and not b.is_locked and b.remaining > 0
            and b.expires_at > now() and b.expires_at <= now() + interval '7 days') as xu_expiring_7d,
        (select min(b.expires_at) from public.point_batches b
          where b.user_id = p.id and not b.is_locked and b.remaining > 0 and b.expires_at > now()) as next_expiry,
        (select coalesce(sum(t.amount), 0) from public.point_transactions t
          where t.user_id = p.id and t.type = 'earn') as xu_earned_total,
        (select count(*) from public.surveys s where s.poster_id = p.id and s.status <> 'draft') as surveys_posted,
        (select count(*) from public.surveys s where s.poster_id = p.id and s.status in ('open', 'paused')) as surveys_live,
        (select count(*) from public.turns t where t.filler_id = p.id) as turns_started,
        (select count(*) from public.turns t where t.filler_id = p.id and t.status = 'accepted') as turns_accepted,
        (select count(*) from public.turns t where t.filler_id = p.id and t.status = 'rejected') as turns_rejected,
        (select count(*) from public.turns t where t.filler_id = p.id
          and t.status in ('pending_review', 'ops_review', 'disputed')) as turns_waiting,
        (select count(*) from public.disputes d where d.filler_id = p.id) as disputes_filed,
        greatest(
          (select max(t.started_at) from public.turns t where t.filler_id = p.id),
          (select max(s.created_at) from public.surveys s where s.poster_id = p.id),
          (select max(x.created_at) from public.point_transactions x where x.user_id = p.id)
        ) as last_activity_at
      from public.profiles p
    ) r;

  elsif p_kind = 'surveys' then
    select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at), '[]'::jsonb) into v_out from (
      select
        s.id, s.title, pp.email as poster_email, s.status,
        s.approved_minutes, s.points_per_turn, s.turns_needed,
        c.accepted, c.waiting, c.filling, c.rejected,
        greatest(coalesce(s.turns_needed, 0) - c.accepted, 0) as turns_missing,
        (s.turns_needed is not null and c.accepted >= s.turns_needed) as is_full,
        (select coalesce(sum(f.points_remaining), 0) from public.fund_allocations f
          where f.survey_id = s.id) as fund_xu_left,
        s.deadline, s.created_at, s.opened_at, s.closed_at, s.close_reason, s.paused_reason,
        s.review_note,
        (select count(*) from public.surveys o
          where o.form_url = s.form_url and o.id <> s.id and o.discarded_at is null) as same_link_count,
        (select count(*) from public.boost_orders b where b.survey_id = s.id) as boost_orders,
        (select count(*) from public.disputes d where d.survey_id = s.id and d.status = 'open') as open_disputes,
        s.is_seed, s.is_test, s.form_url
      from public.surveys s
      join public.profiles pp on pp.id = s.poster_id
      cross join lateral (
        select
          count(*) filter (where t.status = 'accepted') as accepted,
          count(*) filter (where t.status in ('pending_review', 'ops_review', 'disputed')) as waiting,
          count(*) filter (where t.status = 'filling') as filling,
          count(*) filter (where t.status = 'rejected') as rejected
        from public.turns t where t.survey_id = s.id
      ) c
      where s.discarded_at is null
    ) r;

  elsif p_kind = 'turns' then
    select coalesce(jsonb_agg(to_jsonb(r) order by r.started_at), '[]'::jsonb) into v_out from (
      select
        t.code, s.title as survey_title, pp.email as poster_email, pf.email as filler_email,
        t.status, t.points, t.source,
        t.started_at, t.submitted_at,
        round(t.elapsed_seconds / 60.0, 1) as elapsed_minutes,
        case
          when t.status = 'ops_review' then 'Mốc 120 giờ'
          when t.status = 'disputed' then 'Khiếu nại'
          when t.status = 'pending_review' and t.submitted_at < now() - v_wait
               and (t.flag_speed or t.flag_over_daily) then 'Cờ quá 72 giờ'
          when t.status = 'pending_review' and t.submitted_at < now() - v_wait
               and t.matched_at is null then 'Chưa khớp mã quá 72 giờ'
        end as queue,
        case when t.submitted_at is not null and t.decided_at is null and t.rejected_at is null
             then round(extract(epoch from now() - t.submitted_at) / 3600.0, 1) end as hours_waiting,
        t.matched_at, t.flag_speed, t.flag_over_daily,
        t.reject_reason, t.reject_note,
        t.decided_by, t.decided_at,
        d.status as dispute_status
      from public.turns t
      left join public.disputes d on d.turn_id = t.id
      join public.surveys s   on s.id = t.survey_id
      join public.profiles pp on pp.id = s.poster_id
      join public.profiles pf on pf.id = t.filler_id
    ) r;

  elsif p_kind = 'disputes' then
    select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at), '[]'::jsonb) into v_out from (
      select
        d.id, d.created_at, d.status,
        d.created_at + make_interval(hours => public.fn__config('appeal_hours')) as due_at,
        t.code, s.title as survey_title, pf.email as filler_email, pp.email as poster_email,
        t.points, t.reject_reason, t.reject_note, d.message,
        d.decided_at, d.decision_note
      from public.disputes d
      join public.turns t     on t.id = d.turn_id
      join public.surveys s   on s.id = d.survey_id
      join public.profiles pf on pf.id = d.filler_id
      join public.profiles pp on pp.id = s.poster_id
    ) r;

  elsif p_kind = 'orders' then
    select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at), '[]'::jsonb) into v_out from (
      select
        o.created_at, o.status, pb.email as buyer_email, s.title as survey_title,
        o.packs, o.turns, o.points_per_turn, o.unit_price_vnd, o.amount_vnd, o.received_vnd,
        o.transfer_code, o.bank_ref, o.confirmed_at, o.activated_at, o.delivery_ends_at,
        o.delivered_turns, o.refund_vnd, o.refunded_at, o.settled_at, o.mismatch_note
      from public.boost_orders o
      join public.profiles pb on pb.id = o.buyer_id
      join public.surveys s   on s.id = o.survey_id
    ) r;

  elsif p_kind = 'feedback' then
    select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at), '[]'::jsonb) into v_out from (
      select f.created_at, p.email, f.kind, f.rating, f.score, f.message, f.page,
             s.title as survey_title
      from public.feedback f
      join public.profiles p on p.id = f.user_id
      left join public.turns t on t.id = f.turn_id
      left join public.surveys s on s.id = t.survey_id
    ) r;

  elsif p_kind = 'transactions' then
    select coalesce(jsonb_agg(to_jsonb(r) order by r.id), '[]'::jsonb) into v_out from (
      select
        x.id, x.created_at, p.email, x.type, x.amount,
        x.reference_code, s.title as survey_title, x.reason
      from public.point_transactions x
      join public.profiles p on p.id = x.user_id
      left join public.surveys s on s.id = x.survey_id
    ) r;

  elsif p_kind = 'audit' then
    select coalesce(jsonb_agg(to_jsonb(r) order by r.id), '[]'::jsonb) into v_out from (
      select
        a.id, a.created_at, pa.email as actor_email, a.action, a.entity,
        coalesce(pe.email, se.title, te.code, a.entity_id::text) as target,
        a.reason, a.details
      from public.audit_log a
      left join public.profiles pa on pa.id = a.actor_id
      left join public.profiles pe on pe.id = a.entity_id
      left join public.surveys se  on se.id = a.entity_id
      left join public.turns te    on te.id = a.entity_id
    ) r;

  else
    raise exception 'BAD_KIND: loại dữ liệu xuất không hợp lệ' using errcode = '22023';
  end if;

  return v_out;
end;
$$;

revoke all on function public.fn_admin_export(text) from public, anon, authenticated;
grant execute on function public.fn_admin_export(text) to authenticated;
