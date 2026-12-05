-- Batch B1a: Gói Tăng tốc bán SUẤT LƯỢT cho một form, không bán xu (Product Document 1.0, mục 3).
-- Thu tiền vẫn TẮT: app_settings.paid_enabled giữ false, migration này không đổi giá trị đó.
-- 1. Chặn chuyển dữ liệu cũ: còn đơn cũ đã trả tiền, hoặc lô purchased (hay quỹ form lấy từ lô đó) còn xu
--    thì dừng và báo lỗi, không tự chuyển.
-- 2. Bảng boost_orders (đơn gói) và trạng thái đơn. turns thêm source ('free' | 'paid') và order_id,
--    khóa nguồn lúc bấm Bắt đầu. point_transactions thêm order_id và loại giao dịch paid_grant.
-- 3. Lượt Paid chiếm 1 suất của đơn; suất Paid dùng trước, hết suất mới dùng quỹ Free. Không lượt nào tính 2 nguồn.
-- 4. Lượt Paid được chấp nhận: hệ thống cấp xu cơ bản + xu thưởng bằng đúng xu cơ bản (2 dòng paid_grant,
--    paid:<lượt>:base và paid:<lượt>:bonus). Người mua không bị trừ xu.
-- 5. fn_run_boost_orders: QR hết hạn 24 giờ, đóng giao (7 ngày, hạn chót, form đóng, giao đủ), quyết toán
--    khi mọi lượt Paid đã có kết quả cuối: hoàn = (lượt mua - lượt Paid được chấp nhận) x giá mỗi lượt.
-- 6. Bỏ luồng cũ cộng lô xu purchased: fn_create_purchase_request, fn_mark_purchase_submitted,
--    fn_my_purchase_requests, fn_admin_list_purchases, fn_admin_confirm_purchase, fn_admin_cancel_purchase,
--    fn_admin_list_refunds, fn_admin_mark_refunded(uuid), trigger boost_bonus.
-- Chạy lại nhiều lần không lỗi.

-- ============================================================================
-- Phần 0. Chặn chuyển dữ liệu cũ
-- ============================================================================
do $$
declare
  v_paid    integer;
  v_batches integer;
  v_funds   integer;
begin
  if to_regclass('public.purchase_requests') is not null then
    execute 'select count(*) from public.purchase_requests where status = ''paid''' into v_paid;
  end if;
  select count(*) into v_batches from public.point_batches b where b.source = 'purchased' and b.remaining > 0;
  select count(*) into v_funds
  from public.fund_allocations f join public.point_batches b on b.id = f.batch_id
  where b.source = 'purchased' and f.points_remaining > 0;
  if coalesce(v_paid, 0) > 0 or v_batches > 0 or v_funds > 0 then
    raise exception 'B1A_OLD_DATA: còn dữ liệu mua gói kiểu cũ (đơn đã trả: %, lô purchased còn xu: %, quỹ form lấy từ lô purchased còn xu: %). Dừng, không tự chuyển: báo nhóm quyết định cách xử lý rồi chạy lại.',
      coalesce(v_paid, 0), v_batches, v_funds;
  end if;
end;
$$;

-- ============================================================================
-- Phần 1. Cấu hình và loại giao dịch
-- ============================================================================
insert into public.app_config (key, value, note) values
  ('boost_qr_hours', 24, 'Mã QR của đơn gói có hiệu lực (giờ). Quá hạn chưa xác nhận thì Hết hạn thanh toán.'),
  ('boost_delivery_days', 7, 'Đơn gói nhận lượt tối đa (ngày) kể từ khi kích hoạt, không quá hạn chót form.'),
  ('boost_supply_factor', 2, 'Người phù hợp duy nhất phải ít nhất gấp (lần) số lượt muốn mua cộng suất Paid còn trống.'),
  ('boost_system_cap', 5, 'Tối đa số gói ở Chờ thanh toán, Chờ xác nhận hoặc Đang giao trên toàn hệ thống.'),
  ('boost_active_days', 3, 'Người phù hợp phải có ít nhất 1 lần bấm Bắt đầu trong (ngày) gần nhất.')
on conflict (key) do nothing;

alter type public.ledger_type add value if not exists 'paid_grant';

-- Giá mỗi lượt theo mức: 45.000đ / (30, 15, 10 lượt) = 1.500đ, 3.000đ, 4.500đ
create or replace function public.fn__turn_price(p_points_per_turn integer)
returns integer language sql immutable security definer set search_path = '' as $$
  select public.fn__pack_price() / public.fn__pack_turns(p_points_per_turn)
$$;

-- ============================================================================
-- Phần 2. Bảng đơn gói
-- Trạng thái: supply_check (Chờ kiểm tra cung) → awaiting_payment (Chờ thanh toán, QR 24 giờ)
--   → awaiting_confirm (Chờ xác nhận) → delivering (Đang giao) → awaiting_settlement (Chờ quyết toán)
--   → refund_due (Cần hoàn) hoặc completed (Hoàn tất).
-- Kết thúc sớm: supply_failed (Không đạt cung), payment_expired (Hết hạn thanh toán),
--   payment_mismatch (Sai lệch thanh toán, hoàn đủ khoản đã nhận).
-- ============================================================================
create table if not exists public.boost_orders (
  id                uuid primary key default gen_random_uuid(),
  survey_id         uuid not null references public.surveys (id),
  buyer_id          uuid not null references public.profiles (id),
  packs             smallint not null check (packs between 1 and 5),
  points_per_turn   smallint not null check (points_per_turn between 1 and 3),
  turns             integer not null check (turns > 0),
  unit_price_vnd    integer not null check (unit_price_vnd > 0),
  amount_vnd        integer not null check (amount_vnd > 0),
  status            text not null check (status in (
                      'supply_check', 'supply_failed', 'awaiting_payment', 'payment_expired', 'awaiting_confirm',
                      'payment_mismatch', 'delivering', 'awaiting_settlement', 'refund_due', 'completed')),
  supply_snapshot   jsonb not null default '{}'::jsonb check (jsonb_typeof(supply_snapshot) = 'object'),
  supply_note       text check (char_length(supply_note) <= 500),
  supply_checked_by uuid references public.profiles (id),
  supply_checked_at timestamptz,
  transfer_code     text unique,
  qr_expires_at     timestamptz,
  paid_marked_at    timestamptz,
  bank_ref          text unique check (char_length(bank_ref) between 3 and 100),
  received_vnd      integer check (received_vnd >= 0),
  confirmed_by      uuid references public.profiles (id),
  confirmed_at      timestamptz,
  mismatch_note     text check (char_length(mismatch_note) <= 500),
  activated_at      timestamptz,
  delivery_ends_at  timestamptz,
  delivery_closed_at timestamptz,
  settled_at        timestamptz,
  delivered_turns   integer check (delivered_turns >= 0),
  refund_vnd        integer check (refund_vnd >= 0),
  refunded_at       timestamptz,
  refund_ref        text check (char_length(refund_ref) between 3 and 100),
  refunded_by       uuid references public.profiles (id),
  created_at        timestamptz not null default now(),
  constraint boost_orders_amount check (amount_vnd = turns * unit_price_vnd),
  constraint boost_orders_qr check (status <> 'awaiting_payment' or (transfer_code is not null and qr_expires_at is not null)),
  constraint boost_orders_live check (
    status not in ('delivering', 'awaiting_settlement', 'refund_due', 'completed')
    or (activated_at is not null and delivery_ends_at is not null and bank_ref is not null)),
  constraint boost_orders_settled check (
    status not in ('refund_due', 'completed')
    or (settled_at is not null and delivered_turns is not null and refund_vnd is not null and delivered_turns <= turns)),
  constraint boost_orders_mismatch check (status <> 'payment_mismatch' or (received_vnd is not null and refund_vnd = received_vnd))
);
create index if not exists boost_orders_survey on public.boost_orders (survey_id, status);
create index if not exists boost_orders_buyer on public.boost_orders (buyer_id, created_at desc);
create index if not exists boost_orders_status on public.boost_orders (status);
alter table public.boost_orders enable row level security;
revoke all on public.boost_orders from public, anon, authenticated;

-- ============================================================================
-- Phần 3. Nguồn của lượt và mã đơn trong sổ xu
-- ============================================================================
alter table public.turns add column if not exists source text not null default 'free';
alter table public.turns add column if not exists order_id uuid references public.boost_orders (id);
do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'turns_source_check' and conrelid = 'public.turns'::regclass) then
    alter table public.turns add constraint turns_source_check check (source in ('free', 'paid'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'turns_paid_has_order' and conrelid = 'public.turns'::regclass) then
    alter table public.turns add constraint turns_paid_has_order check ((source = 'paid') = (order_id is not null));
  end if;
end;
$$;
create index if not exists turns_order on public.turns (order_id) where order_id is not null;

-- Nguồn của lượt khóa lúc bấm Bắt đầu: không đổi về sau
create or replace function public.tg_turns_source_locked()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.source is distinct from old.source or new.order_id is distinct from old.order_id then
    raise exception 'INVALID_STATE: nguồn của lượt đã khóa lúc bắt đầu' using errcode = 'FB002';
  end if;
  return new;
end;
$$;
drop trigger if exists turns_source_locked on public.turns;
create trigger turns_source_locked before update of source, order_id on public.turns
  for each row execute function public.tg_turns_source_locked();

-- Sổ xu: mã đơn của dòng paid_grant lấy từ lượt lúc ghi (không update dòng sổ sau khi ghi)
alter table public.point_transactions add column if not exists order_id uuid references public.boost_orders (id);
create or replace function public.tg_point_tx_order()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.type::text = 'paid_grant' and new.turn_id is not null then
    select t.order_id into new.order_id from public.turns t where t.id = new.turn_id;
  end if;
  return new;
end;
$$;
drop trigger if exists point_transactions_order on public.point_transactions;
create trigger point_transactions_order before insert on public.point_transactions
  for each row execute function public.tg_point_tx_order();

-- ============================================================================
-- Phần 4. Suất Paid
-- Lượt Paid giữ 1 suất của đơn khi: đang điền còn giờ giữ chỗ, chờ đối soát, chờ vận hành, đang khiếu nại,
-- đã chấp nhận, hoặc bị từ chối còn trong hạn khiếu nại (cùng điều kiện khóa xu của lượt Free trong
-- fund_free_points). Bị từ chối và hết hạn khiếu nại thì suất trả về đơn (nếu đơn còn đang giao).
-- ============================================================================
create or replace function public.fn__order_slots_left(p_order_id uuid)
returns integer language sql stable security definer set search_path = '' as $$
  select greatest(0, o.turns - (
    select count(*) from public.turns t
    where t.order_id = o.id
      and (   (t.status = 'filling' and t.hold_until >= now())
           or t.status in ('pending_review', 'ops_review', 'disputed', 'accepted')
           or (t.status = 'rejected' and t.dispute_until > now()))))::integer
  from public.boost_orders o where o.id = p_order_id;
$$;

-- Suất Paid còn trống của form: tổng các đơn đang giao, chưa hết thời gian giao.
-- Giữ tên cũ vì danh sách form và trigger mở form đang gọi hàm này.
create or replace function public.fn__boost_left(p_survey_id uuid)
returns integer language sql stable security definer set search_path = '' as $$
  select coalesce(sum(public.fn__order_slots_left(o.id)), 0)::integer
  from public.boost_orders o
  where o.survey_id = p_survey_id and o.status = 'delivering' and o.delivery_ends_at > now();
$$;

-- Đơn cấp suất cho lượt mới: đơn kích hoạt sớm nhất còn suất
create or replace function public.fn__pick_paid_order(p_survey_id uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select o.id from public.boost_orders o
  where o.survey_id = p_survey_id and o.status = 'delivering' and o.delivery_ends_at > now()
    and public.fn__order_slots_left(o.id) > 0
  order by o.activated_at, o.id
  limit 1;
$$;

-- Lượt hết giờ giữ chỗ (mở lại, báo muộn, ghi nhận bổ sung) chỉ được ghi nếu còn suất CÙNG NGUỒN,
-- không tự đổi sang nguồn khác. Free: quỹ còn trống đủ. Paid: đơn của lượt còn đang giao và còn suất.
create or replace function public.fn__turn_slot_ok(p_turn_id uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare
  t public.turns%rowtype;
begin
  select * into t from public.turns where id = p_turn_id;
  if not found then
    return false;
  end if;
  if t.source = 'paid' then
    return exists (select 1 from public.boost_orders o
                   where o.id = t.order_id and o.status = 'delivering' and o.delivery_ends_at > now())
           and public.fn__order_slots_left(t.order_id) >= 1;
  end if;
  return public.fund_free_points(t.survey_id) >= t.points;
end;
$$;

-- Lượt Paid được chấp nhận: 2 dòng paid_grant (xu cơ bản, xu thưởng bằng xu cơ bản), mỗi dòng 1 lô earned
-- hạn 24 tháng. Chống trùng theo paid:<lượt>:base và paid:<lượt>:bonus. Hàm gọi (fn_accept_turns) đã khóa ví.
create or replace function public.fn__grant_paid_turn(p_turn_id uuid)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  t       public.turns%rowtype;
  v_code  text;
  v_part  text;
  v_amt   integer;
  v_ref   text;
  v_batch uuid;
  v_total integer := 0;
begin
  select * into t from public.turns where id = p_turn_id;
  if not found or t.source <> 'paid' then
    return 0;
  end if;
  select o.transfer_code into v_code from public.boost_orders o where o.id = t.order_id;
  foreach v_part in array array['base', 'bonus'] loop
    v_amt := case v_part when 'base' then t.points else public.fn__boost_bonus(t.points) end;
    v_ref := 'paid:' || t.id::text || ':' || v_part;
    continue when v_amt <= 0;
    if not exists (select 1 from public.point_transactions pt
                   where pt.reference_code = v_ref and pt.type::text = 'paid_grant' and pt.user_id = t.filler_id) then
      insert into public.point_batches (user_id, source, amount_original, remaining, is_locked, expires_at, source_ref)
      values (t.filler_id, 'earned', v_amt, v_amt, false, now() + interval '24 months', v_ref)
      returning id into v_batch;
      perform public.ledger_post(t.filler_id, 'paid_grant', v_amt, v_ref,
              jsonb_build_array(jsonb_build_object('batch', v_batch, 'points', v_amt)),
              t.survey_id, t.id,
              format('Lượt Tăng tốc, đơn %s: %s', coalesce(v_code, t.order_id::text),
                     case v_part when 'base' then 'xu cơ bản' else 'xu thưởng' end));
      v_total := v_total + v_amt;
    end if;
  end loop;
  return v_total;
end;
$$;

-- Nguồn cung: số người phù hợp duy nhất của form (Product Document 3.3, spec B1 quy tắc 3)
create or replace function public.fn__boost_supply(p_survey_id uuid, p_turns integer)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  s          public.surveys%rowtype;
  v_days     integer := public.fn__config('boost_active_days');
  v_factor   integer := public.fn__config('boost_supply_factor');
  v_open     integer;
  v_eligible integer;
begin
  select * into s from public.surveys where id = p_survey_id;
  v_open := public.fn__boost_left(p_survey_id);
  select count(*) into v_eligible
  from public.profiles p
  where p.onboarded_at is not null
    and not p.is_team_member and not p.is_test
    and p.id <> s.poster_id
    and not exists (select 1 from unnest(s.excluded_emails) e where lower(trim(e)) = lower(p.email))
    and (jsonb_array_length(coalesce(s.target_criteria -> 'schools', '[]'::jsonb)) = 0
         or (s.target_criteria -> 'schools') ? coalesce(p.school, ''))
    and (jsonb_array_length(coalesce(s.target_criteria -> 'years', '[]'::jsonb)) = 0
         or (s.target_criteria -> 'years') @> to_jsonb(coalesce(p.year_of_study, 0)::integer))
    and (jsonb_array_length(coalesce(s.target_criteria -> 'major_groups', '[]'::jsonb)) = 0
         or (s.target_criteria -> 'major_groups') ? coalesce(p.major_group, ''))
    -- chưa điền form này, không đang giữ chỗ (mọi lượt ở form này, kể cả hết giờ)
    and not exists (select 1 from public.turns t where t.survey_id = s.id and t.filler_id = p.id)
    and not exists (select 1 from public.screening_results r where r.survey_id = s.id and r.user_id = p.id and not r.passed)
    -- có ít nhất 1 lần bấm Bắt đầu trong boost_active_days ngày gần nhất
    and exists (select 1 from public.turns t2 where t2.filler_id = p.id
                and t2.started_at > now() - make_interval(days => v_days));
  return jsonb_build_object(
    'eligible', v_eligible,
    'required', v_factor * (p_turns + v_open),
    'factor', v_factor,
    'order_turns', p_turns,
    'open_paid_slots', v_open,
    'active_days', v_days,
    'screening_questions', jsonb_array_length(s.screening_questions),
    'upper_bound', jsonb_array_length(s.screening_questions) > 0,
    'computed_at', now());
end;
$$;

-- Trần toàn hệ thống: số gói ở Chờ thanh toán (QR còn hiệu lực), Chờ xác nhận hoặc Đang giao
create or replace function public.fn__boost_cap_used()
returns integer language sql stable security definer set search_path = '' as $$
  select coalesce(sum(o.packs), 0)::integer from public.boost_orders o
  where (o.status = 'awaiting_payment' and o.qr_expires_at > now())
     or o.status in ('awaiting_confirm', 'delivering');
$$;

-- Mã chuyển khoản FBxxxxxx, không trùng
create or replace function public.fn__new_transfer_code()
returns text language plpgsql volatile security definer set search_path = '' as $$
declare
  v_code text;
  v_try  integer := 0;
begin
  loop
    v_try := v_try + 1;
    v_code := 'FB' || (select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + floor(random() * 32)::int, 1), '')
                       from generate_series(1, 6));
    exit when not exists (select 1 from public.boost_orders o where o.transfer_code = v_code)
          and not exists (select 1 from public.purchase_requests r where r.transfer_code = v_code);
    if v_try > 20 then
      raise exception 'INVALID_STATE: không sinh được mã chuyển khoản' using errcode = 'FB002';
    end if;
  end loop;
  return v_code;
end;
$$;

-- Đưa đơn sang Chờ thanh toán: kiểm trần hệ thống (khóa tư vấn để 2 đơn cùng lúc không vượt trần), cấp mã QR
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
         qr_expires_at = now() + make_interval(hours => public.fn__config('boost_qr_hours'))
   where id = p_order_id;
end;
$$;

create or replace function public.fn__order_json(p_order_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', o.id, 'survey_id', o.survey_id, 'survey_title', s.title, 'packs', o.packs,
    'points_per_turn', o.points_per_turn, 'turns', o.turns, 'unit_price_vnd', o.unit_price_vnd,
    'amount_vnd', o.amount_vnd, 'status', o.status,
    'transfer_code', case when o.status in ('awaiting_payment', 'awaiting_confirm') then o.transfer_code end,
    'qr_expires_at', o.qr_expires_at, 'supply', o.supply_snapshot, 'supply_note', o.supply_note,
    'activated_at', o.activated_at, 'delivery_ends_at', o.delivery_ends_at,
    'delivered_turns', o.delivered_turns, 'refund_vnd', o.refund_vnd, 'refunded_at', o.refunded_at,
    'slots_left', case when o.status = 'delivering' then public.fn__order_slots_left(o.id) end,
    'accepted_turns', (select count(*) from public.turns t where t.order_id = o.id and t.status = 'accepted'),
    'created_at', o.created_at)
  from public.boost_orders o join public.surveys s on s.id = o.survey_id
  where o.id = p_order_id;
$$;

-- ============================================================================
-- Phần 5. Hàm lõi chép lại, chỉ đổi phần nguồn Paid
-- ============================================================================
-- Chép từ 20261128002659_auth_onboarding_hardening.sql (PT0xx đã đổi FB0xx như Batch B2), chỉ đổi phần nguồn Paid.
create or replace function public.fund_free_points(p_survey_id uuid)
returns integer language sql stable security definer set search_path = '' as $$
  select (
    coalesce((select sum(f.points_remaining)
              from public.fund_allocations f
              where f.survey_id = p_survey_id), 0)
    - coalesce((select sum(t.points)
                from public.turns t
                where t.survey_id = p_survey_id
                  and t.source = 'free'
                  and (   (t.status = 'filling' and t.hold_until >= now())
                       or t.status in ('pending_review', 'ops_review', 'disputed')
                       or (t.status = 'rejected' and t.dispute_until > now()))), 0)
  )::integer;
$$;

-- Chép từ 20261205200000_a3_deadlines.sql (PT0xx đã đổi FB0xx như Batch B2), chỉ đổi phần nguồn Paid.
create or replace function public.fn_start_turn(p_survey_id uuid, p_answers jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid      uuid := auth.uid();
  v_p        public.profiles%rowtype;
  v_s        public.surveys%rowtype;
  v_t        public.turns%rowtype;
  v_points   integer;
  v_crit     jsonb;
  v_passed   boolean := true;
  v_prior    boolean;
  v_q        jsonb;
  v_ans      jsonb;
  v_code     text;
  v_tries    integer := 0;
  v_url      text;
  v_hold     interval := make_interval(mins => public.fn__config('hold_minutes'));
  v_order    uuid;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;

  select * into v_p from public.profiles where id = v_uid;
  if not found or v_p.onboarded_at is null then
    raise exception 'PROFILE_INCOMPLETE: cần hoàn tất hồ sơ trước' using errcode = 'FB006';
  end if;

  -- Khóa 1: dòng bài
  select * into v_s from public.surveys where id = p_survey_id for update;
  if not found then
    raise exception 'NOT_OWNER: không tìm thấy bài' using errcode = 'FB003';
  end if;
  if v_s.status <> 'open' or (v_s.deadline is not null and v_s.deadline <= now()) then
    raise exception 'SURVEY_NOT_OPEN: bài đang tạm dừng hoặc đã đóng' using errcode = 'FB007';
  end if;
  if v_s.poster_id = v_uid then
    raise exception 'OWN_SURVEY: không điền bài của chính mình' using errcode = 'FB008';
  end if;
  if exists (select 1 from unnest(v_s.excluded_emails) e where lower(trim(e)) = lower(v_p.email)) then
    raise exception 'EXCLUDED_MEMBER: thành viên nhóm không điền bài của nhóm' using errcode = 'FB009';
  end if;

  v_points := v_s.points_per_turn;
  v_url := coalesce(v_s.prefill_url, v_s.form_url);

  -- Lượt đã có của người này ở bài này
  select * into v_t from public.turns
  where survey_id = p_survey_id and filler_id = v_uid
  for update;
  if found then
    -- Đang điền, còn giờ giữ chỗ: trả lại đúng lượt đó (mở lại trang không bị chặn)
    if v_t.status = 'filling' and v_t.hold_until >= now() then
      return jsonb_build_object('result', 'resumed', 'turn_id', v_t.id, 'code', v_t.code,
        'form_url', replace(v_url, 'CQCLCODE', v_t.code), 'hold_until', v_t.hold_until, 'points', v_t.points);
    end if;
    -- Hết giờ giữ chỗ: mở lại đúng dòng, đúng mã nếu quỹ còn trống đủ
    if v_t.status = 'hold_expired' or (v_t.status = 'filling' and v_t.hold_until < now()) then
      if not public.fn__turn_slot_ok(v_t.id) then
        raise exception 'FUND_EXHAUSTED: bài vừa hết lượt' using errcode = 'FB012';
      end if;
      update public.turns
         set status = 'filling', hold_until = now() + v_hold
       where id = v_t.id
      returning * into v_t;
      perform public.fn_refresh_survey_status(p_survey_id);
      return jsonb_build_object('result', 'resumed', 'turn_id', v_t.id, 'code', v_t.code,
        'form_url', replace(v_url, 'CQCLCODE', v_t.code), 'hold_until', v_t.hold_until, 'points', v_t.points);
    end if;
    raise exception 'ALREADY_TAKEN: đã tham gia bài này' using errcode = 'FB010';
  end if;

  -- Hồ sơ phải khớp tiêu chí đối tượng (khóa thiếu hoặc mảng rỗng = không giới hạn)
  v_crit := v_s.target_criteria;
  if (jsonb_array_length(coalesce(v_crit -> 'schools', '[]'::jsonb)) > 0
        and not (v_crit -> 'schools') ? v_p.school)
     or (jsonb_array_length(coalesce(v_crit -> 'years', '[]'::jsonb)) > 0
        and not (v_crit -> 'years') @> to_jsonb(v_p.year_of_study::integer))
     or (jsonb_array_length(coalesce(v_crit -> 'major_groups', '[]'::jsonb)) > 0
        and not (v_crit -> 'major_groups') ? v_p.major_group) then
    raise exception 'CRITERIA_MISMATCH: hồ sơ chưa khớp tiêu chí của bài' using errcode = 'FB018';
  end if;

  -- Câu sàng lọc: đã trả lời trước đó thì dùng lại kết quả, không hỏi lại
  select r.passed into v_prior from public.screening_results r
  where r.survey_id = p_survey_id and r.user_id = v_uid;
  if found then
    if not v_prior then
      raise exception 'SCREENED_OUT: chưa phù hợp với tiêu chí của bài' using errcode = 'FB011';
    end if;
  elsif jsonb_array_length(v_s.screening_questions) > 0 then
    for v_q in select value from jsonb_array_elements(v_s.screening_questions) loop
      v_ans := coalesce(p_answers, '{}'::jsonb) -> (v_q ->> 'id');
      if v_ans is null or jsonb_typeof(v_ans) <> 'boolean' then
        raise exception 'MISSING_FIELDS: thiếu câu trả lời cho câu sàng lọc %', v_q ->> 'id'
          using errcode = 'FB004';
      end if;
      if v_ans is distinct from (v_q -> 'pass_answer') then
        v_passed := false;
      end if;
    end loop;

    insert into public.screening_results (survey_id, user_id, passed, answers)
    values (p_survey_id, v_uid, v_passed, coalesce(p_answers, '{}'::jsonb));

    if not v_passed then
      return jsonb_build_object('result', 'screened_out');
    end if;
  end if;

  -- Batch B1a: dùng suất Paid trước (đơn đang giao còn suất), hết suất Paid mới dùng quỹ Free
  v_order := public.fn__pick_paid_order(p_survey_id);
  if v_order is null and public.fund_free_points(p_survey_id) < v_points then
    raise exception 'FUND_EXHAUSTED: bài vừa hết lượt' using errcode = 'FB012';
  end if;

  -- Mã ngẫu nhiên, không trùng trong bài (đang khóa dòng bài nên không ai chèn song song)
  loop
    v_code := public.fn_gen_turn_code();
    exit when not exists (select 1 from public.turns t where t.survey_id = p_survey_id and t.code = v_code);
    v_tries := v_tries + 1;
    if v_tries >= 20 then
      raise exception 'INVALID_STATE: không sinh được mã lượt' using errcode = 'FB002';
    end if;
  end loop;

  insert into public.turns (survey_id, filler_id, code, status, points, hold_until, source, order_id)
  values (p_survey_id, v_uid, v_code, 'filling', v_points, now() + v_hold,
          case when v_order is null then 'free' else 'paid' end, v_order)
  returning * into v_t;

  perform public.fn_refresh_survey_status(p_survey_id);

  return jsonb_build_object('result', 'started', 'turn_id', v_t.id, 'code', v_t.code,
    'form_url', replace(v_url, 'CQCLCODE', v_t.code), 'hold_until', v_t.hold_until, 'points', v_t.points);
end;
$$;

-- Chép từ 20261129153737_participant_core_rpc.sql (PT0xx đã đổi FB0xx như Batch B2), chỉ đổi phần nguồn Paid.
create or replace function public.fn_report_submitted(p_turn_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid       uuid := auth.uid();
  v_survey_id uuid;
  v_s         public.surveys%rowtype;
  v_t         public.turns%rowtype;
  v_minutes   integer;
  v_elapsed   integer;
  v_speed     boolean;
  v_over      boolean;
  v_flags     jsonb := '[]'::jsonb;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;

  -- Đọc id bài không khóa, rồi khóa lại theo thứ tự: surveys → turns
  select t.survey_id into v_survey_id from public.turns t
  where t.id = p_turn_id and t.filler_id = v_uid;
  if not found then
    raise exception 'NOT_OWNER: không tìm thấy lượt' using errcode = 'FB003';
  end if;

  select * into v_s from public.surveys where id = v_survey_id for update;
  select * into v_t from public.turns where id = p_turn_id for update;

  -- Gọi lần hai: trả lại trạng thái hiện tại
  if v_t.status not in ('filling', 'hold_expired') then
    if v_t.flag_speed then v_flags := v_flags || '["speed"]'::jsonb; end if;
    if v_t.flag_over_daily then v_flags := v_flags || '["over_daily"]'::jsonb; end if;
    return jsonb_build_object('result', v_t.status, 'flags', v_flags);
  end if;

  -- Báo muộn (quá giờ giữ chỗ): chỉ ghi nhận khi quỹ còn trống đủ
  if v_t.status = 'hold_expired' or v_t.hold_until < now() then
    if not public.fn__turn_slot_ok(v_t.id) then
      if v_t.status = 'filling' then
        update public.turns set status = 'hold_expired' where id = p_turn_id;
      end if;
      perform public.fn_refresh_survey_status(v_survey_id);
      return jsonb_build_object('result', 'late_unrecorded');
    end if;
  end if;

  v_minutes := coalesce(v_s.approved_minutes, v_s.declared_minutes);
  v_elapsed := greatest(0, floor(extract(epoch from (now() - v_t.started_at))))::integer;
  v_speed := v_minutes is not null and v_elapsed * 3 < v_minutes * 60;

  -- Lượt báo gửi thứ 21 trở đi trong ngày (giờ Việt Nam) của người này: gắn cờ, không chặn
  select count(*) >= 20 into v_over
  from public.turns t
  where t.filler_id = v_uid
    and t.id <> p_turn_id
    and t.submitted_at is not null
    and (t.submitted_at at time zone 'Asia/Ho_Chi_Minh')::date
        = (now() at time zone 'Asia/Ho_Chi_Minh')::date;

  update public.turns
     set status = 'pending_review',
         submitted_at = now(),
         submit_source = 'filler',
         elapsed_seconds = v_elapsed,
         flag_speed = v_speed,
         flag_over_daily = v_over
   where id = p_turn_id;

  if v_speed then v_flags := v_flags || '["speed"]'::jsonb; end if;
  if v_over then v_flags := v_flags || '["over_daily"]'::jsonb; end if;

  perform public.fn_refresh_survey_status(v_survey_id);

  return jsonb_build_object('result', 'pending_review', 'flags', v_flags);
end;
$$;

-- Chép từ 20261129153737_participant_core_rpc.sql (PT0xx đã đổi FB0xx như Batch B2), chỉ đổi phần nguồn Paid.
create or replace function public.fn_reconcile(p_survey_id uuid, p_codes text[])
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid             uuid := auth.uid();
  v_s               public.surveys%rowtype;
  v_t               public.turns%rowtype;
  v_codes           text[];
  v_code            text;
  v_ignored         integer := 0;
  v_matched         jsonb := '[]'::jsonb;
  v_matched_flagged jsonb := '[]'::jsonb;
  v_late_recorded   jsonb := '[]'::jsonb;
  v_late_unrecorded jsonb := '[]'::jsonb;
  v_not_found       jsonb := '[]'::jsonb;
  v_duplicates      jsonb := '[]'::jsonb;
  v_decided         jsonb := '[]'::jsonb;
  v_flags           jsonb;
  r                 record;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;

  -- Khóa 1: dòng bài
  select * into v_s from public.surveys where id = p_survey_id for update;
  if not found or v_s.poster_id <> v_uid then
    raise exception 'NOT_OWNER: không phải bài của bạn' using errcode = 'FB003';
  end if;
  if v_s.status not in ('open', 'paused', 'closed') then
    raise exception 'INVALID_STATE: bài chưa mở nên chưa có lượt để đối soát' using errcode = 'FB002';
  end if;

  -- Khóa 2: các lượt của bài, theo id
  perform 1 from public.turns t where t.survey_id = p_survey_id order by t.id for update;

  -- Chuẩn hóa: bỏ mọi khoảng trắng, viết hoa
  select coalesce(array_agg(upper(regexp_replace(coalesce(c, ''), '\s', '', 'g'))), '{}')
    into v_codes
  from unnest(coalesce(p_codes, '{}'::text[])) as c;

  -- Ô trống
  select count(*) into v_ignored from unnest(v_codes) c where c = '';

  -- Mã lặp nhiều dòng: chỉ để nhắc người đăng xóa dòng thừa
  select coalesce(jsonb_agg(jsonb_build_object('code', d.c, 'rows', d.n) order by d.c), '[]'::jsonb)
    into v_duplicates
  from (select c, count(*) as n from unnest(v_codes) c where c <> '' group by c having count(*) > 1) d;

  for v_code in select distinct c from unnest(v_codes) c where c <> '' order by 1 loop
    select * into v_t from public.turns t where t.survey_id = p_survey_id and t.code = v_code;
    if not found then
      -- Mã không thuộc bài: cộng số dòng vào ignored
      v_ignored := v_ignored + (select count(*) from unnest(v_codes) c where c = v_code);
      continue;
    end if;

    if v_t.status = 'pending_review' then
      update public.turns set matched_at = coalesce(matched_at, now()) where id = v_t.id;
      if v_t.flag_speed or v_t.flag_over_daily then
        v_flags := '[]'::jsonb;
        if v_t.flag_speed then v_flags := v_flags || '["speed"]'::jsonb; end if;
        if v_t.flag_over_daily then v_flags := v_flags || '["over_daily"]'::jsonb; end if;
        v_matched_flagged := v_matched_flagged || jsonb_build_array(jsonb_build_object(
          'turn_id', v_t.id, 'code', v_t.code, 'points', v_t.points,
          'submitted_at', v_t.submitted_at, 'flags', v_flags));
      else
        v_matched := v_matched || jsonb_build_array(jsonb_build_object(
          'turn_id', v_t.id, 'code', v_t.code, 'points', v_t.points, 'submitted_at', v_t.submitted_at));
      end if;

    elsif v_t.status in ('filling', 'hold_expired') then
      -- Người điền quên báo đã gửi: ghi nhận bổ sung, T0 là lúc dán, không xét cờ tốc độ.
      -- Lượt còn giờ giữ chỗ thì điểm đã khóa sẵn; lượt hết giờ thì cần quỹ còn trống đủ.
      if (v_t.status = 'filling' and v_t.hold_until >= now())
         or public.fn__turn_slot_ok(v_t.id) then
        update public.turns
           set status = 'pending_review', submitted_at = now(), submit_source = 'reconcile',
               matched_at = now(), flag_speed = false, flag_over_daily = false
         where id = v_t.id;
        v_late_recorded := v_late_recorded || jsonb_build_array(jsonb_build_object(
          'turn_id', v_t.id, 'code', v_t.code, 'points', v_t.points));
      else
        if v_t.status = 'filling' then
          update public.turns set status = 'hold_expired' where id = v_t.id;
        end if;
        v_late_unrecorded := v_late_unrecorded || jsonb_build_array(jsonb_build_object('code', v_t.code));
      end if;

    else
      -- Lượt đã xử lý (accepted, rejected, ops_review, disputed): báo lại trạng thái, không đổi gì
      v_decided := v_decided || jsonb_build_array(jsonb_build_object(
        'turn_id', v_t.id, 'code', v_t.code, 'status', v_t.status));
    end if;
  end loop;

  -- Lượt chờ đối soát mà người đăng không dán mã
  for r in
    select t.id, t.code, t.submitted_at from public.turns t
    where t.survey_id = p_survey_id and t.status = 'pending_review'
      and not (t.code = any (v_codes))
    order by t.submitted_at
  loop
    v_not_found := v_not_found || jsonb_build_array(jsonb_build_object(
      'turn_id', r.id, 'code', r.code, 'submitted_at', r.submitted_at));
  end loop;

  update public.surveys set last_paste_at = now() where id = p_survey_id;

  perform public.fn_refresh_survey_status(p_survey_id);

  return jsonb_build_object(
    'matched', v_matched, 'matched_flagged', v_matched_flagged,
    'late_recorded', v_late_recorded, 'late_unrecorded', v_late_unrecorded,
    'not_found', v_not_found, 'duplicates', v_duplicates,
    'already_decided', v_decided, 'ignored', v_ignored);
end;
$$;

-- Chép từ 20261129153737_participant_core_rpc.sql (PT0xx đã đổi FB0xx như Batch B2), chỉ đổi phần nguồn Paid.
create or replace function public.fn_accept_turns(p_turn_ids uuid[])
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid       uuid := auth.uid();
  v_is_admin  boolean;
  v_ids       uuid[];
  v_accepted  jsonb := '[]'::jsonb;
  v_skipped   jsonb := '[]'::jsonb;
  v_left      integer;
  v_take      integer;
  v_batch     uuid;
  v_starter   record;
  v_ops       boolean;
  t           record;
  f           record;
  s           record;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;
  if p_turn_ids is null or cardinality(p_turn_ids) = 0 then
    raise exception 'MISSING_FIELDS: chưa chọn lượt nào' using errcode = 'FB004';
  end if;

  select coalesce(p.is_admin, false) into v_is_admin from public.profiles p where p.id = v_uid;
  v_is_admin := coalesce(v_is_admin, false);

  select array_agg(distinct x) into v_ids from unnest(p_turn_ids) x where x is not null;

  -- Mã lượt không tồn tại
  select v_skipped || coalesce(jsonb_agg(jsonb_build_object('turn_id', x, 'reason', 'NOT_FOUND')), '[]'::jsonb)
    into v_skipped
  from unnest(v_ids) x
  where not exists (select 1 from public.turns tt where tt.id = x);

  -- Khóa theo thứ tự 0.1: surveys (theo id) → turns (theo id) → wallets người điền (theo user_id)
  perform 1 from public.surveys sv
  where sv.id in (select tt.survey_id from public.turns tt where tt.id = any (v_ids))
  order by sv.id for update;
  perform 1 from public.turns tt where tt.id = any (v_ids) order by tt.id for update;

  -- Người điền chưa có ví thì tạo trước khi khóa (ví thường đã có từ fn_complete_onboarding)
  insert into public.wallets (user_id)
  select distinct tt.filler_id from public.turns tt where tt.id = any (v_ids)
  on conflict (user_id) do nothing;
  perform 1 from public.wallets w
  where w.user_id in (select tt.filler_id from public.turns tt where tt.id = any (v_ids))
  order by w.user_id for update;

  for t in
    select tt.*, sv.poster_id
    from public.turns tt join public.surveys sv on sv.id = tt.survey_id
    where tt.id = any (v_ids)
    order by tt.id
  loop
    if t.status = 'accepted' then
      v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('turn_id', t.id, 'reason', 'ALREADY_DECIDED'));
      continue;
    end if;

    if t.poster_id = v_uid then
      v_ops := false;
      if t.status not in ('pending_review', 'ops_review') then
        v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('turn_id', t.id, 'reason', 'INVALID_STATE'));
        continue;
      end if;
    elsif v_is_admin then
      v_ops := true;
      if t.filler_id = v_uid then
        v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('turn_id', t.id, 'reason', 'SELF_REVIEW'));
        continue;
      end if;
      if t.status not in ('ops_review', 'disputed') then
        v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('turn_id', t.id, 'reason', 'INVALID_STATE'));
        continue;
      end if;
    else
      v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('turn_id', t.id, 'reason', 'NOT_OWNER'));
      continue;
    end if;

    -- Trừ quỹ bài: lấy phần có lô gốc hết hạn sớm nhất trước
    v_left := case when t.source = 'paid' then 0 else t.points end;  -- B1a: lượt Paid không trừ quỹ form
    for f in
      select fa.id, fa.points_remaining
      from public.fund_allocations fa
      join public.point_batches b on b.id = fa.batch_id
      where fa.survey_id = t.survey_id and fa.points_remaining > 0
      order by b.expires_at nulls last, fa.id
    loop
      exit when v_left = 0;
      v_take := least(f.points_remaining, v_left);
      update public.fund_allocations set points_remaining = points_remaining - v_take where id = f.id;
      v_left := v_left - v_take;
    end loop;
    if v_left > 0 then
      raise exception 'INVALID_STATE: quỹ bài không đủ cho lượt %', t.id using errcode = 'FB002';
    end if;

    -- Cộng điểm cho người điền: 1 lô kiếm được, hạn 24 tháng. Chống trùng theo turn:<id>.
    if t.source = 'free' and not exists (select 1 from public.point_transactions pt
                   where pt.reference_code = 'turn:' || t.id::text and pt.type = 'earn'
                     and pt.user_id = t.filler_id) then
      insert into public.point_batches
        (user_id, source, amount_original, remaining, is_locked, expires_at, source_ref)
      values (t.filler_id, 'earned', t.points, t.points, false, now() + interval '24 months',
              'turn:' || t.id::text)
      returning id into v_batch;

      perform public.ledger_post(t.filler_id, 'earn', t.points, 'turn:' || t.id::text,
              jsonb_build_array(jsonb_build_object('batch', v_batch, 'points', t.points)),
              t.survey_id, t.id, null);
    end if;

    -- B1a: lượt Paid: hệ thống cấp xu cơ bản + xu thưởng (2 dòng paid_grant), người mua không bị trừ xu
    if t.source = 'paid' then
      perform public.fn__grant_paid_turn(t.id);
    end if;

    -- Lượt đầu tiên được chấp nhận: mở khóa 10 điểm khởi đầu, hạn 30 ngày từ lúc mở
    select b.id, b.remaining into v_starter
    from public.point_batches b
    where b.user_id = t.filler_id and b.source = 'starter' and b.is_locked;
    if found and not exists (select 1 from public.point_transactions pt
                             where pt.reference_code = 'starter:' || t.filler_id::text
                               and pt.type = 'starter_unlock' and pt.user_id = t.filler_id) then
      update public.point_batches
         set is_locked = false, expires_at = now() + interval '30 days'
       where id = v_starter.id;
      perform public.ledger_post(t.filler_id, 'starter_unlock', 0, 'starter:' || t.filler_id::text,
              jsonb_build_array(jsonb_build_object('batch', v_starter.id, 'points', v_starter.remaining)),
              null, t.id, null);
    end if;

    update public.turns
       set status = 'accepted',
           decided_by = case when v_ops then 'ops'::public.decision_source else 'poster'::public.decision_source end,
           decided_by_user = v_uid,
           decided_at = now()
     where id = t.id;

    if v_ops then
      insert into public.audit_log (actor_id, action, entity, entity_id, details)
      values (v_uid, 'accept_turn', 'turns', t.id,
              jsonb_build_object('survey_id', t.survey_id, 'from_status', t.status));
    end if;

    v_accepted := v_accepted || to_jsonb(t.id);
  end loop;

  for s in
    select distinct tt.survey_id from public.turns tt where tt.id = any (v_ids)
  loop
    perform public.fn_refresh_survey_status(s.survey_id);
  end loop;

  return jsonb_build_object('accepted', v_accepted, 'skipped', v_skipped);
end;
$$;

-- Chép từ 20261205200000_a3_deadlines.sql (PT0xx đã đổi FB0xx như Batch B2), chỉ đổi phần nguồn Paid.
create or replace function public.fn_refresh_survey_status(p_survey_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  s       public.surveys%rowtype;
  v_acc   integer;
  v_free  integer;
  v_stale boolean;
begin
  select * into s from public.surveys where id = p_survey_id for update;
  if not found then return; end if;

  -- 1. Bài đã đóng còn điểm trống thì hoàn
  if s.status = 'closed' then
    if public.fund_free_points(s.id) > 0 then
      perform public.release_from_fund(s.id);
    end if;
    return;
  end if;
  if s.status not in ('open', 'paused') then return; end if;

  -- 2. Đủ lượt hoặc quá hạn thì đóng
  select count(*) into v_acc from public.turns where survey_id = s.id and status = 'accepted';
  if v_acc >= s.turns_needed then
    perform public.fn_close_survey(s.id, 'quota_met');
    return;
  end if;
  if s.deadline is not null and s.deadline <= now() then
    perform public.fn_close_survey(s.id, 'deadline');
    return;
  end if;

  -- 3, 4, 5. Tạm dừng hoặc mở lại. Lượt chờ duyệt quá pause_hours mà người đăng chưa dán mã kể từ T0 của lượt.
  v_free := public.fund_free_points(s.id);
  select exists (
    select 1 from public.turns t
    where t.survey_id = s.id and t.status = 'pending_review'
      and t.submitted_at < now() - make_interval(hours => public.fn__config('pause_hours'))
      and (s.last_paste_at is null or s.last_paste_at < t.submitted_at)
  ) into v_stale;

  if v_free < s.points_per_turn and public.fn__boost_left(s.id) = 0 then
    if s.status = 'open' or s.paused_reason is distinct from 'insufficient_fund' then
      update public.surveys set status = 'paused', paused_reason = 'insufficient_fund' where id = s.id;
    end if;
  elsif v_stale then
    if s.status = 'open' or s.paused_reason is distinct from 'unreconciled_48h' then
      update public.surveys set status = 'paused', paused_reason = 'unreconciled_48h' where id = s.id;
    end if;
  elsif s.status = 'paused' then
    update public.surveys set status = 'open', paused_reason = null where id = s.id;
  end if;
end;
$$;

-- Chép từ 20261205310000_b2_guard_open_errcode.sql (PT0xx đã đổi FB0xx như Batch B2), chỉ đổi phần nguồn Paid.
create or replace function public.tg_surveys_guard_open()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_points integer := case when new.approved_minutes is null then 99
                           when new.approved_minutes <= 5 then 1
                           when new.approved_minutes <= 10 then 2 else 3 end;
begin
  if new.status = 'open' and old.status is distinct from 'open'
     and public.fund_free_points(new.id) < v_points and public.fn__boost_left(new.id) = 0 then
    raise exception 'SURVEY_OPEN_NEEDS_FUND: chỉ mở bài qua fn_review_survey sau khi đã giữ trước điểm'
      using errcode = 'FB019';
  end if;
  return new;
end;
$$;

-- Chép từ 20261203100000_growth_features.sql (PT0xx đã đổi FB0xx như Batch B2), chỉ đổi phần nguồn Paid.
create or replace function public.fn_list_surveys_for_me()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  p     public.profiles%rowtype;
begin
  select * into p from public.profiles where id = v_uid;
  if v_uid is null or not found or p.onboarded_at is null then
    return '[]'::jsonb;
  end if;

  return (
    -- Xen kẽ 1 form có gói, 1 form Free (tài liệu sản phẩm). Trong mỗi nhóm: người đăng hay điền giúp người khác lên trước.
    select coalesce(jsonb_agg(to_jsonb(y) - 'rank_score' - 'slot' order by y.slot, y.boosted desc), '[]'::jsonb)
    from (
    select x.*, row_number() over (partition by x.boosted order by x.rank_score desc, x.deadline nulls last) as slot
    from (
      select s.id, s.share_slug, s.title, s.objective, s.approved_minutes as minutes,
             s.points_per_turn as points, s.target_criteria, s.deadline,
             s.has_attention_check, s.allowed_reject_reasons,
             public.fn__boost_left(s.id) > 0 as boosted,
             s.fill_mode,
             (select count(*) from public.turns t2
               where t2.filler_id = s.poster_id and t2.status = 'accepted'
                 and t2.decided_at > now() - interval '30 days') as rank_score
      from public.surveys s
      where s.status = 'open'
        and (s.deadline is null or s.deadline > now())
        and s.poster_id <> v_uid
        and (public.fund_free_points(s.id) >= s.points_per_turn or public.fn__boost_left(s.id) > 0)
        and not exists (select 1 from public.turns t where t.survey_id = s.id and t.filler_id = v_uid)
        and not exists (select 1 from public.screening_results r
                         where r.survey_id = s.id and r.user_id = v_uid and not r.passed)
        and not exists (select 1 from unnest(s.excluded_emails) e where lower(trim(e)) = lower(p.email))
        and (jsonb_array_length(coalesce(s.target_criteria -> 'schools', '[]'::jsonb)) = 0
             or (s.target_criteria -> 'schools') ? coalesce(p.school, ''))
        and (jsonb_array_length(coalesce(s.target_criteria -> 'years', '[]'::jsonb)) = 0
             or (s.target_criteria -> 'years') @> to_jsonb(coalesce(p.year_of_study, 0)::integer))
        and (jsonb_array_length(coalesce(s.target_criteria -> 'major_groups', '[]'::jsonb)) = 0
             or (s.target_criteria -> 'major_groups') ? coalesce(p.major_group, ''))
    ) x
    ) y
  );
end;
$$;

-- Chép từ 20261203100000_growth_features.sql (PT0xx đã đổi FB0xx như Batch B2), chỉ đổi phần nguồn Paid.
create or replace function public.fn_get_survey_by_slug(p_slug text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  s public.surveys%rowtype;
begin
  select * into s from public.surveys where share_slug = p_slug;
  if not found or s.status not in ('open', 'paused')
     or (s.deadline is not null and s.deadline <= now()) then
    return null;
  end if;

  return jsonb_build_object(
    'id', s.id, 'share_slug', s.share_slug, 'status', s.status,
    'title', s.title, 'objective', s.objective,
    'minutes', s.approved_minutes, 'points', s.points_per_turn,
    'target_criteria', s.target_criteria, 'deadline', s.deadline,
    'has_attention_check', s.has_attention_check,
    'fill_mode', s.fill_mode,
    'allowed_reject_reasons', to_jsonb(s.allowed_reject_reasons),
    'screening_questions', (select coalesce(jsonb_agg(jsonb_build_object('id', q ->> 'id', 'text', q ->> 'text')), '[]'::jsonb)
                            from jsonb_array_elements(s.screening_questions) q),
    'is_owner', coalesce(auth.uid() = s.poster_id, false),
    'has_slot', s.status = 'open' and (public.fund_free_points(s.id) >= s.points_per_turn
                                       or public.fn__boost_left(s.id) > 0),
    'boosted', s.status = 'open' and public.fn__boost_left(s.id) > 0);
end;
$$;

-- Chép từ 20261206110000_a6_coming_soon.sql (PT0xx đã đổi FB0xx như Batch B2), chỉ đổi phần nguồn Paid.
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
    select r.* from public.boost_orders r
    left join public.surveys s on s.id = r.survey_id
    where r.buyer_id in (select id from real_users)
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
      'paid', (select count(*) from pr where pr.status in ('delivering', 'awaiting_settlement', 'refund_due', 'completed')),
      'revenue_vnd', (select coalesce(sum(amount_vnd), 0) from pr
                      where pr.status in ('delivering', 'awaiting_settlement', 'refund_due', 'completed')),
      'refund_vnd', (select coalesce(sum(refund_vnd), 0) from pr where pr.status in ('refund_due', 'completed')),
      'waiting', (select count(*) from pr where pr.status in ('supply_check', 'awaiting_payment', 'awaiting_confirm'))),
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
-- Phần 6. Đơn gói: người mua
-- ============================================================================
-- Phần chính của tạo đơn (nội bộ). fn_create_boost_order kiểm cờ thu tiền rồi gọi hàm này.
create or replace function public.fn__create_boost_order(p_buyer uuid, p_survey_id uuid, p_packs integer)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  s        public.surveys%rowtype;
  v_ppt    integer;
  v_turns  integer;
  v_supply jsonb;
  v_id     uuid;
  v_status text;
begin
  if p_buyer is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;
  if p_packs is null or p_packs < 1 or p_packs > 5 then
    raise exception 'MISSING_FIELDS: mỗi đơn từ 1 đến 5 gói' using errcode = 'FB004';
  end if;
  select * into s from public.surveys where id = p_survey_id for update;
  if not found or s.poster_id <> p_buyer then
    raise exception 'NOT_OWNER: không phải form của bạn' using errcode = 'FB003';
  end if;
  if s.status not in ('open', 'paused') or s.deadline is null or s.deadline <= now() then
    raise exception 'INVALID_STATE: chỉ mua gói cho form đã duyệt, đang mở hoặc tạm dừng, còn hạn chót' using errcode = 'FB002';
  end if;

  -- Bấm lại: còn đơn chưa xong ở bước kiểm tra cung hoặc thanh toán thì trả lại đơn đó
  select o.id into v_id from public.boost_orders o
  where o.buyer_id = p_buyer and o.survey_id = p_survey_id
    and (o.status in ('supply_check', 'awaiting_confirm') or (o.status = 'awaiting_payment' and o.qr_expires_at > now()))
  order by o.created_at desc limit 1;
  if found then
    return public.fn__order_json(v_id) || jsonb_build_object('existing', true);
  end if;

  v_ppt := s.points_per_turn;
  v_turns := p_packs * public.fn__pack_turns(v_ppt);
  if coalesce(s.turns_needed, 0) + v_turns > 500 then
    raise exception 'MISSING_FIELDS: mục tiêu form tối đa 500 lượt' using errcode = 'FB004';
  end if;
  -- Trần hệ thống: chặn trước khi tính cung và trước khi hiện QR
  perform pg_advisory_xact_lock(hashtext('fillback:boost_cap'));
  if public.fn__boost_cap_used() + p_packs > public.fn__config('boost_system_cap') then
    raise exception 'BOOST_CAP_REACHED: Hệ thống đang giao đủ % gói, chưa nhận thêm đơn. Thử lại sau.',
      public.fn__config('boost_system_cap') using errcode = 'FB023';
  end if;

  v_supply := public.fn__boost_supply(s.id, v_turns);
  -- Thiếu cung: Không đạt cung, không cấp QR. Đủ cung: form có câu sàng lọc thì chờ quản trị xác nhận
  -- (số tính ra chỉ là cận trên); không có câu sàng lọc thì cấp QR ngay bên dưới.
  v_status := case when (v_supply ->> 'eligible')::int < (v_supply ->> 'required')::int
                   then 'supply_failed' else 'supply_check' end;
  insert into public.boost_orders (survey_id, buyer_id, packs, points_per_turn, turns, unit_price_vnd, amount_vnd,
                                   status, supply_snapshot, supply_checked_at)
  values (s.id, p_buyer, p_packs, v_ppt, v_turns, public.fn__turn_price(v_ppt),
          v_turns * public.fn__turn_price(v_ppt), v_status, v_supply,
          case when v_status = 'supply_failed' or not (v_supply ->> 'upper_bound')::boolean then now() end)
  returning id into v_id;

  if v_status = 'supply_failed' then
    insert into public.events (name, user_id, survey_id, props)
    values ('offer_blocked', p_buyer, s.id, jsonb_build_object('reason', 'supply', 'order_id', v_id,
            'eligible', v_supply -> 'eligible', 'required', v_supply -> 'required'));
  elsif not (v_supply ->> 'upper_bound')::boolean then
    perform public.fn__issue_qr(v_id);
  end if;
  return public.fn__order_json(v_id) || jsonb_build_object('existing', false);
end;
$$;

create or replace function public.fn_create_boost_order(p_survey_id uuid, p_packs integer default 1)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if coalesce((select a.value from public.app_settings a where a.name = 'paid_enabled'), 'false') <> 'true' then
    raise exception 'INVALID_STATE: Gói Tăng tốc sắp mở' using errcode = 'FB002';
  end if;
  return public.fn__create_boost_order(auth.uid(), p_survey_id, p_packs);
end;
$$;

-- Người mua bấm "Tôi đã chuyển khoản". Bấm lại không đổi gì.
create or replace function public.fn_mark_order_paid(p_order_id uuid)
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
  if o.status = 'awaiting_payment' and o.qr_expires_at > now() then
    update public.boost_orders set status = 'awaiting_confirm', paid_marked_at = now() where id = p_order_id;
  elsif o.status = 'awaiting_payment' then
    raise exception 'INVALID_STATE: mã QR đã hết hạn, tạo đơn mới nếu bạn vẫn muốn mua' using errcode = 'FB002';
  elsif o.status <> 'awaiting_confirm' then
    raise exception 'INVALID_STATE: đơn không ở bước chờ thanh toán' using errcode = 'FB002';
  end if;
  return public.fn__order_json(p_order_id);
end;
$$;

create or replace function public.fn_my_boost_orders()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(public.fn__order_json(o.id) order by o.created_at desc), '[]'::jsonb)
  from (select x.id, x.created_at from public.boost_orders x
        where x.buyer_id = auth.uid() order by x.created_at desc limit 50) o;
$$;

-- ============================================================================
-- Phần 7. Đơn gói: quản trị (dòng đầu gọi fn__require_admin; không xử lý đơn của chính mình; ghi audit_log)
-- ============================================================================
-- Form có câu sàng lọc: số người phù hợp chỉ là cận trên, quản trị chốt đạt hoặc không đạt
create or replace function public.fn_admin_review_supply(p_order_id uuid, p_pass boolean, p_note text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
  o       public.boost_orders%rowtype;
  s       public.surveys%rowtype;
  v_note  text := btrim(coalesce(p_note, ''));
begin
  select * into o from public.boost_orders where id = p_order_id;
  if not found then
    raise exception 'INVALID_STATE: không tìm thấy đơn' using errcode = 'FB002';
  end if;
  if o.buyer_id = v_admin then
    raise exception 'SELF_REVIEW: không xử lý đơn của chính mình' using errcode = 'FB016';
  end if;
  select * into s from public.surveys where id = o.survey_id for update;
  select * into o from public.boost_orders where id = p_order_id for update;
  if o.status <> 'supply_check' then
    return jsonb_build_object('result', 'already_decided', 'status', o.status);
  end if;
  if p_pass is null or char_length(v_note) not between 5 and 500 then
    raise exception 'MISSING_FIELDS: cần chọn đạt hoặc không đạt và ghi chú 5 đến 500 ký tự' using errcode = 'FB004';
  end if;

  if p_pass then
    if s.status not in ('open', 'paused') or s.deadline is null or s.deadline <= now() then
      raise exception 'INVALID_STATE: form không còn mở hoặc đã qua hạn chót' using errcode = 'FB002';
    end if;
    perform public.fn__issue_qr(p_order_id);
  else
    update public.boost_orders set status = 'supply_failed' where id = p_order_id;
    insert into public.events (name, user_id, survey_id, props)
    values ('offer_blocked', o.buyer_id, o.survey_id, jsonb_build_object('reason', 'supply_review', 'order_id', o.id));
  end if;
  update public.boost_orders set supply_note = v_note, supply_checked_by = v_admin, supply_checked_at = now()
   where id = p_order_id;

  insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
  values (v_admin, case when p_pass then 'boost_supply_pass' else 'boost_supply_fail' end, 'boost_orders', p_order_id,
          v_note, jsonb_build_object('supply', o.supply_snapshot));
  return jsonb_build_object('result', case when p_pass then 'awaiting_payment' else 'supply_failed' end)
         || public.fn__order_json(p_order_id);
end;
$$;

-- Tiền về đúng số, đúng nội dung: kích hoạt đơn. Bấm 2 lần không tạo suất 2 lần.
create or replace function public.fn_admin_confirm_order(p_order_id uuid, p_bank_ref text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
  o       public.boost_orders%rowtype;
  s       public.surveys%rowtype;
  v_ref   text := btrim(coalesce(p_bank_ref, ''));
begin
  select * into o from public.boost_orders where id = p_order_id;
  if not found then
    raise exception 'INVALID_STATE: không tìm thấy đơn' using errcode = 'FB002';
  end if;
  if o.buyer_id = v_admin then
    raise exception 'SELF_REVIEW: không xác nhận đơn của chính mình' using errcode = 'FB016';
  end if;
  -- Khóa theo thứ tự: form → đơn
  select * into s from public.surveys where id = o.survey_id for update;
  select * into o from public.boost_orders where id = p_order_id for update;

  if o.status in ('delivering', 'awaiting_settlement', 'refund_due', 'completed') then
    return jsonb_build_object('duplicate', true) || public.fn__order_json(p_order_id);
  end if;
  if o.status not in ('awaiting_payment', 'awaiting_confirm') then
    raise exception 'INVALID_STATE: đơn đang ở trạng thái % nên không xác nhận được', o.status using errcode = 'FB002';
  end if;
  if char_length(v_ref) not between 3 and 100 then
    raise exception 'MISSING_FIELDS: cần mã giao dịch trên sao kê (3 đến 100 ký tự)' using errcode = 'FB004';
  end if;
  if exists (select 1 from public.boost_orders x where x.bank_ref = v_ref and x.id <> p_order_id) then
    raise exception 'INVALID_STATE: giao dịch này đã dùng cho đơn khác' using errcode = 'FB002';
  end if;
  if s.status not in ('open', 'paused') or s.deadline is null or s.deadline <= now() then
    raise exception 'INVALID_STATE: form không còn mở hoặc đã qua hạn chót, ghi sai lệch để hoàn tiền' using errcode = 'FB002';
  end if;
  if coalesce(s.turns_needed, 0) + o.turns > 500 then
    raise exception 'MISSING_FIELDS: mục tiêu form tối đa 500 lượt' using errcode = 'FB004';
  end if;

  update public.boost_orders
     set status = 'delivering', bank_ref = v_ref, received_vnd = o.amount_vnd,
         confirmed_by = v_admin, confirmed_at = now(), activated_at = now(),
         delivery_ends_at = least(now() + make_interval(days => public.fn__config('boost_delivery_days')), s.deadline)
   where id = p_order_id;
  -- Mục tiêu form tăng đúng số lượt mua
  update public.surveys set turns_needed = coalesce(turns_needed, 0) + o.turns where id = s.id;
  -- Form tạm dừng vì hết xu: có suất Paid thì mở lại
  perform public.fn_refresh_survey_status(s.id);

  insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
  values (v_admin, 'boost_confirm', 'boost_orders', p_order_id, 'Xác nhận chuyển khoản',
          jsonb_build_object('bank_ref', v_ref, 'amount_vnd', o.amount_vnd, 'turns', o.turns, 'survey_id', s.id));
  return jsonb_build_object('duplicate', false) || public.fn__order_json(p_order_id);
end;
$$;

-- Chuyển khoản sai số tiền hoặc sai nội dung: không kích hoạt, hoàn đủ khoản đã nhận (trạng thái kết thúc)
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
  if o.status not in ('awaiting_payment', 'awaiting_confirm', 'payment_expired') then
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

-- Đã chuyển khoản hoàn cho người mua: ghi chứng từ. Gọi lại không ghi lần hai.
create or replace function public.fn_admin_mark_refunded(p_order_id uuid, p_refund_ref text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
  o       public.boost_orders%rowtype;
  v_ref   text := btrim(coalesce(p_refund_ref, ''));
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
  if o.refunded_at is not null then
    return jsonb_build_object('result', 'already_refunded') || public.fn__order_json(p_order_id);
  end if;
  if not (o.status = 'refund_due' or (o.status = 'payment_mismatch' and o.refund_vnd > 0)) then
    raise exception 'INVALID_STATE: đơn không có khoản cần hoàn' using errcode = 'FB002';
  end if;
  if char_length(v_ref) not between 3 and 100 then
    raise exception 'MISSING_FIELDS: cần mã giao dịch hoàn tiền (3 đến 100 ký tự)' using errcode = 'FB004';
  end if;
  update public.boost_orders
     set refunded_at = now(), refund_ref = v_ref, refunded_by = v_admin,
         status = case when status = 'refund_due' then 'completed' else status end
   where id = p_order_id;
  insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
  values (v_admin, 'boost_refunded', 'boost_orders', p_order_id, 'Đã chuyển khoản hoàn',
          jsonb_build_object('refund_vnd', o.refund_vnd, 'refund_ref', v_ref));
  return jsonb_build_object('result', 'refunded') || public.fn__order_json(p_order_id);
end;
$$;

create or replace function public.fn_admin_list_orders(p_limit integer default 100)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
begin
  return (
    select coalesce(jsonb_agg(public.fn__order_json(x.id) || jsonb_build_object(
             'buyer_email', x.email, 'is_self', x.buyer_id = v_admin, 'paid_marked_at', x.paid_marked_at,
             'bank_ref', x.bank_ref, 'received_vnd', x.received_vnd, 'mismatch_note', x.mismatch_note,
             'refund_ref', x.refund_ref, 'transfer_code_admin', x.transfer_code)
           order by x.created_at desc), '[]'::jsonb)
    from (select o.id, o.buyer_id, o.created_at, o.paid_marked_at, o.bank_ref, o.received_vnd, o.mismatch_note,
                 o.refund_ref, o.transfer_code, p.email
          from public.boost_orders o join public.profiles p on p.id = o.buyer_id
          order by o.created_at desc limit least(greatest(coalesce(p_limit, 100), 1), 500)) x
  );
end;
$$;

-- ============================================================================
-- Phần 8. Tác vụ định kỳ cho đơn gói (route sync gọi sau fn_run_deadlines)
-- a. QR quá hạn mà chưa bấm "Tôi đã chuyển khoản" → payment_expired.
-- b. Đơn đang giao hết thời gian giao, qua hạn chót, form đóng, hoặc đã giao đủ → awaiting_settlement.
--    Suất chưa có người giữ chỗ đóng lại; lượt đang giữ chỗ hoặc chờ đối soát vẫn xử lý bình thường.
-- c. Đơn chờ quyết toán mà mọi lượt Paid đã có kết quả cuối → quyết toán:
--    hoàn = (lượt mua - lượt Paid được chấp nhận) x giá mỗi lượt; > 0 thì refund_due, = 0 thì completed.
--    Câu update có "where status = 'awaiting_settlement'" nên chạy lại không quyết toán, không hoàn lần hai.
-- ============================================================================
create or replace function public.fn_run_boost_orders(p_secret text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_err      text := '';
  v_expired  integer := 0;
  v_closed   integer := 0;
  v_settled  integer := 0;
  v_n        integer;
  v_done     integer;
  r          record;
begin
  perform public.fn__check_plugin_secret(p_secret);

  begin
    update public.boost_orders set status = 'payment_expired'
     where status = 'awaiting_payment' and qr_expires_at <= now();
    get diagnostics v_expired = row_count;
  exception when others then
    v_err := v_err || format('a: %s %s; ', sqlstate, sqlerrm);
  end;

  begin
    for r in
      select o.id, o.survey_id from public.boost_orders o join public.surveys s on s.id = o.survey_id
      where o.status = 'delivering'
        and (o.delivery_ends_at <= now() or s.status = 'closed' or (s.deadline is not null and s.deadline <= now())
             or (select count(*) from public.turns t where t.order_id = o.id and t.status = 'accepted') >= o.turns)
      order by o.survey_id, o.id
    loop
      begin
        perform 1 from public.surveys where id = r.survey_id for update;
        update public.boost_orders set status = 'awaiting_settlement', delivery_closed_at = now()
         where id = r.id and status = 'delivering';
        get diagnostics v_n = row_count;
        v_closed := v_closed + v_n;
        -- Form chỉ còn sống nhờ suất Paid: tạm dừng nếu quỹ Free không đủ
        perform public.fn_refresh_survey_status(r.survey_id);
      exception when others then
        v_err := v_err || format('b[%s]: %s %s; ', r.id, sqlstate, sqlerrm);
      end;
    end loop;
  exception when others then
    v_err := v_err || format('b: %s %s; ', sqlstate, sqlerrm);
  end;

  begin
    for r in
      select o.id, o.survey_id, o.turns, o.unit_price_vnd from public.boost_orders o
      where o.status = 'awaiting_settlement'
        and not exists (select 1 from public.turns t
                        where t.order_id = o.id
                          and (   (t.status = 'filling' and t.hold_until >= now())
                               or t.status in ('pending_review', 'ops_review', 'disputed')
                               or (t.status = 'rejected' and t.dispute_until > now())))
      order by o.survey_id, o.id
    loop
      begin
        perform 1 from public.surveys where id = r.survey_id for update;
        perform 1 from public.boost_orders where id = r.id for update;
        select count(*) into v_done from public.turns t where t.order_id = r.id and t.status = 'accepted';
        update public.boost_orders
           set status = case when (r.turns - least(v_done, r.turns)) > 0 then 'refund_due' else 'completed' end,
               settled_at = now(), delivered_turns = least(v_done, r.turns),
               refund_vnd = (r.turns - least(v_done, r.turns)) * r.unit_price_vnd
         where id = r.id and status = 'awaiting_settlement';
        get diagnostics v_n = row_count;
        if v_n > 0 then
          insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
          values (null, 'boost_settle', 'boost_orders', r.id, 'Quyết toán đơn gói',
                  jsonb_build_object('turns', r.turns, 'delivered', least(v_done, r.turns),
                                     'refund_vnd', (r.turns - least(v_done, r.turns)) * r.unit_price_vnd));
        end if;
        v_settled := v_settled + v_n;
      exception when others then
        v_err := v_err || format('c[%s]: %s %s; ', r.id, sqlstate, sqlerrm);
      end;
    end loop;
  exception when others then
    v_err := v_err || format('c: %s %s; ', sqlstate, sqlerrm);
  end;

  return jsonb_build_object('payments_expired', v_expired, 'deliveries_closed', v_closed,
                            'orders_settled', v_settled, 'error', nullif(left(v_err, 4000), ''));
end;
$$;

-- ============================================================================
-- Phần 9. Bỏ luồng cũ cộng lô xu purchased. Bảng purchase_requests giữ làm lưu trữ, không ai ghi được.
-- credit_purchase (nội bộ, không cấp cho client) giữ lại vì các file test cũ dùng để nạp xu cho tài khoản test.
-- ============================================================================
drop trigger if exists boost_bonus on public.turns;
drop function if exists public.tg_boost_bonus();
drop function if exists public.fn_create_purchase_request(uuid, integer, text);
drop function if exists public.fn_mark_purchase_submitted(uuid);
drop function if exists public.fn_my_purchase_requests();
drop function if exists public.fn_admin_list_purchases();
drop function if exists public.fn_admin_confirm_purchase(uuid);
drop function if exists public.fn_admin_cancel_purchase(uuid);
drop function if exists public.fn_admin_list_refunds();
drop function if exists public.fn_admin_mark_refunded(uuid);
update public.purchase_requests set status = 'cancelled' where status in ('pending', 'submitted');
revoke all on public.purchase_requests from public, anon, authenticated;

-- ============================================================================
-- Phần 10. Quyền
-- ============================================================================
revoke all on function public.fn__turn_price(integer) from public, anon, authenticated;
revoke all on function public.tg_turns_source_locked() from public, anon, authenticated;
revoke all on function public.tg_point_tx_order() from public, anon, authenticated;
revoke all on function public.fn__order_slots_left(uuid) from public, anon, authenticated;
revoke all on function public.fn__boost_left(uuid) from public, anon, authenticated;
revoke all on function public.fn__pick_paid_order(uuid) from public, anon, authenticated;
revoke all on function public.fn__turn_slot_ok(uuid) from public, anon, authenticated;
revoke all on function public.fn__grant_paid_turn(uuid) from public, anon, authenticated;
revoke all on function public.fn__boost_supply(uuid, integer) from public, anon, authenticated;
revoke all on function public.fn__boost_cap_used() from public, anon, authenticated;
revoke all on function public.fn__new_transfer_code() from public, anon, authenticated;
revoke all on function public.fn__issue_qr(uuid) from public, anon, authenticated;
revoke all on function public.fn__order_json(uuid) from public, anon, authenticated;
revoke all on function public.fn__create_boost_order(uuid, uuid, integer) from public, anon, authenticated;
revoke all on function public.fn_create_boost_order(uuid, integer) from public, anon, authenticated;
revoke all on function public.fn_mark_order_paid(uuid) from public, anon, authenticated;
revoke all on function public.fn_my_boost_orders() from public, anon, authenticated;
revoke all on function public.fn_admin_review_supply(uuid, boolean, text) from public, anon, authenticated;
revoke all on function public.fn_admin_confirm_order(uuid, text) from public, anon, authenticated;
revoke all on function public.fn_admin_payment_mismatch(uuid, integer, text) from public, anon, authenticated;
revoke all on function public.fn_admin_mark_refunded(uuid, text) from public, anon, authenticated;
revoke all on function public.fn_admin_list_orders(integer) from public, anon, authenticated;
revoke all on function public.fn_run_boost_orders(text) from public, anon, authenticated;
grant execute on function public.fn_create_boost_order(uuid, integer) to authenticated;
grant execute on function public.fn_mark_order_paid(uuid) to authenticated;
grant execute on function public.fn_my_boost_orders() to authenticated;
grant execute on function public.fn_admin_review_supply(uuid, boolean, text) to authenticated;
grant execute on function public.fn_admin_confirm_order(uuid, text) to authenticated;
grant execute on function public.fn_admin_payment_mismatch(uuid, integer, text) to authenticated;
grant execute on function public.fn_admin_mark_refunded(uuid, text) to authenticated;
grant execute on function public.fn_admin_list_orders(integer) to authenticated;
-- fn_run_boost_orders tự kiểm mã bí mật như fn_run_deadlines; route sync gọi bằng khóa publishable
grant execute on function public.fn_run_boost_orders(text) to anon, authenticated;
-- Các hàm chép lại ở Phần 5 dùng create or replace nên giữ nguyên quyền đã cấp trước đó.
