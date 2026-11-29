-- Sổ điểm M6 · Có Qua Có Lại · bản 1.2
create type public.batch_source as enum (
  'starter',          -- 10 điểm khởi đầu, khóa đến khi có lượt đầu tiên được chấp nhận
  'earned',           -- điểm kiếm được, hạn 24 tháng
  'purchased',        -- Gói Tăng tốc 100, hạn 12 tháng
  'refund_extension', -- điểm hoàn về khi lô gốc đã quá hạn, dùng thêm 30 ngày
  'admin'             -- điều chỉnh tay có lý do (M12-02)
);

create type public.ledger_type as enum (
  'starter_grant', 'starter_unlock', 'earn', 'hold', 'release',
  'purchase', 'admin_adjust', 'expire', 'refund_out'
);

create table public.wallets (
  user_id    uuid primary key references auth.users (id) on delete restrict,
  created_at timestamptz not null default now()
);

create table public.point_batches (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null references public.wallets (user_id) on delete restrict,
  source          public.batch_source not null,
  amount_original integer not null check (amount_original > 0),
  remaining       integer not null check (remaining >= 0),
  is_locked       boolean not null default false,
  expires_at      timestamptz,
  source_ref      text,
  created_at      timestamptz not null default now(),
  constraint point_batches_remaining_le_original check (remaining <= amount_original),
  constraint point_batches_only_starter_locked check (not is_locked or source = 'starter'),
  constraint point_batches_unlocked_has_expiry check (is_locked or expires_at is not null)
);

create unique index point_batches_one_starter_per_user
  on public.point_batches (user_id) where source = 'starter';

create index point_batches_fefo
  on public.point_batches (user_id, expires_at, created_at)
  where remaining > 0 and not is_locked;

create table public.point_transactions (
  id              bigint generated always as identity primary key,
  user_id         uuid not null references public.wallets (user_id) on delete restrict,
  type            public.ledger_type not null,
  amount          integer not null,
  reference_code  text not null,
  batch_breakdown jsonb not null default '[]'::jsonb,
  survey_id       uuid,
  turn_id         uuid,
  reason          text,
  actor_id        uuid,
  created_at      timestamptz not null default now(),
  constraint point_transactions_one_event unique (reference_code, type, user_id),
  constraint point_transactions_amount_nonzero check (amount <> 0 or type = 'starter_unlock'),
  constraint point_transactions_admin_reason
    check (type <> 'admin_adjust' or length(trim(coalesce(reason, ''))) > 0)
);

create index point_transactions_user_time on public.point_transactions (user_id, created_at desc);

create function public.tg_append_only()
returns trigger language plpgsql as $$
begin
  raise exception 'APPEND_ONLY: bảng % chỉ được thêm dòng, không sửa hoặc xóa', TG_TABLE_NAME;
end;
$$;

create trigger point_transactions_no_update_delete
  before update or delete on public.point_transactions
  for each row execute function public.tg_append_only();

create trigger point_transactions_no_truncate
  before truncate on public.point_transactions
  for each statement execute function public.tg_append_only();

create function public.wallet_available(p_user_id uuid)
returns integer language sql stable security definer set search_path = '' as $$
  select coalesce(sum(b.remaining), 0)::integer
  from public.point_batches b
  where b.user_id = p_user_id
    and not b.is_locked
    and b.expires_at > now();
$$;

create function public.has_active_boost(p_user_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.point_batches b
    where b.user_id = p_user_id and b.source = 'purchased' and b.expires_at > now()
  );
$$;

alter table public.wallets            enable row level security;
alter table public.point_batches      enable row level security;
alter table public.point_transactions enable row level security;
