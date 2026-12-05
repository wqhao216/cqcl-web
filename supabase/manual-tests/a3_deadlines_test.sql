-- Kiểm thử Batch A3: các mốc thời gian của tác vụ định kỳ (fn_run_deadlines).
-- Đặt app_config về mốc ngắn (giữ chỗ 5 phút, tạm dừng 1 giờ, tự chấp nhận 2 giờ, vận hành 3 giờ),
-- rồi lùi thời gian của dữ liệu test. Cuối test trả app_config về mốc thật.
-- Tự bọc begin/rollback: tác vụ định kỳ chạy trên cả dữ liệu thật trong giao dịch này nhưng không lưu lại gì.
-- Chạy sau khi đã db push migration a3_deadlines. Đạt: "Success. No rows returned". Không đạt: báo lỗi kèm mã D1 đến D9.
begin;

do $$
declare
  v_secret text;
  v_dl     timestamptz := least(now() + interval '2 days', public.fn__max_deadline());
  v_p      uuid := gen_random_uuid();   -- người đăng form S (form chính)
  v_p2     uuid := gen_random_uuid();   -- người đăng form S2 (có lượt đang tranh chấp)
  v_p3     uuid := gen_random_uuid();   -- người đăng form S3 (quá hạn chót)
  v_p4     uuid := gen_random_uuid();   -- người đăng form S4 (giữ chỗ)
  v_f      uuid[] := array[gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid(),
                           gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid()];
  v_s      uuid;
  v_s2     uuid;
  v_s3     uuid;
  v_s4     uuid;
  v_t_hold uuid;
  v_t_ok   uuid;
  v_t_unm  uuid;
  v_t_spd  uuid;
  v_t_over uuid;
  v_t_rst  uuid;
  v_t_old  uuid;
  v_t_s2   uuid;
  v_r      jsonb;
  v_r2     jsonb;
  v_ids    bigint[] := '{}';
  v_n      integer;
  u        uuid;
begin
  select value into v_secret from public.app_secrets where name = 'plugin';
  assert v_secret is not null, 'Chuẩn bị: thiếu app_secrets.plugin';

  -- D1. app_config có đủ 4 mốc thật, rồi đặt về mốc ngắn
  assert (select value from public.app_config where key = 'hold_minutes') = 60, 'D1: hold_minutes phải là 60';
  assert (select value from public.app_config where key = 'pause_hours') = 48, 'D1: pause_hours phải là 48';
  assert (select value from public.app_config where key = 'auto_accept_hours') = 72, 'D1: auto_accept_hours phải là 72';
  assert (select value from public.app_config where key = 'ops_hours') = 120, 'D1: ops_hours phải là 120';
  assert not has_table_privilege('anon', 'public.app_config', 'select')
     and not has_table_privilege('authenticated', 'public.app_config', 'select'), 'D1: client không đọc app_config';
  assert not has_table_privilege('authenticated', 'public.job_runs', 'select'), 'D1: client không đọc job_runs';
  assert not has_function_privilege('authenticated', 'public.fn__config(text)', 'execute'), 'D1: fn__config là nội bộ';
  update public.app_config set value = 5 where key = 'hold_minutes';
  update public.app_config set value = 1 where key = 'pause_hours';
  update public.app_config set value = 2 where key = 'auto_accept_hours';
  update public.app_config set value = 3 where key = 'ops_hours';

  -- Chuẩn bị tài khoản: 4 người đăng, 9 người điền, tất cả đã hoàn tất hồ sơ (10 xu khởi đầu)
  foreach u in array array[v_p, v_p2, v_p3, v_p4] || v_f loop
    insert into auth.users (id, email, aud, role) values (u, 'a3-' || u::text || '@fb.local', 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  perform set_config('request.jwt.claims', '', true);

  -- 4 form đang mở, mỗi lượt 1 xu: S quỹ 10, S2 quỹ 5, S3 quỹ 3, S4 quỹ 3
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule)
  values (v_p, 'pending_review', 'A3 S', 'https://forms.office.com/r/A3S', 5, 10, v_dl, true) returning id into v_s;
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule)
  values (v_p2, 'pending_review', 'A3 S2', 'https://forms.office.com/r/A3S2', 5, 5, v_dl, true) returning id into v_s2;
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule)
  values (v_p3, 'pending_review', 'A3 S3', 'https://forms.office.com/r/A3S3', 5, 3, v_dl, true) returning id into v_s3;
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule)
  values (v_p4, 'pending_review', 'A3 S4', 'https://forms.office.com/r/A3S4', 5, 3, v_dl, true) returning id into v_s4;
  perform public.hold_to_fund(v_s, 10, 'survey:' || v_s::text || ':open');
  perform public.hold_to_fund(v_s2, 5, 'survey:' || v_s2::text || ':open');
  perform public.hold_to_fund(v_s3, 3, 'survey:' || v_s3::text || ':open');
  perform public.hold_to_fund(v_s4, 3, 'survey:' || v_s4::text || ':open');
  update public.surveys
     set status = 'open', approved_minutes = 5, share_slug = 'A3' || substr(id::text, 1, 8), opened_at = now()
   where id in (v_s, v_s2, v_s3, v_s4);

  -- Giữ chỗ (D2): người điền 1 bắt đầu lượt ở S4, hold_until đọc từ app_config (5 phút), rồi lùi quá giờ
  perform set_config('request.jwt.claims', json_build_object('sub', v_f[1], 'role', 'authenticated')::text, true);
  v_r := public.fn_start_turn(v_s4, '{}'::jsonb);
  v_t_hold := (v_r ->> 'turn_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  assert (select hold_until from public.turns where id = v_t_hold) = now() + interval '5 minutes',
    'D2: giữ chỗ phải đọc app_config.hold_minutes (5 phút)';
  assert public.fund_free_points(v_s4) = 2, 'D2: đang giữ chỗ thì quỹ trống còn 2';
  update public.turns set hold_until = now() - interval '1 minute' where id = v_t_hold;

  -- Lượt chờ duyệt ở S (lùi T0 = submitted_at):
  --   người điền 2: 1,5 giờ trước, chưa khớp mã  → quá mốc tạm dừng 1 giờ, người đăng chưa dán mã (D3)
  --   người điền 3: 2,5 giờ trước, khớp mã, không cờ → tự chấp nhận (D4)
  --   người điền 4: chưa khớp mã; 5: cờ tốc độ; 6: cờ lượt thứ 21; 7: tài khoản bị hạn chế → không tự chấp nhận
  --   người điền 8: 4 giờ trước, chưa khớp mã     → chuyển vận hành, không cộng xu (D5)
  insert into public.turns (survey_id, filler_id, code, status, points, started_at, hold_until, submitted_at,
                            submit_source, matched_at, flag_speed, flag_over_daily) values
    (v_s, v_f[2], 'AAAAA2', 'pending_review', 1, now() - interval '100 minutes', now() - interval '40 minutes',
     now() - interval '90 minutes', 'filler', null, false, false),
    (v_s, v_f[3], 'AAAAA3', 'pending_review', 1, now() - interval '160 minutes', now() - interval '100 minutes',
     now() - interval '150 minutes', 'filler', now() - interval '140 minutes', false, false),
    (v_s, v_f[4], 'AAAAA4', 'pending_review', 1, now() - interval '160 minutes', now() - interval '100 minutes',
     now() - interval '150 minutes', 'filler', null, false, false),
    (v_s, v_f[5], 'AAAAA5', 'pending_review', 1, now() - interval '160 minutes', now() - interval '100 minutes',
     now() - interval '150 minutes', 'filler', now() - interval '140 minutes', true, false),
    (v_s, v_f[6], 'AAAAA6', 'pending_review', 1, now() - interval '160 minutes', now() - interval '100 minutes',
     now() - interval '150 minutes', 'filler', now() - interval '140 minutes', false, true),
    (v_s, v_f[7], 'AAAAA7', 'pending_review', 1, now() - interval '160 minutes', now() - interval '100 minutes',
     now() - interval '150 minutes', 'filler', now() - interval '140 minutes', false, false),
    (v_s, v_f[8], 'AAAAA8', 'pending_review', 1, now() - interval '250 minutes', now() - interval '190 minutes',
     now() - interval '240 minutes', 'filler', null, false, false);
  select id into v_t_ok from public.turns where survey_id = v_s and code = 'AAAAA3';
  select id into v_t_unm from public.turns where survey_id = v_s and code = 'AAAAA4';
  select id into v_t_spd from public.turns where survey_id = v_s and code = 'AAAAA5';
  select id into v_t_over from public.turns where survey_id = v_s and code = 'AAAAA6';
  select id into v_t_rst from public.turns where survey_id = v_s and code = 'AAAAA7';
  select id into v_t_old from public.turns where survey_id = v_s and code = 'AAAAA8';
  update public.profiles set restricted = true where id = v_f[7];

  -- S2: lượt đủ điều kiện nhưng form có lượt đang tranh chấp (điều kiện 5) → không tự chấp nhận
  insert into public.turns (survey_id, filler_id, code, status, points, started_at, hold_until, submitted_at,
                            submit_source, matched_at) values
    (v_s2, v_f[9], 'BBBBB2', 'pending_review', 1, now() - interval '160 minutes', now() - interval '100 minutes',
     now() - interval '150 minutes', 'filler', now() - interval '140 minutes'),
    (v_s2, v_f[2], 'BBBBB3', 'disputed', 1, now() - interval '160 minutes', now() - interval '100 minutes',
     now() - interval '150 minutes', 'filler', now() - interval '140 minutes');
  select id into v_t_s2 from public.turns where survey_id = v_s2 and code = 'BBBBB2';
  -- Từ Batch A4 điều kiện 5 đọc bảng disputes (status 'open'), nên lượt tranh chấp phải có dòng disputes
  insert into public.disputes (turn_id, survey_id, filler_id, message)
  select t.id, t.survey_id, t.filler_id, 'Khiếu nại test A3' from public.turns t where t.survey_id = v_s2 and t.code = 'BBBBB3';

  -- S3: hạn chót đã qua (D6)
  update public.surveys set deadline = now() - interval '1 minute' where id = v_s3;
  assert public.wallet_available(v_p3) = 7, 'D6: chuẩn bị, người đăng S3 còn 7 xu sau khi giữ trước 3';

  -- Lần chạy 1 (như cron: không có phiên đăng nhập)
  v_r := public.fn_run_deadlines(v_secret);
  v_ids := v_ids || (v_r ->> 'run_id')::bigint;

  -- D2. Giữ chỗ quá mốc: lượt chuyển hold_expired, xu về quỹ form
  assert (select status from public.turns where id = v_t_hold) = 'hold_expired', 'D2: lượt quá giờ giữ chỗ phải hold_expired';
  assert public.fund_free_points(v_s4) = 3, 'D2: hết giữ chỗ thì quỹ trống về lại 3';
  assert (v_r ->> 'holds_expired')::int >= 1, 'D2: job phải đếm lượt hết giữ chỗ';

  -- D3. Tạm dừng: S có lượt chờ quá 1 giờ, người đăng chưa dán mã → paused unreconciled_48h
  assert (select status = 'paused' and paused_reason = 'unreconciled_48h' from public.surveys where id = v_s),
    'D3: form phải tạm dừng vì chưa dán mã, nhận ' || (select status::text || '/' || coalesce(paused_reason::text, '-') from public.surveys where id = v_s);
  assert (v_r ->> 'forms_paused')::int >= 1, 'D3: job phải đếm form bị tạm dừng';

  -- D4. Tự chấp nhận: chỉ lượt đủ 6 điều kiện
  assert (select status = 'accepted' and decided_by = 'auto_72h' and decided_by_user is null from public.turns where id = v_t_ok),
    'D4: lượt đủ 6 điều kiện phải accepted, decided_by auto_72h';
  assert public.wallet_available(v_f[3]) = 11, 'D4: người điền được cộng 1 xu';
  assert (select status from public.turns where id = v_t_unm) = 'pending_review', 'D4: chưa khớp mã thì giữ pending_review';
  assert (select status from public.turns where id = v_t_spd) = 'pending_review', 'D4: có cờ tốc độ thì giữ pending_review';
  assert (select status from public.turns where id = v_t_over) = 'pending_review', 'D4: lượt thứ 21 trong ngày thì giữ pending_review';
  assert (select status from public.turns where id = v_t_rst) = 'pending_review', 'D4: người điền bị hạn chế thì giữ pending_review';
  assert (select status from public.turns where id = v_t_s2) = 'pending_review', 'D4: form có tranh chấp đang mở thì giữ pending_review';
  assert (v_r ->> 'auto_accepted')::int >= 1, 'D4: job phải đếm lượt tự chấp nhận';

  -- D5. Quá mốc vận hành: ops_review, không cộng xu, có audit_log
  assert (select status = 'ops_review' and ops_reasons = array['unmatched'] from public.turns where id = v_t_old),
    'D5: lượt quá mốc vận hành phải ops_review với lý do unmatched';
  assert not exists (select 1 from public.point_transactions t where t.reference_code = 'turn:' || v_t_old::text),
    'D5: chuyển vận hành không được cộng xu';
  assert public.wallet_available(v_f[8]) = 10, 'D5: số dư người điền giữ nguyên';
  assert exists (select 1 from public.audit_log a where a.action = 'move_to_ops' and a.entity_id = v_t_old),
    'D5: phải ghi audit_log';
  assert (v_r ->> 'moved_to_ops')::int >= 1, 'D5: job phải đếm lượt chuyển vận hành';

  -- D6. Form quá hạn chót tự đóng, xu trống về đúng lô gốc (lô khởi đầu của người đăng)
  assert (select status = 'closed' and close_reason = 'deadline' from public.surveys where id = v_s3),
    'D6: form quá hạn phải closed với lý do deadline';
  assert public.wallet_available(v_p3) = 10, 'D6: người đăng nhận lại 3 xu';
  assert (select remaining from public.point_batches where user_id = v_p3 and source = 'starter') = 10,
    'D6: xu phải về đúng lô khởi đầu đã góp';
  assert public.fund_free_points(v_s3) = 0, 'D6: quỹ form đóng phải về 0';
  assert (v_r ->> 'forms_closed')::int >= 1, 'D6: job phải đếm form đóng';

  -- D7. Mỗi lần chạy có 1 dòng job_runs, ghi đủ số đếm (so theo run_id: cron thật có thể chạy song song)
  assert (select finished_at is not null and holds_expired = (v_r ->> 'holds_expired')::int
                 and auto_accepted = (v_r ->> 'auto_accepted')::int and moved_to_ops = (v_r ->> 'moved_to_ops')::int
          from public.job_runs where id = (v_r ->> 'run_id')::bigint), 'D7: dòng job_runs phải khớp kết quả';

  -- D3 (tiếp). Người đăng dán mã → form mở lại
  perform set_config('request.jwt.claims', json_build_object('sub', v_p, 'role', 'authenticated')::text, true);
  perform public.fn_reconcile(v_s, array['AAAAA2']);
  perform set_config('request.jwt.claims', '', true);
  assert (select status = 'open' and paused_reason is null from public.surveys where id = v_s),
    'D3: dán mã xong form phải mở lại';

  -- D8. Chạy lần 2 (và qua vỏ fn_auto_accept_due): không cộng trùng, mỗi lần chạy 1 dòng job_runs
  v_r2 := public.fn_run_deadlines(v_secret);
  v_ids := v_ids || (v_r2 ->> 'run_id')::bigint;
  v_r2 := public.fn_auto_accept_due(v_secret);
  v_ids := v_ids || (v_r2 ->> 'run_id')::bigint;
  assert v_r2 ? 'accepted' and v_r2 ? 'run_id', 'D8: vỏ fn_auto_accept_due phải trả accepted và kết quả hàm mới';
  select count(*) into v_n from public.point_transactions t where t.reference_code = 'turn:' || v_t_ok::text and t.type = 'earn';
  assert v_n = 1, 'D8: chạy lại không được cộng trùng, đang có ' || v_n || ' dòng earn';
  assert public.wallet_available(v_f[3]) = 11, 'D8: số dư người điền vẫn 11';
  assert (select status from public.turns where id = v_t_old) = 'ops_review', 'D8: lượt vận hành giữ nguyên';
  assert (select count(distinct x) from unnest(v_ids) x) = 3
     and (select count(*) from public.job_runs j where j.id = any (v_ids) and j.finished_at is not null) = 3,
    'D8: 3 lần chạy phải có 3 dòng job_runs riêng, đã ghi giờ kết thúc';

  -- D9. Sai mã bí mật: báo lỗi, không chạy gì
  begin
    perform public.fn_run_deadlines('sai-ma');
    raise exception 'D9: sai mã bí mật phải báo FB003';
  exception when sqlstate 'FB003' then null;
  end;
  assert has_function_privilege('anon', 'public.fn_run_deadlines(text)', 'execute'), 'D9: route cron (anon) gọi được fn_run_deadlines';

  -- Trả app_config về mốc thật
  update public.app_config set value = 60 where key = 'hold_minutes';
  update public.app_config set value = 48 where key = 'pause_hours';
  update public.app_config set value = 72 where key = 'auto_accept_hours';
  update public.app_config set value = 120 where key = 'ops_hours';
  assert (select array_agg(value order by key) from public.app_config
          where key in ('auto_accept_hours', 'hold_minutes', 'ops_hours', 'pause_hours')) = array[72, 60, 120, 48],
    'Cuối: app_config phải về mốc thật';
end;
$$;

rollback;
