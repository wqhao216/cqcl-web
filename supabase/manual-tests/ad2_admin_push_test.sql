-- Kiểm thử Batch AD2: thông báo riêng cho người quản trị và đẩy ra điện thoại.
-- Chạy SAU migration 20261212120000_ad2_admin_push.sql, ở tab khác của SQL Editor. Đạt: "Success. No rows returned".
-- Không đạt: SQL Editor báo lỗi kèm mã A0 đến A8.
-- Tự bọc begin/rollback: tài khoản, form, lượt, đơn, khiếu nại, góp ý, thông báo test không được lưu lại.
-- KHÔNG gửi tin đẩy thật: push_dispatch_url đặt '' nên fn__push_kick trả 'no_url', không gọi mạng.
-- Cần chạy trước mốc max_deadline (25/12) để form test mở được.
begin;

create function pg_temp.ad2_as(p_user uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
end;
$$;

-- Người dùng đã xong onboarding (email miền example.test, không phải email thật)
create function pg_temp.ad2_user(p_tag text) returns uuid language plpgsql as $$
declare
  u uuid := gen_random_uuid();
begin
  insert into auth.users (id, email, aud, role)
  values (u, 'ad2-' || p_tag || '-' || left(u::text, 8) || '@example.test', 'authenticated', 'authenticated');
  update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
  perform pg_temp.ad2_as(u);
  perform public.fn_accept_terms(true, true, true);
  perform public.fn_complete_onboarding();
  return u;
end;
$$;

create function pg_temp.ad2_sub(p_user uuid, p_ep text) returns void language plpgsql as $$
begin
  perform pg_temp.ad2_as(p_user);
  perform public.fn_push_subscribe('https://push.example.test/' || p_ep, 'BKey' || p_ep, 'Auth' || p_ep, 'android_chrome', 'AD2 test');
end;
$$;

-- Form mở (quản trị duyệt), link ngoài Google có đuôi ngẫu nhiên
create function pg_temp.ad2_open(p_poster uuid, p_title text, p_turns integer, p_admin uuid) returns uuid language plpgsql as $$
declare
  v_id uuid;
  v_r  jsonb;
begin
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline,
                              ack_72h_rule, submitted_at, target_criteria)
  values (p_poster, 'pending_review', p_title,
          'https://forms.office.com/r/AD2' || replace(gen_random_uuid()::text, '-', ''),
          4, p_turns, least(now() + interval '2 days', public.fn__max_deadline()), true, now(), '{}'::jsonb)
  returning id into v_id;
  perform pg_temp.ad2_as(p_admin);
  v_r := public.fn_admin_review_survey(v_id, 'approve', 4, null, array[true, true, true, true, true, true]);
  if v_r ->> 'result' <> 'open' then
    raise exception 'A0: không mở được form %: %', p_title, v_r;
  end if;
  return v_id;
end;
$$;

create function pg_temp.ad2_submit(p_uid uuid, p_survey uuid) returns uuid language plpgsql as $$
declare
  v_r jsonb;
begin
  perform pg_temp.ad2_as(p_uid);
  v_r := public.fn_start_turn(p_survey, '{}'::jsonb);
  if v_r ->> 'result' not in ('started', 'resumed') then
    raise exception 'A0: không bắt đầu được lượt: %', v_r;
  end if;
  perform public.fn_report_submitted((v_r ->> 'turn_id')::uuid);
  return (v_r ->> 'turn_id')::uuid;
end;
$$;

-- Số thông báo một loại của một người
create function pg_temp.ad2_count(p_user uuid, p_kind text) returns integer language sql as $$
  select count(*)::integer from public.notifications where user_id = p_user and kind = p_kind;
$$;

do $$
declare
  v_adm   uuid;   -- quản trị 1, đã bật thông báo
  v_adm2  uuid;   -- quản trị 2, cũng là người mua một đơn
  v_p     uuid;   -- người đăng form
  v_f1    uuid;
  v_f2    uuid;
  v_f3    uuid;
  v_u     uuid;   -- người dùng thường, đã bật thông báo
  v_s     uuid;
  v_t1    uuid;
  v_t2    uuid;
  v_t3    uuid;
  v_o1    uuid;
  v_o2    uuid;
  v_job   bigint;
  v_n     public.notifications%rowtype;
  v_r     jsonb;
  v_local timestamp := now() at time zone 'Asia/Ho_Chi_Minh';
  v_at8   timestamptz;
  v_cnt   integer;
begin
  -- A0. Chuẩn bị
  assert to_regprocedure('public.fn__notify_admins(text,text,text,text,text,uuid[])') is not null, 'A0: chưa chạy migration AD2';
  update public.app_settings set value = '' where name = 'push_dispatch_url';
  update public.app_settings set value = '' where name = 'admin_push_quiet_hours_vn';
  update public.app_settings set value = '' where name = 'push_quiet_hours_vn';
  update public.app_settings set value = '4' where name = 'push_daily_cap';
  update public.app_settings set value = '8,20' where name = 'admin_digest_hours_vn';
  update public.app_settings set value = 'digest,survey_full' where name = 'push_kinds';
  update public.app_settings
     set value = 'admin_survey_pending,admin_extension_pending,admin_survey_extended,admin_order,admin_dispute,'
              || 'admin_ops_review,admin_feedback,admin_system,admin_digest'
   where name = 'admin_push_kinds';
  v_adm := pg_temp.ad2_user('adm');
  v_adm2 := pg_temp.ad2_user('adm2');
  update public.profiles set is_admin = true where id in (v_adm, v_adm2);
  v_p := pg_temp.ad2_user('p');
  v_f1 := pg_temp.ad2_user('f1');
  v_f2 := pg_temp.ad2_user('f2');
  v_f3 := pg_temp.ad2_user('f3');
  v_u := pg_temp.ad2_user('u');
  perform pg_temp.ad2_sub(v_adm, 'adm');
  perform pg_temp.ad2_sub(v_u, 'u');
  v_s := pg_temp.ad2_open(v_p, 'AD2 form của P', 5, v_adm);
  v_t1 := pg_temp.ad2_submit(v_f1, v_s);
  v_t2 := pg_temp.ad2_submit(v_f2, v_s);
  v_t3 := pg_temp.ad2_submit(v_f3, v_s);

  -- A1. Đơn Gói Tăng tốc mới: mọi quản trị trừ người mua nhận tin, có số tiền dạng 45.000đ
  insert into public.boost_orders (survey_id, buyer_id, packs, points_per_turn, turns, unit_price_vnd, amount_vnd, status)
  values (v_s, v_p, 1, 1, 30, 1500, 45000, 'supply_check') returning id into v_o1;
  select * into v_n from public.notifications where user_id = v_adm and kind = 'admin_order';
  assert found and v_n.title = 'Đơn Gói Tăng tốc mới cần kiểm suất' and v_n.body like '%45.000đ%' and v_n.body like '%AD2 form của P%'
     and v_n.link = '/admin', format('A1: tin đơn mới sai: %s', row_to_json(v_n));
  assert pg_temp.ad2_count(v_adm2, 'admin_order') = 1, 'A1: quản trị 2 cũng phải nhận tin đơn mới';
  assert pg_temp.ad2_count(v_p, 'admin_order') = 0, 'A1: người mua (không phải quản trị) không nhận tin quản trị';
  -- Quản trị 2 tự mua: quản trị 2 không nhận, quản trị 1 nhận
  insert into public.boost_orders (survey_id, buyer_id, packs, points_per_turn, turns, unit_price_vnd, amount_vnd, status,
                                   transfer_code, qr_expires_at)
  values (v_s, v_adm2, 1, 1, 30, 1500, 45000, 'awaiting_payment', 'AD2' || left(md5(random()::text), 8), now() + interval '1 hour')
  returning id into v_o2;
  assert pg_temp.ad2_count(v_adm, 'admin_order') = 2 and pg_temp.ad2_count(v_adm2, 'admin_order') = 1,
    'A1: quản trị không nhận tin về đơn của chính mình';
  -- Người mua báo đã chuyển khoản
  update public.boost_orders set status = 'awaiting_payment', transfer_code = 'AD2' || left(md5(random()::text), 8),
                                 qr_expires_at = now() + interval '1 hour' where id = v_o1;
  update public.boost_orders set status = 'awaiting_confirm', paid_marked_at = now() where id = v_o1;
  select * into v_n from public.notifications where user_id = v_adm and kind = 'admin_order' order by id desc limit 1;
  assert v_n.title = 'Người mua báo đã chuyển khoản' and v_n.body like '%45.000đ, mã chuyển khoản AD2%',
    format('A1: tin chuyển khoản sai: %s', row_to_json(v_n));
  -- Đơn cần hoàn tiền
  update public.boost_orders
     set status = 'refund_due', bank_ref = 'AD2REF' || left(md5(random()::text), 6), activated_at = now(),
         delivery_ends_at = now(), settled_at = now(), delivered_turns = 20, refund_vnd = 15000
   where id = v_o1;
  select * into v_n from public.notifications where user_id = v_adm and kind = 'admin_order' order by id desc limit 1;
  assert v_n.title = 'Đơn cần hoàn tiền' and v_n.body like 'Hoàn 15.000đ%' and v_n.body like '%Giao được 20 trên 30 lượt.%',
    format('A1: tin hoàn tiền sai: %s', row_to_json(v_n));
  -- Cập nhật không đổi trạng thái thì không có tin mới
  v_cnt := pg_temp.ad2_count(v_adm, 'admin_order');
  update public.boost_orders set refund_vnd = 15000 where id = v_o1;
  update public.boost_orders set status = 'refund_due' where id = v_o1;
  assert pg_temp.ad2_count(v_adm, 'admin_order') = v_cnt, 'A1: không đổi trạng thái thì không báo';

  -- A2. Khiếu nại mới
  insert into public.disputes (turn_id, survey_id, filler_id, message)
  values (v_t1, v_s, v_f1, 'Em đã điền đúng mã mà bị từ chối');
  select * into v_n from public.notifications where user_id = v_adm and kind = 'admin_dispute';
  assert found and v_n.title = 'Khiếu nại mới' and v_n.body like '%"Em đã điền đúng mã mà bị từ chối"%' and v_n.body like '%48 giờ%',
    format('A2: tin khiếu nại sai: %s', row_to_json(v_n));

  -- A3. Lượt chờ vận hành: 2 lượt cùng form trong 1 giờ thì chỉ 1 tin
  update public.turns set status = 'ops_review', ops_reasons = array['unmatched'] where id in (v_t2, v_t3);
  assert pg_temp.ad2_count(v_adm, 'admin_ops_review') = 1, 'A3: gom theo form, 1 tin mỗi giờ';
  select * into v_n from public.notifications where user_id = v_adm and kind = 'admin_ops_review';
  -- Batch MG2: số giờ đọc từ app_config.ops_hours (48 từ 12/12/2026), không còn ghi cứng 120
  assert v_n.body like '%"AD2 form của P"%quá ' || public.fn__config('ops_hours') || ' giờ%24 giờ%', format('A3: nội dung sai: %s', v_n.body);

  -- A4. Góp ý: chung thì báo; chấm 4 sao, NPS 8, NPS 3 không lời nhắn thì không; chấm 1 sao, NPS 3 có lời nhắn thì báo
  insert into public.feedback (user_id, kind, message, page) values (v_u, 'general', 'Nút gửi form bị lỗi', '/surveys');
  insert into public.feedback (user_id, kind, rating, turn_id) values (v_f1, 'turn', 4, v_t1);
  insert into public.feedback (user_id, kind, score) values (v_f2, 'nps', 8);
  insert into public.feedback (user_id, kind, score) values (v_f3, 'nps', 3);
  assert pg_temp.ad2_count(v_adm, 'admin_feedback') = 1, 'A4: chỉ góp ý chung được báo';
  select * into v_n from public.notifications where user_id = v_adm and kind = 'admin_feedback';
  assert v_n.title = 'Góp ý mới' and v_n.body = '"Nút gửi form bị lỗi" (trang /surveys)', format('A4: góp ý sai: %s', v_n.body);
  insert into public.feedback (user_id, kind, rating, turn_id) values (v_f2, 'turn', 1, v_t2);
  insert into public.feedback (user_id, kind, score, message) values (v_u, 'nps', 3, 'Khó dùng');
  assert pg_temp.ad2_count(v_adm, 'admin_feedback') = 3, 'A4: chấm 1 sao và NPS thấp có lời nhắn phải được báo';
  assert exists (select 1 from public.notifications where user_id = v_adm and title = 'Lượt điền bị chấm 1 sao'), 'A4: tiêu đề 1 sao';

  -- A5. Lỗi tác vụ định kỳ: báo, tối đa 1 tin mỗi giờ
  insert into public.job_runs default values returning id into v_job;
  assert pg_temp.ad2_count(v_adm, 'admin_system') = 0, 'A5: chạy không lỗi thì không báo';
  update public.job_runs set error = 'boost: lỗi thử' where id = v_job;
  update public.job_runs set error = 'boost: lỗi thử lần 2' where id = v_job;
  assert pg_temp.ad2_count(v_adm, 'admin_system') = 1, 'A5: lỗi trong cùng giờ chỉ báo 1 lần';
  select * into v_n from public.notifications where user_id = v_adm and kind = 'admin_system';
  assert v_n.title = 'Tác vụ định kỳ báo lỗi' and v_n.body like '%boost: lỗi thử%', format('A5: nội dung sai: %s', v_n.body);

  -- A6. Đẩy ra điện thoại: mọi tin quản trị của adm đều vào hàng đợi, không bị giới hạn 4 tin mỗi ngày, gửi ngay
  select count(*) into v_cnt from public.notifications where user_id = v_adm and kind like 'admin\_%';
  assert v_cnt >= 8, format('A6: chuẩn bị phải có từ 8 tin quản trị, có %s', v_cnt);
  assert (select count(*) from public.push_outbox where user_id = v_adm and kind like 'admin\_%' and status = 'queued'
            and not_before <= now()) = v_cnt, 'A6: mọi tin quản trị phải được đẩy, không giới hạn, không chờ';
  -- Tin người dùng của quản trị không bị tin quản trị chiếm giới hạn ngày
  perform public.fn__notify(v_adm, 'survey_full', 'AD2 đủ lượt', 'x', '/poster/surveys', 'ad2:' || v_adm || ':full');
  assert (select status from public.push_outbox o join public.notifications n on n.id = o.notification_id
           where n.dedupe_key = 'ad2:' || v_adm || ':full') = 'queued', 'A6: tin quản trị không tính vào giới hạn ngày';
  -- Người không phải quản trị không bao giờ nhận tin quản trị trên điện thoại
  perform public.fn__notify(v_u, 'admin_order', 'AD2 lạc', 'x', '/admin', 'ad2:' || v_u || ':stray');
  assert not exists (select 1 from public.push_outbox where user_id = v_u and kind like 'admin\_%'), 'A6: người thường không được đẩy tin quản trị';
  -- Bỏ một loại khỏi admin_push_kinds: chỉ còn trong chuông, không đẩy
  update public.app_settings set value = replace(value, 'admin_feedback,', '') where name = 'admin_push_kinds';
  insert into public.feedback (user_id, kind, message) values (v_f3, 'general', 'Góp ý không đẩy');
  select * into v_n from public.notifications where user_id = v_adm and kind = 'admin_feedback' order by id desc limit 1;
  assert v_n.body like '%Góp ý không đẩy%' and not exists (select 1 from public.push_outbox where notification_id = v_n.id),
    'A6: loại không nằm trong admin_push_kinds thì không đẩy';

  -- A7. Giờ yên lặng riêng cho quản trị
  v_r := to_jsonb(public.fn__push_not_before('admin_order', '2026-12-11 23:00:00+07'));
  assert v_r = to_jsonb('2026-12-11 23:00:00+07'::timestamptz), 'A7: mặc định quản trị không có giờ yên lặng';
  update public.app_settings set value = '23-7' where name = 'admin_push_quiet_hours_vn';
  update public.app_settings set value = '22-7' where name = 'push_quiet_hours_vn';
  assert public.fn__push_not_before('admin_order', '2026-12-11 23:30:00+07') = '2026-12-12 07:00:00+07'::timestamptz,
    'A7: quản trị đặt 23-7 thì 23:30 chờ tới 07:00';
  assert public.fn__push_not_before('admin_order', '2026-12-11 22:30:00+07') = '2026-12-11 22:30:00+07'::timestamptz,
    'A7: 22:30 không nằm trong giờ yên lặng của quản trị';
  assert public.fn__push_not_before('survey_full', '2026-12-11 22:30:00+07') = '2026-12-12 07:00:00+07'::timestamptz,
    'A7: tin người dùng vẫn theo push_quiet_hours_vn';
  update public.app_settings set value = '' where name = 'admin_push_quiet_hours_vn';
  update public.app_settings set value = '' where name = 'push_quiet_hours_vn';

  -- A8. Tóm tắt cho quản trị: ngoài giờ thì bỏ qua; 08:00 thì mỗi quản trị 1 tin; chạy lại không trùng; người thường không nhận
  v_at8 := (date_trunc('day', v_local) + interval '8 hours 5 minutes') at time zone 'Asia/Ho_Chi_Minh';
  v_r := public.fn__run_admin_digest(v_at8 + interval '2 hours');
  assert (v_r ->> 'skipped')::boolean, format('A8: 10:05 phải bỏ qua: %s', v_r);
  v_r := public.fn__run_admin_digest(v_at8);
  assert not (v_r ->> 'skipped')::boolean and (v_r ->> 'pending')::integer >= 3, format('A8: 08:05 phải chạy: %s', v_r);
  select * into v_n from public.notifications where user_id = v_adm and kind = 'admin_digest';
  assert found and v_n.title ~ '^\d+ việc đang chờ quản trị$' and v_n.body like 'Đang chờ:%khiếu nại%lượt chờ vận hành%'
     and v_n.body like '%24 giờ qua:%' and v_n.body !~* 'điểm', format('A8: tóm tắt sai: %s | %s', v_n.title, v_n.body);
  assert exists (select 1 from public.push_outbox where notification_id = v_n.id and status = 'queued'), 'A8: tóm tắt phải được đẩy';
  assert pg_temp.ad2_count(v_adm2, 'admin_digest') = 1, 'A8: quản trị 2 cũng nhận tóm tắt';
  perform public.fn__run_admin_digest(v_at8 + interval '30 minutes');
  assert pg_temp.ad2_count(v_adm, 'admin_digest') = 1, 'A8: chạy lại cùng giờ không tạo trùng';
  assert not exists (select 1 from public.notifications where kind = 'admin_digest'
                       and user_id in (v_p, v_u, v_f1, v_f2, v_f3)), 'A8: người thường không nhận tóm tắt';
end;
$$;

rollback;
