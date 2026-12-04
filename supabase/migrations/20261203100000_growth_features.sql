-- Fillback · tính năng cho đợt test 10 ngày (Uyên viết, Hạo duyệt rồi db push)
-- Phần 0. Điểm theo độ dài: Ngắn 1, Vừa 2, Dài 3
-- Phần 1. Gói Tăng tốc: mua lượt cho một form (45.000đ = 30 lượt Ngắn, 15 Vừa, 10 Dài; tối đa 5 gói/form; +1 xu thưởng mỗi lượt)
-- Phần 2. Góp ý trong app (chấm sao sau lượt điền, góp ý chung, NPS)
-- Phần 3. Robot Google Form: kết nối form, tự đối soát
-- Phần 4. Trang quản trị: số liệu, duyệt thanh toán, đọc góp ý
-- Phần 5. Quyền
-- Phần 6. Điền ngay trên Fillback (gửi hộ về Google Form), câu bẫy, từ chối lượt, tự duyệt sau 72 giờ
--
-- Không sửa hàm của Hạo. Phần 3 gọi lại fn_report_submitted và fn_accept_turns bằng cách
-- đặt tạm auth.uid() thành người điền rồi chủ form (fn__act_as), chỉ sau khi đã kiểm tra mã bí mật.

-- ============================================================================
-- Phần 0. Điểm theo độ dài ước tính: Ngắn 3–5 phút = 1 điểm, Vừa 6–10 phút = 2 điểm, Dài 11–15 phút = 3 điểm
-- Điểm tính theo thời lượng ĐƯỢC DUYỆT (không theo thời gian người điền thực tế ngồi máy).
-- ============================================================================
alter table public.surveys drop constraint if exists surveys_declared_minutes_check;
alter table public.surveys drop constraint if exists surveys_approved_minutes_check;
alter table public.surveys drop column expected_points;
alter table public.surveys drop column points_per_turn;
alter table public.surveys
  add constraint surveys_declared_minutes_check check (declared_minutes between 3 and 15),
  add constraint surveys_approved_minutes_check check (approved_minutes between 3 and 15),
  add column expected_points smallint generated always as (
    case when declared_minutes is null then null
         when declared_minutes <= 5 then 1::smallint
         when declared_minutes <= 10 then 2::smallint
         else 3::smallint end) stored,
  add column points_per_turn smallint generated always as (
    case when approved_minutes is null then null
         when approved_minutes <= 5 then 1::smallint
         when approved_minutes <= 10 then 2::smallint
         else 3::smallint end) stored;

alter table public.turns drop constraint if exists turns_points_check;
alter table public.turns add constraint turns_points_check check (points between 1 and 3);

create or replace function public.tg_surveys_guard_open()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_points integer := case when new.approved_minutes is null then 99
                           when new.approved_minutes <= 5 then 1
                           when new.approved_minutes <= 10 then 2 else 3 end;
begin
  if new.status = 'open' and old.status is distinct from 'open'
     and public.fund_free_points(new.id) < v_points then
    raise exception 'SURVEY_OPEN_NEEDS_FUND: chỉ mở bài qua fn_review_survey sau khi đã giữ trước điểm';
  end if;
  return new;
end;
$$;

-- ============================================================================
-- Phần 1. Gói Tăng tốc: mua LƯỢT cho một form, trả bằng chuyển khoản
-- 1 gói = 45.000đ = 30 lượt form Ngắn · 15 lượt form Vừa · 10 lượt form Dài. Mỗi form tối đa 5 gói.
-- Người điền form đang chạy gói được thưởng thêm 1 xu mỗi lượt được duyệt (Fillback trả).
-- Người mua chỉ thấy lượt. Bên trong, Fillback cấp điểm từ lượt mua (12 tháng, mục 6.6)
-- vào quỹ của form và cộng thêm số lượt cần. Lượt chưa cung cấp được hoàn tiền (mục 12.2):
-- điểm mua quay về ví sẽ bị khóa lại để chờ hoàn tiền, không dùng cho form khác.
-- ============================================================================
create table public.purchase_requests (
  id             uuid primary key default gen_random_uuid(),
  user_id        uuid not null references public.profiles (id),
  kind           text not null default 'boost' check (kind = 'boost'),
  packs          smallint not null default 1 check (packs between 1 and 20),
  survey_id      uuid not null references public.surveys (id),
  turns          integer not null check (turns > 0),
  amount_vnd     integer not null check (amount_vnd > 0),
  transfer_code  text not null unique,
  status         text not null default 'pending' check (status in ('pending', 'submitted', 'paid', 'cancelled')),
  note           text check (char_length(note) <= 500),
  points_granted integer,
  created_at     timestamptz not null default now(),
  submitted_at   timestamptz,
  paid_at        timestamptz,
  confirmed_by   uuid references public.profiles (id)
);
create index purchase_requests_user on public.purchase_requests (user_id, created_at desc);
create index purchase_requests_survey on public.purchase_requests (survey_id) where status = 'paid';
alter table public.purchase_requests enable row level security;

-- Giá và quy đổi trong đợt test. Đổi giá: sửa các hằng số này trong migration mới.
create or replace function public.fn__pack_price() returns integer language sql immutable set search_path = '' as $$ select 45000 $$;
create or replace function public.fn__pack_turns(p_points_per_turn integer)
returns integer language sql immutable set search_path = '' as $$
  select case coalesce(p_points_per_turn, 1) when 1 then 30 when 2 then 15 else 10 end
$$;

-- Cài đặt bật/tắt tính năng (không phải bí mật, nhưng chỉ server/SQL đổi được)
create table public.app_settings (
  name  text primary key,
  value text not null
);
alter table public.app_settings enable row level security;
revoke all on public.app_settings from public, anon, authenticated;
insert into public.app_settings (name, value) values ('paid_enabled', 'false') on conflict (name) do nothing;

create or replace function public.fn_create_purchase_request(p_survey_id uuid, p_packs integer default 1, p_note text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid   uuid := auth.uid();
  v_row   public.purchase_requests%rowtype;
  s       public.surveys%rowtype;
  v_ppt   integer;
  v_code  text;
  v_try   integer := 0;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'PT003';
  end if;
  if p_packs is null or p_packs < 1 or p_packs > 20 then
    raise exception 'MISSING_FIELDS: số gói từ 1 đến 20' using errcode = 'PT004';
  end if;
  select * into s from public.surveys where id = p_survey_id;
  if not found or s.poster_id <> v_uid then
    raise exception 'NOT_OWNER: không phải form của bạn' using errcode = 'PT003';
  end if;
  -- Pilot Free GO chưa thu tiền: bật bằng  update public.app_settings set value = 'true' where name = 'paid_enabled';
  if coalesce((select a.value from public.app_settings a where a.name = 'paid_enabled'), 'false') <> 'true' then
    raise exception 'INVALID_STATE: Gói Tăng tốc sắp mở' using errcode = 'PT002';
  end if;
  -- Chỉ mua cho form đã gửi duyệt, đang chạy hoặc tạm dừng: lượt mua đi thẳng vào quỹ form,
  -- không nằm trong ví để dùng vào việc khác
  if s.status not in ('pending_review', 'open', 'paused') then
    raise exception 'INVALID_STATE: chỉ mua gói cho form đang chờ duyệt, đang chạy hoặc tạm dừng' using errcode = 'PT002';
  end if;
  v_ppt := coalesce(s.points_per_turn, s.expected_points, 1);

  -- Tối đa 5 gói cho một form: đã thanh toán + đơn đang chờ trong 24 giờ (trừ chính đơn bấm lại)
  if (select coalesce(sum(r.packs), 0) from public.purchase_requests r
      where r.survey_id = p_survey_id
        and (r.status = 'paid' or (r.status in ('pending', 'submitted') and r.created_at > now() - interval '24 hours'
                                   and not (r.user_id = v_uid and r.packs = p_packs))))
     + p_packs > 5 then
    raise exception 'MISSING_FIELDS: mỗi form tối đa 5 gói Tăng tốc' using errcode = 'PT004';
  end if;

  -- Bấm lại trong 24 giờ: trả lại đơn đang chờ cùng form, cùng số gói
  select * into v_row from public.purchase_requests r
  where r.user_id = v_uid and r.survey_id = p_survey_id and r.packs = p_packs
    and r.status in ('pending', 'submitted') and r.created_at > now() - interval '24 hours'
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

    insert into public.purchase_requests (user_id, packs, survey_id, turns, amount_vnd, transfer_code, note)
    values (v_uid, p_packs, p_survey_id, p_packs * public.fn__pack_turns(v_ppt),
            p_packs * public.fn__pack_price(), v_code, nullif(trim(p_note), ''))
    returning * into v_row;
  end if;

  return jsonb_build_object('id', v_row.id, 'packs', v_row.packs, 'turns', v_row.turns,
                            'amount_vnd', v_row.amount_vnd, 'transfer_code', v_row.transfer_code,
                            'status', v_row.status, 'survey_title', s.title);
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
    select r.id, r.packs, r.turns, r.amount_vnd, r.transfer_code, r.status, r.created_at, r.paid_at,
           s.title as survey_title
    from public.purchase_requests r
    left join public.surveys s on s.id = r.survey_id
    where r.user_id = auth.uid()
    order by r.created_at desc
    limit 20
  ) x;
$$;

-- Điểm mua quay về ví khi form đóng: khóa lại để chờ hoàn tiền (không dùng cho form khác)
alter table public.point_batches drop constraint point_batches_only_starter_locked;
alter table public.point_batches add constraint point_batches_only_starter_locked
  check (not is_locked or source in ('starter', 'purchased'));
create or replace function public.tg_lock_returned_purchase()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.source = 'purchased' and new.remaining > old.remaining then
    new.is_locked := true;
  end if;
  return new;
end;
$$;
create trigger lock_returned_purchase before update of remaining on public.point_batches
  for each row execute function public.tg_lock_returned_purchase();

-- Form trả phí được ưu tiên hiển thị (vẫn giữ đúng mọi điều kiện lọc cũ)
-- Thưởng cho người điền lượt trả phí. Hằng số dễ đổi: hiện thưởng BẰNG xu cơ bản (Ngắn +1, Vừa +2, Dài +3),
-- tức người điền nhận 2/4/6 xu. Bảng giá của Khánh Linh, nhóm chưa duyệt chính thức: muốn đổi chỉ sửa hàm này.
create or replace function public.fn__boost_bonus(p_points integer)
returns integer language sql immutable set search_path = '' as $$
  select greatest(coalesce(p_points, 1), 0) * 1
$$;

-- Số lượt còn được thưởng của một form = tổng lượt đã mua (đơn đã thanh toán) − số lượt đã thưởng
create or replace function public.fn__boost_left(p_survey_id uuid)
returns integer language sql stable security definer set search_path = '' as $$
  select greatest(
    coalesce((select sum(r.turns) from public.purchase_requests r where r.survey_id = p_survey_id and r.status = 'paid'), 0)
    - (select count(*) from public.point_transactions pt
       where pt.survey_id = p_survey_id and pt.type = 'earn' and pt.reference_code like 'bonus:%'), 0)::integer
$$;

-- Cộng thưởng khi lượt được duyệt, chỉ khi form còn lượt mua chưa thưởng. fn_accept_turns đã khóa dòng surveys
-- nên các lượt cùng form được xử lý lần lượt, không thưởng vượt. Chống trùng theo bonus:<turn>.
create or replace function public.tg_boost_bonus()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_batch uuid;
  v_bonus integer;
begin
  if new.status = 'accepted' and old.status is distinct from 'accepted'
     and public.fn__boost_left(new.survey_id) > 0
     and not exists (select 1 from public.point_transactions pt
                     where pt.reference_code = 'bonus:' || new.id::text and pt.type = 'earn' and pt.user_id = new.filler_id) then
    v_bonus := public.fn__boost_bonus(new.points);
    if v_bonus > 0 then
      insert into public.point_batches (user_id, source, amount_original, remaining, is_locked, expires_at, source_ref)
      values (new.filler_id, 'earned', v_bonus, v_bonus, false, now() + interval '24 months', 'bonus:' || new.id::text)
      returning id into v_batch;
      perform public.ledger_post(new.filler_id, 'earn', v_bonus, 'bonus:' || new.id::text,
              jsonb_build_array(jsonb_build_object('batch', v_batch, 'points', v_bonus)),
              new.survey_id, new.id, 'Thưởng lượt Tăng tốc');
    end if;
  end if;
  return new;
end;
$$;
create trigger boost_bonus after update of status on public.turns
  for each row execute function public.tg_boost_bonus();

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
        and public.fund_free_points(s.id) >= s.points_per_turn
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
  add column form_sync_error   text,
  -- Phần 6: 'relay' = người điền làm ngay trên Fillback, Fillback gửi hộ về Google Form;
  --         'link'  = mở form ngoài (Google Form có link điền sẵn/robot, hoặc nền tảng khác + dán mã)
  add column fill_mode         text not null default 'link' check (fill_mode in ('link', 'relay')),
  add column relay_form_id     text check (relay_form_id is null or relay_form_id ~ '^[A-Za-z0-9_-]{20,}$');
alter table public.surveys
  add constraint surveys_relay_needs_id check (fill_mode <> 'relay' or relay_form_id is not null);
-- Nhận link mọi nền tảng (MS Forms, Tally, Typeform…), không chỉ Google Form
alter table public.surveys drop constraint surveys_form_url_google;
alter table public.surveys
  add constraint surveys_form_url_https check (form_url is null or form_url ~* '^https://[^[:space:]]+$');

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
             'synced_at', s.form_synced_at,
             -- Câu bẫy để robot tự chấm (Phần 6). Form Ngắn sai 1 câu là loại, Vừa/Dài phải sai 2.
             'traps', coalesce((select x.traps from public.survey_traps x where x.survey_id = s.id), '[]'::jsonb),
             'trap_limit', case when coalesce(s.points_per_turn, 1) = 1 then 1 else 2 end)), '[]'::jsonb)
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
  p_secret text, p_survey_id uuid, p_code text, p_submitted_at timestamptz default null,
  p_graded boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_code    text := upper(regexp_replace(coalesce(p_code, ''), '\s', '', 'g'));
  v_old_sub text := current_setting('request.jwt.claim.sub', true);
  v_old_all text := current_setting('request.jwt.claims', true);
  v_t       public.turns%rowtype;
  v_poster  uuid;
  v_minutes integer;
  v_check   boolean;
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
  select s.poster_id, coalesce(s.approved_minutes, s.declared_minutes), s.has_attention_check
    into v_poster, v_minutes, v_check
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

    -- Robot hoặc điền trong app đã thấy câu trả lời: đánh dấu khớp mã
    update public.turns set matched_at = coalesce(matched_at, now())
     where id = v_t.id and status = 'pending_review';

    -- 2. Không có cờ thì thay chủ form duyệt. Form có câu kiểm tra sự tập trung mà robot chưa chấm
    --    (p_graded = false) thì để chủ form tự xem, không tự duyệt.
    if v_result is null then
      select t.* into v_t from public.turns t where t.id = v_t.id;
      if v_t.status = 'pending_review' and not v_t.flag_speed and not v_t.flag_over_daily
         and (p_graded or not coalesce(v_check, false)) then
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
           s.fill_mode, s.relay_form_id,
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
      select r.id, r.packs, r.turns, r.amount_vnd, r.transfer_code, r.status, r.created_at, r.submitted_at, r.paid_at,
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

-- Nhóm đã thấy tiền về tài khoản: duyệt đơn. Cấp điểm từ lượt mua vào quỹ form và cộng thêm số lượt cần.
create or replace function public.fn_admin_confirm_purchase(p_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_admin  uuid := public.fn__require_admin();
  v_row    public.purchase_requests%rowtype;
  s        public.surveys%rowtype;
  v_ppt    integer;
  v_points integer;
  v_ref    text;
  v_batch  uuid;
  v_hold   jsonb;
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

  select * into s from public.surveys where id = v_row.survey_id;
  v_ppt := coalesce(s.points_per_turn, s.expected_points, 1);
  v_points := v_row.turns * v_ppt;
  v_ref := 'payment:' || v_row.transfer_code;

  -- Khóa theo thứ tự chuẩn: bài → ví → lô
  perform 1 from public.surveys where id = v_row.survey_id for update;
  insert into public.wallets (user_id) values (v_row.user_id) on conflict (user_id) do nothing;
  perform 1 from public.wallets w where w.user_id = v_row.user_id for update;

  -- 1. Lô điểm từ lượt mua (12 tháng, mục 6.6)
  insert into public.point_batches (user_id, source, amount_original, remaining, is_locked, expires_at, source_ref)
  values (v_row.user_id, 'purchased', v_points, v_points, false, now() + interval '12 months', v_ref)
  returning id into v_batch;
  perform public.ledger_post(v_row.user_id, 'purchase', v_points, v_ref,
          jsonb_build_array(jsonb_build_object('batch', v_batch, 'points', v_points)), v_row.survey_id, null, null);

  -- 2. Form đã gửi duyệt hoặc đang chạy: cộng thêm số lượt cần và chuyển NGUYÊN lô vừa mua vào quỹ form
  --    (không lấy điểm khác của người mua).
  --    Form còn nháp: gói dùng để trả cho số lượt đã nhập, lô nằm trong ví và được dùng khi gửi duyệt.
  if s.status in ('pending_review', 'open', 'paused') then
    update public.surveys
       set turns_needed = least(500, coalesce(turns_needed, 0) + v_row.turns)
     where id = v_row.survey_id;
    update public.point_batches set remaining = 0 where id = v_batch;
    insert into public.fund_allocations (survey_id, contributor_id, batch_id, points_allocated, points_remaining, hold_reference)
    values (v_row.survey_id, v_row.user_id, v_batch, v_points, v_points, 'purchase:' || v_row.transfer_code);
    perform public.ledger_post(v_row.user_id, 'hold', -v_points, 'purchase:' || v_row.transfer_code,
            jsonb_build_array(jsonb_build_object('batch', v_batch, 'points', -v_points)), v_row.survey_id, null, null);
    v_hold := jsonb_build_object('held', v_points);
    if s.status in ('open', 'paused') then
      perform public.fn_refresh_survey_status(v_row.survey_id);
    end if;
  end if;

  update public.purchase_requests
     set status = 'paid', paid_at = now(), confirmed_by = v_admin, points_granted = v_points
   where id = p_id;

  insert into public.audit_log (actor_id, action, entity, entity_id, details)
  values (v_admin, 'confirm_purchase', 'purchase_requests', p_id,
          jsonb_build_object('packs', v_row.packs, 'turns', v_row.turns, 'amount_vnd', v_row.amount_vnd,
                             'points', v_points, 'hold', v_hold));

  return jsonb_build_object('id', p_id, 'status', 'paid', 'turns', v_row.turns, 'points', v_points, 'hold', v_hold);
end;
$$;

-- Lượt trả trước chưa cung cấp (điểm mua đã quay về ví và bị khóa): danh sách cần hoàn tiền
create or replace function public.fn_admin_list_refunds()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.fn__require_admin();
  return (
    select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at), '[]'::jsonb)
    from (
      select b.id as batch_id, b.remaining, b.created_at, p.email, r.transfer_code, s.title as survey_title,
             (b.remaining::numeric * r.amount_vnd / nullif(r.points_granted, 0))::integer as refund_vnd
      from public.point_batches b
      join public.profiles p on p.id = b.user_id
      left join public.purchase_requests r on 'payment:' || r.transfer_code = b.source_ref
      left join public.surveys s on s.id = r.survey_id
      where b.source = 'purchased' and b.is_locked and b.remaining > 0
    ) x
  );
end;
$$;

create or replace function public.fn_admin_mark_refunded(p_batch_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
  b       public.point_batches%rowtype;
begin
  select * into b from public.point_batches where id = p_batch_id for update;
  if not found or b.source <> 'purchased' or not b.is_locked or b.remaining <= 0 then
    raise exception 'INVALID_STATE: không có lượt chờ hoàn tiền' using errcode = 'PT002';
  end if;
  update public.point_batches set remaining = 0 where id = p_batch_id;
  perform public.ledger_post(b.user_id, 'refund_out', -b.remaining, 'refund:' || p_batch_id::text,
          jsonb_build_array(jsonb_build_object('batch', p_batch_id, 'points', -b.remaining)), null, null, null);
  insert into public.audit_log (actor_id, action, entity, entity_id, details)
  values (v_admin, 'mark_refunded', 'point_batches', p_batch_id, jsonb_build_object('points', b.remaining));
  return jsonb_build_object('batch_id', p_batch_id, 'refunded_points', b.remaining);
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
revoke all on function public.fn__pack_price() from public, anon, authenticated;
revoke all on function public.fn__pack_turns(integer) from public, anon, authenticated;
revoke all on function public.tg_lock_returned_purchase() from public, anon, authenticated;
revoke all on function public.tg_boost_bonus() from public, anon, authenticated;
revoke all on function public.fn__boost_left(uuid) from public, anon, authenticated;
revoke all on function public.fn_list_surveys_for_me() from public, anon, authenticated;
revoke all on function public.fn_create_purchase_request(uuid, integer, text) from public, anon, authenticated;
revoke all on function public.fn_admin_list_refunds() from public, anon, authenticated;
revoke all on function public.fn_admin_mark_refunded(uuid) from public, anon, authenticated;
revoke all on function public.fn_mark_purchase_submitted(uuid) from public, anon, authenticated;
revoke all on function public.fn_my_purchase_requests() from public, anon, authenticated;
revoke all on function public.fn_submit_feedback(text, integer, integer, text, uuid, text) from public, anon, authenticated;
revoke all on function public.fn__check_plugin_secret(text) from public, anon, authenticated;
revoke all on function public.fn__act_as(uuid) from public, anon, authenticated;
revoke all on function public.fn_connect_google_form(uuid, text, text, text, text, text, text) from public, anon, authenticated;
revoke all on function public.fn_plugin_targets(text, uuid) from public, anon, authenticated;
revoke all on function public.fn_plugin_submit(text, uuid, text, timestamptz, boolean) from public, anon, authenticated;
revoke all on function public.fn_plugin_mark_synced(text, uuid, text) from public, anon, authenticated;
revoke all on function public.fn_my_surveys() from public, anon, authenticated;
revoke all on function public.fn__require_admin() from public, anon, authenticated;
revoke all on function public.fn_admin_metrics() from public, anon, authenticated;
revoke all on function public.fn_admin_list_purchases() from public, anon, authenticated;
revoke all on function public.fn_admin_confirm_purchase(uuid) from public, anon, authenticated;
revoke all on function public.fn_admin_cancel_purchase(uuid) from public, anon, authenticated;
revoke all on function public.fn_admin_list_feedback(integer) from public, anon, authenticated;

grant execute on function public.fn_create_purchase_request(uuid, integer, text) to authenticated;
grant execute on function public.fn_list_surveys_for_me() to authenticated;
grant execute on function public.fn_admin_list_refunds() to authenticated;
grant execute on function public.fn_admin_mark_refunded(uuid) to authenticated;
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
grant execute on function public.fn_plugin_submit(text, uuid, text, timestamptz, boolean) to anon, authenticated;
grant execute on function public.fn_plugin_mark_synced(text, uuid, text) to anon, authenticated;

-- ============================================================================
-- Phần 6. Điền ngay trên Fillback, câu bẫy, từ chối lượt, tự duyệt sau 72 giờ
-- ============================================================================
-- Lượt bị Fillback tự từ chối vì sai câu kiểm tra sự tập trung
alter type public.decision_source add value if not exists 'auto_check';

-- Câu bẫy của form. Bảng riêng, không cấp quyền cho client: người điền không đọc được đáp án.
-- Mỗi phần tử: {"entry": "123456789", "title": "...", "kind": "one" | "many", "answers": ["..."]}
create table public.survey_traps (
  survey_id  uuid primary key references public.surveys (id) on delete cascade,
  traps      jsonb not null default '[]'::jsonb,
  updated_at timestamptz not null default now(),
  constraint survey_traps_shape check (jsonb_typeof(traps) = 'array' and jsonb_array_length(traps) <= 3)
);
alter table public.survey_traps enable row level security;
revoke all on public.survey_traps from public, anon, authenticated;

-- Người đăng chọn cách điền và câu bẫy (gọi sau fn_save_survey_draft, chỉ khi Nháp hoặc Trả về)
create or replace function public.fn_set_survey_fill(
  p_survey_id uuid, p_mode text, p_relay_form_id text default null, p_traps jsonb default '[]'::jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid   uuid := auth.uid();
  s       public.surveys%rowtype;
  v_traps jsonb := coalesce(p_traps, '[]'::jsonb);
  v_t     jsonb;
begin
  select * into s from public.surveys x where x.id = p_survey_id for update;
  if v_uid is null or not found or s.poster_id <> v_uid then
    raise exception 'NOT_OWNER: không tìm thấy bài' using errcode = 'PT003';
  end if;
  if s.status not in ('draft', 'returned') then
    raise exception 'INVALID_STATE: chỉ sửa được bài Nháp hoặc Trả về' using errcode = 'PT002';
  end if;
  if p_mode not in ('link', 'relay') then
    raise exception 'MISSING_FIELDS: cách điền không hợp lệ' using errcode = 'PT004';
  end if;
  if p_mode = 'relay' and (p_relay_form_id is null or p_relay_form_id !~ '^[A-Za-z0-9_-]{20,}$') then
    raise exception 'MISSING_FIELDS: thiếu mã Google Form' using errcode = 'PT004';
  end if;
  -- Câu bẫy chỉ dùng khi Fillback đọc được câu trả lời: điền trên Fillback hoặc robot đã kết nối
  if p_mode <> 'relay' and s.google_form_id is null then
    v_traps := '[]'::jsonb;
  end if;
  if jsonb_typeof(v_traps) <> 'array' or jsonb_array_length(v_traps) > 3 then
    raise exception 'MISSING_FIELDS: tối đa 3 câu kiểm tra' using errcode = 'PT004';
  end if;
  for v_t in select x from jsonb_array_elements(v_traps) x loop
    if coalesce(v_t ->> 'entry', '') !~ '^[0-9]{3,}$'
       or coalesce(v_t ->> 'kind', '') not in ('one', 'many')
       or jsonb_typeof(v_t -> 'answers') is distinct from 'array'
       or jsonb_array_length(v_t -> 'answers') = 0 then
      raise exception 'MISSING_FIELDS: câu kiểm tra cần có câu hỏi và đáp án đúng' using errcode = 'PT004';
    end if;
  end loop;

  update public.surveys
     set fill_mode = p_mode,
         relay_form_id = case when p_mode = 'relay' then p_relay_form_id else null end,
         has_attention_check = case when jsonb_array_length(v_traps) > 0 then true else has_attention_check end,
         allowed_reject_reasons = case
           when jsonb_array_length(v_traps) > 0 and not ('attention_check_failed' = any (allowed_reject_reasons))
           then allowed_reject_reasons || 'attention_check_failed'::public.reject_reason
           else allowed_reject_reasons end
   where id = s.id;

  if jsonb_array_length(v_traps) > 0 then
    insert into public.survey_traps (survey_id, traps) values (s.id, v_traps)
    on conflict (survey_id) do update set traps = excluded.traps, updated_at = now();
  else
    delete from public.survey_traps where survey_id = s.id;
  end if;
  return jsonb_build_object('fill_mode', p_mode, 'traps', jsonb_array_length(v_traps));
end;
$$;

-- Người đăng xem lại câu bẫy của form mình
create or replace function public.fn_get_survey_traps(p_survey_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.surveys s where s.id = p_survey_id and s.poster_id = auth.uid()) then
    raise exception 'NOT_OWNER: không tìm thấy bài' using errcode = 'PT003';
  end if;
  return coalesce((select t.traps from public.survey_traps t where t.survey_id = p_survey_id), '[]'::jsonb);
end;
$$;

-- Server lấy lượt của người điền (đã xác thực phiên) để hiện form và chấm câu bẫy
create or replace function public.fn_relay_context(p_secret text, p_survey_id uuid, p_user uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  s public.surveys%rowtype;
  t public.turns%rowtype;
begin
  perform public.fn__check_plugin_secret(p_secret);
  select * into s from public.surveys x where x.id = p_survey_id;
  if not found or s.fill_mode <> 'relay' then
    return jsonb_build_object('result', 'not_relay');
  end if;
  select * into t from public.turns x where x.survey_id = p_survey_id and x.filler_id = p_user;
  if not found then
    return jsonb_build_object('result', 'no_turn', 'relay_form_id', s.relay_form_id);
  end if;
  return jsonb_build_object(
    'result', 'ok', 'turn_id', t.id, 'code', t.code, 'status', t.status, 'hold_until', t.hold_until,
    'points', t.points, 'relay_form_id', s.relay_form_id,
    -- Form Ngắn (1 điểm): sai 1 câu là loại. Vừa/Dài: phải sai ít nhất 2 câu.
    'trap_limit', case when coalesce(s.points_per_turn, 1) = 1 then 1 else 2 end,
    'traps', coalesce((select x.traps from public.survey_traps x where x.survey_id = s.id), '[]'::jsonb));
end;
$$;

-- Server báo lượt sai câu kiểm tra: ghi nhận đã gửi rồi từ chối ngay (câu trả lời không gửi về form)
create or replace function public.fn_relay_trap_failed(p_secret text, p_survey_id uuid, p_code text, p_wrong integer)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_old_sub text := current_setting('request.jwt.claim.sub', true);
  v_old_all text := current_setting('request.jwt.claims', true);
  v_t       public.turns%rowtype;
  v_r       jsonb := '{}'::jsonb;
  v_result  text;
begin
  perform public.fn__check_plugin_secret(p_secret);
  select * into v_t from public.turns t
  where t.survey_id = p_survey_id and t.code = upper(coalesce(p_code, ''));
  if not found then
    return jsonb_build_object('result', 'not_found');
  end if;

  if v_t.status in ('filling', 'hold_expired') then
    perform public.fn__act_as(v_t.filler_id);
    v_r := public.fn_report_submitted(v_t.id);
    perform set_config('request.jwt.claim.sub', coalesce(v_old_sub, ''), true);
    perform set_config('request.jwt.claims', coalesce(v_old_all, ''), true);
  end if;

  select * into v_t from public.turns t where t.id = v_t.id for update;
  if v_t.status = 'pending_review' then
    update public.turns
       set status = 'rejected', reject_reason = 'attention_check_failed',
           reject_note = format('Sai %s câu kiểm tra sự tập trung', greatest(coalesce(p_wrong, 1), 1)),
           rejected_at = now(), decided_by = 'auto_check', decided_at = now()
     where id = v_t.id;
    perform public.fn_refresh_survey_status(p_survey_id);
    v_result := 'rejected';
  else
    v_result := v_t.status::text;
  end if;

  insert into public.plugin_events (survey_id, code, result, detail)
  values (p_survey_id, v_t.code, 'trap_' || v_result, v_r);
  return jsonb_build_object('result', v_result, 'turn_id', v_t.id);
end;
$$;

-- Người đăng từ chối lượt Chờ duyệt, chỉ với lý do đã khai báo khi đăng form
create or replace function public.fn_reject_turns(p_turn_ids uuid[], p_reason public.reject_reason, p_note text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid      uuid := auth.uid();
  v_ids      uuid[];
  v_rejected jsonb := '[]'::jsonb;
  v_skipped  jsonb := '[]'::jsonb;
  t          record;
  s          record;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'PT003';
  end if;
  if p_turn_ids is null or cardinality(p_turn_ids) = 0 or p_reason is null then
    raise exception 'MISSING_FIELDS: chọn lượt và lý do từ chối' using errcode = 'PT004';
  end if;
  select array_agg(distinct x) into v_ids from unnest(p_turn_ids) x where x is not null;

  select v_skipped || coalesce(jsonb_agg(jsonb_build_object('turn_id', x, 'reason', 'NOT_FOUND')), '[]'::jsonb)
    into v_skipped
  from unnest(v_ids) x where not exists (select 1 from public.turns tt where tt.id = x);

  -- Khóa theo thứ tự: surveys → turns
  perform 1 from public.surveys sv
  where sv.id in (select tt.survey_id from public.turns tt where tt.id = any (v_ids))
  order by sv.id for update;
  perform 1 from public.turns tt where tt.id = any (v_ids) order by tt.id for update;

  for t in
    select tt.id, tt.status, tt.survey_id, sv.poster_id, sv.allowed_reject_reasons
    from public.turns tt join public.surveys sv on sv.id = tt.survey_id
    where tt.id = any (v_ids) order by tt.id
  loop
    if t.poster_id <> v_uid then
      v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('turn_id', t.id, 'reason', 'NOT_OWNER'));
    elsif t.status <> 'pending_review' then
      v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('turn_id', t.id, 'reason', 'INVALID_STATE'));
    elsif not (p_reason = any (t.allowed_reject_reasons)) then
      v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('turn_id', t.id, 'reason', 'REASON_NOT_ALLOWED'));
    else
      update public.turns
         set status = 'rejected', reject_reason = p_reason, reject_note = nullif(left(trim(coalesce(p_note, '')), 300), ''),
             rejected_at = now(), decided_by = 'poster', decided_by_user = v_uid, decided_at = now()
       where id = t.id;
      v_rejected := v_rejected || to_jsonb(t.id);
    end if;
  end loop;

  for s in select distinct tt.survey_id from public.turns tt where tt.id = any (v_ids) loop
    perform public.fn_refresh_survey_status(s.survey_id);
  end loop;
  return jsonb_build_object('rejected', v_rejected, 'skipped', v_skipped);
end;
$$;

-- Người đăng xem các lượt đang chờ mình duyệt hoặc từ chối (không cần dán mã)
create or replace function public.fn_survey_pending_turns(p_survey_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.surveys s where s.id = p_survey_id and s.poster_id = auth.uid()) then
    raise exception 'NOT_OWNER: không tìm thấy bài' using errcode = 'PT003';
  end if;
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
             'turn_id', t.id, 'code', t.code, 'points', t.points, 'submitted_at', t.submitted_at,
             'elapsed_seconds', t.elapsed_seconds,
             'flags', (case when t.flag_speed then '["speed"]'::jsonb else '[]'::jsonb end)
                      || (case when t.flag_over_daily then '["over_daily"]'::jsonb else '[]'::jsonb end),
             'due_at', t.submitted_at + interval '72 hours')
           order by t.submitted_at), '[]'::jsonb)
    from public.turns t
    where t.survey_id = p_survey_id and t.status = 'pending_review'
  );
end;
$$;

-- Lượt Chờ duyệt quá 72 giờ mà chủ form chưa xem: tự duyệt (đúng lời hứa với người điền),
-- chỉ với lượt đã khớp mã và không bị gắn cờ.
-- Server gọi mỗi 5 phút cùng lần robot đồng bộ.
create or replace function public.fn_auto_accept_due(p_secret text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_old_sub text := current_setting('request.jwt.claim.sub', true);
  v_old_all text := current_setting('request.jwt.claims', true);
  v_n       integer := 0;
  v_r       jsonb;
  t         record;
begin
  perform public.fn__check_plugin_secret(p_secret);
  for t in
    select tt.id, sv.poster_id
    from public.turns tt join public.surveys sv on sv.id = tt.survey_id
    where tt.status = 'pending_review' and tt.submitted_at < now() - interval '72 hours'
      and sv.status in ('open', 'paused')
      -- Chỉ lượt đã khớp mã (người đăng dán mã, robot hoặc điền trong app thấy câu trả lời) và không bị gắn cờ.
      -- Lượt chỉ bấm "Tôi đã gửi" mà không có câu trả lời thì không bao giờ tự được xu.
      and tt.matched_at is not null and not tt.flag_speed and not tt.flag_over_daily
    order by tt.submitted_at
    limit 200
  loop
    begin
      perform public.fn__act_as(t.poster_id);
      v_r := public.fn_accept_turns(array[t.id]);
      if jsonb_array_length(v_r -> 'accepted') > 0 then
        update public.turns set decided_by = 'auto_72h', decided_by_user = null where id = t.id;
        v_n := v_n + 1;
      end if;
    exception when others then
      null;
    end;
  end loop;
  perform set_config('request.jwt.claim.sub', coalesce(v_old_sub, ''), true);
  perform set_config('request.jwt.claims', coalesce(v_old_all, ''), true);
  return jsonb_build_object('accepted', v_n);
end;
$$;

-- Người mới: 10 xu khởi đầu dùng được ngay khi tạo tài khoản, không khóa (ứng dụng mới ra mắt, ai cũng là
-- người mới thì chưa có form để điền). Hạn 30 ngày từ lúc nhận. Hàm cấp xu cũ vẫn tạo lô khóa, trigger này mở luôn.
create or replace function public.tg_starter_unlocked()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.source = 'starter' and new.is_locked then
    new.is_locked := false;
    new.expires_at := now() + interval '30 days';
  end if;
  return new;
end;
$$;
create trigger starter_unlocked before insert on public.point_batches
  for each row execute function public.tg_starter_unlocked();

-- Tài khoản đã có trước bản này: mở luôn 10 xu đang khóa
update public.point_batches
   set is_locked = false, expires_at = now() + interval '30 days'
 where source = 'starter' and is_locked;

create or replace function public.fn_submit_survey(p_survey_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid       uuid := auth.uid();
  s           public.surveys%rowtype;
  v_q         jsonb;
  v_n_q       integer;
  v_bad       text;
  v_limit     integer;
  v_active    integer;
  v_points    integer;
  v_needed    integer;
  v_available integer;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'PT003';
  end if;

  if not exists (select 1 from public.profiles p where p.id = v_uid and p.onboarded_at is not null) then
    raise exception 'PROFILE_INCOMPLETE: cần hoàn tất hồ sơ trước khi gửi duyệt' using errcode = 'PT006';
  end if;

  -- Khóa mọi bài của người gọi theo id (mục 0.1) để 2 lần gửi song song không vượt giới hạn số bài
  perform 1 from public.surveys x where x.poster_id = v_uid order by x.id for update;

  select * into s from public.surveys x where x.id = p_survey_id;
  if not found or s.poster_id <> v_uid then
    raise exception 'NOT_OWNER: không tìm thấy bài' using errcode = 'PT003';
  end if;

  if s.status not in ('draft', 'returned') then
    raise exception 'INVALID_STATE: bài đang ở trạng thái %', s.status using errcode = 'PT002';
  end if;

  -- Trường bắt buộc
  if s.form_url is null
     or s.title is null or length(trim(s.title)) = 0
     or s.declared_minutes is null or s.turns_needed is null or s.deadline is null then
    raise exception 'MISSING_FIELDS: thiếu link form, tiêu đề, thời lượng, số lượt hoặc hạn chót'
      using errcode = 'PT004';
  end if;
  -- Điền trên Fillback cần mã form. Mở form ngoài (Google Form không điền trong app được, MS Forms, Tally…):
  -- có link điền sẵn thì mã tự điền, không có thì người điền dán mã vào câu "Mã Fillback".
  if s.fill_mode = 'relay' and s.relay_form_id is null then
    raise exception 'MISSING_FIELDS: chưa đọc được Google Form để điền trên Fillback' using errcode = 'PT004';
  end if;

  if s.deadline <= now() then
    raise exception 'MISSING_FIELDS: hạn chót phải sau thời điểm hiện tại' using errcode = 'PT004';
  end if;

  if not s.ack_72h_rule then
    raise exception 'MISSING_FIELDS: cần xác nhận đã hiểu quy tắc 72 giờ' using errcode = 'PT004';
  end if;

  -- Câu sàng lọc không bắt buộc, tối đa 2 câu; mỗi câu có id, nội dung và pass_answer kiểu true/false
  v_n_q := jsonb_array_length(coalesce(s.screening_questions, '[]'::jsonb));
  if v_n_q > 2 then
    raise exception 'MISSING_FIELDS: tối đa 2 câu sàng lọc' using errcode = 'PT004';
  end if;
  for v_q in select q from jsonb_array_elements(s.screening_questions) q loop
    if jsonb_typeof(v_q) <> 'object'
       or coalesce(length(trim(v_q ->> 'id')), 0) = 0
       or coalesce(length(trim(v_q ->> 'text')), 0) = 0
       or jsonb_typeof(v_q -> 'pass_answer') is distinct from 'boolean' then
      raise exception 'MISSING_FIELDS: câu sàng lọc phải có id, nội dung và đáp án đạt' using errcode = 'PT004';
    end if;
  end loop;
  if (select count(distinct q ->> 'id') from jsonb_array_elements(s.screening_questions) q) <> v_n_q then
    raise exception 'MISSING_FIELDS: id câu sàng lọc bị trùng' using errcode = 'PT004';
  end if;

  -- Tiêu chí đối tượng: chỉ 3 khóa, dạng mảng, mã phải có trong danh mục
  if exists (select 1 from jsonb_each(s.target_criteria) e
             where e.key not in ('schools', 'years', 'major_groups')
                or jsonb_typeof(e.value) <> 'array') then
    raise exception 'MISSING_FIELDS: tiêu chí đối tượng chỉ gồm schools, years, major_groups dạng mảng'
      using errcode = 'PT004';
  end if;

  select string_agg(v, ', ') into v_bad
  from jsonb_array_elements_text(coalesce(s.target_criteria -> 'schools', '[]'::jsonb)) v
  where not exists (select 1 from public.schools c where c.code = v and c.is_active);
  if v_bad is not null then
    raise exception 'MISSING_FIELDS: mã trường không có trong danh mục: %', v_bad using errcode = 'PT004';
  end if;

  select string_agg(v, ', ') into v_bad
  from jsonb_array_elements_text(coalesce(s.target_criteria -> 'major_groups', '[]'::jsonb)) v
  where not exists (select 1 from public.major_groups c where c.code = v and c.is_active);
  if v_bad is not null then
    raise exception 'MISSING_FIELDS: mã nhóm ngành không có trong danh mục: %', v_bad using errcode = 'PT004';
  end if;

  select string_agg(y::text, ', ') into v_bad
  from jsonb_array_elements(coalesce(s.target_criteria -> 'years', '[]'::jsonb)) y
  where y::text !~ '^[1-5]$';
  if v_bad is not null then
    raise exception 'MISSING_FIELDS: năm học phải từ 1 đến 5: %', v_bad using errcode = 'PT004';
  end if;

  -- Giới hạn số bài đang chờ duyệt, đang mở hoặc tạm dừng: 1, có Gói Tăng tốc thì 3
  v_limit := case when public.has_active_boost(v_uid) then 3 else 1 end;
  select count(*) into v_active
  from public.surveys x
  where x.poster_id = v_uid and x.status in ('pending_review', 'open', 'paused');
  if v_active >= v_limit then
    raise exception 'OPEN_LIMIT_REACHED: đang có % bài chờ duyệt, đang mở hoặc tạm dừng', v_active
      using errcode = 'PT005';
  end if;

  -- Số điểm cần giữ trước
  v_points := coalesce(s.points_per_turn, s.expected_points);
  v_needed := s.turns_needed * v_points;
  v_available := public.wallet_available(v_uid);

  if v_available < v_needed then
    if s.status = 'returned' then
      update public.surveys set status = 'draft' where id = s.id;
    end if;
    return jsonb_build_object('result', 'insufficient_points', 'needed', v_needed,
                              'available', v_available, 'shortfall', v_needed - v_available);
  end if;

  update public.surveys set status = 'pending_review', submitted_at = now() where id = s.id;
  return jsonb_build_object('result', 'pending_review', 'needed', v_needed, 'available', v_available);
end;
$$;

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
    'has_slot', s.status = 'open' and public.fund_free_points(s.id) >= s.points_per_turn);
end;
$$;

revoke all on function public.tg_starter_unlocked() from public, anon, authenticated;
revoke all on function public.fn_set_survey_fill(uuid, text, text, jsonb) from public, anon, authenticated;
revoke all on function public.fn_get_survey_traps(uuid) from public, anon, authenticated;
revoke all on function public.fn_relay_context(text, uuid, uuid) from public, anon, authenticated;
revoke all on function public.fn_relay_trap_failed(text, uuid, text, integer) from public, anon, authenticated;
revoke all on function public.fn_reject_turns(uuid[], public.reject_reason, text) from public, anon, authenticated;
revoke all on function public.fn_auto_accept_due(text) from public, anon, authenticated;
revoke all on function public.fn_survey_pending_turns(uuid) from public, anon, authenticated;
grant execute on function public.fn_survey_pending_turns(uuid) to authenticated;
grant execute on function public.fn_set_survey_fill(uuid, text, text, jsonb) to authenticated;
grant execute on function public.fn_get_survey_traps(uuid) to authenticated;
grant execute on function public.fn_reject_turns(uuid[], public.reject_reason, text) to authenticated;
-- Server Next.js gọi bằng khóa anon, bảo vệ bằng mã bí mật PLUGIN_SECRET
grant execute on function public.fn_relay_context(text, uuid, uuid) to anon, authenticated;
grant execute on function public.fn_relay_trap_failed(text, uuid, text, integer) to anon, authenticated;
grant execute on function public.fn_auto_accept_due(text) to anon, authenticated;
