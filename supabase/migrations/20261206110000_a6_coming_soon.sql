-- Batch A6 · 06/12/2026 · Thẻ "Gói Tăng tốc sắp mở" ở đúng 3 thời điểm (trước Paid GO) và đo ý định mua (chỉ số H8).
-- Không mở luồng thu tiền nào: app_settings.paid_enabled và NEXT_PUBLIC_PAID_ENABLED vẫn false.
-- Mã lỗi lớp FB (Batch B2).

-- ============================================================================
-- Phần 1. Bảng events: client không đọc, không ghi trực tiếp; chỉ ghi qua fn_track
-- ============================================================================
create table if not exists public.events (
  id         bigint generated always as identity primary key,
  name       text not null check (name in ('offer_view', 'offer_interest', 'offer_blocked', 'visit')),
  user_id    uuid references public.profiles (id),
  survey_id  uuid references public.surveys (id) on delete set null,
  props      jsonb not null default '{}'::jsonb check (jsonb_typeof(props) = 'object'),
  created_at timestamptz not null default now()
);
create index if not exists events_name_created on public.events (name, created_at);
create index if not exists events_offer_view_recent on public.events (user_id, survey_id, created_at) where name = 'offer_view';
-- Mỗi người mỗi form chỉ 1 lần bấm "Báo tôi khi mở bán"
create unique index if not exists events_offer_interest_once on public.events (user_id, survey_id) where name = 'offer_interest';
alter table public.events enable row level security;
revoke all on table public.events from public, anon, authenticated;
revoke all on sequence public.events_id_seq from public, anon, authenticated;

-- ============================================================================
-- Phần 2. fn_track(p_name, p_survey_id, p_props) → jsonb {recorded, interested}
-- - Tên chỉ trong danh sách cho phép (FB004). user_id lấy từ auth.uid(), phải đăng nhập (FB003).
-- - offer_*: bắt buộc form của chính người gọi (FB003) và props.moment là 'a', 'b' hoặc 'c' (FB004):
--   a = thiếu xu khi gửi duyệt, b = dưới 72 giờ tới hạn chót mà chưa đạt 70% mục tiêu, c = form tạm dừng vì hết suất.
-- - offer_view: cùng người, cùng form, cùng thời điểm chào trong 1 giờ chỉ ghi 1 lần.
-- - offer_interest: mỗi người mỗi form 1 lần (chỉ mục duy nhất), gọi lại trả recorded = false.
-- - interested: người gọi đã bấm "Báo tôi khi mở bán" cho form này chưa (để giao diện hiện đúng nút).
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
  if p_name is null or p_name not in ('offer_view', 'offer_interest', 'offer_blocked', 'visit') then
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

-- ============================================================================
-- Phần 3. fn_admin_metrics: thêm khóa offers (viewers, interested, by_moment). Chép từ a2_labels_adjust, chỉ thêm khóa này.
-- ============================================================================
create or replace function public.fn_admin_metrics()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_res jsonb;
begin
  perform public.fn__require_admin();
  with real_users as (
    select p.id, p.created_at, p.onboarded_at from public.profiles p
    where not p.is_team_member and not p.is_test
  ),
  main_surveys as (
    select s.* from public.surveys s
    where not s.is_test and not s.is_seed and s.poster_id in (select id from real_users)
  ),
  seed_surveys as (
    select s.* from public.surveys s where s.is_seed and not s.is_test
  ),
  t as (
    select tt.* from public.turns tt
    join public.surveys s on s.id = tt.survey_id
    where tt.filler_id in (select id from real_users) and not s.is_test and not s.is_seed
  ),
  st as (
    select tt.* from public.turns tt
    where tt.filler_id in (select id from real_users) and tt.survey_id in (select id from seed_surveys)
  ),
  pr as (
    select r.* from public.purchase_requests r
    left join public.surveys s on s.id = r.survey_id
    where r.user_id in (select id from real_users)
      and coalesce(not s.is_test and not s.is_seed, true)
  )
  select jsonb_build_object(
    'generated_at', now(),
    'users', jsonb_build_object(
      'signed_up', (select count(*) from real_users),
      'onboarded', (select count(*) from real_users where onboarded_at is not null),
      'new_7d', (select count(*) from real_users where created_at > now() - interval '7 days'),
      'active_7d', (select count(distinct filler_id) from t where started_at > now() - interval '7 days')),
    'surveys', (select coalesce(jsonb_object_agg(status, n), '{}'::jsonb)
                from (select ms.status::text as status, count(*) as n from main_surveys ms group by 1) z),
    'forms_connected', (select count(*) from main_surveys ms where ms.google_form_id is not null),
    'turns', jsonb_build_object(
      'started', (select count(*) from t),
      'submitted', (select count(*) from t where submitted_at is not null),
      'accepted', (select count(*) from t where status = 'accepted'),
      'rejected', (select count(*) from t where status = 'rejected'),
      'auto_verified', (select count(*) from t where status = 'accepted' and submit_source = 'reconcile'),
      'median_minutes_to_accept', (select round(percentile_cont(0.5) within group (
                                     order by extract(epoch from (decided_at - submitted_at)) / 60)::numeric, 1)
                                   from t where status = 'accepted' and decided_at is not null and submitted_at is not null)),
    'points_earned', (select coalesce(sum(points), 0) from t where status = 'accepted'),
    'purchases', jsonb_build_object(
      'paid', (select count(*) from pr where pr.status = 'paid'),
      'revenue_vnd', (select coalesce(sum(amount_vnd), 0) from pr where pr.status = 'paid'),
      'waiting', (select count(*) from pr where pr.status in ('pending', 'submitted'))),
    'feedback', jsonb_build_object(
      'count', (select count(*) from public.feedback f where f.user_id in (select id from real_users)),
      'avg_rating', (select round(avg(rating)::numeric, 2) from public.feedback f
                     where f.rating is not null and f.user_id in (select id from real_users)),
      'nps', (select case when count(*) = 0 then null else
                round(100.0 * (count(*) filter (where score >= 9) - count(*) filter (where score <= 6)) / count(*)) end
              from public.feedback f where f.score is not null and f.user_id in (select id from real_users))),
    'seed', jsonb_build_object(
      'surveys', (select coalesce(jsonb_object_agg(status, n), '{}'::jsonb)
                  from (select ss.status::text as status, count(*) as n from seed_surveys ss group by 1) z),
      'turns', jsonb_build_object(
        'started', (select count(*) from st),
        'submitted', (select count(*) from st where submitted_at is not null),
        'accepted', (select count(*) from st where status = 'accepted'),
        'rejected', (select count(*) from st where status = 'rejected')),
      'points_earned', (select coalesce(sum(points), 0) from st where status = 'accepted')),
    -- Batch A6 (chỉ số H8): người đăng duy nhất đã thấy thẻ "Gói Tăng tốc sắp mở" và đã bấm "Báo tôi khi mở bán".
    -- Loại tài khoản thành viên nhóm, tài khoản test, form test và form seed.
    'offers', (select jsonb_build_object(
        'viewers', count(distinct e.user_id) filter (where e.name = 'offer_view'),
        'interested', count(distinct e.user_id) filter (where e.name = 'offer_interest'),
        'by_moment', jsonb_build_object(
          'a', count(distinct e.user_id) filter (where e.name = 'offer_view' and e.props ->> 'moment' = 'a'),
          'b', count(distinct e.user_id) filter (where e.name = 'offer_view' and e.props ->> 'moment' = 'b'),
          'c', count(distinct e.user_id) filter (where e.name = 'offer_view' and e.props ->> 'moment' = 'c')))
      from public.events e
      left join public.surveys s on s.id = e.survey_id
      where e.name in ('offer_view', 'offer_interest')
        and e.user_id in (select id from real_users)
        and coalesce(not s.is_test and not s.is_seed, true)),
    'excluded', jsonb_build_object(
      'team_accounts', (select count(*) from public.profiles p where p.is_team_member),
      'test_accounts', (select count(*) from public.profiles p where p.is_test and not p.is_team_member),
      'test_surveys', (select count(*) from public.surveys s where s.is_test)),
    'daily', (select coalesce(jsonb_agg(jsonb_build_object(
                'day', d.day,
                'signups', (select count(*) from real_users u where (u.created_at at time zone 'Asia/Ho_Chi_Minh')::date = d.day),
                'started', (select count(*) from t where (t.started_at at time zone 'Asia/Ho_Chi_Minh')::date = d.day),
                'accepted', (select count(*) from t where t.status = 'accepted'
                             and (t.decided_at at time zone 'Asia/Ho_Chi_Minh')::date = d.day))
                order by d.day), '[]'::jsonb)
              from (select generate_series((now() at time zone 'Asia/Ho_Chi_Minh')::date - 13,
                                           (now() at time zone 'Asia/Ho_Chi_Minh')::date, interval '1 day')::date as day) d)
  ) into v_res;
  return v_res;
end;
$$;

-- ============================================================================
-- Phần 4. Quyền
-- ============================================================================
revoke all on function public.fn_track(text, uuid, jsonb) from public, anon, authenticated;
grant execute on function public.fn_track(text, uuid, jsonb) to authenticated;
-- fn_admin_metrics: create or replace giữ nguyên quyền đã cấp (authenticated, hàm tự gọi fn__require_admin).
