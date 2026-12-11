-- Kiểm thử Batch NT1: thông báo đẩy (thiết bị, hàng đợi, giờ yên lặng, giới hạn mỗi ngày, nhận việc, báo kết quả),
-- tin gộp 08:00/20:00, tin form đủ lượt, banner điền lại.
-- Chạy SAU migration 20261212110000_nt1_push_digest.sql, ở tab khác của SQL Editor. Đạt: "Success. No rows returned".
-- Không đạt: SQL Editor báo lỗi kèm mã N0 đến N9.
-- Chạy trước mốc max_deadline (15/12) ít nhất 2 ngày thì form test mở được; sau mốc đó N7 đến N9 cần sửa ngày.
-- Tự bọc begin/rollback: tài khoản, thiết bị, hàng đợi, cấu hình test không được lưu lại.
-- KHÔNG gửi tin đẩy thật: push_dispatch_url đặt '' nên fn__push_kick trả 'no_url', không gọi mạng.
begin;

create function pg_temp.nt1_as(p_user uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
end;
$$;

-- Tạo một người dùng đã xong onboarding (email miền example.test, không phải email thật)
create function pg_temp.nt1_user(p_tag text) returns uuid language plpgsql as $$
declare
  u uuid := gen_random_uuid();
begin
  insert into auth.users (id, email, aud, role)
  values (u, 'nt1-' || p_tag || '-' || left(u::text, 8) || '@example.test', 'authenticated', 'authenticated');
  update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
  perform pg_temp.nt1_as(u);
  perform public.fn_accept_terms(true, true, true);
  perform public.fn_complete_onboarding();
  return u;
end;
$$;

-- Thêm thiết bị cho người đang đăng nhập (endpoint giả, https)
create function pg_temp.nt1_sub(p_user uuid, p_ep text) returns jsonb language plpgsql as $$
begin
  perform pg_temp.nt1_as(p_user);
  return public.fn_push_subscribe('https://push.example.test/' || p_ep, 'BKey' || p_ep, 'Auth' || p_ep, 'android_chrome', 'NT1 test');
end;
$$;

-- Tạo form và để quản trị duyệt mở (giống test CQ1). Link ngoài Google, đuôi ngẫu nhiên nên không trùng form thật.
create function pg_temp.nt1_open(p_poster uuid, p_title text, p_turns integer, p_admin uuid) returns uuid language plpgsql as $$
declare
  v_id uuid;
  v_r  jsonb;
begin
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline,
                              ack_72h_rule, submitted_at, target_criteria)
  values (p_poster, 'pending_review', p_title,
          'https://forms.office.com/r/NT1' || replace(gen_random_uuid()::text, '-', ''),
          4, p_turns, least(now() + interval '2 days', public.fn__max_deadline()), true, now(), '{}'::jsonb)
  returning id into v_id;
  perform pg_temp.nt1_as(p_admin);
  v_r := public.fn_admin_review_survey(v_id, 'approve', 4, null, array[true, true, true, true, true, true]);
  if v_r ->> 'result' <> 'open' then
    raise exception 'N0: không mở được form %: %', p_title, v_r;
  end if;
  return v_id;
end;
$$;

-- Người dùng bắt đầu rồi nộp một lượt (filling -> pending_review)
create function pg_temp.nt1_submit(p_uid uuid, p_survey uuid) returns uuid language plpgsql as $$
declare
  v_r jsonb;
begin
  perform pg_temp.nt1_as(p_uid);
  v_r := public.fn_start_turn(p_survey, '{}'::jsonb);
  if v_r ->> 'result' not in ('started', 'resumed') then
    raise exception 'N0: không bắt đầu được lượt: %', v_r;
  end if;
  perform public.fn_report_submitted((v_r ->> 'turn_id')::uuid);
  return (v_r ->> 'turn_id')::uuid;
end;
$$;

do $$
declare
  v_secret text;
  v_a      uuid;
  v_b      uuid;
  v_c      uuid;
  v_r      jsonb;
  v_ids    bigint[];
  v_sub    bigint;
  v_oid    bigint;
  v_o      public.push_outbox%rowtype;
  v_n      integer;
  v_ok     boolean;
  v_ts     timestamptz;
  i        integer;
begin
  -- N0. Chuẩn bị: không gọi mạng, giờ yên lặng tắt (N3 bật lại), giới hạn 4 tin mỗi ngày
  assert to_regclass('public.push_outbox') is not null, 'N0: chưa chạy migration NT1';
  update public.app_settings set value = '' where name = 'push_dispatch_url';
  update public.app_settings set value = '' where name = 'push_quiet_hours_vn';
  update public.app_settings set value = '4' where name = 'push_daily_cap';
  -- turns_pending đứng thay cho loại tin đẩy bất kỳ (digest, survey_full kiểm ở N7, N8)
  update public.app_settings set value = 'digest,survey_full,turns_pending' where name = 'push_kinds';
  select value into v_secret from public.app_secrets where name = 'plugin';
  assert coalesce(v_secret, '') <> '', 'N0: thiếu app_secrets plugin';
  v_a := pg_temp.nt1_user('a');
  v_b := pg_temp.nt1_user('b');
  v_c := pg_temp.nt1_user('c');

  -- N1. Đăng ký thiết bị: chuyển chủ khi đổi tài khoản, tối đa 5 thiết bị
  v_r := pg_temp.nt1_sub(v_a, 'a1');
  assert (v_r ->> 'active_devices')::integer = 1, format('N1: A phải có 1 thiết bị: %s', v_r);
  perform pg_temp.nt1_as(v_a);
  begin
    perform public.fn_push_subscribe('http://push.example.test/x', 'k', 'a', 'other', null);
    raise exception 'N1: endpoint không phải https phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  -- Tin đang chờ của A trên máy a1, rồi B đăng nhập trên cùng máy
  perform public.fn__notify(v_a, 'turns_pending', 'NT1 chờ', 'x', '/poster/surveys', 'nt1:' || v_a || ':own');
  assert exists (select 1 from public.push_outbox where user_id = v_a and status = 'queued'), 'N1: A phải có tin chờ';
  v_r := pg_temp.nt1_sub(v_b, 'a1');
  assert (select user_id from public.push_subscriptions where endpoint = 'https://push.example.test/a1') = v_b,
    'N1: máy a1 phải chuyển sang B';
  assert not exists (select 1 from public.push_outbox where user_id = v_a and status in ('queued', 'sending')),
    'N1: tin còn chờ của A trên máy a1 phải bị bỏ qua';
  assert (select last_error from public.push_outbox where user_id = v_a limit 1) = 'owner_changed', 'N1: lý do phải là owner_changed';
  -- A đăng ký 6 máy khác: chỉ 5 máy mới nhất còn bật, máy cũ nhất bị tắt
  for i in 1..6 loop
    v_r := pg_temp.nt1_sub(v_a, 'd' || i);
    update public.push_subscriptions set created_at = now() - make_interval(mins => 10 - i)
     where endpoint = 'https://push.example.test/d' || i;
  end loop;
  assert (v_r ->> 'active_devices')::integer = 5, format('N1: tối đa 5 thiết bị: %s', v_r);
  assert (select disabled_at is not null from public.push_subscriptions where endpoint = 'https://push.example.test/d1'),
    'N1: máy cũ nhất (d1) phải bị tắt';
  -- Tắt một máy
  perform pg_temp.nt1_as(v_a);
  assert public.fn_push_unsubscribe('https://push.example.test/d6'), 'N1: tắt máy d6 phải được';
  assert not public.fn_push_unsubscribe('https://push.example.test/a1'), 'N1: không tắt được máy của người khác';
  perform public.fn_push_unsubscribe('https://push.example.test/d5');
  perform public.fn_push_unsubscribe('https://push.example.test/d4');
  perform public.fn_push_unsubscribe('https://push.example.test/d3');
  -- Còn lại: A có đúng 1 máy đang bật (d2)
  assert (select count(*) from public.push_subscriptions where user_id = v_a and disabled_at is null) = 1, 'N1: A còn 1 máy';
  v_r := public.fn_push_status();
  assert (v_r ->> 'active_devices')::integer = 1 and not (v_r ? 'endpoint'), format('N1: fn_push_status sai: %s', v_r);

  -- N2. Trigger: loại trong push_kinds thì xếp tin cho mỗi máy đang bật, loại khác (turn_accepted) thì không
  delete from public.push_outbox where user_id = v_a;
  v_ok := public.fn__notify(v_a, 'turns_pending', 'NT1 tin 1', 'Thân tin', '/poster/surveys', 'nt1:' || v_a || ':1');
  select * into v_o from public.push_outbox where user_id = v_a;
  assert found and v_o.status = 'queued' and v_o.title = 'NT1 tin 1' and v_o.url = '/poster/surveys'
     and v_o.notification_id is not null and v_o.not_before <= now(), format('N2: tin đẩy sai: %s', row_to_json(v_o));
  perform public.fn__notify(v_a, 'turn_accepted', 'NT1 chấp nhận', 'x', '/turns', 'nt1:' || v_a || ':acc');
  assert (select count(*) from public.push_outbox where user_id = v_a) = 1, 'N2: turn_accepted không được đẩy';
  -- Người không có thiết bị: không có dòng nào
  perform public.fn__notify(v_c, 'turns_pending', 'NT1 C', 'x', null, 'nt1:' || v_c || ':1');
  assert not exists (select 1 from public.push_outbox where user_id = v_c), 'N2: C không có máy thì không xếp tin';

  -- N3. Giờ yên lặng 22-7: tin lúc 23:00 chờ tới 07:00 hôm sau; lúc 03:00 chờ tới 07:00 cùng ngày; tin gộp gửi ngay
  update public.app_settings set value = '22-7' where name = 'push_quiet_hours_vn';
  v_ts := public.fn__push_not_before('survey_full', '2026-12-11 23:00:00+07');
  assert v_ts = '2026-12-12 07:00:00+07'::timestamptz, format('N3: 23:00 phải chờ tới 07:00 hôm sau, được %s', v_ts);
  v_ts := public.fn__push_not_before('survey_full', '2026-12-12 03:15:00+07');
  assert v_ts = '2026-12-12 07:00:00+07'::timestamptz, format('N3: 03:15 phải chờ tới 07:00, được %s', v_ts);
  v_ts := public.fn__push_not_before('survey_full', '2026-12-12 12:00:00+07');
  assert v_ts = '2026-12-12 12:00:00+07'::timestamptz, 'N3: 12:00 gửi ngay';
  v_ts := public.fn__push_not_before('survey_full', '2026-12-12 07:00:00+07');
  assert v_ts = '2026-12-12 07:00:00+07'::timestamptz, 'N3: 07:00 đã hết giờ yên lặng';
  v_ts := public.fn__push_not_before('digest', '2026-12-11 23:00:00+07');
  assert v_ts = '2026-12-11 23:00:00+07'::timestamptz, 'N3: tin gộp không chờ giờ yên lặng';
  update public.app_settings set value = '' where name = 'push_quiet_hours_vn';

  -- N4. Giới hạn 4 tin mỗi ngày: tin thứ 5 bị bỏ qua (daily_cap). Tin gửi thử không tính.
  for i in 2..5 loop
    perform public.fn__notify(v_a, 'turns_pending', 'NT1 tin ' || i, 'x', null, 'nt1:' || v_a || ':' || i);
  end loop;
  assert (select count(*) from public.push_outbox where user_id = v_a and status = 'queued') = 4, 'N4: 4 tin đầu phải chờ gửi';
  select * into v_o from public.push_outbox where user_id = v_a and title = 'NT1 tin 5';
  assert v_o.status = 'skipped' and v_o.last_error = 'daily_cap', format('N4: tin thứ 5 phải bị bỏ (daily_cap): %s', row_to_json(v_o));
  -- Gửi thử: không bị giới hạn ngày, kick trả no_url (không gọi mạng), tối đa 3 lần mỗi giờ
  perform pg_temp.nt1_as(v_a);
  v_r := public.fn_push_test();
  assert (v_r ->> 'queued')::integer = 1 and v_r ->> 'kick' = 'no_url', format('N4: gửi thử sai: %s', v_r);
  update public.push_outbox set created_at = created_at - interval '1 second' where user_id = v_a and kind = 'test';
  perform public.fn_push_test();
  update public.push_outbox set created_at = created_at - interval '1 second' where user_id = v_a and kind = 'test';
  perform public.fn_push_test();
  begin
    perform public.fn_push_test();
    raise exception 'N4: lần gửi thử thứ 4 trong 1 giờ phải bị chặn';
  exception when sqlstate 'FB032' then null;
  end;
  perform pg_temp.nt1_as(v_c);
  begin
    perform public.fn_push_test();
    raise exception 'N4: chưa có thiết bị thì không gửi thử được';
  exception when sqlstate 'FB004' then null;
  end;

  -- N5. Nhận việc: sai mã bí mật bị chặn; chưa tới not_before thì không nhận; kẹt "sending" quá 10 phút nhận lại;
  --     đã thử 3 lần thì failed
  begin
    perform public.fn_push_claim('sai-ma-' || gen_random_uuid()::text, 10);
    raise exception 'N5: sai mã bí mật phải bị chặn';
  exception when sqlstate 'FB003' then null;
  end;
  delete from public.push_outbox where user_id = v_a and kind = 'test';
  update public.push_outbox set not_before = now() + interval '1 hour' where user_id = v_a and title = 'NT1 tin 4';
  v_r := public.fn_push_claim(v_secret, 500);
  select array_agg(id) into v_ids from public.push_outbox where user_id = v_a and status = 'sending';
  assert coalesce(array_length(v_ids, 1), 0) = 3, format('N5: phải nhận 3 tin đến hạn của A, được %s', v_ids);
  assert (select bool_and(attempts = 1 and claimed_at is not null) from public.push_outbox where id = any (v_ids)), 'N5: attempts 1';
  assert (select status from public.push_outbox where user_id = v_a and title = 'NT1 tin 4') = 'queued', 'N5: tin chưa tới giờ vẫn chờ';
  select elem into v_r from jsonb_array_elements(public.fn_push_claim(v_secret, 500)) elem where (elem ->> 'id')::bigint = any (v_ids);
  assert v_r is null, 'N5: tin đang gửi chưa quá 10 phút thì không nhận lại';
  update public.push_outbox set claimed_at = now() - interval '11 minutes' where id = v_ids[1];
  select elem into v_r from jsonb_array_elements(public.fn_push_claim(v_secret, 500)) elem where (elem ->> 'id')::bigint = v_ids[1];
  assert v_r is not null and v_r ->> 'endpoint' = 'https://push.example.test/d2' and v_r ? 'p256dh' and v_r ? 'auth'
     and not (v_r ? 'user_id') and not (v_r ? 'email'), format('N5: tin kẹt phải được nhận lại, đủ khóa, không có thông tin người dùng: %s', v_r);
  assert (select attempts from public.push_outbox where id = v_ids[1]) = 2, 'N5: nhận lại thì attempts 2';
  update public.push_outbox set claimed_at = now() - interval '11 minutes', attempts = 3 where id = v_ids[2];
  perform public.fn_push_claim(v_secret, 500);
  assert (select status from public.push_outbox where id = v_ids[2]) = 'failed', 'N5: thử đủ 3 lần thì failed';

  -- N6. Báo kết quả: ok -> sent; 500 -> chờ thử lại; 410 -> failed và tắt máy; lỗi 5 lần liền -> tắt máy
  v_sub := (select subscription_id from public.push_outbox where id = v_ids[1]);
  v_r := public.fn_push_report(v_secret, jsonb_build_array(
    jsonb_build_object('id', v_ids[1], 'ok', true, 'status_code', 201, 'error', null),
    jsonb_build_object('id', v_ids[3], 'ok', false, 'status_code', 500, 'error', 'server')));
  assert v_r ->> 'sent' = '1' and v_r ->> 'retry' = '1', format('N6: kết quả báo sai: %s', v_r);
  assert (select status = 'sent' and sent_at is not null from public.push_outbox where id = v_ids[1]), 'N6: ok phải sent';
  assert (select last_success_at is not null and fail_count = 1 from public.push_subscriptions where id = v_sub),
    'N6: ghi lần gửi được (rồi tin 500 cùng máy tăng đếm lỗi lên 1)';
  select * into v_o from public.push_outbox where id = v_ids[3];
  assert v_o.status = 'queued' and v_o.not_before > now() and v_o.last_status_code = 500, format('N6: lỗi 500 phải chờ thử lại: %s', row_to_json(v_o));
  -- Lỗi khác ở lần thử thứ 3 thì failed
  update public.push_outbox set status = 'sending', attempts = 3, claimed_at = now() where id = v_ids[3];
  perform public.fn_push_report(v_secret, jsonb_build_array(jsonb_build_object('id', v_ids[3], 'ok', false, 'status_code', 503)));
  assert (select status from public.push_outbox where id = v_ids[3]) = 'failed', 'N6: lần thử thứ 3 lỗi thì failed';
  -- Báo lại một dòng không ở "sending" thì bỏ qua
  v_r := public.fn_push_report(v_secret, jsonb_build_array(jsonb_build_object('id', v_ids[1], 'ok', false, 'status_code', 410)));
  assert v_r ->> 'failed' = '0' and (select status from public.push_outbox where id = v_ids[1]) = 'sent', 'N6: dòng đã sent không đổi';
  -- 410: tắt máy, bỏ các tin còn chờ của máy đó
  update public.push_outbox set status = 'sending', claimed_at = now() where id = v_ids[3];
  v_r := public.fn_push_report(v_secret, jsonb_build_array(jsonb_build_object('id', v_ids[3], 'ok', false, 'status_code', 410, 'error', 'gone')));
  assert v_r ->> 'disabled' = '1', format('N6: 410 phải tắt máy: %s', v_r);
  assert (select disabled_at is not null from public.push_subscriptions where id = v_sub), 'N6: máy phải bị tắt';
  assert (select status from public.push_outbox where user_id = v_a and title = 'NT1 tin 4') = 'skipped', 'N6: tin chờ của máy đã tắt bị bỏ';
  -- Lỗi 5 lần liền: tắt máy (máy a1 của B)
  perform public.fn__notify(v_b, 'turns_pending', 'NT1 B', 'x', null, 'nt1:' || v_b || ':1');
  select id, subscription_id into v_oid, v_sub from public.push_outbox where user_id = v_b and status = 'queued';
  for i in 1..5 loop
    update public.push_outbox set status = 'sending', attempts = 1, claimed_at = now() where id = v_oid;
    perform public.fn_push_report(v_secret, jsonb_build_array(jsonb_build_object('id', v_oid, 'ok', false, 'status_code', 502)));
  end loop;
  assert (select disabled_at is not null and fail_count = 5 from public.push_subscriptions where id = v_sub), 'N6: lỗi 5 lần liền phải tắt máy';
  -- Bấm vào thông báo: chỉ ghi cho chủ tin, đánh dấu thông báo đã đọc
  perform pg_temp.nt1_as(v_c);
  perform public.fn_push_clicked(v_ids[1]);
  assert (select clicked_at is null from public.push_outbox where id = v_ids[1]), 'N6: người khác không ghi được lần bấm';
  perform pg_temp.nt1_as(v_a);
  perform public.fn_push_clicked(v_ids[1]);
  assert (select clicked_at is not null from public.push_outbox where id = v_ids[1]), 'N6: chủ tin bấm phải ghi clicked_at';
  assert (select n.read_at is not null from public.notifications n join public.push_outbox o on o.notification_id = n.id where o.id = v_ids[1]),
    'N6: bấm thông báo đẩy thì thông báo trong app thành đã đọc';
  -- Không còn việc đến hạn của người test: kick trả idle hoặc no_url (không bao giờ gọi mạng khi url rỗng)
  assert public.fn__push_kick() in ('idle', 'no_url'), 'N6: kick phải idle hoặc no_url';
end;
$$;

do $$
declare
  v_adm    uuid;
  v_p      uuid;   -- người đăng có lượt mới
  v_f      uuid;   -- người điền cho P, có form P điền được
  v_x      uuid;   -- không có gì: không nhận tin gộp
  v_sp     uuid;
  v_sf     uuid;
  v_local  timestamp := now() at time zone 'Asia/Ho_Chi_Minh';
  v_slot   timestamptz;
  v_r      jsonb;
  v_n      public.notifications%rowtype;
  v_from   text;
  v_ids    uuid[];
  v_list   uuid[];
  v_q      uuid[];
  v_s      uuid[];
  i        integer;
begin
  -- N7. Tin gộp 08:00 và 20:00
  update public.app_settings set value = '' where name = 'push_dispatch_url';
  update public.app_settings set value = '' where name = 'push_quiet_hours_vn';
  update public.app_settings set value = '8,20' where name = 'digest_hours_vn';
  -- Batch TT2: N7 kiểm bản tóm tắt v1 (NT1). Đã bật bản v2 thì tắt trong giao dịch này (chưa chạy TT2 thì không có dòng nào).
  update public.app_settings set value = 'off' where name = 'digest_reconcile_v2';
  update public.app_settings set value = 'digest,survey_full' where name = 'push_kinds';
  update public.app_settings set value = '4' where name = 'push_daily_cap';
  v_adm := pg_temp.nt1_user('adm');
  update public.profiles set is_admin = true where id = v_adm;
  v_p := pg_temp.nt1_user('p');
  v_f := pg_temp.nt1_user('f');
  v_x := pg_temp.nt1_user('x');
  v_sp := pg_temp.nt1_open(v_p, 'NT1 form của P', 5, v_adm);
  v_sf := pg_temp.nt1_open(v_f, 'NT1 form của F', 2, v_adm);
  perform pg_temp.nt1_submit(v_f, v_sp);                      -- F điền cho P: P có 1 lượt mới, 1 lượt chờ đối soát
  perform pg_temp.nt1_sub(v_p, 'p1');                         -- P đã bật thông báo
  -- Mốc gần nhất sau bây giờ (08:00 hoặc 20:00 giờ VN): lượt vừa nộp nằm trong cửa sổ (mốc trước, mốc này]
  select min(c) at time zone 'Asia/Ho_Chi_Minh' into v_slot
    from unnest(array[date_trunc('day', v_local) + interval '8 hours', date_trunc('day', v_local) + interval '20 hours',
                      date_trunc('day', v_local) + interval '32 hours']) c
   where c > v_local;
  v_from := case when extract(hour from v_slot at time zone 'Asia/Ho_Chi_Minh') = 8 then 'Từ 20:00 hôm qua' else 'Từ 8:00 hôm nay' end;

  -- Ngoài giờ gộp thì bỏ qua
  v_r := public.fn__run_digest(v_slot + interval '2 hours 30 minutes');
  assert (v_r ->> 'skipped')::boolean, format('N7: ngoài 08:00/20:00 phải skipped: %s', v_r);
  assert not exists (select 1 from public.notifications where user_id = v_p and kind = 'digest'), 'N7: skipped thì không tạo tin';

  -- Đúng giờ gộp: đếm đúng, chữ đúng, có tin đẩy
  v_r := public.fn__run_digest(v_slot + interval '3 minutes');
  assert not (v_r ->> 'skipped')::boolean, format('N7: đúng giờ gộp không được skipped: %s', v_r);
  select * into v_n from public.notifications where user_id = v_p and kind = 'digest';
  assert found, 'N7: P phải có tin gộp';
  assert v_n.title = 'Form của bạn có 1 lượt điền mới', format('N7: tiêu đề sai: %s', v_n.title);
  assert v_n.body = v_from || ': 1 lượt mới ở 1 form. 1 lượt đang chờ bạn đối soát. '
                     || '1 người từng điền cho bạn đang cần lượt, tranh thủ điền lại nha.', format('N7: nội dung sai: %s', v_n.body);
  assert v_n.link = '/poster/surveys', format('N7: còn lượt chờ đối soát thì dẫn tới /poster/surveys: %s', v_n.link);
  assert v_n.body !~* 'điểm', 'N7: không dùng chữ "điểm"';
  assert v_n.dedupe_key = format('digest:%s:%s:%s', v_p, to_char(v_slot at time zone 'Asia/Ho_Chi_Minh', 'YYYY-MM-DD'),
                                 extract(hour from v_slot at time zone 'Asia/Ho_Chi_Minh')::integer), format('N7: dedupe sai: %s', v_n.dedupe_key);
  assert exists (select 1 from public.push_outbox o where o.notification_id = v_n.id and o.kind = 'digest' and o.status = 'queued'
                   and o.not_before <= now()), 'N7: tin gộp phải vào hàng đợi đẩy, gửi ngay';
  assert not exists (select 1 from public.notifications where user_id = v_f and kind = 'digest'), 'N7: F không có gì thì không nhận tin';
  assert not exists (select 1 from public.notifications where user_id = v_x and kind = 'digest'), 'N7: X không có gì thì không nhận tin';
  -- Chạy lại cùng mốc: không tạo trùng
  perform public.fn__run_digest(v_slot + interval '40 minutes');
  assert (select count(*) from public.notifications where user_id = v_p and kind = 'digest') = 1, 'N7: chạy lại không tạo trùng';
  -- Mốc sau (12 giờ): không có lượt mới, đã nhắc điền lại trong 24 giờ: không tạo tin chỉ để nhắc lại
  perform public.fn__run_digest(v_slot + interval '12 hours');
  assert (select count(*) from public.notifications where user_id = v_p and kind = 'digest') = 1,
    'N7: tin chỉ nhắc điền lại không lặp trong 24 giờ';
  -- Sau 24 giờ: được nhắc lại
  perform public.fn__run_digest(v_slot + interval '24 hours');
  select * into v_n from public.notifications where user_id = v_p and kind = 'digest' order by id desc limit 1;
  assert (select count(*) from public.notifications where user_id = v_p and kind = 'digest') = 2
     and v_n.title = 'Có người đang chờ bạn điền lại', format('N7: sau 24 giờ phải nhắc điền lại: %s', v_n.title);
  -- turn_accepted không đẩy ra điện thoại
  perform public.fn__notify(v_p, 'turn_accepted', 'NT1', 'x', '/turns', 'nt1:' || v_p || ':acc');
  assert not exists (select 1 from public.push_outbox where user_id = v_p and kind = 'turn_accepted'), 'N7: turn_accepted không đẩy';
  -- fn_reciprocity_for_me không đổi: cùng danh sách form với fn__reciprocity_available
  perform pg_temp.nt1_as(v_p);
  select coalesce(array_agg((x ->> 'survey_id')::uuid order by x ->> 'survey_id'), '{}') into v_list
    from jsonb_array_elements(public.fn_reciprocity_for_me() -> 'available') x;
  select coalesce(array_agg(a.survey_id order by a.survey_id::text), '{}') into v_ids from public.fn__reciprocity_available(v_p) a;
  assert v_ids = v_list and v_sf = any (v_ids), format('N7: fn__reciprocity_available (%s) khác fn_reciprocity_for_me (%s)', v_ids, v_list);

  -- N8. Tin "Form đủ lượt rồi!": chỉ khi đóng vì quota_met, không tính form seed, test
  for i in 1..4 loop
    v_q[i] := pg_temp.nt1_user('q' || i);
    v_s[i] := pg_temp.nt1_open(v_q[i], 'NT1 đủ lượt ' || i, 3, v_adm);
  end loop;
  perform pg_temp.nt1_sub(v_q[1], 'q1');
  update public.surveys set is_seed = true where id = v_s[3];
  update public.surveys set is_test = true where id = v_s[4];
  update public.surveys set status = 'closed', close_reason = 'quota_met', closed_at = now() where id in (v_s[1], v_s[3], v_s[4]);
  update public.surveys set status = 'closed', close_reason = 'owner_closed', closed_at = now() where id = v_s[2];
  set constraints public.surveys_full_notify immediate;   -- chạy ngay trigger hoãn (bình thường chạy lúc commit)
  set constraints public.surveys_full_notify deferred;
  select * into v_n from public.notifications where user_id = v_q[1] and kind = 'survey_full';
  assert found and v_n.title = 'Form đủ lượt rồi!' and v_n.body = '"NT1 đủ lượt 1" đã đủ 3 lượt. Vào xem kết quả nhé.'
     and v_n.link = '/poster/surveys/' || v_s[1] and v_n.dedupe_key like 'survey:' || v_s[1] || ':full:%',
    format('N8: tin đủ lượt sai: %s', row_to_json(v_n));
  assert exists (select 1 from public.push_outbox where notification_id = v_n.id and status = 'queued'), 'N8: tin đủ lượt phải được đẩy';
  assert not exists (select 1 from public.notifications where user_id in (v_q[2], v_q[3], v_q[4]) and kind = 'survey_full'),
    'N8: đóng sớm, form seed, form test không có tin đủ lượt';

  -- N9. Banner: đúng số, chỉ có tiêu đề và link form của người kia, không có thông tin cá nhân
  perform pg_temp.nt1_as(v_p);
  v_r := public.fn_home_banner();
  assert (select array_agg(k order by k) from jsonb_object_keys(v_r) k)
         = array['forms_with_new', 'new_fills_24h', 'recip_count', 'recip_first', 'recip_forms'], format('N9: khóa lạ: %s', v_r);
  assert (v_r ->> 'new_fills_24h')::integer = 1 and (v_r ->> 'forms_with_new')::integer = 1
     and (v_r ->> 'recip_count')::integer = 1 and (v_r ->> 'recip_forms')::integer = 1, format('N9: số sai: %s', v_r);
  assert (select array_agg(k order by k) from jsonb_object_keys(v_r -> 'recip_first') k) = array['link', 'title']
     and v_r -> 'recip_first' ->> 'title' = 'NT1 form của F'
     and v_r -> 'recip_first' ->> 'link' = '/s/' || (select share_slug from public.surveys where id = v_sf), format('N9: recip_first sai: %s', v_r);
  assert v_r::text not like '%' || v_f::text || '%' and v_r::text not like '%@example.test%' and v_r::text not like '%UEH%',
    'N9: banner không được có id, email hay hồ sơ người khác';
  perform pg_temp.nt1_as(v_x);
  v_r := public.fn_home_banner();
  assert (v_r ->> 'recip_count')::integer = 0 and (v_r ->> 'new_fills_24h')::integer = 0 and v_r -> 'recip_first' = 'null'::jsonb,
    format('N9: X không có gì: %s', v_r);
  -- Số liệu quản trị: chỉ quản trị gọi được
  begin
    perform public.fn_admin_push_stats();
    raise exception 'N9: người thường không gọi được fn_admin_push_stats';
  exception when sqlstate 'FB015' or sqlstate 'PT015' then null;
  end;
  perform pg_temp.nt1_as(v_adm);
  v_r := public.fn_admin_push_stats();
  assert v_r ? 'pinned_by_platform' and v_r ? 'push_users' and v_r ? 'by_kind' and v_r ? 'digests', format('N9: thống kê thiếu: %s', v_r);
end;
$$;

rollback;
