create type public.survey_status as enum
  ('draft', 'pending_review', 'returned', 'rejected', 'open', 'paused', 'closed');
create type public.pause_reason as enum ('insufficient_fund', 'unreconciled_48h');
create type public.close_reason as enum ('quota_met', 'deadline', 'owner_closed', 'refund_7day');
create type public.turn_status as enum
  ('filling', 'hold_expired', 'pending_review', 'accepted', 'rejected', 'ops_review', 'disputed');
create type public.reject_reason as enum
  ('code_not_found', 'criteria_mismatch', 'attention_check_failed');
create type public.decision_source as enum ('poster', 'auto_72h', 'auto_120h', 'ops');
create type public.user_intent as enum ('fill', 'post', 'both');

create function public.tg_set_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

create table public.profiles (
  id                uuid primary key references auth.users (id) on delete cascade,
  email             text not null,
  school            text,      -- UEH, UFM, UEL, HUB, FTU2, OTHER
  school_other      text,
  school_verified   boolean not null default false,
  year_of_study     smallint check (year_of_study between 1 and 5),  -- 5 = năm 5 trở lên
  major_group       text,
  gender            text,
  age_range         text,
  employment_status text,
  intent            public.user_intent,
  accepts_invites   boolean not null default false,
  confirmed_18_at   timestamptz,
  agreed_terms_at   timestamptz,
  agreed_data_at    timestamptz,
  onboarded_at      timestamptz,
  is_admin          boolean not null default false,
  is_team_member    boolean not null default false,
  restricted        boolean not null default false,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  constraint profiles_onboarded_complete check (
    onboarded_at is null or (
      school is not null and year_of_study is not null and major_group is not null
      and confirmed_18_at is not null and agreed_terms_at is not null and agreed_data_at is not null
    )
  )
);

create trigger profiles_updated_at
  before update on public.profiles
  for each row execute function public.tg_set_updated_at();

create table public.surveys (
  id                     uuid primary key default gen_random_uuid(),
  poster_id              uuid not null references public.profiles (id),
  status                 public.survey_status not null default 'draft',
  form_url               text,
  prefill_url            text,
  title                  text,
  objective              text,
  declared_minutes       smallint check (declared_minutes between 3 and 8),
  expected_points        smallint generated always as (
                           case when declared_minutes is null then null
                                when declared_minutes <= 5 then 1::smallint
                                else 2::smallint end) stored,
  approved_minutes       smallint check (approved_minutes between 3 and 8),
  points_per_turn        smallint generated always as (
                           case when approved_minutes is null then null
                                when approved_minutes <= 5 then 1::smallint
                                else 2::smallint end) stored,
  target_criteria        jsonb not null default '{}'::jsonb,
  screening_questions    jsonb not null default '[]'::jsonb,
  has_attention_check    boolean not null default false,
  allowed_reject_reasons public.reject_reason[] not null default '{code_not_found}',
  excluded_emails        text[] not null default '{}',
  turns_needed           integer check (turns_needed between 1 and 500),
  deadline               timestamptz,
  ack_72h_rule           boolean not null default false,
  share_slug             text unique,
  paused_reason          public.pause_reason,
  close_reason           public.close_reason,
  review_note            text,
  reviewed_by            uuid references public.profiles (id),
  submitted_at           timestamptz,
  reviewed_at            timestamptz,
  opened_at              timestamptz,
  closed_at              timestamptz,
  last_paste_at          timestamptz,
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now(),
  constraint surveys_form_url_google check (
    form_url is null or form_url ~* '^https://(docs\.google\.com/forms/|forms\.gle/)'),
  constraint surveys_prefill_has_placeholder check (
    prefill_url is null or (prefill_url ~* '^https://docs\.google\.com/forms/'
                            and strpos(prefill_url, 'CQCLCODE') > 0)),
  constraint surveys_screening_is_array check (
    jsonb_typeof(screening_questions) = 'array' and jsonb_array_length(screening_questions) <= 3),
  constraint surveys_criteria_is_object check (jsonb_typeof(target_criteria) = 'object'),
  constraint surveys_reason1_always check ('code_not_found' = any (allowed_reject_reasons)),
  constraint surveys_reason3_needs_check check (
    has_attention_check or not ('attention_check_failed' = any (allowed_reject_reasons))),
  constraint surveys_live_fields check (
    status not in ('open', 'paused', 'closed')
    or (approved_minutes is not null and share_slug is not null and opened_at is not null)),
  constraint surveys_paused_reason check ((status = 'paused') = (paused_reason is not null)),
  constraint surveys_closed_reason check ((status = 'closed') = (close_reason is not null)),
  constraint surveys_review_note check (status not in ('returned', 'rejected') or review_note is not null)
);

create index surveys_poster on public.surveys (poster_id, status);
create index surveys_open on public.surveys (status, deadline) where status = 'open';

create trigger surveys_updated_at
  before update on public.surveys
  for each row execute function public.tg_set_updated_at();

create table public.turns (
  id              uuid primary key default gen_random_uuid(),
  survey_id       uuid not null references public.surveys (id),
  filler_id       uuid not null references public.profiles (id),
  code            text not null check (code ~ '^[A-HJKMNP-Z2-9]{6}$'),
  status          public.turn_status not null default 'filling',
  points          smallint not null check (points in (1, 2)),
  started_at      timestamptz not null default now(),
  hold_until      timestamptz not null,
  submitted_at    timestamptz,
  submit_source   text check (submit_source in ('filler', 'reconcile')),
  elapsed_seconds integer,
  flag_speed      boolean not null default false,
  flag_over_daily boolean not null default false,
  matched_at      timestamptz,
  reject_reason   public.reject_reason,
  reject_note     text,
  rejected_at     timestamptz,
  decided_by      public.decision_source,
  decided_by_user uuid references public.profiles (id),
  decided_at      timestamptz,
  created_at      timestamptz not null default now(),
  constraint turns_code_unique_in_survey unique (survey_id, code),
  constraint turns_one_per_person unique (survey_id, filler_id),
  constraint turns_submitted_fields check (
    status in ('filling', 'hold_expired') or (submitted_at is not null and submit_source is not null)),
  constraint turns_rejected_fields check (
    status <> 'rejected' or (reject_reason is not null and rejected_at is not null)),
  constraint turns_accepted_fields check (
    status <> 'accepted' or (decided_by is not null and decided_at is not null))
);

create index turns_survey_status on public.turns (survey_id, status);
create index turns_filler_day on public.turns (filler_id, submitted_at);

create table public.fund_allocations (
  id               uuid primary key default gen_random_uuid(),
  survey_id        uuid not null references public.surveys (id),
  contributor_id   uuid not null references public.wallets (user_id),
  batch_id         uuid not null references public.point_batches (id),
  points_allocated integer not null check (points_allocated > 0),
  points_remaining integer not null check (points_remaining >= 0),
  hold_reference   text not null,
  created_at       timestamptz not null default now(),
  constraint fund_allocations_remaining_le check (points_remaining <= points_allocated)
);
create index fund_allocations_survey on public.fund_allocations (survey_id);

create table public.screening_results (
  id         uuid primary key default gen_random_uuid(),
  survey_id  uuid not null references public.surveys (id),
  user_id    uuid not null references public.profiles (id),
  passed     boolean not null,
  answers    jsonb not null,
  created_at timestamptz not null default now(),
  constraint screening_once unique (survey_id, user_id)
);

create table public.audit_log (
  id         bigint generated always as identity primary key,
  actor_id   uuid,
  action     text not null,
  entity     text not null,
  entity_id  uuid,
  reason     text,
  details    jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index audit_log_entity on public.audit_log (entity, entity_id);

create trigger audit_log_no_update_delete
  before update or delete on public.audit_log
  for each row execute function public.tg_append_only();

alter table public.point_transactions
  add constraint point_transactions_survey_fk foreign key (survey_id) references public.surveys (id),
  add constraint point_transactions_turn_fk foreign key (turn_id) references public.turns (id);

create function public.fund_free_points(p_survey_id uuid)
returns integer language sql stable security definer set search_path = '' as $$
  select (
    coalesce((select sum(f.points_remaining)
              from public.fund_allocations f
              where f.survey_id = p_survey_id), 0)
    - coalesce((select sum(t.points)
                from public.turns t
                where t.survey_id = p_survey_id
                  and t.status in ('filling', 'pending_review', 'ops_review', 'disputed')
                  and not (t.status = 'filling' and t.hold_until < now())), 0)
  )::integer;
$$;

create function public.tg_surveys_guard_open()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_points integer := case when new.approved_minutes is null then 99
                           when new.approved_minutes <= 5 then 1 else 2 end;
begin
  if new.status = 'open' and old.status is distinct from 'open'
     and public.fund_free_points(new.id) < v_points then
    raise exception 'SURVEY_OPEN_NEEDS_FUND: chỉ mở bài qua fn_review_survey sau khi đã giữ trước điểm';
  end if;
  return new;
end;
$$;

create trigger surveys_guard_open
  before update of status on public.surveys
  for each row execute function public.tg_surveys_guard_open();

-- Hàm của Uyên (M7-01). Đây là bản tạm để các hàm của Hạo gọi được ngay.
-- Uyên thay bằng "create or replace" trong migration của M7-01, giữ nguyên tên và tham số.
create function public.fn_refresh_survey_status(p_survey_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  return;
end;
$$;

alter table public.profiles          enable row level security;
alter table public.surveys           enable row level security;
alter table public.turns             enable row level security;
alter table public.fund_allocations  enable row level security;
alter table public.screening_results enable row level security;
alter table public.audit_log         enable row level security;
