-- Batch A2 · Fillback · 05/12/2026
-- 1. Nhãn: profiles.is_test, surveys.is_seed, surveys.is_test. Form có tiêu đề bắt đầu "[TEST]" tự có is_test.
-- 2. Hàm quản trị gắn nhãn tài khoản (team/test) và form (seed/test), ghi audit_log.
-- 3. fn_admin_adjust: cộng/trừ xu tay qua ledger_post, chống bấm 2 lần bằng p_request_id, ghi audit_log.
--    fn_admin_find_user: tra email trước khi điều chỉnh (trang Quản trị xác nhận 2 bước).
-- 4. fn_admin_metrics: loại tài khoản test, form test và lượt của form test; form seed tách riêng khóa 'seed'.
-- Chạy lại nhiều lần không lỗi (if not exists, create or replace, drop trigger if exists).
--
-- Form seed: Product Document có 2 cách tài trợ (đăng từ tài khoản nhóm bằng 10 xu khởi đầu, hoặc người ngoài nhóm
-- đăng và quản trị cấp xu tay lý do "seed"). Migration này không chọn thay nhóm: nhãn seed chỉ là nhãn form,
-- fn_admin_adjust không có trần riêng cho seed. Cách nào cũng dùng được.

-- ============================================================================
-- Phần 1. Cột nhãn
-- Client chỉ có quyền ghi theo từng cột (rls_grants), nên 3 cột mới chỉ đổi được qua hàm quản trị.
-- ============================================================================
alter table public.profiles add column if not exists is_test boolean not null default false;
alter table public.surveys  add column if not exists is_seed boolean not null default false;
alter table public.surveys  add column if not exists is_test boolean not null default false;

-- Tiêu đề bắt đầu "[TEST]" (không phân biệt hoa thường) thì là form test. Chỉ bật, không tự tắt:
-- quản trị tắt tay được qua fn_admin_set_survey_label.
create or replace function public.tg_surveys_test_title()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if upper(left(btrim(coalesce(new.title, '')), 6)) = '[TEST]' then
    new.is_test := true;
  end if;
  return new;
end;
$$;

drop trigger if exists surveys_test_title on public.surveys;
create trigger surveys_test_title
  before insert or update of title on public.surveys
  for each row execute function public.tg_surveys_test_title();

-- Form "[TEST]" đã có từ trước: gắn nhãn và ghi audit_log (người làm để trống = migration).
with tagged as (
  update public.surveys s
     set is_test = true
   where not s.is_test and upper(left(btrim(coalesce(s.title, '')), 6)) = '[TEST]'
  returning s.id
)
insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
select null, 'label_test', 'surveys', t.id, 'Migration A2: tiêu đề bắt đầu [TEST]', jsonb_build_object('label', 'test', 'on', true)
from tagged t;

-- ============================================================================
-- Phần 2. Gắn nhãn
-- ============================================================================
-- Gắn nhãn 'team' (is_team_member) hoặc 'test' (is_test) cho các email. Trả về các email không tìm thấy.
-- Email so không phân biệt hoa thường, bỏ khoảng trắng và dòng trống. Chỉ bật nhãn; muốn gỡ thì làm bằng SQL.
create or replace function public.fn_admin_label_accounts(p_emails text[], p_label text)
returns text[] language plpgsql security definer set search_path = '' as $$
declare
  v_admin   uuid := public.fn__require_admin();
  v_emails  text[];
  v_missing text[];
  r         record;
begin
  if p_label is null or p_label not in ('team', 'test') then
    raise exception 'MISSING_FIELDS: nhãn tài khoản phải là team hoặc test' using errcode = 'PT004';
  end if;

  v_emails := array(
    select distinct lower(btrim(e))
    from unnest(coalesce(p_emails, '{}'::text[])) e
    where btrim(coalesce(e, '')) <> ''
  );
  if cardinality(v_emails) = 0 then
    raise exception 'MISSING_FIELDS: chưa có email nào' using errcode = 'PT004';
  end if;
  if cardinality(v_emails) > 500 then
    raise exception 'MISSING_FIELDS: mỗi lần tối đa 500 email' using errcode = 'PT004';
  end if;

  for r in
    select p.id from public.profiles p
    where lower(p.email) = any (v_emails)
    order by p.id
    for update
  loop
    if p_label = 'team' then
      update public.profiles set is_team_member = true where id = r.id and not is_team_member;
    else
      update public.profiles set is_test = true where id = r.id and not is_test;
    end if;
    -- Chỉ ghi khi nhãn thật sự đổi, bấm lại không sinh thêm dòng
    if found then
      insert into public.audit_log (actor_id, action, entity, entity_id, details)
      values (v_admin, 'label_' || p_label, 'profiles', r.id, jsonb_build_object('label', p_label, 'on', true));
    end if;
  end loop;

  v_missing := array(
    select e from unnest(v_emails) e
    where not exists (select 1 from public.profiles p where lower(p.email) = e)
    order by e
  );
  return v_missing;
end;
$$;

-- Bật hoặc tắt nhãn 'seed' / 'test' của một form.
create or replace function public.fn_admin_set_survey_label(p_survey_id uuid, p_label text, p_on boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
  v_title text;
  v_seed  boolean;
  v_test  boolean;
begin
  if p_label is null or p_label not in ('seed', 'test') or p_on is null then
    raise exception 'MISSING_FIELDS: nhãn form phải là seed hoặc test, kèm bật hoặc tắt' using errcode = 'PT004';
  end if;

  update public.surveys
     set is_seed = case when p_label = 'seed' then p_on else is_seed end,
         is_test = case when p_label = 'test' then p_on else is_test end
   where id = p_survey_id
  returning title, is_seed, is_test into v_title, v_seed, v_test;
  if not found then
    raise exception 'INVALID_STATE: không tìm thấy form' using errcode = 'PT002';
  end if;

  insert into public.audit_log (actor_id, action, entity, entity_id, details)
  values (v_admin, case when p_on then 'label_' else 'unlabel_' end || p_label, 'surveys', p_survey_id,
          jsonb_build_object('label', p_label, 'on', p_on));

  return jsonb_build_object('id', p_survey_id, 'title', v_title, 'is_seed', v_seed, 'is_test', v_test);
end;
$$;

-- ============================================================================
-- Phần 3. Điều chỉnh xu tay
-- ============================================================================
-- Tra người dùng theo email cho bước 1 của form điều chỉnh. Không tìm thấy thì trả null.
create or replace function public.fn_admin_find_user(p_email text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
begin
  return (
    select jsonb_build_object(
      'id', p.id, 'email', p.email,
      'available', public.wallet_available(p.id),
      'is_team_member', p.is_team_member, 'is_test', p.is_test, 'is_admin', p.is_admin,
      'is_self', p.id = v_admin)
    from public.profiles p
    where lower(p.email) = lower(btrim(coalesce(p_email, '')))
    order by p.created_at
    limit 1
  );
end;
$$;

-- Cộng (p_amount > 0) hoặc trừ (p_amount < 0) xu dùng được của một người.
-- - Cộng: tạo lô 'earned' hạn 24 tháng.
-- - Trừ: trừ lô dùng được hết hạn sớm nhất trước; không đụng xu đang giữ trong quỹ form hay lô đang khóa;
--   không đủ thì báo PT001, không trừ gì.
-- - reference_code = 'admin:<p_request_id>'. Client sinh p_request_id một lần cho mỗi lần xác nhận,
--   gọi lại cùng mã thì trả kết quả cũ (duplicate), không ghi thêm.
--   (docs/contracts.md mục 0.2 ghi 'admin:<audit_log id>'; đổi sang mã do client sinh để chống bấm 2 lần.)
-- - Thứ tự khóa theo contracts.md 0.1: wallets → point_batches.
create or replace function public.fn_admin_adjust(p_user_id uuid, p_amount integer, p_reason text, p_request_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_admin     uuid := public.fn__require_admin();
  v_reason    text := btrim(coalesce(p_reason, ''));
  v_ref       text;
  v_prev      public.point_transactions%rowtype;
  v_available integer;
  v_left      integer;
  v_take      integer;
  v_batch     uuid;
  v_breakdown jsonb := '[]'::jsonb;
  v_tx        bigint;
  r           record;
begin
  if p_user_id is null or p_request_id is null then
    raise exception 'MISSING_FIELDS: thiếu người nhận hoặc mã yêu cầu' using errcode = 'PT004';
  end if;
  if p_amount is null or p_amount = 0 then
    raise exception 'MISSING_FIELDS: số xu điều chỉnh phải khác 0' using errcode = 'PT004';
  end if;
  if char_length(v_reason) < 5 then
    raise exception 'MISSING_FIELDS: lý do điều chỉnh cần ít nhất 5 ký tự' using errcode = 'PT004';
  end if;
  if p_user_id = v_admin then
    raise exception 'SELF_ACTION: quản trị viên không tự điều chỉnh xu cho chính mình' using errcode = 'PT016';
  end if;
  if not exists (select 1 from public.profiles p where p.id = p_user_id) then
    raise exception 'INVALID_STATE: không tìm thấy người dùng' using errcode = 'PT002';
  end if;

  v_ref := 'admin:' || p_request_id::text;

  -- Khóa ví. Cộng xu cho người chưa có ví thì tạo ví trước.
  if p_amount > 0 then
    insert into public.wallets (user_id) values (p_user_id) on conflict (user_id) do nothing;
  end if;
  perform 1 from public.wallets w where w.user_id = p_user_id for update;
  if not found then
    raise exception 'INSUFFICIENT_POINTS: muốn trừ % xu nhưng người dùng chưa có ví', -p_amount using errcode = 'PT001';
  end if;

  -- Chống trùng: mã yêu cầu đã dùng thì trả lại kết quả cũ
  select * into v_prev from public.point_transactions t
  where t.reference_code = v_ref and t.type = 'admin_adjust'
  order by t.id limit 1;
  if found then
    return jsonb_build_object('duplicate', true, 'transaction_id', v_prev.id, 'user_id', v_prev.user_id,
                              'amount', v_prev.amount, 'available', public.wallet_available(v_prev.user_id));
  end if;

  if p_amount > 0 then
    insert into public.point_batches (user_id, source, amount_original, remaining, is_locked, expires_at, source_ref)
    values (p_user_id, 'earned', p_amount, p_amount, false, now() + interval '24 months', v_ref)
    returning id into v_batch;
    v_breakdown := jsonb_build_array(jsonb_build_object('batch', v_batch, 'points', p_amount));
  else
    -- Khóa các lô dùng được theo id rồi mới đọc số dư
    perform 1 from public.point_batches b
    where b.user_id = p_user_id and b.remaining > 0 and not b.is_locked and b.expires_at > now()
    order by b.id
    for update;

    select coalesce(sum(b.remaining), 0)::integer into v_available
    from public.point_batches b
    where b.user_id = p_user_id and b.remaining > 0 and not b.is_locked and b.expires_at > now();

    if v_available < -p_amount then
      raise exception 'INSUFFICIENT_POINTS: muốn trừ % xu nhưng người dùng chỉ có % xu dùng được', -p_amount, v_available
        using errcode = 'PT001';
    end if;

    v_left := -p_amount;
    for r in
      select b.id, b.remaining
      from public.point_batches b
      where b.user_id = p_user_id and b.remaining > 0 and not b.is_locked and b.expires_at > now()
      order by b.expires_at, b.created_at, b.id
    loop
      exit when v_left = 0;
      v_take := least(r.remaining, v_left);
      update public.point_batches set remaining = remaining - v_take where id = r.id;
      v_breakdown := v_breakdown || jsonb_build_array(jsonb_build_object('batch', r.id, 'points', -v_take));
      v_left := v_left - v_take;
    end loop;
  end if;

  v_tx := public.ledger_post(p_user_id, 'admin_adjust', p_amount, v_ref, v_breakdown, null, null, v_reason);

  insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
  values (v_admin, 'admin_adjust', 'wallets', p_user_id, v_reason,
          jsonb_build_object('amount', p_amount, 'request_id', p_request_id, 'transaction_id', v_tx,
                             'breakdown', v_breakdown));

  return jsonb_build_object('duplicate', false, 'transaction_id', v_tx, 'user_id', p_user_id,
                            'amount', p_amount, 'available', public.wallet_available(p_user_id));
end;
$$;

-- ============================================================================
-- Phần 4. Số liệu quản trị
-- Người dùng thật: không phải thành viên nhóm, không phải tài khoản test.
-- Số chính: không tính form test, form seed và lượt của các form đó.
-- 'seed': số liệu riêng của form seed (không test), lượt do người dùng thật điền.
-- 'excluded': số tài khoản và form bị loại, để đối chiếu.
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
-- Phần 5. Quyền: hàm quản trị cấp cho authenticated (tự kiểm is_admin ở dòng đầu), trigger không cấp cho ai
-- ============================================================================
revoke all on function public.tg_surveys_test_title() from public, anon, authenticated;
revoke all on function public.fn_admin_label_accounts(text[], text) from public, anon, authenticated;
revoke all on function public.fn_admin_set_survey_label(uuid, text, boolean) from public, anon, authenticated;
revoke all on function public.fn_admin_find_user(text) from public, anon, authenticated;
revoke all on function public.fn_admin_adjust(uuid, integer, text, uuid) from public, anon, authenticated;
revoke all on function public.fn_admin_metrics() from public, anon, authenticated;

grant execute on function public.fn_admin_label_accounts(text[], text) to authenticated;
grant execute on function public.fn_admin_set_survey_label(uuid, text, boolean) to authenticated;
grant execute on function public.fn_admin_find_user(text) to authenticated;
grant execute on function public.fn_admin_adjust(uuid, integer, text, uuid) to authenticated;
grant execute on function public.fn_admin_metrics() to authenticated;
