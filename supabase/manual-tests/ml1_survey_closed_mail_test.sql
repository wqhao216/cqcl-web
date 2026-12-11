-- Kiểm thử Batch ML1: form đóng thì xếp mail vào hàng đợi survey_mails và gọi Brevo qua pg_net.
-- Chạy SAU migration 20261212100000_ml1_survey_closed_mail.sql. Đạt: "Success. No rows returned".
-- Không đạt: SQL Editor báo lỗi kèm mã M0 đến M7.
-- Tự bọc begin/rollback: tài khoản, form, hàng đợi, cấu hình test không được lưu lại.
-- KHÔNG gửi mail thật: pg_net chỉ gửi yêu cầu sau khi giao dịch commit, file này rollback nên yêu cầu bị hủy.
begin;

create function pg_temp.ml1_as(p_user uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
end;
$$;

do $$
declare
  v_dl    timestamptz := least(now() + interval '2 days', public.fn__max_deadline());
  v_ok6   boolean[] := array[true, true, true, true, true, true];
  v_tag   text := replace(gen_random_uuid()::text, '-', '');
  v_adm   uuid := gen_random_uuid();
  v_p1    uuid := gen_random_uuid();
  v_p2    uuid := gen_random_uuid();
  v_a     uuid;
  v_b     uuid;
  v_r     jsonb;
  v_m     public.survey_mails%rowtype;
  v_key   boolean;
  v_res   text;
  v_n     integer;
  u       uuid;
begin
  -- M0. Chuẩn bị
  assert to_regclass('public.survey_mails') is not null, 'M0: chưa chạy migration ML1';
  if now() > public.fn__max_deadline() - interval '3 hours' then
    raise exception 'M0: test cần chạy trước mốc max_deadline ít nhất 3 giờ';
  end if;
  foreach u in array array[v_adm, v_p1, v_p2] loop
    insert into auth.users (id, email, aud, role, raw_user_meta_data)
    values (u, 'ml1-' || u::text || '@fb.local', 'authenticated', 'authenticated',
            case when u = v_p2 then '{"full_name":"Lê Thị Test"}'::jsonb else '{}'::jsonb end);
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform pg_temp.ml1_as(u);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  update public.profiles set is_admin = true where id = v_adm;
  update public.app_settings set value = '987654' where name = 'mail_closed_template_id';
  update public.app_settings set value = '987655' where name = 'mail_closed_other_template_id';
  update public.app_settings set value = 'quota_met' where name = 'mail_closed_reasons';
  v_key := exists (select 1 from vault.decrypted_secrets where name = 'brevo_api_key' and coalesce(decrypted_secret, '') <> '');

  -- Hai form đang mở của 2 người đăng
  perform pg_temp.ml1_as(v_p1);
  v_a := public.fn_save_survey_draft(null, jsonb_build_object('title', 'ML1 A',
    'form_url', 'https://docs.google.com/forms/d/e/1FAIpQLSml1a' || v_tag || '/viewform',
    'declared_minutes', 4, 'turns_needed', 3, 'deadline', v_dl::text, 'ack_72h_rule', true));
  perform public.fn_set_survey_fill(v_a, 'relay', '1FAIpQLSml1a' || v_tag, '[]'::jsonb);
  v_r := public.fn_submit_survey(v_a);
  assert v_r ->> 'result' = 'pending_review', format('M0: A phải vào chờ duyệt: %s', v_r);
  perform pg_temp.ml1_as(v_p2);
  v_b := public.fn_save_survey_draft(null, jsonb_build_object('title', 'ML1 B',
    'form_url', 'https://docs.google.com/forms/d/e/1FAIpQLSml1b' || v_tag || '/viewform',
    'declared_minutes', 4, 'turns_needed', 3, 'deadline', v_dl::text, 'ack_72h_rule', true));
  perform public.fn_set_survey_fill(v_b, 'relay', '1FAIpQLSml1b' || v_tag, '[]'::jsonb);
  v_r := public.fn_submit_survey(v_b);
  assert v_r ->> 'result' = 'pending_review', format('M0: B phải vào chờ duyệt: %s', v_r);
  perform pg_temp.ml1_as(v_adm);
  perform public.fn_admin_review_survey(v_a, 'approve', 4, null, v_ok6);
  perform public.fn_admin_review_survey(v_b, 'approve', 4, null, v_ok6);
  assert (select count(*) from public.surveys where id in (v_a, v_b) and status = 'open') = 2, 'M0: A, B phải đang mở';

  -- M1. Lý do không nằm trong mail_closed_reasons thì không có mail
  perform pg_temp.ml1_as(v_p1);
  perform public.fn_close_survey(v_a, 'owner_closed');
  set constraints public.surveys_closed_mail immediate;   -- chạy ngay trigger hoãn (bình thường chạy lúc commit)
  set constraints public.surveys_closed_mail deferred;
  assert not exists (select 1 from public.survey_mails where survey_id = v_a),
    'M1: đóng sớm khi chỉ bật quota_met thì không được xếp mail';

  -- M2. Lý do có trong danh sách: xếp đúng 1 mail, đủ tham số
  update public.app_settings set value = 'quota_met, owner_closed' where name = 'mail_closed_reasons';
  perform pg_temp.ml1_as(v_p2);
  perform public.fn_close_survey(v_b, 'owner_closed');
  set constraints public.surveys_closed_mail immediate;
  set constraints public.surveys_closed_mail deferred;
  select * into v_m from public.survey_mails where survey_id = v_b;
  assert found, 'M2: phải có 1 dòng mail cho B';
  assert v_m.to_email = 'ml1-' || v_p2::text || '@fb.local', format('M2: sai người nhận %s', v_m.to_email);
  assert v_m.to_name = 'Lê Thị Test' and v_m.params ->> 'TEN' = 'Lê Thị Test', 'M2: tên phải lấy full_name Google';
  assert v_m.params ->> 'TEN_KHAO_SAT' = 'ML1 B', 'M2: sai tên khảo sát';
  assert v_m.params ->> 'DA_NHAN' = '0' and v_m.params ->> 'MUC_TIEU' = '3', format('M2: sai số lượt %s', v_m.params);
  assert v_m.params ->> 'LOI_MO' = 'đã được bạn đóng' and v_m.params ->> 'PHAN_TRAM' = '0'
     and v_m.params ->> 'BAR_W' = '1' and v_m.params ->> 'REST_W' = '99',
    format('M2: sai lời mở hoặc thanh tiến độ %s', v_m.params);
  assert (v_m.params ->> 'XU_CON')::integer = public.wallet_available(v_p2), 'M2: xu còn lại phải bằng ví';
  assert v_m.params ? 'THOI_GIAN' and v_m.params ->> 'HOAN_THANH' ~ '^\d\d:\d\d, \d\d/\d\d/\d{4}$',
    format('M2: sai định dạng thời gian %s', v_m.params);
  if v_key then
    assert v_m.status = 'sending' and v_m.request_id is not null and v_m.attempts = 1,
      format('M2: có khóa thì phải gọi Brevo ngay: %s %s', v_m.status, v_m.last_error);
  else
    assert v_m.status = 'pending' and v_m.request_id is null and v_m.last_error like '%brevo_api_key%',
      format('M2: chưa có khóa thì phải nằm chờ: %s %s', v_m.status, v_m.last_error);
  end if;

  -- M3. Chạy lại trigger cho cùng lần đóng không tạo dòng thứ 2
  update public.surveys set status = 'closed' where id = v_b;   -- không đổi gì, trigger không bắn (old = closed)
  insert into public.survey_mails (survey_id, closed_at, to_email)
  select v_b, closed_at, 'x@fb.local' from public.surveys where id = v_b
  on conflict (survey_id, kind, closed_at) do nothing;
  assert (select count(*) from public.survey_mails where survey_id = v_b) = 1, 'M3: mỗi lần đóng chỉ 1 mail';

  -- M4. Thiếu ID mẫu (B đóng sớm nên dùng mẫu "đã đóng"): không gọi Brevo, ghi lý do
  update public.app_settings set value = '' where name = 'mail_closed_other_template_id';
  update public.survey_mails set status = 'pending', request_id = null, last_error = null where id = v_m.id;
  v_res := public.fn__mail_send(v_m.id);
  assert v_res = 'no_template', format('M4: phải báo no_template, ra %s', v_res);
  update public.app_settings set value = '987655' where name = 'mail_closed_other_template_id';

  -- M5. Đọc kết quả Brevo (chỉ khi có khóa và ghi được bảng phản hồi của pg_net)
  if v_key then
    update public.survey_mails set last_try_at = now() - interval '10 minutes' where id = v_m.id;
    v_res := public.fn__mail_send(v_m.id);
    assert v_res = 'queued', format('M5: phải gửi được: %s', v_res);
    select * into v_m from public.survey_mails where id = v_m.id;
    begin
      insert into net._http_response (id, status_code, content) values (v_m.request_id, 201, '{"messageId":"<ml1@test>"}');
      perform public.fn__mail_process();
      select * into v_m from public.survey_mails where id = v_m.id;
      assert v_m.status = 'sent' and v_m.message_id = '<ml1@test>' and v_m.sent_at is not null,
        format('M5: 201 thì phải ghi sent: %s', v_m.status);
    exception when insufficient_privilege then
      raise notice 'M5: bỏ qua phần đọc phản hồi (không ghi được net._http_response)';
    end;
  end if;

  -- M6. Gửi thử tới địa chỉ khác không đụng dòng thật
  begin
    perform public.fn__mail_send_test(v_b, 'khong-hop-le');
    raise exception 'M6: email sai phải bị chặn';
  exception when raise_exception then
    if sqlerrm like 'M6:%' then raise; end if;
  end;
  v_res := public.fn__mail_send_test(v_b, 'thu@fb.local');
  assert v_res in ('queued', 'no_key'), format('M6: gửi thử ra %s', v_res);
  select count(*) into v_n from public.survey_mails where survey_id = v_b and status = 'test' and to_email = 'thu@fb.local';
  assert v_n = 1, 'M6: phải có 1 dòng test';

  -- M7. Hàm định dạng thời gian, quyền
  assert public.fn__mail_duration_vi(interval '2 days 5 hours 3 minutes') = '2 ngày 5 giờ', 'M7: 2 ngày 5 giờ';
  assert public.fn__mail_duration_vi(interval '3 hours') = '3 giờ', 'M7: 3 giờ';
  assert public.fn__mail_duration_vi(interval '1 hour 20 minutes') = '1 giờ 20 phút', 'M7: 1 giờ 20 phút';
  assert public.fn__mail_duration_vi(interval '20 seconds') = '1 phút', 'M7: dưới 1 phút ra 1 phút';
  assert not has_function_privilege('authenticated', 'public.fn__mail_send_test(uuid, text)', 'execute')
     and not has_function_privilege('anon', 'public.fn__mail_process()', 'execute')
     and not has_table_privilege('authenticated', 'public.survey_mails', 'select'),
    'M7: người dùng không được gọi hàm mail hay đọc hàng đợi';
end;
$$;

rollback;
