-- Batch NT1 · 11/12/2026 · Ghim Fillback ra màn hình chính (PWA), thông báo đẩy (Web Push), tin gộp 08:00 và 20:00,
-- tin form đủ lượt, banner điền lại.
--
-- Mục lục
--   Phần 1. Fillback dạng app: bảng pwa_seen, fn_pwa_seen (đếm người mở từ biểu tượng màn hình chính).
--   Phần 2. Thông báo đẩy: bảng push_subscriptions, push_outbox; cấu hình app_settings; trigger tg_notifications_push;
--           fn_push_subscribe, fn_push_unsubscribe, fn_push_status, fn_push_test, fn_push_clicked (người dùng);
--           fn_push_claim, fn_push_report (route /api/push/dispatch, cần mã bí mật plugin);
--           fn__push_kick + lịch pg_cron 'fillback-push' mỗi 2 phút.
--   Phần 3. Loại thông báo mới 'digest', 'survey_full' (notifications_kind_check).
--   Phần 4. Trigger surveys_full_notify: form đóng vì đủ lượt thì báo người đăng (không tính form seed, test).
--   Phần 5. fn__reciprocity_available: form của người từng điền cho mình mà mình điền được (dùng chung).
--   Phần 6. Tin gộp: bảng digest_log, fn__run_digest(p_now), lịch pg_cron 'fillback-digest' đầu mỗi giờ.
--   Phần 7. fn_home_banner cho banner điền lại.
--   Phần 8. fn_admin_push_stats cho trang quản trị.
--
-- File này CHỈ là migration: không có begin/rollback hay phần test (test ở supabase/manual-tests/nt1_push_digest_test.sql,
-- chạy ở tab khác của SQL Editor). Chạy lại nhiều lần không lỗi.
-- Không ghi sổ xu, không đổi trạng thái lượt hay form.


-- ============================================================================
-- Phần 1. Fillback dạng app: ai đã mở Fillback từ biểu tượng màn hình chính (để làm báo cáo)
-- ============================================================================
create table if not exists public.pwa_seen (
  user_id       uuid primary key references public.profiles (id) on delete cascade,
  platform      text check (platform in ('android_chrome', 'ios_safari', 'ios_other', 'in_app', 'desktop', 'other')),
  first_seen_at timestamptz not null default now(),
  last_seen_at  timestamptz not null default now()
);
alter table public.pwa_seen enable row level security;
revoke all on public.pwa_seen from public, anon, authenticated;

-- Client gọi tối đa 1 lần mỗi ngày khi đang chạy dạng app (lib/pwa.ts isStandalone).
create or replace function public.fn_pwa_seen(p_platform text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_pf  text := case when p_platform in ('android_chrome', 'ios_safari', 'ios_other', 'in_app', 'desktop', 'other')
                     then p_platform else 'other' end;
begin
  if v_uid is null or not exists (select 1 from public.profiles p where p.id = v_uid) then
    return;
  end if;
  insert into public.pwa_seen (user_id, platform) values (v_uid, v_pf)
  on conflict (user_id) do update set platform = excluded.platform, last_seen_at = now();
end;
$$;


-- ============================================================================
-- Phần 2. Thông báo đẩy (Web Push): thiết bị, hàng đợi, cấu hình
-- ============================================================================
create extension if not exists pg_net;

-- Mỗi dòng là một trình duyệt hoặc app trên một thiết bị. Client không đọc hay ghi trực tiếp, chỉ qua hàm.
create table if not exists public.push_subscriptions (
  id              bigint generated always as identity primary key,
  user_id         uuid not null references public.profiles (id) on delete cascade,
  endpoint        text not null unique check (endpoint ~ '^https://' and char_length(endpoint) <= 1000),
  p256dh          text not null check (char_length(p256dh) between 1 and 200),
  auth            text not null check (char_length(auth) between 1 and 100),
  platform        text,
  user_agent      text check (user_agent is null or char_length(user_agent) <= 300),
  created_at      timestamptz not null default now(),
  last_success_at timestamptz,
  fail_count      integer not null default 0,
  disabled_at     timestamptz
);
create index if not exists push_subscriptions_user_active on public.push_subscriptions (user_id) where disabled_at is null;
alter table public.push_subscriptions enable row level security;
revoke all on public.push_subscriptions from public, anon, authenticated;

-- Hàng đợi: mỗi thông báo x mỗi thiết bị đang bật là một dòng. Route /api/push/dispatch nhận dòng đến hạn và gửi.
create table if not exists public.push_outbox (
  id               bigint generated always as identity primary key,
  user_id          uuid not null references public.profiles (id) on delete cascade,
  subscription_id  bigint not null references public.push_subscriptions (id) on delete cascade,
  notification_id  bigint references public.notifications (id) on delete set null,
  kind             text not null,
  title            text not null check (char_length(title) between 1 and 200),
  body             text not null default '' check (char_length(body) <= 1000),
  url              text check (url is null or url ~ '^/[A-Za-z0-9/_?=&-]*$'),
  tag              text check (tag is null or char_length(tag) <= 100),
  status           text not null default 'queued' check (status in ('queued', 'sending', 'sent', 'failed', 'skipped')),
  not_before       timestamptz not null default now(),
  attempts         integer not null default 0,
  claimed_at       timestamptz,
  sent_at          timestamptz,
  clicked_at       timestamptz,
  last_status_code integer,
  last_error       text,
  created_at       timestamptz not null default now(),
  unique (notification_id, subscription_id)
);
create index if not exists push_outbox_due on public.push_outbox (status, not_before);
create index if not exists push_outbox_user_created on public.push_outbox (user_id, created_at desc);
alter table public.push_outbox enable row level security;
revoke all on public.push_outbox from public, anon, authenticated;

-- Cấu hình (không ghi đè giá trị Hạo đã đổi):
--   push_kinds           loại thông báo được đẩy ra điện thoại, cách nhau dấu phẩy
--   push_daily_cap       tối đa bao nhiêu thông báo đẩy mỗi người mỗi ngày (giờ VN, không tính tin gửi thử)
--   push_quiet_hours_vn  giờ yên lặng "22-7": tin không phải tin gộp tới trong khoảng này thì chờ tới 07:00
--   push_dispatch_url    địa chỉ route gửi; đặt '' để tạm ngưng gửi (hàng đợi vẫn giữ)
--   digest_hours_vn      giờ gửi tin gộp (Phần 3)
insert into public.app_settings (name, value) values
  ('push_kinds', 'digest,survey_full'),
  ('push_daily_cap', '4'),
  ('push_quiet_hours_vn', '22-7'),
  ('push_dispatch_url', 'https://fillback.io.vn/api/push/dispatch'),
  ('digest_hours_vn', '8,20')
on conflict (name) do nothing;

-- Giờ được gửi sớm nhất. Tin gộp gửi ngay (đã chọn giờ 08:00 hoặc 20:00). Loại khác rơi vào giờ yên lặng thì chờ
-- tới giờ kết thúc (07:00 giờ VN) gần nhất.
create or replace function public.fn__push_not_before(p_kind text, p_now timestamptz)
returns timestamptz language plpgsql stable security definer set search_path = '' as $$
declare
  v_cfg   text;
  v_from  integer;
  v_to    integer;
  v_local timestamp := p_now at time zone 'Asia/Ho_Chi_Minh';
  v_h     integer := extract(hour from (p_now at time zone 'Asia/Ho_Chi_Minh'))::integer;
  v_quiet boolean;
begin
  if p_kind = 'digest' then
    return p_now;
  end if;
  select value into v_cfg from public.app_settings where name = 'push_quiet_hours_vn';
  if coalesce(v_cfg, '') !~ '^\s*\d{1,2}\s*-\s*\d{1,2}\s*$' then
    return p_now;
  end if;
  v_from := split_part(regexp_replace(v_cfg, '\s', '', 'g'), '-', 1)::integer;
  v_to   := split_part(regexp_replace(v_cfg, '\s', '', 'g'), '-', 2)::integer;
  if v_from = v_to or v_from > 23 or v_to > 23 then
    return p_now;
  end if;
  v_quiet := case when v_from > v_to then (v_h >= v_from or v_h < v_to)   -- qua nửa đêm, ví dụ 22-7
                  else (v_h >= v_from and v_h < v_to) end;
  if not v_quiet then
    return p_now;
  end if;
  -- Giờ kết thúc của hôm nay nếu còn ở phía trước, không thì của ngày mai
  if v_h < v_to then
    return (date_trunc('day', v_local) + make_interval(hours => v_to)) at time zone 'Asia/Ho_Chi_Minh';
  end if;
  return (date_trunc('day', v_local) + interval '1 day' + make_interval(hours => v_to)) at time zone 'Asia/Ho_Chi_Minh';
end;
$$;

-- Trigger: thông báo trong app thuộc loại push_kinds thì xếp một tin đẩy cho mỗi thiết bị đang bật.
-- Lỗi ở đây chỉ ghi cảnh báo, không làm hỏng việc tạo thông báo.
create or replace function public.tg_notifications_push()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_kinds  text;
  v_cap    integer;
  v_used   integer;
  v_capped boolean;
  v_nb     timestamptz;
  v_day    date := (now() at time zone 'Asia/Ho_Chi_Minh')::date;
begin
  begin
    select value into v_kinds from public.app_settings where name = 'push_kinds';
    if not (new.kind = any (string_to_array(regexp_replace(coalesce(v_kinds, ''), '\s', '', 'g'), ','))) then
      return null;
    end if;
    if not exists (select 1 from public.push_subscriptions s where s.user_id = new.user_id and s.disabled_at is null) then
      return null;
    end if;

    select case when value ~ '^\s*\d+\s*$' then btrim(value)::integer end into v_cap
      from public.app_settings where name = 'push_daily_cap';
    -- Đếm số THÔNG BÁO (không phải số thiết bị) đã xếp hôm nay, bỏ tin gửi thử và tin đã bị bỏ qua
    select count(distinct o.notification_id) into v_used
      from public.push_outbox o
     where o.user_id = new.user_id
       and o.notification_id is not null
       and o.status <> 'skipped'
       and (o.created_at at time zone 'Asia/Ho_Chi_Minh')::date = v_day;
    v_capped := v_cap is not null and v_used >= v_cap;
    v_nb := public.fn__push_not_before(new.kind, now());

    insert into public.push_outbox (user_id, subscription_id, notification_id, kind, title, body, url, tag,
                                    status, not_before, last_error)
    select new.user_id, s.id, new.id, new.kind, new.title, left(new.body, 1000), new.link,
           case when new.kind = 'digest' then 'fillback-digest' else 'fillback-' || new.id end,
           case when v_capped then 'skipped' else 'queued' end,
           v_nb,
           case when v_capped then 'daily_cap' end
      from public.push_subscriptions s
     where s.user_id = new.user_id and s.disabled_at is null
    on conflict (notification_id, subscription_id) do nothing;
  exception when others then
    raise warning 'tg_notifications_push: %', sqlerrm;
  end;
  return null;
end;
$$;

drop trigger if exists tg_notifications_push on public.notifications;
create trigger tg_notifications_push
  after insert on public.notifications
  for each row execute function public.tg_notifications_push();

-- Gọi route gửi khi có tin đến hạn (hoặc tin kẹt ở "sending" quá 10 phút). Trả 'idle' khi không có gì,
-- 'no_url' khi chưa đặt push_dispatch_url, 'no_secret' khi chưa có app_secrets 'plugin', 'kicked' khi đã gọi.
-- Không bao giờ ghi mã bí mật ra log hay kết quả.
create or replace function public.fn__push_kick()
returns text language plpgsql security definer set search_path = '' as $$
declare
  v_url    text;
  v_secret text;
begin
  if not exists (
    select 1 from public.push_outbox o
     where (o.status = 'queued' and o.not_before <= now())
        or (o.status = 'sending' and o.claimed_at < now() - interval '10 minutes')) then
    return 'idle';
  end if;
  select btrim(value) into v_url from public.app_settings where name = 'push_dispatch_url';
  if coalesce(v_url, '') !~ '^https://' then
    return 'no_url';
  end if;
  select value into v_secret from public.app_secrets where name = 'plugin';
  if coalesce(v_secret, '') = '' then
    return 'no_secret';
  end if;
  begin
    perform net.http_post(
      url := v_url,
      body := '{}'::jsonb,
      headers := jsonb_build_object('Authorization', 'Bearer ' || v_secret, 'Content-Type', 'application/json'),
      timeout_milliseconds := 60000);
  exception when others then
    raise warning 'fn__push_kick: gọi route gửi lỗi (%)', sqlstate;
    return 'error';
  end;
  return 'kicked';
end;
$$;

-- Kiểm tra mã bí mật cho route gửi. Hàm cũ báo mã PT003 (PostgREST đọc thành lỗi 502), nên đổi sang FB003.
create or replace function public.fn__push_check_secret(p_secret text)
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  begin
    perform public.fn__check_plugin_secret(p_secret);
  exception when sqlstate 'PT003' then
    raise exception 'NOT_OWNER: sai mã bí mật' using errcode = 'FB003';
  end;
end;
$$;

-- Route gửi nhận việc: dòng đến hạn, chuyển sang "sending", tăng attempts. Dòng kẹt ở "sending" quá 10 phút được
-- nhận lại; dòng đã thử đủ 3 lần thì chuyển "failed". Dòng của thiết bị đã tắt thì bỏ qua.
create or replace function public.fn_push_claim(p_secret text, p_limit integer default 200)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_limit integer := greatest(1, least(coalesce(p_limit, 200), 500));
  v_out   jsonb;
begin
  perform public.fn__push_check_secret(p_secret);

  update public.push_outbox o
     set status = 'failed', last_error = coalesce(o.last_error, 'max_attempts')
   where o.attempts >= 3
     and ((o.status = 'queued' and o.not_before <= now())
       or (o.status = 'sending' and o.claimed_at < now() - interval '10 minutes'));

  update public.push_outbox o
     set status = 'skipped', last_error = 'device_disabled'
    from public.push_subscriptions s
   where s.id = o.subscription_id and s.disabled_at is not null
     and o.status in ('queued', 'sending')
     and (o.status = 'queued' or o.claimed_at < now() - interval '10 minutes');

  with c as (
    select o.id
      from public.push_outbox o
      join public.push_subscriptions s on s.id = o.subscription_id and s.disabled_at is null
     where (o.status = 'queued' and o.not_before <= now())
        or (o.status = 'sending' and o.claimed_at < now() - interval '10 minutes')
     order by o.not_before, o.id
     limit v_limit
       for update of o skip locked
  ), u as (
    update public.push_outbox o
       set status = 'sending', attempts = o.attempts + 1, claimed_at = now()
      from c
     where o.id = c.id
    returning o.id, o.subscription_id, o.title, o.body, o.url, o.tag
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', u.id, 'endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth,
           'title', u.title, 'body', u.body, 'url', u.url, 'tag', u.tag) order by u.id), '[]'::jsonb)
    into v_out
    from u join public.push_subscriptions s on s.id = u.subscription_id;
  return v_out;
end;
$$;

-- Route gửi báo kết quả: [{id, ok, status_code, error}].
--   ok           -> sent; thiết bị ghi lần gửi được, xóa đếm lỗi
--   404 hoặc 410 -> trình duyệt đã hủy đăng ký: failed, tắt thiết bị, bỏ các tin còn chờ của thiết bị đó
--   lỗi khác     -> chờ thử lại sau (5 phút x số lần thử); đã thử 3 lần thì failed. Thiết bị lỗi 5 lần liền thì tắt.
create or replace function public.fn_push_report(p_secret text, p_results jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  r        jsonb;
  o        public.push_outbox%rowtype;
  v_id     bigint;
  v_code   integer;
  v_err    text;
  v_sent   integer := 0;
  v_retry  integer := 0;
  v_failed integer := 0;
  v_off    integer := 0;
  v_fails  integer;
begin
  perform public.fn__push_check_secret(p_secret);
  if jsonb_typeof(p_results) is distinct from 'array' then
    return jsonb_build_object('sent', 0, 'retry', 0, 'failed', 0, 'disabled', 0);
  end if;

  for r in select value from jsonb_array_elements(p_results) loop
    v_id := case when (r ->> 'id') ~ '^\d+$' then (r ->> 'id')::bigint end;
    continue when v_id is null;
    select * into o from public.push_outbox where id = v_id and status = 'sending' for update;
    continue when not found;
    v_code := case when (r ->> 'status_code') ~ '^\d{1,3}$' then (r ->> 'status_code')::integer end;
    v_err  := left(r ->> 'error', 300);

    if (r -> 'ok') = 'true'::jsonb then
      update public.push_outbox
         set status = 'sent', sent_at = now(), last_status_code = v_code, last_error = null
       where id = o.id;
      update public.push_subscriptions set last_success_at = now(), fail_count = 0 where id = o.subscription_id;
      v_sent := v_sent + 1;
    elsif v_code in (404, 410) then
      update public.push_outbox
         set status = 'failed', last_status_code = v_code, last_error = coalesce(v_err, 'gone')
       where id = o.id;
      update public.push_subscriptions set disabled_at = coalesce(disabled_at, now()) where id = o.subscription_id;
      update public.push_outbox set status = 'skipped', last_error = 'device_gone'
       where subscription_id = o.subscription_id and status = 'queued';
      v_failed := v_failed + 1;
      v_off := v_off + 1;
    else
      update public.push_outbox
         set status = case when o.attempts >= 3 then 'failed' else 'queued' end,
             not_before = now() + make_interval(mins => 5 * greatest(o.attempts, 1)),
             last_status_code = v_code, last_error = coalesce(v_err, 'error')
       where id = o.id;
      if o.attempts >= 3 then v_failed := v_failed + 1; else v_retry := v_retry + 1; end if;
      update public.push_subscriptions set fail_count = fail_count + 1
       where id = o.subscription_id
      returning fail_count into v_fails;
      if v_fails >= 5 then
        update public.push_subscriptions set disabled_at = coalesce(disabled_at, now()) where id = o.subscription_id;
        update public.push_outbox set status = 'skipped', last_error = 'device_disabled'
         where subscription_id = o.subscription_id and status = 'queued';
        v_off := v_off + 1;
      end if;
    end if;
  end loop;
  return jsonb_build_object('sent', v_sent, 'retry', v_retry, 'failed', v_failed, 'disabled', v_off);
end;
$$;

-- Bật thông báo trên thiết bị này. Endpoint đã thuộc người khác (đổi tài khoản trên cùng máy) thì chuyển sang
-- người đang đăng nhập và bỏ các tin còn chờ của người cũ. Mỗi người tối đa 5 thiết bị đang bật: tắt thiết bị cũ nhất.
create or replace function public.fn_push_subscribe(
  p_endpoint text, p_p256dh text, p_auth text, p_platform text, p_user_agent text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_id  bigint;
  v_n   integer;
begin
  if v_uid is null or not exists (select 1 from public.profiles p where p.id = v_uid) then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;
  if p_endpoint is null or p_endpoint !~ '^https://\S+$' or char_length(p_endpoint) > 1000
     or coalesce(p_p256dh, '') !~ '^[A-Za-z0-9_=+/-]{1,200}$'
     or coalesce(p_auth, '') !~ '^[A-Za-z0-9_=+/-]{1,100}$' then
    raise exception 'MISSING_FIELD: đăng ký thông báo không hợp lệ' using errcode = 'FB004';
  end if;

  insert into public.push_subscriptions (user_id, endpoint, p256dh, auth, platform, user_agent)
  values (v_uid, p_endpoint, p_p256dh, p_auth, left(p_platform, 30), left(p_user_agent, 300))
  on conflict (endpoint) do update
     set user_id = excluded.user_id, p256dh = excluded.p256dh, auth = excluded.auth,
         platform = excluded.platform, user_agent = excluded.user_agent,
         disabled_at = null, fail_count = 0
  returning id into v_id;

  -- Tin của người dùng trước trên cùng thiết bị không được gửi cho người mới
  update public.push_outbox set status = 'skipped', last_error = 'owner_changed'
   where subscription_id = v_id and user_id <> v_uid and status in ('queued', 'sending');

  update public.push_subscriptions set disabled_at = now()
   where id in (
     select s.id from public.push_subscriptions s
      where s.user_id = v_uid and s.disabled_at is null
      order by (s.id = v_id) desc, s.created_at desc, s.id desc
     offset 5);

  select count(*) into v_n from public.push_subscriptions where user_id = v_uid and disabled_at is null;
  return jsonb_build_object('ok', true, 'active_devices', v_n);
end;
$$;

-- Tắt thông báo trên thiết bị này
create or replace function public.fn_push_unsubscribe(p_endpoint text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_id  bigint;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;
  update public.push_subscriptions set disabled_at = coalesce(disabled_at, now())
   where endpoint = p_endpoint and user_id = v_uid
  returning id into v_id;
  if v_id is null then
    return false;
  end if;
  update public.push_outbox set status = 'skipped', last_error = 'device_off'
   where subscription_id = v_id and status = 'queued';
  return true;
end;
$$;

-- Tình trạng thông báo của tôi: số thiết bị đang bật, lần gửi được gần nhất, giờ tin gộp. Không trả endpoint hay khóa.
create or replace function public.fn_push_status()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;
  return jsonb_build_object(
    'active_devices', (select count(*) from public.push_subscriptions where user_id = v_uid and disabled_at is null),
    'last_success_at', (select max(last_success_at) from public.push_subscriptions where user_id = v_uid),
    'digest_hours_vn', (select value from public.app_settings where name = 'digest_hours_vn'));
end;
$$;

-- Gửi thử tới mọi thiết bị đang bật của tôi. Tối đa 3 lần mỗi giờ (FB032). Không tính vào giới hạn mỗi ngày.
create or replace function public.fn_push_test()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid  uuid := auth.uid();
  v_n    integer;
  v_kick text;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;
  -- Mỗi lần gửi thử tạo nhiều dòng (một dòng mỗi thiết bị) cùng created_at, nên đếm theo created_at
  if (select count(distinct o.created_at) from public.push_outbox o
       where o.user_id = v_uid and o.kind = 'test' and o.created_at > now() - interval '1 hour') >= 3 then
    raise exception 'RATE_LIMIT: gửi thử quá 3 lần trong 1 giờ' using errcode = 'FB032';
  end if;

  insert into public.push_outbox (user_id, subscription_id, kind, title, body, url, tag)
  select v_uid, s.id, 'test', 'Thông báo đã bật',
         'Từ giờ Fillback báo bạn lúc 8:00 và 20:00 khi có việc cần làm.', '/notifications', 'fillback-test'
    from public.push_subscriptions s
   where s.user_id = v_uid and s.disabled_at is null;
  get diagnostics v_n = row_count;
  if v_n = 0 then
    raise exception 'MISSING_FIELD: thiết bị chưa bật thông báo' using errcode = 'FB004';
  end if;

  v_kick := public.fn__push_kick();
  return jsonb_build_object('queued', v_n, 'kick', v_kick);
end;
$$;

-- Người dùng bấm vào thông báo đẩy (URL có src=push&o=<id>): ghi lần bấm đầu tiên, đánh dấu thông báo trong app đã đọc.
create or replace function public.fn_push_clicked(p_outbox_id bigint)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_nid bigint;
begin
  if v_uid is null or p_outbox_id is null then
    return;
  end if;
  update public.push_outbox set clicked_at = coalesce(clicked_at, now())
   where id = p_outbox_id and user_id = v_uid
  returning notification_id into v_nid;
  if v_nid is not null then
    update public.notifications set read_at = coalesce(read_at, now()) where id = v_nid and user_id = v_uid;
  end if;
end;
$$;

-- Lịch pg_cron: mỗi 2 phút gọi route gửi nếu có tin đến hạn. Job đã có thì gỡ rồi tạo lại.
do $$
begin
  if exists (select 1 from cron.job where jobname = 'fillback-push') then
    perform cron.unschedule('fillback-push');
  end if;
  perform cron.schedule('fillback-push', '*/2 * * * *', 'select public.fn__push_kick()');
end;
$$;

-- ============================================================================
-- Phần 3. Loại thông báo mới: digest (tin gộp 08:00 và 20:00), survey_full (form đủ lượt)
-- ============================================================================
-- Danh sách mới nhất trước batch này ở 20261212090000_gh2_extend_review.sql. Gỡ ràng buộc cũ theo tên tìm trong
-- pg_constraint (giống GH2) rồi tạo lại với đủ danh sách.
do $$
declare
  r record;
begin
  for r in
    select c.conname
    from pg_catalog.pg_constraint c
    where c.conrelid = 'public.notifications'::regclass
      and c.contype = 'c'
      and pg_catalog.pg_get_constraintdef(c.oid) ~ '\mkind\M'
  loop
    execute format('alter table public.notifications drop constraint %I', r.conname);
  end loop;
end;
$$;

alter table public.notifications add constraint notifications_kind_check check (kind in (
  'survey_approved', 'survey_returned', 'survey_rejected', 'survey_paused',
  'turns_pending', 'reconcile_reminder',
  'turn_accepted', 'turn_rejected', 'appeal_result',
  'admin_survey_pending',
  'reciprocity_open', 'reciprocity_back',
  'admin_survey_extended', 'admin_extension_pending',
  'digest', 'survey_full'));


-- ============================================================================
-- Phần 4. Tin "Form đủ lượt rồi!" khi form đóng vì đủ lượt (quota_met). Bỏ qua form seed và form test.
-- ============================================================================
-- Trigger hoãn tới cuối giao dịch như ML1 (surveys_closed_mail): lúc chạy, trạng thái và closed_at đã chốt.
create or replace function public.tg_surveys_full_notify()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  s     public.surveys%rowtype;
  v_acc integer;
begin
  begin
    select * into s from public.surveys where id = new.id;
    if not found or s.status <> 'closed' or s.close_reason::text is distinct from 'quota_met'
       or s.is_seed or s.is_test then
      return null;
    end if;
    select count(*) into v_acc from public.turns t where t.survey_id = s.id and t.status = 'accepted';
    perform public.fn__notify(
      s.poster_id, 'survey_full', 'Form đủ lượt rồi!',
      format('"%s" đã đủ %s lượt. Vào xem kết quả nhé.',
             left(coalesce(nullif(btrim(s.title), ''), 'Form của bạn'), 150), coalesce(s.turns_needed, v_acc)),
      '/poster/surveys/' || s.id,
      format('survey:%s:full:%s', s.id, floor(extract(epoch from coalesce(s.closed_at, now())))::bigint));
  exception when others then
    raise warning 'NT1 tin form đủ lượt lỗi (survey %): %', new.id, sqlerrm;
  end;
  return null;
end;
$$;

drop trigger if exists surveys_full_notify on public.surveys;
create constraint trigger surveys_full_notify
  after update of status on public.surveys
  deferrable initially deferred
  for each row
  when (new.status = 'closed' and old.status is distinct from 'closed')
  execute function public.tg_surveys_full_notify();


-- ============================================================================
-- Phần 5. Có qua có lại dùng chung: form người từng điền cho p_uid mà p_uid điền được
-- ============================================================================
-- Cùng điều kiện với danh sách "available" của fn_reciprocity_for_me (CQ1): người từng giúp theo fn__helper_turns,
-- form của họ mà p_uid điền được theo fn__eligible_for. fn_reciprocity_for_me giữ nguyên, không đổi kết quả.
create or replace function public.fn__reciprocity_available(p_uid uuid)
returns table (survey_id uuid, share_slug text, title text, deadline timestamptz, helper_id uuid)
language sql stable security definer set search_path = '' as $$
  select s.id, s.share_slug, s.title, s.deadline, h.helper_id
    from public.fn__helper_turns(p_uid) h
    join public.surveys s on s.poster_id = h.helper_id
   where exists (select 1 from public.profiles p where p.id = p_uid and p.onboarded_at is not null)
     and public.fn__eligible_for(p_uid, s.id)
   order by s.deadline nulls last, s.id;
$$;


-- ============================================================================
-- Phần 6. Tin gộp 08:00 và 20:00 (giờ VN), pg_cron 'fillback-digest' chạy đầu mỗi giờ
-- ============================================================================
-- Nhật ký tin gộp: chống nhắc "có người chờ bạn điền lại" lặp trong 24 giờ, và cho số liệu quản trị.
create table if not exists public.digest_log (
  user_id         uuid not null references public.profiles (id) on delete cascade,
  slot_at         timestamptz not null,
  n_new           integer not null default 0,
  n_forms         integer not null default 0,
  n_pending       integer not null default 0,
  n_recip         integer not null default 0,
  notification_id bigint references public.notifications (id) on delete set null,
  created_at      timestamptz not null default now(),
  primary key (user_id, slot_at)
);
alter table public.digest_log enable row level security;
revoke all on public.digest_log from public, anon, authenticated;

-- p_now: để test truyền giờ giả. Giờ VN (làm tròn xuống) không nằm trong digest_hours_vn thì {"skipped": true}.
-- Cửa sổ đếm lượt mới: (mốc trước, mốc này], mốc trước có thể ở hôm qua (ví dụ 08:00 thì mốc trước là 20:00 hôm qua).
-- Mỗi người: n_new lượt nộp mới trên form của mình (không tính form seed, test), n_forms số form có lượt mới,
-- n_pending lượt đang chờ đối soát, n_recip số người từng điền cho mình đang có form mình điền được.
-- Tạo tin khi n_new > 0, hoặc n_recip > 0 và 24 giờ qua chưa có tin gộp nào nhắc điền lại. Chạy lại cùng mốc không tạo trùng.
create or replace function public.fn__run_digest(p_now timestamptz default now())
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_cfg     text;
  v_hours   integer[];
  v_local   timestamp := p_now at time zone 'Asia/Ho_Chi_Minh';
  v_h       integer := extract(hour from (p_now at time zone 'Asia/Ho_Chi_Minh'))::integer;
  v_prev_h  integer;
  v_slot    timestamptz;
  v_prev    timestamptz;
  v_from    text;
  u         record;
  v_new     integer;
  v_forms   integer;
  v_pending integer;
  v_recip   integer;
  v_title   text;
  v_body    text;
  v_link    text;
  v_key     text;
  v_nid     bigint;
  v_users   integer := 0;
  v_made    integer := 0;
begin
  select value into v_cfg from public.app_settings where name = 'digest_hours_vn';
  select array_agg(distinct x::integer order by x::integer) into v_hours
    from unnest(string_to_array(regexp_replace(coalesce(v_cfg, ''), '\s', '', 'g'), ',')) x
   where x ~ '^\d{1,2}$' and x::integer between 0 and 23;
  if v_hours is null or not (v_h = any (v_hours)) then
    return jsonb_build_object('skipped', true, 'hour_vn', v_h);
  end if;
  if not pg_catalog.pg_try_advisory_xact_lock(pg_catalog.hashtext('fillback-digest')) then
    return jsonb_build_object('skipped', true, 'reason', 'locked');
  end if;

  v_slot := date_trunc('hour', v_local) at time zone 'Asia/Ho_Chi_Minh';
  select max(x) into v_prev_h from unnest(v_hours) x where x < v_h;
  if v_prev_h is not null then
    v_prev := (date_trunc('day', v_local) + make_interval(hours => v_prev_h)) at time zone 'Asia/Ho_Chi_Minh';
    v_from := format('Từ %s hôm nay', v_prev_h || ':00');
  else
    v_prev_h := v_hours[array_length(v_hours, 1)];
    v_prev := (date_trunc('day', v_local) - interval '1 day' + make_interval(hours => v_prev_h)) at time zone 'Asia/Ho_Chi_Minh';
    v_from := format('Từ %s hôm qua', v_prev_h || ':00');
  end if;

  for u in select p.id from public.profiles p where p.onboarded_at is not null order by p.id loop
    v_users := v_users + 1;
    select count(*), count(distinct t.survey_id) into v_new, v_forms
      from public.turns t join public.surveys s on s.id = t.survey_id
     where s.poster_id = u.id and not s.is_seed and not s.is_test
       and t.status in ('pending_review', 'ops_review', 'accepted')
       and t.submitted_at > v_prev and t.submitted_at <= v_slot;
    select count(*) into v_recip from (select distinct a.helper_id from public.fn__reciprocity_available(u.id) a) x;
    if v_recip > 0 and v_new = 0 and exists (
         select 1 from public.digest_log d
          where d.user_id = u.id and d.n_recip > 0 and d.slot_at > v_slot - interval '24 hours' and d.slot_at < v_slot) then
      v_recip := 0;   -- đã nhắc điền lại trong 24 giờ qua: không tạo tin chỉ để nhắc lại
    end if;
    continue when v_new = 0 and v_recip = 0;

    select count(*) into v_pending
      from public.turns t join public.surveys s on s.id = t.survey_id
     where s.poster_id = u.id and not s.is_seed and not s.is_test and t.status = 'pending_review';

    v_title := case when v_new > 0 then format('Form của bạn có %s lượt điền mới', v_new)
                    else 'Có người đang chờ bạn điền lại' end;
    v_body := concat_ws(' ',
      case when v_new > 0 then format('%s: %s lượt mới ở %s form.', v_from, v_new, v_forms) end,
      case when v_pending > 0 then format('%s lượt đang chờ bạn đối soát.', v_pending) end,
      case when v_recip > 0 then format('%s người từng điền cho bạn đang cần lượt, tranh thủ điền lại nha.', v_recip) end);
    v_link := case when v_pending > 0 then '/poster/surveys'
                   when v_recip > 0 then '/co-qua-co-lai'
                   else '/poster/surveys' end;
    v_key := format('digest:%s:%s:%s', u.id, to_char(v_slot at time zone 'Asia/Ho_Chi_Minh', 'YYYY-MM-DD'), v_h);

    if public.fn__notify(u.id, 'digest', v_title, v_body, v_link, v_key) then
      select n.id into v_nid from public.notifications n where n.dedupe_key = v_key;
      insert into public.digest_log (user_id, slot_at, n_new, n_forms, n_pending, n_recip, notification_id)
      values (u.id, v_slot, v_new, v_forms, v_pending, v_recip, v_nid)
      on conflict (user_id, slot_at) do nothing;
      v_made := v_made + 1;
    end if;
  end loop;

  if v_made > 0 then
    begin
      perform public.fn__push_kick();   -- gửi ngay, không chờ lượt chạy 2 phút của fillback-push
    exception when others then
      raise warning 'fn__run_digest: kick lỗi (%)', sqlstate;
    end;
  end if;
  return jsonb_build_object('skipped', false, 'slot', v_slot, 'prev', v_prev, 'users', v_users, 'created', v_made);
end;
$$;

do $$
begin
  if exists (select 1 from cron.job where jobname = 'fillback-digest') then
    perform cron.unschedule('fillback-digest');
  end if;
  perform cron.schedule('fillback-digest', '0 * * * *', 'select public.fn__run_digest()');
end;
$$;


-- ============================================================================
-- Phần 7. Banner điền lại ở đầu trang (ReciprocityBanner)
-- ============================================================================
-- Chỉ số đếm và form của người kia (tiêu đề, link /s/<share_slug>). Không trả email, tên hay cột hồ sơ.
create or replace function public.fn_home_banner()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid   uuid := auth.uid();
  v_new   integer := 0;
  v_forms integer := 0;
  v_rc    integer := 0;
  v_rf    integer := 0;
  v_first jsonb;
begin
  if v_uid is null or not exists (select 1 from public.profiles p where p.id = v_uid and p.onboarded_at is not null) then
    return jsonb_build_object('new_fills_24h', 0, 'forms_with_new', 0, 'recip_count', 0, 'recip_forms', 0, 'recip_first', null);
  end if;
  select count(*), count(distinct t.survey_id) into v_new, v_forms
    from public.turns t join public.surveys s on s.id = t.survey_id
   where s.poster_id = v_uid and not s.is_seed and not s.is_test
     and t.status in ('pending_review', 'ops_review', 'accepted')
     and t.submitted_at > now() - interval '24 hours';
  select count(distinct a.helper_id), count(*) into v_rc, v_rf from public.fn__reciprocity_available(v_uid) a;
  select jsonb_build_object('title', a.title, 'link', '/s/' || a.share_slug) into v_first
    from public.fn__reciprocity_available(v_uid) a limit 1;
  return jsonb_build_object('new_fills_24h', v_new, 'forms_with_new', v_forms, 'recip_count', v_rc,
                            'recip_forms', v_rf, 'recip_first', v_first);
end;
$$;


-- ============================================================================
-- Phần 8. Số liệu quản trị: ghim app, thông báo đẩy, tin gộp. Bỏ tài khoản test và thành viên nhóm.
-- ============================================================================
create or replace function public.fn_admin_push_stats()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
  v_onb   integer;
begin
  select count(*) into v_onb from public.profiles p
   where p.onboarded_at is not null and not p.is_test and not p.is_team_member;
  return jsonb_build_object(
    'onboarded', v_onb,
    'pinned_total', (select count(*) from public.pwa_seen w join public.profiles p on p.id = w.user_id
                      where not p.is_test and not p.is_team_member),
    'pinned_by_platform', coalesce((
      select jsonb_agg(jsonb_build_object('platform', x.platform, 'users', x.n) order by x.n desc, x.platform)
        from (select coalesce(w.platform, 'other') as platform, count(*) as n
                from public.pwa_seen w join public.profiles p on p.id = w.user_id
               where not p.is_test and not p.is_team_member
               group by 1) x), '[]'::jsonb),
    'push_users', (select count(distinct s.user_id) from public.push_subscriptions s join public.profiles p on p.id = s.user_id
                    where s.disabled_at is null and not p.is_test and not p.is_team_member),
    'push_devices', (select count(*) from public.push_subscriptions s join public.profiles p on p.id = s.user_id
                      where s.disabled_at is null and not p.is_test and not p.is_team_member),
    'by_kind', coalesce((
      select jsonb_agg(jsonb_build_object('kind', x.kind, 'sent', x.sent, 'failed', x.failed, 'capped', x.capped,
                                          'clicked', x.clicked,
                                          'click_rate', case when x.sent > 0 then round(100.0 * x.clicked / x.sent, 1) end)
                       order by x.sent desc, x.kind)
        from (select o.kind,
                     count(*) filter (where o.status = 'sent') as sent,
                     count(*) filter (where o.status = 'failed') as failed,
                     count(*) filter (where o.status = 'skipped' and o.last_error = 'daily_cap') as capped,
                     count(*) filter (where o.clicked_at is not null) as clicked
                from public.push_outbox o join public.profiles p on p.id = o.user_id
               where not p.is_test and not p.is_team_member and o.kind <> 'test'
               group by o.kind) x), '[]'::jsonb),
    'digests', coalesce((
      select jsonb_agg(jsonb_build_object('day', x.d, 'hour', x.h, 'users', x.n, 'with_new', x.wn, 'recip_only', x.ro)
                       order by x.d desc, x.h desc)
        from (select to_char(d.slot_at at time zone 'Asia/Ho_Chi_Minh', 'YYYY-MM-DD') as d,
                     extract(hour from d.slot_at at time zone 'Asia/Ho_Chi_Minh')::integer as h,
                     count(*) as n,
                     count(*) filter (where d.n_new > 0) as wn,
                     count(*) filter (where d.n_new = 0) as ro
                from public.digest_log d join public.profiles p on p.id = d.user_id
               where not p.is_test and not p.is_team_member and d.slot_at > now() - interval '14 days'
               group by 1, 2) x), '[]'::jsonb));
end;
$$;

-- ============================================================================
-- Quyền
-- ============================================================================
revoke all on function public.fn_pwa_seen(text) from public, anon, authenticated;
grant execute on function public.fn_pwa_seen(text) to authenticated;

revoke all on function public.fn__push_not_before(text, timestamptz) from public, anon, authenticated;
revoke all on function public.tg_notifications_push() from public, anon, authenticated;
revoke all on function public.fn__push_kick() from public, anon, authenticated;
revoke all on function public.fn__push_check_secret(text) from public, anon, authenticated;
revoke all on function public.fn_push_claim(text, integer) from public, anon, authenticated;
revoke all on function public.fn_push_report(text, jsonb) from public, anon, authenticated;
revoke all on function public.fn_push_subscribe(text, text, text, text, text) from public, anon, authenticated;
revoke all on function public.fn_push_unsubscribe(text) from public, anon, authenticated;
revoke all on function public.fn_push_status() from public, anon, authenticated;
revoke all on function public.fn_push_test() from public, anon, authenticated;
revoke all on function public.fn_push_clicked(bigint) from public, anon, authenticated;
-- Route gửi dùng khóa anon của server và tự đưa mã bí mật plugin (giống /api/google-form/sync)
grant execute on function public.fn_push_claim(text, integer) to anon, authenticated;
grant execute on function public.fn_push_report(text, jsonb) to anon, authenticated;
grant execute on function public.fn_push_subscribe(text, text, text, text, text) to authenticated;
grant execute on function public.fn_push_unsubscribe(text) to authenticated;
grant execute on function public.fn_push_status() to authenticated;
grant execute on function public.fn_push_test() to authenticated;
grant execute on function public.fn_push_clicked(bigint) to authenticated;
revoke all on function public.tg_surveys_full_notify() from public, anon, authenticated;
revoke all on function public.fn__reciprocity_available(uuid) from public, anon, authenticated;
revoke all on function public.fn__run_digest(timestamptz) from public, anon, authenticated;
revoke all on function public.fn_home_banner() from public, anon, authenticated;
revoke all on function public.fn_admin_push_stats() from public, anon, authenticated;
grant execute on function public.fn_home_banner() to authenticated;
grant execute on function public.fn_admin_push_stats() to authenticated;
