-- Kiểm thử Batch CRON: tác vụ định kỳ chạy bằng pg_cron (fn__run_scheduled).
-- Tự bọc begin/rollback: tác vụ định kỳ chạy trên cả dữ liệu thật trong giao dịch này nhưng không lưu lại gì.
-- Trong lúc test chạy, test giữ khóa chung, nên lần chạy pg_cron trùng giờ sẽ bỏ qua (lần sau chạy bù).
-- Chạy sau khi đã bật pg_cron và db push migration pg_cron_scheduled. Đạt: "Success. No rows returned".
-- Không đạt: báo lỗi kèm mã C1 đến C5.
begin;

do $$
declare
  v_dl     timestamptz := least(now() + interval '2 days', public.fn__max_deadline());
  v_p      uuid := gen_random_uuid();   -- người đăng
  v_f      uuid := gen_random_uuid();   -- người điền
  v_s      uuid;
  v_t      uuid;
  v_r1     jsonb;
  v_r2     jsonb;
  v_r3     jsonb;
  v_max    bigint;
  v_bal0   integer;
  v_denied boolean;
  v_role   text;
  u        uuid;
begin
  -- C1. Client không gọi được fn__run_scheduled và các hàm nội bộ
  assert not has_function_privilege('anon', 'public.fn__run_scheduled()', 'execute')
     and not has_function_privilege('authenticated', 'public.fn__run_scheduled()', 'execute'),
    'C1: anon, authenticated không được có quyền gọi fn__run_scheduled';
  assert not has_function_privilege('anon', 'public.fn__run_deadlines_core()', 'execute')
     and not has_function_privilege('authenticated', 'public.fn__run_deadlines_core()', 'execute')
     and not has_function_privilege('anon', 'public.fn__run_boost_orders_core()', 'execute')
     and not has_function_privilege('authenticated', 'public.fn__run_boost_orders_core()', 'execute')
     and not has_function_privilege('authenticated', 'public.fn__try_scheduled_lock()', 'execute'),
    'C1: hàm nội bộ không được cấp cho client';
  foreach v_role in array array['anon', 'authenticated'] loop
    v_denied := false;
    begin
      execute format('set local role %I', v_role);
      perform public.fn__run_scheduled();
    exception when insufficient_privilege then
      v_denied := true;
    end;
    reset role;
    assert v_denied, format('C1: vai trò %s gọi được fn__run_scheduled', v_role);
  end loop;
  -- Hàm có mã bí mật vẫn chặn mã sai
  begin
    perform public.fn_run_deadlines('sai-ma-bi-mat');
    raise exception 'C1: fn_run_deadlines nhận mã sai';
  exception when sqlstate 'FB003' then null;
  end;

  -- Chuẩn bị: 1 người đăng, 1 người điền (10 xu khởi đầu), 1 form đang mở quỹ 3 xu
  foreach u in array array[v_p, v_f] loop
    insert into auth.users (id, email, aud, role) values (u, 'cron-' || u::text || '@fb.local', 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  perform set_config('request.jwt.claims', '', true);

  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule)
  values (v_p, 'pending_review', 'CRON S', 'https://forms.office.com/r/CRONS', 5, 3, v_dl, true) returning id into v_s;
  perform public.hold_to_fund(v_s, 3, 'survey:' || v_s::text || ':open');
  update public.surveys
     set status = 'open', approved_minutes = 5, share_slug = 'CR' || substr(id::text, 1, 8), opened_at = now()
   where id = v_s;

  -- Lượt đã khớp mã, không cờ, báo gửi 73 giờ trước: đủ điều kiện tự chấp nhận ở mốc 72 giờ thật
  insert into public.turns (survey_id, filler_id, code, status, points, started_at, hold_until, submitted_at,
                            submit_source, matched_at, flag_speed, flag_over_daily)
  values (v_s, v_f, 'CRNZZ2', 'pending_review', 1, now() - interval '74 hours', now() - interval '73 hours',
          now() - interval '73 hours', 'filler', now() - interval '72 hours 30 minutes', false, false)
  returning id into v_t;
  v_bal0 := public.wallet_available(v_f);
  select coalesce(max(id), 0) into v_max from public.job_runs;

  -- C2. Gọi 2 lần liên tiếp (như pg_cron chạy 2 lần): mỗi lần 1 dòng job_runs mới
  v_r1 := public.fn__run_scheduled();
  v_r2 := public.fn__run_scheduled();
  assert not (v_r1 ->> 'skipped')::boolean and not (v_r2 ->> 'skipped')::boolean,
    'C2: cùng một giao dịch thì khóa lấy lại được, không được bỏ qua';
  assert (select count(*) from public.job_runs where id > v_max) = 2,
    format('C2: phải có đúng 2 dòng job_runs mới, có %s', (select count(*) from public.job_runs where id > v_max));
  assert (select count(*) from public.job_runs where id > v_max and finished_at is not null) = 2,
    'C2: 2 lần chạy phải ghi finished_at';
  assert (v_r1 -> 'deadlines' ->> 'run_id')::bigint < (v_r2 -> 'deadlines' ->> 'run_id')::bigint,
    'C2: run_id lần 2 phải sau lần 1';
  assert v_r1 ? 'boost' and v_r1 -> 'boost' ? 'orders_settled', 'C2: phải chạy cả phần đơn Gói Tăng tốc';

  -- C3. Lượt được tự chấp nhận đúng 1 lần, cộng xu đúng 1 lần
  assert (select status from public.turns where id = v_t) = 'accepted', 'C3: lượt đủ điều kiện phải được chấp nhận';
  assert (select decided_by from public.turns where id = v_t) = 'auto_72h', 'C3: decided_by phải là auto_72h';
  assert (select count(*) from public.point_transactions
          where reference_code = 'turn:' || v_t::text and type = 'earn') = 1,
    'C3: chỉ được có 1 dòng earn cho lượt';
  assert public.wallet_available(v_f) = v_bal0 + 1, 'C3: người điền chỉ được cộng 1 xu';
  assert (v_r1 -> 'deadlines' ->> 'auto_accepted')::integer >= 1, 'C3: lần 1 phải tự chấp nhận lượt test';

  -- C4. Hàm có mã bí mật (route sync, chạy tay) dùng cùng khóa: đang giữ khóa trong giao dịch này
  assert exists (select 1 from pg_locks l
                 where l.locktype = 'advisory' and l.pid = pg_backend_pid()
                   and l.classid = 20261206 and l.objid = 1 and l.objsubid = 2),
    'C4: fn__run_scheduled phải giữ khóa advisory (20261206, 1)';

  -- C5. pg_cron có đúng 1 job fillback-deadlines, mỗi 5 phút, gọi fn__run_scheduled
  assert (select count(*) from cron.job where jobname = 'fillback-deadlines') = 1,
    'C5: phải có đúng 1 job fillback-deadlines';
  assert (select schedule from cron.job where jobname = 'fillback-deadlines') = '*/5 * * * *',
    'C5: lịch phải là */5 * * * *';
  assert (select command from cron.job where jobname = 'fillback-deadlines') = 'select public.fn__run_scheduled()',
    'C5: lệnh phải là select public.fn__run_scheduled()';
  assert (select active from cron.job where jobname = 'fillback-deadlines'), 'C5: job phải đang bật';
  assert not exists (select 1 from cron.job where command ilike '%plugin%' or command ilike '%secret%'),
    'C5: lệnh cron không được chứa mã bí mật';
end;
$$;

rollback;
