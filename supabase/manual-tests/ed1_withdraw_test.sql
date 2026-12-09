-- Kiểm thử Batch ED1: người đăng rút form đang chờ duyệt về Nháp (fn_withdraw_survey).
-- Chạy sau khi đã chạy migration ed1_withdraw_survey. Đạt: "Success. No rows returned".
-- Không đạt: SQL Editor báo lỗi kèm mã W1 đến W8 (W8: chạy đua, người duyệt bấm sau khi người đăng đã rút).
-- Tự bọc begin/rollback: tài khoản, form, thông báo, audit_log test không được lưu lại.
-- Cả giao dịch dùng cùng một now(), nên mọi lần gửi lại có cùng submitted_at (cùng khóa chống trùng thông báo AD1).
begin;

do $$
declare
  v_dl     timestamptz := least(now() + interval '2 days', public.fn__max_deadline());
  v_ok6    boolean[] := array[true, true, true, true, true, true];
  v_a1     uuid := gen_random_uuid();   -- quản trị 1 (đọc thông báo)
  v_a2     uuid := gen_random_uuid();   -- quản trị 2 (chưa đọc)
  v_p      uuid := gen_random_uuid();   -- người đăng
  v_q      uuid := gen_random_uuid();   -- người khác
  v_s      uuid;
  v_s2     uuid;
  v_s3     uuid;
  v_fields jsonb;
  v_before jsonb;
  v_after  jsonb;
  v_r      jsonb;
  v_msg    text;
  v_avail  integer;
  v_tx     bigint;
  i        integer;
  u        uuid;
begin
  foreach u in array array[v_a1, v_a2, v_p, v_q] loop
    insert into auth.users (id, email, aud, role) values (u, 'ed1-' || u::text || '@fb.local', 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  update public.profiles set is_admin = true, is_team_member = true where id in (v_a1, v_a2);

  -- Người đăng lưu nháp đủ trường (có tiêu chí và câu sàng lọc) rồi gửi duyệt
  perform set_config('request.jwt.claims', json_build_object('sub', v_p, 'role', 'authenticated')::text, true);
  v_fields := jsonb_build_object(
    'title', 'ED1 form', 'objective', 'Mục tiêu ED1', 'form_url', 'https://forms.office.com/r/ED1Form',
    'declared_minutes', 4, 'turns_needed', 3, 'deadline', v_dl::text,
    'target_criteria', '{"schools": ["UEH"], "years": [3]}'::jsonb,
    'screening_questions', '[{"id": "q1", "text": "Bạn đang đi làm thêm?", "pass_answer": true}]'::jsonb,
    'ack_72h_rule', true);
  v_s := public.fn_save_survey_draft(null, v_fields);

  -- Số dư và số dòng sổ xu của người đăng trước mọi lần rút (W7)
  v_avail := public.wallet_available(v_p);
  select count(*) into v_tx from public.point_transactions t where t.user_id = v_p;

  v_r := public.fn_submit_survey(v_s);
  assert v_r ->> 'result' = 'pending_review', format('chuẩn bị: gửi duyệt phải vào pending_review: %s', v_r);
  assert (select count(*) from public.notifications where user_id in (v_a1, v_a2) and kind = 'admin_survey_pending'
          and dedupe_key like 'admin:survey:' || v_s || ':pending:%' and read_at is null) = 2,
    'chuẩn bị: mỗi quản trị phải có 1 thông báo chưa đọc';

  -- W2. Người khác rút: FB003. Chưa đăng nhập: FB003. Form vẫn chờ duyệt.
  perform set_config('request.jwt.claims', json_build_object('sub', v_q, 'role', 'authenticated')::text, true);
  begin
    perform public.fn_withdraw_survey(v_s);
    raise exception 'W2: người khác rút phải báo FB003';
  exception when sqlstate 'FB003' then null;
  end;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
  begin
    perform public.fn_withdraw_survey(v_s);
    raise exception 'W2: chưa đăng nhập phải báo FB003';
  exception when sqlstate 'FB003' then null;
  end;
  assert (select status from public.surveys where id = v_s) = 'pending_review', 'W2: form phải vẫn chờ duyệt';
  assert not has_function_privilege('anon', 'public.fn_withdraw_survey(uuid)', 'execute')
     and has_function_privilege('authenticated', 'public.fn_withdraw_survey(uuid)', 'execute'),
    'W2: chỉ authenticated gọi được fn_withdraw_survey';

  -- W4 (chuẩn bị): quản trị 1 đã đọc thông báo, quản trị 2 chưa đọc
  update public.notifications set read_at = now()
  where user_id = v_a1 and dedupe_key like 'admin:survey:' || v_s || ':pending:%';

  -- W1. Chủ form rút: về draft, dữ liệu nhập giữ nguyên, submitted_at null
  perform set_config('request.jwt.claims', json_build_object('sub', v_p, 'role', 'authenticated')::text, true);
  select to_jsonb(x) - array['status', 'submitted_at', 'updated_at'] into v_before from public.surveys x where x.id = v_s;
  v_r := public.fn_withdraw_survey(v_s);
  assert v_r = '{"result": "draft"}'::jsonb, format('W1: phải trả {result: draft}: %s', v_r);
  select to_jsonb(x) - array['status', 'submitted_at', 'updated_at'] into v_after from public.surveys x where x.id = v_s;
  assert (select status from public.surveys where id = v_s) = 'draft', 'W1: form phải về draft';
  assert (select submitted_at from public.surveys where id = v_s) is null, 'W1: submitted_at phải về null';
  assert v_before = v_after, format('W1: các trường khác phải giữ nguyên. Trước: %s · Sau: %s', v_before, v_after);
  assert (select count(*) from public.audit_log where entity = 'survey' and entity_id = v_s and action = 'survey_withdraw'
          and actor_id = v_p) = 1, 'W1: phải ghi 1 dòng audit_log survey_withdraw';

  -- W4. Thông báo chưa đọc của quản trị 2 bị xóa, thông báo đã đọc của quản trị 1 còn
  assert (select count(*) from public.notifications where user_id = v_a2 and dedupe_key like 'admin:survey:' || v_s || ':pending:%') = 0,
    'W4: thông báo chưa đọc phải bị xóa';
  assert (select count(*) from public.notifications where user_id = v_a1 and dedupe_key like 'admin:survey:' || v_s || ':pending:%'
          and read_at is not null) = 1,
    'W4: thông báo đã đọc phải còn';

  -- W5. Gửi duyệt lại: pending_review, quản trị 2 có thông báo chưa đọc mới
  v_r := public.fn_submit_survey(v_s);
  assert v_r ->> 'result' = 'pending_review', format('W5: gửi lại phải vào pending_review: %s', v_r);
  assert (select submitted_at from public.surveys where id = v_s) is not null, 'W5: submitted_at phải được ghi lại';
  assert (select count(*) from public.notifications where user_id = v_a2 and kind = 'admin_survey_pending'
          and dedupe_key like 'admin:survey:' || v_s || ':pending:%' and read_at is null) = 1,
    'W5: quản trị 2 phải có thông báo mới';

  -- W6. Rút thêm 3 lần (tổng 5 lần) được, lần thứ 6 trong 24 giờ báo FB024. Lần bị chặn không đổi trạng thái.
  for i in 2..5 loop
    perform public.fn_withdraw_survey(v_s);
    if i < 5 then
      perform public.fn_submit_survey(v_s);
    end if;
  end loop;
  assert (select count(*) from public.audit_log where entity_id = v_s and action = 'survey_withdraw') = 5,
    'W6: phải có đúng 5 lần rút';
  perform public.fn_submit_survey(v_s);
  begin
    perform public.fn_withdraw_survey(v_s);
    raise exception 'W6: lần rút thứ 6 phải báo FB024';
  exception when sqlstate 'FB024' then
    get stacked diagnostics v_msg = message_text;
    assert v_msg = 'WITHDRAW_LIMIT: Bạn đã rút lại form này 5 lần trong 24 giờ. Vui lòng chờ nhóm Fillback duyệt hoặc trả về.',
      'W6: sai câu báo: ' || v_msg;
  end;
  assert (select status from public.surveys where id = v_s) = 'pending_review', 'W6: bị chặn thì form vẫn chờ duyệt';
  -- Lần rút cũ hơn 24 giờ không tính (dời mốc thời gian của 1 dòng là không được vì audit_log chỉ thêm,
  -- nên kiểm bằng điều kiện đếm: chỉ đếm created_at trong 24 giờ)
  assert (select count(*) from public.audit_log where entity_id = v_s and action = 'survey_withdraw'
          and created_at > now() - interval '24 hours') = 5, 'W6: 5 lần rút đều trong 24 giờ';

  -- W7. Ví và sổ xu của người đăng không đổi sau các lần rút và gửi lại (gửi duyệt không khóa xu)
  assert public.wallet_available(v_p) = v_avail, 'W7: số dư dùng được phải giữ nguyên';
  assert (select count(*) from public.point_transactions t where t.user_id = v_p) = v_tx, 'W7: sổ xu không được có dòng mới';

  -- W3. Rút form không ở chờ duyệt: FB002 với câu tiếng Việt
  -- Open: quản trị 2 duyệt form đang chờ (chạy đua: rút sau khi đã duyệt)
  perform set_config('request.jwt.claims', json_build_object('sub', v_a2, 'role', 'authenticated')::text, true);
  v_r := public.fn_admin_review_survey(v_s, 'approve', 4, null, v_ok6);
  assert v_r ->> 'result' = 'open', format('W3: form phải được duyệt: %s', v_r);
  perform set_config('request.jwt.claims', json_build_object('sub', v_p, 'role', 'authenticated')::text, true);
  begin
    perform public.fn_withdraw_survey(v_s);
    raise exception 'W3: rút form open phải báo FB002';
  exception when sqlstate 'FB002' then
    get stacked diagnostics v_msg = message_text;
    assert v_msg = 'INVALID_STATE: Form đã được duyệt nên không rút lại được.', 'W3: sai câu báo form open: ' || v_msg;
  end;
  -- Draft (nháp không tính vào giới hạn 1 form)
  v_s2 := public.fn_save_survey_draft(null, v_fields || jsonb_build_object('title', 'ED1 nháp', 'form_url', 'https://forms.office.com/r/ED1Draft'));
  begin
    perform public.fn_withdraw_survey(v_s2);
    raise exception 'W3: rút form draft phải báo FB002';
  exception when sqlstate 'FB002' then null;
  end;
  -- Returned
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule, review_note)
  values (v_p, 'returned', 'ED1 trả về', 'https://forms.office.com/r/ED1Ret', 4, 3, v_dl, true, 'ED1 lý do trả về')
  returning id into v_s3;
  begin
    perform public.fn_withdraw_survey(v_s3);
    raise exception 'W3: rút form returned phải báo FB002';
  exception when sqlstate 'FB002' then null;
  end;
  assert (select status from public.surveys where id = v_s) = 'open'
     and (select status from public.surveys where id = v_s2) = 'draft'
     and (select status from public.surveys where id = v_s3) = 'returned',
    'W3: trạng thái các form không đổi';

  -- W8. Chạy đua theo chiều ngược: người đăng rút trước, người duyệt bấm duyệt sau thì nhận FB002
  perform set_config('request.jwt.claims', json_build_object('sub', v_q, 'role', 'authenticated')::text, true);
  v_s2 := public.fn_save_survey_draft(null, v_fields || jsonb_build_object('title', 'ED1 đua', 'form_url', 'https://forms.office.com/r/ED1Race'));
  perform public.fn_submit_survey(v_s2);
  perform public.fn_withdraw_survey(v_s2);
  perform set_config('request.jwt.claims', json_build_object('sub', v_a2, 'role', 'authenticated')::text, true);
  begin
    perform public.fn_admin_review_survey(v_s2, 'approve', 4, null, v_ok6);
    raise exception 'W8: duyệt form vừa bị rút phải báo FB002';
  exception when sqlstate 'FB002' then null;
  end;

  perform set_config('request.jwt.claims', '', true);
end;
$$;

rollback;
