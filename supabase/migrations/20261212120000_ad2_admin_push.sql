-- Batch AD2 · 11/12/2026 · Thông báo riêng cho người quản trị, đẩy ra điện thoại (dùng hạ tầng Web Push của NT1).
--
-- Mục lục
--   Phần 1. Loại thông báo mới: admin_order, admin_dispute, admin_ops_review, admin_feedback, admin_system, admin_digest.
--   Phần 2. Cấu hình app_settings: admin_push_kinds, admin_push_quiet_hours_vn, admin_digest_hours_vn.
--   Phần 3. fn__notify_admins: gửi một thông báo tới mọi người quản trị (trừ người liên quan).
--   Phần 4. Đẩy ra điện thoại: fn__push_not_before và tg_notifications_push (bản mới). Tin quản trị chỉ tới tài khoản
--           is_admin, không tính vào giới hạn 4 tin mỗi ngày, giờ yên lặng riêng (mặc định không có).
--   Phần 5. Sự kiện báo quản trị: đơn Gói Tăng tốc, khiếu nại, lượt chờ vận hành, góp ý, lỗi tác vụ định kỳ và gửi mail.
--   Phần 6. Tóm tắt cho quản trị 08:00 và 20:00: fn__run_admin_digest + pg_cron 'fillback-admin-digest'.
--   Phần 7. Quyền.
--
-- Đã có từ trước và nay được đẩy ra điện thoại: admin_survey_pending (form mới chờ duyệt, AD1),
-- admin_extension_pending (yêu cầu gia hạn chờ duyệt, GH2), admin_survey_extended (form vừa gia hạn, GH1).
--
-- File này CHỈ là migration: không có begin/rollback hay phần test (test ở supabase/manual-tests/ad2_admin_push_test.sql).
-- Chạy lại nhiều lần không lỗi. Không ghi sổ xu, không đổi trạng thái lượt, form hay đơn. Lỗi khi báo chỉ ghi cảnh báo,
-- không bao giờ chặn việc chính.


-- ============================================================================
-- Phần 1. Loại thông báo mới
-- ============================================================================
-- Danh sách mới nhất trước batch này ở 20261212110000_nt1_push_digest.sql.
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
  'digest', 'survey_full',
  'admin_order', 'admin_dispute', 'admin_ops_review', 'admin_feedback', 'admin_system', 'admin_digest'));


-- ============================================================================
-- Phần 2. Cấu hình (không ghi đè giá trị Hạo đã đổi)
-- ============================================================================
--   admin_push_kinds           loại tin quản trị được đẩy ra điện thoại. Bỏ một loại khỏi danh sách thì loại đó chỉ còn
--                              trong chuông thông báo của app.
--   admin_push_quiet_hours_vn  giờ yên lặng cho tin quản trị, ví dụ '23-7'. Mặc định '' = báo cả đêm.
--   admin_digest_hours_vn      giờ gửi bản tóm tắt cho quản trị. '' = tắt tóm tắt.
insert into public.app_settings (name, value) values
  ('admin_push_kinds', 'admin_survey_pending,admin_extension_pending,admin_survey_extended,admin_order,admin_dispute,'
                       || 'admin_ops_review,admin_feedback,admin_system,admin_digest'),
  ('admin_push_quiet_hours_vn', ''),
  ('admin_digest_hours_vn', '8,20')
on conflict (name) do nothing;


-- ============================================================================
-- Phần 3. Gửi tới mọi người quản trị
-- ============================================================================
-- p_except: người quản trị liên quan tới việc (người mua, người khiếu nại, người đăng form...) không nhận, vì người quản trị
-- không xử lý việc của chính mình. dedupe_key = p_dedupe || ':' || id người nhận (dedupe_key unique toàn bảng).
create or replace function public.fn__notify_admins(
  p_kind text, p_title text, p_body text, p_link text, p_dedupe text, p_except uuid[] default '{}')
returns integer language plpgsql security definer set search_path = '' as $$
declare
  r   record;
  v_n integer := 0;
begin
  for r in
    select p.id from public.profiles p
     where p.is_admin and not (p.id = any (coalesce(p_except, '{}')))
     order by p.id
  loop
    if public.fn__notify(r.id, p_kind, p_title, p_body, p_link, p_dedupe || ':' || r.id) then
      v_n := v_n + 1;
    end if;
  end loop;
  return v_n;
end;
$$;

-- Số tiền kiểu Việt Nam: 90.000đ
create or replace function public.fn__vnd(p_amount integer)
returns text language sql immutable security definer set search_path = '' as $$
  select replace(to_char(coalesce(p_amount, 0), 'FM999,999,999,990'), ',', '.') || 'đ';
$$;

-- Nhãn đứng trước nội dung khi việc dính tới tài khoản test, form test hoặc form seed (giống AD1)
create or replace function public.fn__admin_label(p_user uuid, p_survey uuid)
returns text language sql stable security definer set search_path = '' as $$
  select case
    when exists (select 1 from public.surveys s where s.id = p_survey and s.is_test)
      or exists (select 1 from public.profiles p where p.id = p_user and p.is_test) then '[Test] '
    when exists (select 1 from public.surveys s where s.id = p_survey and s.is_seed) then '[Seed] '
    else '' end;
$$;


-- ============================================================================
-- Phần 4. Đẩy ra điện thoại
-- ============================================================================
-- Bản mới của NT1: tin quản trị (kind bắt đầu bằng admin_) đọc giờ yên lặng riêng admin_push_quiet_hours_vn.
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
  select value into v_cfg from public.app_settings
   where name = case when p_kind like 'admin\_%' then 'admin_push_quiet_hours_vn' else 'push_quiet_hours_vn' end;
  if coalesce(v_cfg, '') !~ '^\s*\d{1,2}\s*-\s*\d{1,2}\s*$' then
    return p_now;
  end if;
  v_from := split_part(regexp_replace(v_cfg, '\s', '', 'g'), '-', 1)::integer;
  v_to   := split_part(regexp_replace(v_cfg, '\s', '', 'g'), '-', 2)::integer;
  if v_from = v_to or v_from > 23 or v_to > 23 then
    return p_now;
  end if;
  v_quiet := case when v_from > v_to then (v_h >= v_from or v_h < v_to)
                  else (v_h >= v_from and v_h < v_to) end;
  if not v_quiet then
    return p_now;
  end if;
  if v_h < v_to then
    return (date_trunc('day', v_local) + make_interval(hours => v_to)) at time zone 'Asia/Ho_Chi_Minh';
  end if;
  return (date_trunc('day', v_local) + interval '1 day' + make_interval(hours => v_to)) at time zone 'Asia/Ho_Chi_Minh';
end;
$$;

-- Bản mới của NT1:
--   - Tin quản trị: chỉ khi kind nằm trong admin_push_kinds VÀ người nhận đang là quản trị. Không có giới hạn mỗi ngày.
--   - Tin người dùng: như NT1 (push_kinds, giới hạn push_daily_cap). Đếm giới hạn không tính tin quản trị.
create or replace function public.tg_notifications_push()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_admin_kind boolean := new.kind like 'admin\_%';
  v_kinds  text;
  v_cap    integer;
  v_used   integer;
  v_capped boolean := false;
  v_nb     timestamptz;
  v_day    date := (now() at time zone 'Asia/Ho_Chi_Minh')::date;
begin
  begin
    select value into v_kinds from public.app_settings
     where name = case when v_admin_kind then 'admin_push_kinds' else 'push_kinds' end;
    if not (new.kind = any (string_to_array(regexp_replace(coalesce(v_kinds, ''), '\s', '', 'g'), ','))) then
      return null;
    end if;
    if v_admin_kind and not exists (select 1 from public.profiles p where p.id = new.user_id and p.is_admin) then
      return null;
    end if;
    if not exists (select 1 from public.push_subscriptions s where s.user_id = new.user_id and s.disabled_at is null) then
      return null;
    end if;

    if not v_admin_kind then
      select case when value ~ '^\s*\d+\s*$' then btrim(value)::integer end into v_cap
        from public.app_settings where name = 'push_daily_cap';
      select count(distinct o.notification_id) into v_used
        from public.push_outbox o
       where o.user_id = new.user_id
         and o.notification_id is not null
         and o.kind not like 'admin\_%'
         and o.status <> 'skipped'
         and (o.created_at at time zone 'Asia/Ho_Chi_Minh')::date = v_day;
      v_capped := v_cap is not null and v_used >= v_cap;
    end if;
    v_nb := public.fn__push_not_before(new.kind, now());

    insert into public.push_outbox (user_id, subscription_id, notification_id, kind, title, body, url, tag,
                                    status, not_before, last_error)
    select new.user_id, s.id, new.id, new.kind, new.title, left(new.body, 1000), new.link,
           case when new.kind = 'digest' then 'fillback-digest'
                when new.kind = 'admin_digest' then 'fillback-admin-digest'
                else 'fillback-' || new.id end,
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


-- ============================================================================
-- Phần 5. Sự kiện báo quản trị
-- ============================================================================

-- 5a. Đơn Gói Tăng tốc (tiền):
--   đơn mới (chờ kiểm suất hoặc chờ thanh toán), người mua báo đã chuyển khoản, đơn cần hoàn tiền.
create or replace function public.tg_notify_admin_order()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_title text;
  v_lbl   text;
  v_email text;
begin
  begin
    if tg_op = 'UPDATE' and old.status is not distinct from new.status then
      return null;
    end if;
    select coalesce(nullif(btrim(s.title), ''), 'Form không có tiêu đề') into v_title from public.surveys s where s.id = new.survey_id;
    select p.email into v_email from public.profiles p where p.id = new.buyer_id;
    v_lbl := public.fn__admin_label(new.buyer_id, new.survey_id);

    if tg_op = 'INSERT' and new.status in ('supply_check', 'awaiting_payment') then
      perform public.fn__notify_admins('admin_order',
        case when new.status = 'supply_check' then 'Đơn Gói Tăng tốc mới cần kiểm suất' else 'Đơn Gói Tăng tốc mới' end,
        format('%s%s gói (%s lượt), %s cho form "%s" của %s.%s', v_lbl, new.packs, new.turns, public.fn__vnd(new.amount_vnd),
               left(v_title, 120), coalesce(v_email, 'người mua'),
               case when new.status = 'supply_check' then ' Kiểm suất trước khi người mua chuyển tiền.'
                    else ' Đang chờ người mua chuyển tiền.' end),
        '/admin', 'admin:order:' || new.id || ':new', array[new.buyer_id]);
    elsif new.status = 'awaiting_confirm' then
      perform public.fn__notify_admins('admin_order', 'Người mua báo đã chuyển khoản',
        format('%s%s, mã chuyển khoản %s, form "%s". Kiểm tra tài khoản ngân hàng rồi xác nhận đơn.',
               v_lbl, public.fn__vnd(new.amount_vnd), coalesce(new.transfer_code, '(không có)'), left(v_title, 120)),
        '/admin',
        'admin:order:' || new.id || ':paid:' || floor(extract(epoch from coalesce(new.paid_marked_at, now())))::bigint,
        array[new.buyer_id]);
    elsif new.status = 'refund_due' then
      perform public.fn__notify_admins('admin_order', 'Đơn cần hoàn tiền',
        format('%sHoàn %s cho %s (form "%s"). Giao được %s trên %s lượt.', v_lbl, public.fn__vnd(new.refund_vnd),
               coalesce(v_email, 'người mua'), left(v_title, 120), coalesce(new.delivered_turns, 0), new.turns),
        '/admin', 'admin:order:' || new.id || ':refund', array[new.buyer_id]);
    end if;
  exception when others then
    raise warning 'tg_notify_admin_order %: % %', new.id, sqlstate, sqlerrm;
  end;
  return null;
end;
$$;

drop trigger if exists boost_orders_notify_admin on public.boost_orders;
create trigger boost_orders_notify_admin
  after insert or update of status on public.boost_orders
  for each row execute function public.tg_notify_admin_order();

-- 5b. Khiếu nại mới: quyết trong 48 giờ. Người điền và người đăng form không nhận (nếu là quản trị).
create or replace function public.tg_notify_admin_dispute()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_title  text;
  v_poster uuid;
begin
  begin
    if new.status <> 'open' then
      return null;
    end if;
    select coalesce(nullif(btrim(s.title), ''), 'Form không có tiêu đề'), s.poster_id into v_title, v_poster
      from public.surveys s where s.id = new.survey_id;
    perform public.fn__notify_admins('admin_dispute', 'Khiếu nại mới',
      format('%sLượt trên form "%s" bị từ chối, người điền khiếu nại: "%s". Quyết trong 48 giờ.',
             public.fn__admin_label(new.filler_id, new.survey_id), left(v_title, 100), left(btrim(new.message), 160)),
      '/admin', 'admin:dispute:' || new.id, array[new.filler_id, v_poster]);
  exception when others then
    raise warning 'tg_notify_admin_dispute %: % %', new.id, sqlstate, sqlerrm;
  end;
  return null;
end;
$$;

drop trigger if exists disputes_notify_admin on public.disputes;
create trigger disputes_notify_admin
  after insert on public.disputes
  for each row execute function public.tg_notify_admin_dispute();

-- 5c. Lượt chuyển sang chờ vận hành (mốc 120 giờ): gom theo form, mỗi form tối đa 1 tin mỗi giờ.
create or replace function public.tg_notify_admin_ops()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_title  text;
  v_poster uuid;
begin
  begin
    select coalesce(nullif(btrim(s.title), ''), 'Form không có tiêu đề'), s.poster_id into v_title, v_poster
      from public.surveys s where s.id = new.survey_id;
    perform public.fn__notify_admins('admin_ops_review', 'Lượt cần vận hành quyết',
      format('%sForm "%s" có lượt quá 120 giờ chưa có quyết định. Nhóm vận hành quyết trong 24 giờ.',
             public.fn__admin_label(v_poster, new.survey_id), left(v_title, 120)),
      '/admin',
      'admin:ops:' || new.survey_id || ':' || to_char(now() at time zone 'Asia/Ho_Chi_Minh', 'YYYYMMDDHH24'),
      array[v_poster]);
  exception when others then
    raise warning 'tg_notify_admin_ops %: % %', new.id, sqlstate, sqlerrm;
  end;
  return null;
end;
$$;

drop trigger if exists turns_notify_admin_ops on public.turns;
create trigger turns_notify_admin_ops
  after update of status on public.turns
  for each row
  when (new.status = 'ops_review' and old.status is distinct from 'ops_review')
  execute function public.tg_notify_admin_ops();

-- 5d. Góp ý: góp ý chung (trong pilot, khiếu nại cũng gửi qua đây), chấm lượt 1–2 sao, NPS 0–6 có lời nhắn.
create or replace function public.tg_notify_admin_feedback()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_msg   text := nullif(btrim(coalesce(new.message, '')), '');
  v_title text;
begin
  begin
    if new.kind = 'general' then
      v_title := 'Góp ý mới';
    elsif new.kind = 'turn' and new.rating <= 2 then
      v_title := format('Lượt điền bị chấm %s sao', new.rating);
    elsif new.kind = 'nps' and new.score <= 6 and v_msg is not null then
      v_title := format('Góp ý kèm điểm giới thiệu %s/10', new.score);
    else
      return null;
    end if;
    perform public.fn__notify_admins('admin_feedback', v_title,
      format('%s%s%s', public.fn__admin_label(new.user_id, null),
             coalesce('"' || left(v_msg, 240) || '"', 'Không có lời nhắn.'),
             coalesce(' (trang ' || left(new.page, 60) || ')', '')),
      '/admin', 'admin:feedback:' || new.id, array[new.user_id]);
  exception when others then
    raise warning 'tg_notify_admin_feedback %: % %', new.id, sqlstate, sqlerrm;
  end;
  return null;
end;
$$;

drop trigger if exists feedback_notify_admin on public.feedback;
create trigger feedback_notify_admin
  after insert on public.feedback
  for each row execute function public.tg_notify_admin_feedback();

-- 5e. Lỗi hệ thống: tác vụ định kỳ (job_runs.error, mỗi 5 phút) và mail form đóng gửi lỗi. Tối đa 1 tin mỗi giờ cho mỗi loại.
create or replace function public.tg_notify_admin_job_error()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  begin
    if new.error is null or (tg_op = 'UPDATE' and old.error is not distinct from new.error) then
      return null;
    end if;
    perform public.fn__notify_admins('admin_system', 'Tác vụ định kỳ báo lỗi',
      format('Lần chạy #%s: %s', new.id, left(new.error, 300)),
      '/admin', 'admin:system:job:' || to_char(now() at time zone 'Asia/Ho_Chi_Minh', 'YYYYMMDDHH24'));
  exception when others then
    raise warning 'tg_notify_admin_job_error: % %', sqlstate, sqlerrm;
  end;
  return null;
end;
$$;

drop trigger if exists job_runs_notify_admin on public.job_runs;
create trigger job_runs_notify_admin
  after insert or update of error on public.job_runs
  for each row execute function public.tg_notify_admin_job_error();

create or replace function public.tg_notify_admin_mail_failed()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  begin
    perform public.fn__notify_admins('admin_system', 'Gửi mail form đóng bị lỗi',
      format('Mail #%s không gửi được: %s', new.id, left(coalesce(new.last_error, 'không rõ lỗi'), 300)),
      '/admin', 'admin:system:mail:' || to_char(now() at time zone 'Asia/Ho_Chi_Minh', 'YYYYMMDDHH24'));
  exception when others then
    raise warning 'tg_notify_admin_mail_failed: % %', sqlstate, sqlerrm;
  end;
  return null;
end;
$$;

drop trigger if exists survey_mails_notify_admin on public.survey_mails;
create trigger survey_mails_notify_admin
  after update of status on public.survey_mails
  for each row
  when (new.status = 'failed' and old.status is distinct from 'failed')
  execute function public.tg_notify_admin_mail_failed();


-- ============================================================================
-- Phần 6. Tóm tắt cho quản trị (08:00 và 20:00 giờ VN): việc đang chờ và số liệu 24 giờ qua
-- ============================================================================
-- Số liệu 24 giờ bỏ tài khoản test, thành viên nhóm, form seed và form test (như trang Số liệu).
-- p_now để test truyền giờ giả. Giờ VN không nằm trong admin_digest_hours_vn thì {"skipped": true}.
create or replace function public.fn__run_admin_digest(p_now timestamptz default now())
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_cfg     text;
  v_h       integer := extract(hour from (p_now at time zone 'Asia/Ho_Chi_Minh'))::integer;
  v_day     text := to_char(p_now at time zone 'Asia/Ho_Chi_Minh', 'YYYY-MM-DD');
  v_forms   integer;
  v_ext     integer;
  v_disp    integer;
  v_ops     integer;
  v_orders  integer;
  v_total   integer;
  v_users   integer;
  v_sub     integer;
  v_acc     integer;
  v_paid    integer;
  v_rev     integer;
  v_wait    text;
  v_body    text;
  v_made    integer := 0;
begin
  select value into v_cfg from public.app_settings where name = 'admin_digest_hours_vn';
  if not exists (
       select 1 from unnest(string_to_array(regexp_replace(coalesce(v_cfg, ''), '\s', '', 'g'), ',')) x
        where x ~ '^\d{1,2}$' and x::integer = v_h) then
    return jsonb_build_object('skipped', true, 'hour_vn', v_h);
  end if;
  if not pg_catalog.pg_try_advisory_xact_lock(pg_catalog.hashtext('fillback-admin-digest')) then
    return jsonb_build_object('skipped', true, 'reason', 'locked');
  end if;

  -- Việc đang chờ (mọi form, kể cả test: quản trị vẫn phải xử lý)
  select count(*) into v_forms from public.surveys where status = 'pending_review';
  select count(*) into v_ext from public.survey_extensions where kind = 'review' and status = 'pending';
  select count(*) into v_disp from public.disputes where status = 'open';
  select count(*) into v_ops from public.turns where status = 'ops_review';
  select count(*) into v_orders from public.boost_orders where status in ('supply_check', 'awaiting_confirm', 'refund_due')
                                                            or (status = 'payment_mismatch' and refunded_at is null);
  v_total := v_forms + v_ext + v_disp + v_ops + v_orders;

  -- 24 giờ qua, chỉ người dùng thật
  select count(*) into v_users from public.profiles p
   where p.onboarded_at > p_now - interval '24 hours' and p.onboarded_at <= p_now and not p.is_test and not p.is_team_member;
  select count(*) filter (where t.submitted_at > p_now - interval '24 hours' and t.submitted_at <= p_now),
         count(*) filter (where t.status = 'accepted' and t.decided_at > p_now - interval '24 hours' and t.decided_at <= p_now)
    into v_sub, v_acc
    from public.turns t
    join public.surveys s on s.id = t.survey_id and not s.is_seed and not s.is_test
    join public.profiles f on f.id = t.filler_id and not f.is_test and not f.is_team_member;
  select count(*), coalesce(sum(o.amount_vnd), 0) into v_paid, v_rev
    from public.boost_orders o join public.profiles b on b.id = o.buyer_id and not b.is_test and not b.is_team_member
   where o.confirmed_at > p_now - interval '24 hours' and o.confirmed_at <= p_now;

  v_wait := concat_ws(', ',
    case when v_forms > 0 then v_forms || ' form chờ duyệt' end,
    case when v_ext > 0 then v_ext || ' yêu cầu gia hạn' end,
    case when v_disp > 0 then v_disp || ' khiếu nại' end,
    case when v_ops > 0 then v_ops || ' lượt chờ vận hành' end,
    case when v_orders > 0 then v_orders || ' đơn cần xử lý' end);
  v_body := concat_ws(' ',
    case when v_total > 0 then 'Đang chờ: ' || v_wait || '.' else 'Không có việc nào đang chờ.' end,
    format('24 giờ qua: %s người mới, %s lượt nộp, %s lượt được duyệt, %s đơn đã nhận tiền (%s).',
           v_users, v_sub, v_acc, v_paid, public.fn__vnd(v_rev)));

  v_made := public.fn__notify_admins('admin_digest',
    case when v_total > 0 then format('%s việc đang chờ quản trị', v_total) else 'Tóm tắt Fillback' end,
    v_body, '/admin', format('admin:digest:%s:%s', v_day, v_h));
  if v_made > 0 then
    begin
      perform public.fn__push_kick();
    exception when others then
      raise warning 'fn__run_admin_digest: kick lỗi (%)', sqlstate;
    end;
  end if;
  return jsonb_build_object('skipped', false, 'pending', v_total, 'created', v_made);
end;
$$;

do $$
begin
  if exists (select 1 from cron.job where jobname = 'fillback-admin-digest') then
    perform cron.unschedule('fillback-admin-digest');
  end if;
  perform cron.schedule('fillback-admin-digest', '0 * * * *', 'select public.fn__run_admin_digest()');
end;
$$;


-- ============================================================================
-- Phần 7. Quyền: toàn bộ là hàm nội bộ, không cấp cho client
-- ============================================================================
revoke all on function public.fn__notify_admins(text, text, text, text, text, uuid[]) from public, anon, authenticated;
revoke all on function public.fn__vnd(integer) from public, anon, authenticated;
revoke all on function public.fn__admin_label(uuid, uuid) from public, anon, authenticated;
revoke all on function public.fn__push_not_before(text, timestamptz) from public, anon, authenticated;
revoke all on function public.tg_notifications_push() from public, anon, authenticated;
revoke all on function public.tg_notify_admin_order() from public, anon, authenticated;
revoke all on function public.tg_notify_admin_dispute() from public, anon, authenticated;
revoke all on function public.tg_notify_admin_ops() from public, anon, authenticated;
revoke all on function public.tg_notify_admin_feedback() from public, anon, authenticated;
revoke all on function public.tg_notify_admin_job_error() from public, anon, authenticated;
revoke all on function public.tg_notify_admin_mail_failed() from public, anon, authenticated;
revoke all on function public.fn__run_admin_digest(timestamptz) from public, anon, authenticated;
