revoke all on all tables in schema public from anon, authenticated;
revoke execute on all functions in schema public from public, anon, authenticated;

grant select on public.profiles to authenticated;
grant update (school, school_other, year_of_study, major_group, gender, age_range,
              employment_status, intent, accepts_invites)
  on public.profiles to authenticated;

grant select on public.surveys to authenticated;
grant insert (poster_id, form_url, prefill_url, title, objective, declared_minutes,
              target_criteria, screening_questions, has_attention_check,
              allowed_reject_reasons, excluded_emails, turns_needed, deadline, ack_72h_rule)
  on public.surveys to authenticated;
grant update (form_url, prefill_url, title, objective, declared_minutes,
              target_criteria, screening_questions, has_attention_check,
              allowed_reject_reasons, excluded_emails, turns_needed, deadline, ack_72h_rule)
  on public.surveys to authenticated;

grant select on public.wallets, public.point_batches, public.point_transactions,
                public.fund_allocations, public.turns, public.screening_results
  to authenticated;

create policy profiles_select_own on public.profiles
  for select to authenticated using (id = (select auth.uid()));
create policy profiles_update_own on public.profiles
  for update to authenticated
  using (id = (select auth.uid())) with check (id = (select auth.uid()));

create policy surveys_select_own on public.surveys
  for select to authenticated using (poster_id = (select auth.uid()));
create policy surveys_insert_own_draft on public.surveys
  for insert to authenticated
  with check (poster_id = (select auth.uid()) and status = 'draft');
create policy surveys_update_own_editable on public.surveys
  for update to authenticated
  using (poster_id = (select auth.uid()) and status in ('draft', 'returned'))
  with check (poster_id = (select auth.uid()) and status in ('draft', 'returned'));

create policy wallets_select_own on public.wallets
  for select to authenticated using (user_id = (select auth.uid()));
create policy point_batches_select_own on public.point_batches
  for select to authenticated using (user_id = (select auth.uid()));
create policy point_transactions_select_own on public.point_transactions
  for select to authenticated using (user_id = (select auth.uid()));
create policy fund_allocations_select_own on public.fund_allocations
  for select to authenticated using (contributor_id = (select auth.uid()));
create policy turns_select_own_filler on public.turns
  for select to authenticated using (filler_id = (select auth.uid()));
create policy screening_results_select_own on public.screening_results
  for select to authenticated using (user_id = (select auth.uid()));
-- audit_log không có policy: client không đọc được, nhóm vận hành xem bằng SQL Editor

create view public.v_poster_turns as
select t.id as turn_id, t.survey_id, t.code, t.status, t.points,
       t.started_at, t.submitted_at, t.submit_source, t.elapsed_seconds,
       t.flag_speed, t.flag_over_daily, t.matched_at,
       t.reject_reason, t.rejected_at, t.decided_by, t.decided_at
from public.turns t
join public.surveys s on s.id = t.survey_id
where s.poster_id = (select auth.uid());

create view public.v_my_wallet as
select
  w.user_id,
  coalesce(sum(b.remaining) filter (where not b.is_locked and b.expires_at > now()), 0)::integer
    as available,
  coalesce(sum(b.remaining) filter (where b.is_locked), 0)::integer as starter_locked,
  max(b.expires_at) filter (where b.source = 'starter') as starter_expires_at,
  (select coalesce(sum(f.points_remaining), 0)::integer
     from public.fund_allocations f
     where f.contributor_id = w.user_id) as held_in_funds
from public.wallets w
left join public.point_batches b on b.user_id = w.user_id
where w.user_id = (select auth.uid())
group by w.user_id;

revoke all on public.v_poster_turns, public.v_my_wallet from anon, authenticated;
grant select on public.v_poster_turns, public.v_my_wallet to authenticated;
