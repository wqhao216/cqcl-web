-- Fillback · tính năng cho đợt test 10 ngày (Uyên viết, Hạo duyệt rồi db push)
-- Phần 1. Mua gói bằng chuyển khoản (Gói Tăng tốc 100 điểm, Tuyển bổ sung)
-- Phần 2. Góp ý trong app (chấm sao sau lượt điền, góp ý chung, NPS)
-- Phần 3. Robot Google Form: kết nối form, tự đối soát
-- Phần 4. Trang quản trị: số liệu, duyệt thanh toán, đọc góp ý
-- Phần 5. Quyền
--
-- Không sửa hàm của Hạo. Phần 3 gọi lại fn_report_submitted và fn_accept_turns bằng cách
-- đặt tạm auth.uid() thành người điền rồi chủ form (fn__act_as), chỉ sau khi đã kiểm tra mã bí mật.

-- ============================================================================
-- Phần 1. Mua gói bằng chuyển khoản
-- ============================================================================
create table public.purchase_requests (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references public.profiles (id),
  kind          text not null check (kind in ('boost100', 'recruit')),
  turns         integer check (turns between 5 and 500),
  survey_id     uuid references public.surveys (id),
  amount_vnd    integer not null check (amount_vnd > 0),
  transfer_code text not null unique,
  status        text not null default 'pending' check (status in ('pending', 'submitted', 'paid', 'cancelled')),
  note          text check (char_length(note) <= 500),
  created_at    timestamptz not null default now(),
  submitted_at  timestamptz,
  paid_at       timestamptz,
  confirmed_by  uuid references public.profiles (id),
  constraint purchase_recruit_needs_turns check (kind <> 'recruit' or turns is not null)
);
create index purchase_requests_user on public.purchase_requests (user_id, created_at desc);
alter table public.purchase_requests enable row level security;

-- Giá trong đợt test. Đổi giá: sửa 2 hằng số này trong migration mới.
create or replace function public.fn__price(p_kind text, p_turns integer)
returns integer language sql immutable set search_path = '' as $$
  select case p_kind when 'boost100' then 45000 when 'recruit' then 2000 * coalesce(p_turns, 0) end
$$;

create or replace function public.fn_create_purchase_request(
  p_kind text, p_turns integer default null, p_survey_id uuid default null, p_note text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid  uuid := auth.uid();
  v_row  public.purchase_requests%rowtype;
  v_code text;
  v_try  integer := 0;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'PT003';
  end if;
  if p_kind not in ('boost100', 'recruit') then
    raise exception 'MISSING_FIELDS: gói không hợp lệ' using errcode = 'PT004';
  end if;
  if p_kind = 'recruit' and (p_turns is null or p_turns < 5 or p_turns > 500) then
    raise exception 'MISSING_FIELDS: số lượt từ 5 đến 500' using errcode = 'PT004';
  end if;
  if p_survey_id is not null and not exists (
       select 1 from public.surveys s where s.id = p_survey_id and s.poster_id = v_uid) then
    raise exception 'NOT_OWNER: không phải form của bạn' using errcode = 'PT003';
  end if;

  -- Bấm lại trong 24 giờ: trả lại đơn đang chờ cùng loại, không tạo mã mới
  select * into v_row from public.purchase_requests r
  where r.user_id = v_uid and r.kind = p_kind and r.status in ('pending', 'submitted')
    and coalesce(r.turns, 0) = coalesce(p_turns, 0)
    and r.created_at > now() - interval '24 hours'
  order by r.created_at desc limit 1;

  if not found then
    loop
      v_try := v_try + 1;
      v_code := 'FB' || (select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + floor(random() * 32)::int, 1), '')
                         from generate_series(1, 6));
      exit when not exists (select 1 from public.purchase_requests r where r.transfer_code = v_code);
      if v_try > 20 then
        raise exception 'INVALID_STATE: không sinh được mã chuyển khoản' using errcode = 'PT002';
      end if;
    end loop;

    insert into public.purchase_requests (user_id, kind, turns, survey_id, amount_vnd, transfer_code, note)
    values (v_uid, p_kind, case when p_kind = 'recruit' then p_turns end, p_survey_id,
            public.fn__price(p_kind, p_turns), v_code, nullif(trim(p_note), ''))
    returning * into v_row;
  end if;

  return jsonb_build_object('id', v_row.id, 'kind', v_row.kind, 'turns', v_row.turns,
                            'amount_vnd', v_row.amount_vnd, 'transfer_code', v_row.transfer_code,
                            'status', v_row.status);
end;
$$;

-- Người mua bấm "Tôi đã chuyển khoản"
create or replace function public.fn_mark_purchase_submitted(p_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_row public.purchase_requests%rowtype;
begin
  update public.purchase_requests r
     set status = 'submitted', submitted_at = coalesce(r.submitted_at, now())
   where r.id = p_id and r.user_id = auth.uid() and r.status in ('pending', 'submitted')
  returning * into v_row;
  if not found then
    raise exception 'NOT_OWNER: không tìm thấy đơn' using errcode = 'PT003';
  end if;
  return jsonb_build_object('id', v_row.id, 'status', v_row.status);
end;
$$;

create or replace function public.fn_my_purchase_requests()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc), '[]'::jsonb)
  from (
    select r.id, r.kind, r.turns, r.amount_vnd, r.transfer_code, r.status, r.created_at, r.paid_at
    from public.purchase_requests r
    where r.user_id = auth.uid()
    order by r.created_at desc
    limit 20
  ) x;
$$;

-- ============================================================================
-- Phần 2. Góp ý trong app
-- ============================================================================
create table public.feedback (
  id         bigint generated always as identity primary key,
  user_id    uuid not null references public.profiles (id),
  kind       text not null check (kind in ('turn', 'general', 'nps')),
  rating     smallint check (rating between 1 and 5),
  score      smallint check (score between 0 and 10),
  message    text check (char_length(message) <= 2000),
  turn_id    uuid references public.turns (id),
  page       text check (char_length(page) <= 200),
  created_at timestamptz not null default now(),
  constraint feedback_has_content check (rating is not null or score is not null or nullif(trim(message), '') is not null)
);
create unique index feedback_one_per_turn on public.feedback (user_id, turn_id) where kind = 'turn';
alter table public.feedback enable row level security;

create or replace function public.fn_submit_feedback(
  p_kind text, p_rating integer default null, p_score integer default null,
  p_message text default null, p_turn_id uuid default null, p_page text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_id  bigint;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'PT003';
  end if;
  if p_kind not in ('turn', 'general', 'nps') then
    raise exception 'MISSING_FIELDS: loại góp ý không hợp lệ' using errcode = 'PT004';
  end if;
  if p_rating is null and p_score is null and nullif(trim(p_message), '') is null then
    raise exception 'MISSING_FIELDS: chưa có nội dung góp ý' using errcode = 'PT004';
  end if;
  if p_turn_id is not null and not exists (
       select 1 from public.turns t where t.id = p_turn_id and t.filler_id = v_uid) then
    raise exception 'NOT_OWNER: không tìm thấy lượt' using errcode = 'PT003';
  end if;

  if p_kind = 'turn' and p_turn_id is not null then
    insert into public.feedback (user_id, kind, rating, score, message, turn_id, page)
    values (v_uid, 'turn', p_rating, p_score, nullif(trim(p_message), ''), p_turn_id, p_page)
    on conflict (user_id, turn_id) where kind = 'turn'
    do update set rating = coalesce(excluded.rating, public.feedback.rating),
                  message = coalesce(excluded.message, public.feedback.message)
    returning id into v_id;
  else
    insert into public.feedback (user_id, kind, rating, score, message, turn_id, page)
    values (v_uid, p_kind, p_rating, p_score, nullif(trim(p_message), ''), p_turn_id, p_page)
    returning id into v_id;
  end if;
  return jsonb_build_object('id', v_id);
end;
$$;

-- ============================================================================
-- Phần 3. Robot Google Form
-- ============================================================================
alter table public.surveys
  add column google_form_id    text,
  add column code_question_id  text,
  add column form_connected_at timestamptz,
  add column form_synced_at    timestamptz,
  add column form_sync_error   text;

-- Mã bí mật giữa server Next.js và database. Đọc bằng:
--   select value from public.app_secrets where name = 'plugin';
-- rồi dán vào biến môi trường PLUGIN_SECRET trên Vercel. Client không đọc được bảng này.
create table public.app_secrets (
  name  text primary key,
  value text not null
);
alter table public.app_secrets enable row level security;
insert into public.app_secrets (name, value)
values ('plugin', md5(random()::text || clock_timestamp()::text) || md5(random()::text || clock_timestamp()::text))
on conflict (name) do nothing;

create table public.plugin_events (
  id         bigint generated always as identity primary key,
  survey_id  uuid references public.surveys (id),
  code       text,
  result     text not null,
  detail     jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index plugin_events_survey on public.plugin_events (survey_id, created_at desc);
alter table public.plugin_events enable row level security;

create or replace function public.fn__check_plugin_secret(p_secret text)
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if p_secret is null or not exists (
       select 1 from public.app_secrets s where s.name = 'plugin' and s.value = p_secret) then
    raise exception 'NOT_OWNER: sai mã bí mật' using errcode = 'PT003';
  end if;
end;
$$;

-- Đặt tạm auth.uid() trong giao dịch hiện tại. Chỉ hàm nội bộ đã kiểm tra quyền mới được gọi.
create or replace function public.fn__act_as(p_uid uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform set_config('request.jwt.claim.sub', coalesce(p_uid::text, ''), true);
  perform set_config('request.jwt.claims',
          case when p_uid is null then '' else jsonb_build_object('sub', p_uid, 'role', 'authenticated')::text end,
          true);
end;
$$;

-- Trigger của poster_core: đổi link thì phải duyệt lại. Riêng lúc robot kết nối đúng form đang mở
-- (chỉ thêm câu Mã Fillback) thì không reset số phút đã duyệt. Cờ chỉ sống trong giao dịch hiện tại.
create or replace function public.tg_surveys_reset_approved_minutes()
returns trigger language plpgsql set search_path = '' as $$
begin
  if coalesce(current_setting('fillback.robot_connect', true), '') = 'on' then
    return new;
  end if;
  if new.form_url is distinct from old.form_url
     or new.prefill_url is distinct from old.prefill_url
     or new.declared_minutes is distinct from old.declared_minutes then
    new.approved_minutes := null;
  end if;
  return new;
end;
$$;

-- Chủ form gọi qua server sau khi robot đã thêm câu "Mã Fillback" vào form
create or replace function public.fn_connect_google_form(
  p_survey_id uuid, p_form_id text, p_question_id text, p_prefill_url text, p_form_url text,
  p_title text default null, p_objective text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_s public.surveys%rowtype;
begin
  select * into v_s from public.surveys where id = p_survey_id for update;
  if not found or v_s.poster_id is distinct from auth.uid() then
    raise exception 'NOT_OWNER: không phải form của bạn' using errcode = 'PT003';
  end if;
  if v_s.status in ('closed', 'rejected') then
    raise exception 'INVALID_STATE: form đã đóng' using errcode = 'PT002';
  end if;
  if coalesce(p_form_id, '') = '' or coalesce(p_question_id, '') = '' then
    raise exception 'MISSING_FIELDS: thiếu mã form hoặc mã câu hỏi' using errcode = 'PT004';
  end if;

  perform set_config('fillback.robot_connect', 'on', true);
  update public.surveys
     set google_form_id = p_form_id,
         code_question_id = p_question_id,
         prefill_url = p_prefill_url,
         form_url = p_form_url,
         title = case when status in ('draft', 'returned') and coalesce(title, '') = '' then left(p_title, 120) else title end,
         objective = case when status in ('draft', 'returned') and coalesce(objective, '') = '' then left(p_objective, 300) else objective end,
         form_connected_at = now(),
         form_sync_error = null
   where id = p_survey_id;
  perform set_config('fillback.robot_connect', '', true);

  return jsonb_build_object('connected', true, 'survey_id', p_survey_id);
end;
$$;

-- Server hỏi: những form nào cần đọc câu trả lời mới
create or replace function public.fn_plugin_targets(p_secret text, p_survey_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.fn__check_plugin_secret(p_secret);
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
             'survey_id', s.id, 'form_id', s.google_form_id, 'question_id', s.code_question_id,
             'synced_at', s.form_synced_at)), '[]'::jsonb)
    from public.surveys s
    where s.google_form_id is not null
      and s.status in ('open', 'paused')
      and (p_survey_id is null or s.id = p_survey_id)
      and exists (select 1 from public.turns t
                  where t.survey_id = s.id and t.status in ('filling', 'hold_expired', 'pending_review'))
  );
end;
$$;

-- Server báo: câu trả lời có mã p_code vừa được gửi lúc p_submitted_at.
-- Lượt bình thường được duyệt và cộng điểm ngay. Lượt có cờ thì để chủ form xem.
create or replace function public.fn_plugin_submit(
  p_secret text, p_survey_id uuid, p_code text, p_submitted_at timestamptz default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_code    text := upper(regexp_replace(coalesce(p_code, ''), '\s', '', 'g'));
  v_old_sub text := current_setting('request.jwt.claim.sub', true);
  v_old_all text := current_setting('request.jwt.claims', true);
  v_t       public.turns%rowtype;
  v_poster  uuid;
  v_minutes integer;
  v_r       jsonb;
  v_result  text;
begin
  perform public.fn__check_plugin_secret(p_secret);
  if v_code = '' then
    return jsonb_build_object('result', 'ignored');
  end if;

  select t.* into v_t from public.turns t where t.survey_id = p_survey_id and t.code = v_code;
  if not found then
    insert into public.plugin_events (survey_id, code, result) values (p_survey_id, v_code, 'not_found');
    return jsonb_build_object('result', 'not_found', 'code', v_code);
  end if;
  select s.poster_id, coalesce(s.approved_minutes, s.declared_minutes) into v_poster, v_minutes
  from public.surveys s where s.id = p_survey_id;

  begin
    -- 1. Thay người điền báo đã gửi (nếu chưa báo)
    if v_t.status in ('filling', 'hold_expired') then
      perform public.fn__act_as(v_t.filler_id);
      v_r := public.fn_report_submitted(v_t.id);
      if v_r ->> 'result' = 'late_unrecorded' then
        v_result := 'late_unrecorded';
      else
        -- Dùng giờ gửi thật trên Google Form làm mốc T0 và tính lại cờ điền nhanh
        if p_submitted_at is not null and p_submitted_at >= v_t.started_at and p_submitted_at <= now() then
          update public.turns
             set submitted_at = p_submitted_at,
                 submit_source = 'reconcile',
                 elapsed_seconds = floor(extract(epoch from (p_submitted_at - v_t.started_at)))::integer,
                 flag_speed = v_minutes is not null
                              and floor(extract(epoch from (p_submitted_at - v_t.started_at))) * 3 < v_minutes * 60
           where id = v_t.id;
        end if;
      end if;
    end if;

    -- 2. Không có cờ thì thay chủ form duyệt
    if v_result is null then
      select t.* into v_t from public.turns t where t.id = v_t.id;
      if v_t.status = 'pending_review' and not v_t.flag_speed and not v_t.flag_over_daily then
        perform public.fn__act_as(v_poster);
        v_r := public.fn_accept_turns(array[v_t.id]);
        v_result := case when jsonb_array_length(v_r -> 'accepted') > 0 then 'accepted' else 'skipped' end;
      elsif v_t.status = 'pending_review' then
        v_result := 'flagged';
      else
        v_result := v_t.status::text;
      end if;
    end if;
  exception when others then
    v_result := 'error';
    v_r := jsonb_build_object('message', sqlerrm, 'state', sqlstate);
  end;

  perform set_config('request.jwt.claim.sub', coalesce(v_old_sub, ''), true);
  perform set_config('request.jwt.claims', coalesce(v_old_all, ''), true);

  insert into public.plugin_events (survey_id, code, result, detail)
  values (p_survey_id, v_code, v_result, coalesce(v_r, '{}'::jsonb));
  return jsonb_build_object('result', v_result, 'code', v_code, 'turn_id', v_t.id);
end;
$$;

create or replace function public.fn_plugin_mark_synced(p_secret text, p_survey_id uuid, p_error text default null)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform public.fn__check_plugin_secret(p_secret);
  update public.surveys
     set form_synced_at = case when p_error is null then now() else form_synced_at end,
         form_sync_error = left(p_error, 300)
   where id = p_survey_id;
end;
$$;

-- Thêm các cột kết nối form vào fn_my_surveys (không trả mã câu hỏi, không trả bí mật)
create or replace function public.fn_my_surveys()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc), '[]'::jsonb)
  from (
    select s.id, s.status, s.title, s.objective, s.form_url, s.prefill_url,
           s.declared_minutes, s.approved_minutes,
           coalesce(s.points_per_turn, s.expected_points) as points,
           s.turns_needed, s.deadline, s.target_criteria, s.screening_questions,
           s.has_attention_check, s.allowed_reject_reasons, s.ack_72h_rule,
           s.share_slug, s.review_note, s.paused_reason, s.close_reason, s.created_at,
           s.google_form_id is not null as form_connected, s.form_connected_at, s.form_synced_at, s.form_sync_error,
           (select count(*) from public.turns t where t.survey_id = s.id and t.status = 'accepted') as accepted,
           (select count(*) from public.turns t where t.survey_id = s.id and t.status = 'pending_review') as pending,
           (select coalesce(sum(fa.points_remaining), 0) from public.fund_allocations fa
             where fa.survey_id = s.id) as fund
    from public.surveys s
    where s.poster_id = auth.uid()
  ) x;
$$;

-- ============================================================================
-- Phần 4. Quản trị (is_admin). Số liệu loại tài khoản thành viên nhóm (is_team_member).
-- ============================================================================
create or replace function public.fn__require_admin()
returns uuid language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null or not exists (select 1 from public.profiles p where p.id = v_uid and p.is_admin) then
    raise exception 'NOT_ADMIN: bạn không có quyền quản trị' using errcode = 'PT015';
  end if;
  return v_uid;
end;
$$;

create or replace function public.fn_admin_metrics()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_res jsonb;
begin
  perform public.fn__require_admin();
  with real_users as (
    select p.id, p.created_at, p.onboarded_at from public.profiles p where not p.is_team_member
  ),
  t as (
    select tt.* from public.turns tt where tt.filler_id in (select id from real_users)
  )
  select jsonb_build_object(
    'generated_at', now(),
    'users', jsonb_build_object(
      'signed_up', (select count(*) from real_users),
      'onboarded', (select count(*) from real_users where onboarded_at is not null),
      'new_7d', (select count(*) from real_users where created_at > now() - interval '7 days'),
      'active_7d', (select count(distinct filler_id) from t where started_at > now() - interval '7 days')),
    'surveys', (select coalesce(jsonb_object_agg(status, n), '{}'::jsonb)
                from (select s.status::text as status, count(*) as n from public.surveys s
                      where s.poster_id in (select id from real_users) group by 1) z),
    'forms_connected', (select count(*) from public.surveys s where s.google_form_id is not null),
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
      'paid', (select count(*) from public.purchase_requests r where r.status = 'paid'),
      'revenue_vnd', (select coalesce(sum(amount_vnd), 0) from public.purchase_requests r where r.status = 'paid'),
      'waiting', (select count(*) from public.purchase_requests r where r.status in ('pending', 'submitted'))),
    'feedback', jsonb_build_object(
      'count', (select count(*) from public.feedback f where f.user_id in (select id from real_users)),
      'avg_rating', (select round(avg(rating)::numeric, 2) from public.feedback f
                     where f.rating is not null and f.user_id in (select id from real_users)),
      'nps', (select case when count(*) = 0 then null else
                round(100.0 * (count(*) filter (where score >= 9) - count(*) filter (where score <= 6)) / count(*)) end
              from public.feedback f where f.score is not null and f.user_id in (select id from real_users))),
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

create or replace function public.fn_admin_list_purchases()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.fn__require_admin();
  return (
    select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc), '[]'::jsonb)
    from (
      select r.id, r.kind, r.turns, r.amount_vnd, r.transfer_code, r.status, r.created_at, r.submitted_at, r.paid_at,
             p.email, s.title as survey_title
      from public.purchase_requests r
      join public.profiles p on p.id = r.user_id
      left join public.surveys s on s.id = r.survey_id
      order by (r.status = 'submitted') desc, r.created_at desc
      limit 200
    ) x
  );
end;
$$;

-- Nhóm đã thấy tiền về tài khoản: duyệt đơn. Gói Tăng tốc cộng 100 điểm bằng credit_purchase.
create or replace function public.fn_admin_confirm_purchase(p_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
  v_row   public.purchase_requests%rowtype;
  v_cred  jsonb;
begin
  select * into v_row from public.purchase_requests where id = p_id for update;
  if not found then
    raise exception 'INVALID_STATE: không tìm thấy đơn' using errcode = 'PT002';
  end if;
  if v_row.status = 'paid' then
    return jsonb_build_object('id', p_id, 'status', 'paid', 'duplicate', true);
  end if;
  if v_row.status = 'cancelled' then
    raise exception 'INVALID_STATE: đơn đã hủy' using errcode = 'PT002';
  end if;

  if v_row.kind = 'boost100' then
    insert into public.wallets (user_id) values (v_row.user_id) on conflict (user_id) do nothing;
    v_cred := public.credit_purchase(v_row.user_id, v_row.transfer_code);
  end if;

  update public.purchase_requests
     set status = 'paid', paid_at = now(), confirmed_by = v_admin
   where id = p_id;

  insert into public.audit_log (actor_id, action, entity, entity_id, details)
  values (v_admin, 'confirm_purchase', 'purchase_requests', p_id,
          jsonb_build_object('kind', v_row.kind, 'amount_vnd', v_row.amount_vnd, 'credit', v_cred));

  return jsonb_build_object('id', p_id, 'status', 'paid', 'credit', v_cred);
end;
$$;

create or replace function public.fn_admin_cancel_purchase(p_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
begin
  update public.purchase_requests set status = 'cancelled'
   where id = p_id and status in ('pending', 'submitted');
  if not found then
    raise exception 'INVALID_STATE: đơn không ở trạng thái hủy được' using errcode = 'PT002';
  end if;
  insert into public.audit_log (actor_id, action, entity, entity_id) values (v_admin, 'cancel_purchase', 'purchase_requests', p_id);
  return jsonb_build_object('id', p_id, 'status', 'cancelled');
end;
$$;

create or replace function public.fn_admin_list_feedback(p_limit integer default 100)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.fn__require_admin();
  return (
    select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc), '[]'::jsonb)
    from (
      select f.id, f.kind, f.rating, f.score, f.message, f.page, f.created_at, p.email,
             s.title as survey_title
      from public.feedback f
      join public.profiles p on p.id = f.user_id
      left join public.turns t on t.id = f.turn_id
      left join public.surveys s on s.id = t.survey_id
      order by f.created_at desc
      limit least(coalesce(p_limit, 100), 500)
    ) x
  );
end;
$$;

-- ============================================================================
-- Phần 5. Quyền
-- ============================================================================
revoke all on function public.fn__price(text, integer) from public, anon, authenticated;
revoke all on function public.fn_create_purchase_request(text, integer, uuid, text) from public, anon, authenticated;
revoke all on function public.fn_mark_purchase_submitted(uuid) from public, anon, authenticated;
revoke all on function public.fn_my_purchase_requests() from public, anon, authenticated;
revoke all on function public.fn_submit_feedback(text, integer, integer, text, uuid, text) from public, anon, authenticated;
revoke all on function public.fn__check_plugin_secret(text) from public, anon, authenticated;
revoke all on function public.fn__act_as(uuid) from public, anon, authenticated;
revoke all on function public.fn_connect_google_form(uuid, text, text, text, text, text, text) from public, anon, authenticated;
revoke all on function public.fn_plugin_targets(text, uuid) from public, anon, authenticated;
revoke all on function public.fn_plugin_submit(text, uuid, text, timestamptz) from public, anon, authenticated;
revoke all on function public.fn_plugin_mark_synced(text, uuid, text) from public, anon, authenticated;
revoke all on function public.fn_my_surveys() from public, anon, authenticated;
revoke all on function public.fn__require_admin() from public, anon, authenticated;
revoke all on function public.fn_admin_metrics() from public, anon, authenticated;
revoke all on function public.fn_admin_list_purchases() from public, anon, authenticated;
revoke all on function public.fn_admin_confirm_purchase(uuid) from public, anon, authenticated;
revoke all on function public.fn_admin_cancel_purchase(uuid) from public, anon, authenticated;
revoke all on function public.fn_admin_list_feedback(integer) from public, anon, authenticated;

grant execute on function public.fn_create_purchase_request(text, integer, uuid, text) to authenticated;
grant execute on function public.fn_mark_purchase_submitted(uuid) to authenticated;
grant execute on function public.fn_my_purchase_requests() to authenticated;
grant execute on function public.fn_submit_feedback(text, integer, integer, text, uuid, text) to authenticated;
grant execute on function public.fn_connect_google_form(uuid, text, text, text, text, text, text) to authenticated;
grant execute on function public.fn_my_surveys() to authenticated;
grant execute on function public.fn_admin_metrics() to authenticated;
grant execute on function public.fn_admin_list_purchases() to authenticated;
grant execute on function public.fn_admin_confirm_purchase(uuid) to authenticated;
grant execute on function public.fn_admin_cancel_purchase(uuid) to authenticated;
grant execute on function public.fn_admin_list_feedback(integer) to authenticated;
-- Server Next.js gọi bằng khóa anon, bảo vệ bằng mã bí mật PLUGIN_SECRET
grant execute on function public.fn_plugin_targets(text, uuid) to anon, authenticated;
grant execute on function public.fn_plugin_submit(text, uuid, text, timestamptz) to anon, authenticated;
grant execute on function public.fn_plugin_mark_synced(text, uuid, text) to anon, authenticated;
