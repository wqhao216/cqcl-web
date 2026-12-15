-- Kiểm thử Batch PX1: nới hạn chót muộn nhất lên 23:59 ngày 25/12/2026, ghi mốc pilot_end, không gắn nhãn tài khoản mới.
-- Chạy SAU migration 20261215210000_px1_post_pilot_window.sql. Đạt: "Success. No rows returned".
-- Không đạt: SQL Editor báo lỗi kèm mã T1 đến T5.
-- Tự bọc begin/rollback: tài khoản, form và mọi thay đổi app_settings ở T5 không được lưu lại.
-- Link form có đuôi ngẫu nhiên nên không trùng form thật đang có trên database.
begin;

do $$
declare
  v_u      uuid := gen_random_uuid();
  v_tag    text := replace(gen_random_uuid()::text, '-', '');
  v_fields jsonb;
  v_s      uuid;
  v_msg    text;
  v_label  record;
begin
  -- T1. Mốc mới trong app_settings
  assert public.fn__max_deadline() = '2026-12-25 23:59:59+07'::timestamptz,
    'T1: fn__max_deadline() phải là 2026-12-25 23:59:59+07 (đã chạy migration PX1 chưa?), nhận ' || public.fn__max_deadline()::text;
  assert (select value::timestamptz from public.app_settings where name = 'pilot_end') = '2026-12-15 23:59:59+07'::timestamptz,
    'T1: app_settings.pilot_end phải là 2026-12-15 23:59:59+07';

  -- T2. Đúng mốc 25/12 23:59:59 thì qua; 26/12 00:00 bị chặn FB021, câu báo ghi mốc mới
  perform public.fn__check_deadline('2026-12-25 23:59:59+07'::timestamptz);
  begin
    perform public.fn__check_deadline('2026-12-26 00:00:00+07'::timestamptz);
    raise exception 'T2: hạn 26/12 00:00 phải báo FB021';
  exception when sqlstate 'FB021' then
    get stacked diagnostics v_msg = message_text;
    assert position('23:59 ngày 25/12/2026' in v_msg) > 0, 'T2: câu báo phải ghi mốc 25/12, nhận: ' || v_msg;
  end;

  -- Chuẩn bị: 1 người dùng mới, hoàn tất hồ sơ như người dùng thật
  insert into auth.users (id, email, aud, role)
  values (v_u, 'px1-user-1@example.test', 'authenticated', 'authenticated');
  update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = v_u;
  perform set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  perform public.fn_accept_terms(true, true, true);
  perform public.fn_complete_onboarding();

  v_fields := jsonb_build_object(
    'title', 'PX1 form 1', 'form_url', 'https://forms.office.com/r/PX1a' || v_tag,
    'declared_minutes', 4, 'turns_needed', 3, 'deadline', '2026-12-20T23:59:00+07:00',
    'screening_questions', '[]'::jsonb, 'ack_72h_rule', true);

  -- T3. Lưu nháp hạn 20/12 được; hạn 26/12 bị FB021
  v_s := public.fn_save_survey_draft(null, v_fields);
  assert (select deadline from public.surveys where id = v_s) = '2026-12-20 23:59:00+07'::timestamptz,
    'T3: nháp hạn 20/12 phải lưu được';
  begin
    perform public.fn_save_survey_draft(null, v_fields || jsonb_build_object(
      'title', 'PX1 form 2', 'form_url', 'https://forms.office.com/r/PX1b' || v_tag,
      'deadline', '2026-12-26T00:00:00+07:00'));
    raise exception 'T3: lưu nháp hạn 26/12 phải báo FB021';
  exception when sqlstate 'FB021' then null;
  end;

  -- T4. Tài khoản mới không bị gắn nhãn tự động (Hạo chốt 15/12: người chấm dùng như người dùng thật)
  select p.is_test, p.is_team_member into v_label from public.profiles p where p.id = v_u;
  assert found, 'T4: tài khoản mới phải có dòng profiles';
  assert v_label.is_test = false, 'T4: tài khoản mới phải có profiles.is_test = false';
  assert v_label.is_team_member = false, 'T4: tài khoản mới phải có profiles.is_team_member = false';

  perform set_config('request.jwt.claims', '', true);

  -- T5. Chạy lại migration (chép đúng 2 câu của file migration PX1) không lỗi
  insert into public.app_settings (name, value)
  values ('max_deadline', '2026-12-25 23:59:59+07')
  on conflict (name) do update set value = excluded.value;

  insert into public.app_settings (name, value)
  values ('pilot_end', '2026-12-15 23:59:59+07')
  on conflict (name) do nothing;

  assert public.fn__max_deadline() = '2026-12-25 23:59:59+07'::timestamptz,
    'T5: chạy lại xong max_deadline phải vẫn là 25/12';
  assert (select value from public.app_settings where name = 'pilot_end') = '2026-12-15 23:59:59+07',
    'T5: chạy lại xong pilot_end phải vẫn là 15/12';

  -- T5b. pilot_end đã có giá trị khác thì chạy lại KHÔNG ghi đè; max_deadline thì đặt lại 25/12 (đúng như ghi chú migration)
  update public.app_settings set value = '2026-12-14 12:00:00+07' where name = 'pilot_end';
  update public.app_settings set value = '2026-12-20 23:59:59+07' where name = 'max_deadline';

  insert into public.app_settings (name, value)
  values ('max_deadline', '2026-12-25 23:59:59+07')
  on conflict (name) do update set value = excluded.value;

  insert into public.app_settings (name, value)
  values ('pilot_end', '2026-12-15 23:59:59+07')
  on conflict (name) do nothing;

  assert (select value from public.app_settings where name = 'pilot_end') = '2026-12-14 12:00:00+07',
    'T5: chạy lại không được ghi đè pilot_end đã có';
  assert public.fn__max_deadline() = '2026-12-25 23:59:59+07'::timestamptz,
    'T5: chạy lại phải đặt max_deadline về 25/12';
end;
$$;

rollback;
