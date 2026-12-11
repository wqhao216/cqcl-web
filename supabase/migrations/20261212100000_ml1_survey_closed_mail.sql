-- Batch ML1: tự gửi mail cho người đăng khi form đóng.
--   Đủ lượt (quota_met): mẫu Brevo "Form của bạn đủ lượt rồi!".
--   Hết hạn (deadline) hoặc người đăng đóng sớm (owner_closed): mẫu Brevo "Form của bạn đã đóng".
--
-- Cách chạy:
--   1. Form chuyển sang Đã đóng (bất kể đường nào: fn_close_survey, fn_refresh_survey_status, quản trị...).
--   2. Trigger hoãn tới cuối giao dịch (constraint trigger deferred), nên lúc chạy thì xu thừa đã hoàn về ví,
--      số liệu là số cuối. Trigger ghi 1 dòng vào hàng đợi public.survey_mails rồi gọi Brevo qua pg_net.
--      pg_net chỉ gửi khi giao dịch commit: đóng form bị rollback thì không có mail.
--   3. Job pg_cron 'fillback-mail' mỗi 2 phút đọc kết quả Brevo trả về (net._http_response):
--      2xx thì ghi đã gửi; lỗi thì thử lại, tối đa 3 lần rồi ghi failed.
--
-- Chống gửi trùng: unique (survey_id, kind, closed_at). Mỗi lần đóng đúng 1 mail. Form gia hạn (GH1/GH2) rồi
-- đóng lại thì closed_at mới, nên có mail mới cho đợt đó.
-- Mail lỗi KHÔNG bao giờ chặn việc đóng form (mọi lỗi trong trigger đều bị nuốt và ghi vào last_error).
--
-- Cấu hình (Hạo làm 1 lần trong Supabase SQL Editor, xem docs/mail-form-dong.md):
--   - Khóa Brevo nằm trong Supabase Vault, tên 'brevo_api_key'. Không ghi khóa vào file hay app_settings.
--   - app_settings 'mail_closed_template_id' = ID mẫu Brevo khi đủ lượt (mặc định 3 = "Tự động - Form đủ lượt").
--   - app_settings 'mail_closed_other_template_id' = ID mẫu Brevo cho các lý do khác (mặc định 4 = "Tự động - Form đã đóng").
--   - app_settings 'mail_closed_reasons' = các lý do đóng sẽ gửi mail, cách nhau dấu phẩy.
--     Mặc định 'quota_met,deadline,owner_closed' (Veeci chốt 11/12: mọi lần đóng). Muốn tắt hẳn: đặt ''.
-- Thiếu khóa hoặc thiếu ID mẫu: dòng nằm chờ (pending), cấu hình xong job tự gửi (chỉ dòng trong 3 ngày gần nhất).
--
-- Không ghi sổ xu, không đổi trạng thái form hay lượt. Bỏ qua form seed (is_seed).
-- Chạy lại file nhiều lần không lỗi.

create extension if not exists pg_net;

insert into public.app_settings (name, value) values
  ('mail_closed_template_id', '3'),   -- mẫu Brevo #3 "Tự động - Form đủ lượt"
  ('mail_closed_other_template_id', '4'),   -- mẫu Brevo #4 "Tự động - Form đã đóng"
  ('mail_closed_reasons', 'quota_met,deadline,owner_closed'),
  ('mail_sender_email', 'hotro@fillback.io.vn'),
  ('mail_sender_name', 'Fillback'),
  ('mail_reply_to', 'fillback.team@gmail.com')
on conflict (name) do nothing;

-- ============================================================================
-- Phần 1. Hàng đợi mail
-- ============================================================================
create table if not exists public.survey_mails (
  id           bigint generated always as identity primary key,
  survey_id    uuid not null references public.surveys (id),
  kind         text not null default 'survey_closed' check (kind in ('survey_closed')),
  closed_at    timestamptz not null,
  close_reason public.close_reason,
  to_email     text not null,
  to_name      text,
  params       jsonb not null default '{}'::jsonb,
  status       text not null default 'pending' check (status in ('pending', 'sending', 'sent', 'failed', 'test')),
  attempts     smallint not null default 0,
  request_id   bigint,
  last_try_at  timestamptz,
  last_error   text,
  message_id   text,
  sent_at      timestamptz,
  created_at   timestamptz not null default now(),
  constraint survey_mails_once unique (survey_id, kind, closed_at)
);
create index if not exists survey_mails_todo on public.survey_mails (status, created_at)
  where status in ('pending', 'sending');

alter table public.survey_mails enable row level security;
revoke all on public.survey_mails from public, anon, authenticated;

-- ============================================================================
-- Phần 2. Tính nội dung mail cho 1 form (tên, số lượt, xu, thời gian)
-- ============================================================================
create or replace function public.fn__mail_duration_vi(p_iv interval)
returns text language sql immutable set search_path = '' as $$
  select case
    when p_iv is null or p_iv < interval '0' then '—'
    when p_iv >= interval '1 day' then
      concat_ws(' ', floor(extract(epoch from p_iv) / 86400)::int || ' ngày',
        nullif(floor(mod(extract(epoch from p_iv)::bigint, 86400) / 3600)::int, 0) || ' giờ')
    when p_iv >= interval '1 hour' then
      concat_ws(' ', floor(extract(epoch from p_iv) / 3600)::int || ' giờ',
        nullif(floor(mod(extract(epoch from p_iv)::bigint, 3600) / 60)::int, 0) || ' phút')
    else greatest(1, floor(extract(epoch from p_iv) / 60)::int) || ' phút'
  end;
$$;

create or replace function public.fn__mail_closed_params(p_survey_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  s       public.surveys%rowtype;
  v_email text;
  v_name  text;
  v_acc   integer;
  v_used  integer;
  v_pct   integer;
begin
  select * into s from public.surveys where id = p_survey_id;
  if not found then return null; end if;

  select p.email,
         coalesce(nullif(btrim(u.raw_user_meta_data ->> 'full_name'), ''),
                  nullif(btrim(u.raw_user_meta_data ->> 'name'), ''),
                  split_part(p.email, '@', 1))
    into v_email, v_name
    from public.profiles p left join auth.users u on u.id = p.id
   where p.id = s.poster_id;

  select count(*), coalesce(sum(t.points) filter (where t.source = 'free'), 0)
    into v_acc, v_used
    from public.turns t where t.survey_id = s.id and t.status = 'accepted';
  v_pct := least(100, greatest(0, floor(100.0 * v_acc / greatest(coalesce(s.turns_needed, 1), 1))::int));

  return jsonb_build_object(
    'to_email', v_email,
    'to_name', v_name,
    'params', jsonb_build_object(
      'TEN', v_name,
      'TEN_KHAO_SAT', coalesce(nullif(btrim(s.title), ''), 'Form của bạn'),
      'DA_NHAN', v_acc,
      'MUC_TIEU', coalesce(s.turns_needed, v_acc),
      'XU_DA_DUNG', v_used,
      'XU_CON', public.wallet_available(s.poster_id),
      'THOI_GIAN', public.fn__mail_duration_vi(coalesce(s.closed_at, now()) - s.opened_at),
      'HOAN_THANH', to_char(coalesce(s.closed_at, now()) at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI, DD/MM/YYYY'),
      'LY_DO', s.close_reason::text,
      'LOI_MO', case s.close_reason when 'deadline' then 'đã tới hạn chót nên tự đóng'
                                    when 'owner_closed' then 'đã được bạn đóng'
                                    when 'quota_met' then 'vừa gom đủ phản hồi'
                                    else 'đã đóng' end,
      'PHAN_TRAM', v_pct,
      'BAR_W', least(99, greatest(1, v_pct)),          -- % chiều rộng thanh tiến độ (mẫu "đã đóng")
      'REST_W', 100 - least(99, greatest(1, v_pct)),
      'LINK_FORM', 'https://fillback.io.vn/surveys'
    )
  );
end;
$$;

-- ============================================================================
-- Phần 3. Gửi 1 dòng hàng đợi qua Brevo (pg_net, bất đồng bộ)
-- ============================================================================
create or replace function public.fn__mail_send(p_mail_id bigint)
returns text language plpgsql security definer set search_path = '' as $$
declare
  m       public.survey_mails%rowtype;
  v_key   text;
  v_tpl   text;
  v_body  jsonb;
  v_req   bigint;
begin
  select * into m from public.survey_mails where id = p_mail_id for update skip locked;
  if not found or m.status not in ('pending', 'test') then return 'skipped'; end if;

  select value into v_tpl from public.app_settings
   where name = case when coalesce(m.params ->> 'LY_DO', 'quota_met') = 'quota_met'
                     then 'mail_closed_template_id' else 'mail_closed_other_template_id' end;
  if coalesce(btrim(v_tpl), '') !~ '^[0-9]+$' then
    update public.survey_mails set last_error = 'chưa đặt ID mẫu Brevo trong app_settings' where id = m.id;
    return 'no_template';
  end if;

  select decrypted_secret into v_key from vault.decrypted_secrets where name = 'brevo_api_key' limit 1;
  if coalesce(v_key, '') = '' then
    update public.survey_mails set last_error = 'chưa có brevo_api_key trong Vault' where id = m.id;
    return 'no_key';
  end if;

  v_body := jsonb_build_object(
    'templateId', btrim(v_tpl)::integer,
    'sender', jsonb_build_object(
      'email', (select value from public.app_settings where name = 'mail_sender_email'),
      'name',  (select value from public.app_settings where name = 'mail_sender_name')),
    'replyTo', jsonb_build_object('email', (select value from public.app_settings where name = 'mail_reply_to')),
    'to', jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('email', m.to_email, 'name', m.to_name))),
    'params', m.params,
    'tags', jsonb_build_array('survey_closed'));

  v_req := net.http_post(
    url := 'https://api.brevo.com/v3/smtp/email',
    body := v_body,
    headers := jsonb_build_object('api-key', v_key, 'content-type', 'application/json', 'accept', 'application/json'),
    timeout_milliseconds := 10000);

  update public.survey_mails
     set status = case when m.status = 'test' then 'test' else 'sending' end,
         request_id = v_req, attempts = attempts + 1, last_try_at = now(), last_error = null
   where id = m.id;
  return 'queued';
end;
$$;

-- ============================================================================
-- Phần 4. Trigger: form vừa chuyển sang Đã đóng thì xếp mail (chạy cuối giao dịch)
-- ============================================================================
create or replace function public.tg_surveys_closed_mail()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  s       public.surveys%rowtype;
  v_rs    text;
  v_info  jsonb;
  v_id    bigint;
begin
  begin
    select * into s from public.surveys where id = new.id;
    if not found or s.status <> 'closed' or s.closed_at is null or s.is_seed then return null; end if;

    select value into v_rs from public.app_settings where name = 'mail_closed_reasons';
    if not (s.close_reason::text = any (string_to_array(replace(coalesce(v_rs, ''), ' ', ''), ','))) then
      return null;
    end if;

    v_info := public.fn__mail_closed_params(s.id);
    if coalesce(v_info ->> 'to_email', '') = '' then return null; end if;

    insert into public.survey_mails (survey_id, closed_at, close_reason, to_email, to_name, params)
    values (s.id, s.closed_at, s.close_reason, v_info ->> 'to_email', v_info ->> 'to_name', v_info -> 'params')
    on conflict (survey_id, kind, closed_at) do nothing
    returning id into v_id;

    if v_id is not null then
      perform public.fn__mail_send(v_id);
    end if;
  exception when others then
    -- Mail không bao giờ được làm hỏng việc đóng form
    raise warning 'ML1 mail form đóng lỗi (survey %): %', new.id, sqlerrm;
  end;
  return null;
end;
$$;

drop trigger if exists surveys_closed_mail on public.surveys;
create constraint trigger surveys_closed_mail
  after update of status on public.surveys
  deferrable initially deferred
  for each row
  when (new.status = 'closed' and old.status is distinct from 'closed')
  execute function public.tg_surveys_closed_mail();

-- ============================================================================
-- Phần 5. Job định kỳ: đọc kết quả Brevo, thử lại, gửi dòng còn chờ
-- ============================================================================
create or replace function public.fn__mail_process()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  m       record;
  r       record;
  v_sent  integer := 0;
  v_fail  integer := 0;
  v_send  integer := 0;
  v_err   text;
begin
  -- 5a. Dòng đang gửi: xem Brevo trả gì
  for m in select * from public.survey_mails where status in ('sending', 'test') and request_id is not null
             and sent_at is null and last_error is null order by id limit 200 for update skip locked loop
    select * into r from net._http_response where id = m.request_id;
    if found and r.status_code between 200 and 299 then
      update public.survey_mails
         set status = case when m.status = 'test' then 'test' else 'sent' end, sent_at = now(),
             message_id = left(coalesce(substring(r.content from '"messageId"\s*:\s*"([^"]+)"'), ''), 200)
       where id = m.id;
      v_sent := v_sent + 1;
    elsif found or m.last_try_at < now() - interval '15 minutes' then
      v_err := left(coalesce(case when found then concat_ws(' ', 'HTTP ' || r.status_code, r.error_msg, left(r.content, 500)) end,
                             'không có phản hồi sau 15 phút'), 1000);
      update public.survey_mails
         set status = case when m.status = 'test' then 'test' when m.attempts >= 3 then 'failed' else 'pending' end,
             last_error = v_err
       where id = m.id;
      v_fail := v_fail + 1;
    end if;
  end loop;

  -- 5b. Dòng chờ (thiếu cấu hình lúc trước, hoặc lần trước lỗi): gửi lại, cách nhau ít nhất 5 phút
  for m in select id from public.survey_mails
            where status = 'pending' and created_at > now() - interval '3 days'
              and (last_try_at is null or last_try_at < now() - interval '5 minutes')
            order by id limit 50 loop
    if public.fn__mail_send(m.id) = 'queued' then v_send := v_send + 1; end if;
  end loop;

  return jsonb_build_object('sent', v_sent, 'failed', v_fail, 'queued', v_send);
end;
$$;

-- ============================================================================
-- Phần 6. Gửi thử: gửi mail của 1 form đã có tới 1 địa chỉ bất kỳ (không đụng dòng thật)
--   select public.fn__mail_send_test('<id form>', 'email-cua-em@gmail.com');
-- ============================================================================
create or replace function public.fn__mail_send_test(p_survey_id uuid, p_to text)
returns text language plpgsql security definer set search_path = '' as $$
declare
  v_info jsonb;
  v_id   bigint;
begin
  if coalesce(p_to, '') !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'Email nhận thử không hợp lệ';
  end if;
  v_info := public.fn__mail_closed_params(p_survey_id);
  if v_info is null then raise exception 'Không tìm thấy form'; end if;
  insert into public.survey_mails (survey_id, closed_at, close_reason, to_email, to_name, params, status)
  values (p_survey_id, clock_timestamp(), null, p_to, v_info ->> 'to_name', v_info -> 'params', 'test')
  returning id into v_id;
  return public.fn__mail_send(v_id);
end;
$$;

-- ============================================================================
-- Phần 7. Quyền: toàn bộ là hàm nội bộ, chỉ chủ hàm (postgres, cũng là người chạy pg_cron và SQL Editor)
-- ============================================================================
revoke all on function public.fn__mail_duration_vi(interval) from public, anon, authenticated;
revoke all on function public.fn__mail_closed_params(uuid) from public, anon, authenticated;
revoke all on function public.fn__mail_send(bigint) from public, anon, authenticated;
revoke all on function public.tg_surveys_closed_mail() from public, anon, authenticated;
revoke all on function public.fn__mail_process() from public, anon, authenticated;
revoke all on function public.fn__mail_send_test(uuid, text) from public, anon, authenticated;

-- ============================================================================
-- Phần 8. Lịch pg_cron: mỗi 2 phút. Job đã có thì gỡ rồi tạo lại.
-- ============================================================================
do $$
begin
  if exists (select 1 from cron.job where jobname = 'fillback-mail') then
    perform cron.unschedule('fillback-mail');
  end if;
  perform cron.schedule('fillback-mail', '*/2 * * * *', 'select public.fn__mail_process()');
end;
$$;
