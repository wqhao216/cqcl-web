begin;

-- Kiểm thử Batch SG1: fn_relay_signin_blocked báo người đăng khi Google Form bắt đăng nhập lúc gửi.
-- File tự bọc begin/rollback, không để lại dữ liệu. Đạt: "Success. No rows returned".
do $$
declare
  v_poster uuid := gen_random_uuid();
  v_filler uuid := gen_random_uuid();
  v_other  uuid := gen_random_uuid();
  v_secret text;
  v_s      uuid;
  v_r      jsonb;
  v_turn   uuid;
  v_n_pt   bigint;
  v_n_turn bigint;
  v_status text;
  v_tstat  text;
  u        uuid;
  i        integer := 0;
begin
  -- Chuẩn bị: 3 tài khoản đã xong hồ sơ, 1 form điền trên Fillback đang mở, người điền đã bắt đầu lượt
  foreach u in array array[v_poster, v_filler, v_other] loop
    i := i + 1;
    insert into auth.users (id, email, aud, role)
    values (u, format('sg1-user-%s-%s@example.test', i, left(u::text, 8)), 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  select value into v_secret from public.app_secrets where name = 'plugin';
  if v_secret is null then raise exception 'Chuẩn bị: thiếu app_secrets plugin'; end if;
  perform public.credit_purchase(v_poster, 'SG1 TEST');

  perform set_config('request.jwt.claims', json_build_object('sub', v_poster)::text, true);
  v_s := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'SG1 form bắt đăng nhập', 'form_url', 'https://docs.google.com/forms/d/e/1FAIpQLSfSG1SIGNINTESTFORM0000/viewform',
    'declared_minutes', 5, 'turns_needed', 5, 'deadline', (least(now() + interval '7 days', public.fn__max_deadline()))::text,
    'screening_questions', '[{"id":"q1","text":"Bạn là sinh viên?","pass_answer":true}]'::jsonb, 'ack_72h_rule', true));
  perform public.fn_set_survey_fill(v_s, 'relay', '1FAIpQLSfSG1SIGNINTESTFORM0000', '[]'::jsonb);
  v_r := public.fn_submit_survey(v_s);
  assert v_r ->> 'result' = 'pending_review', 'Chuẩn bị: gửi duyệt phải pending_review, nhận ' || v_r::text;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
  perform public.fn_review_survey(v_s, 'approve', 5, null);
  assert (select status = 'open' from public.surveys where id = v_s), 'Chuẩn bị: form phải mở';

  perform set_config('request.jwt.claims', json_build_object('sub', v_filler)::text, true);
  v_r := public.fn_start_turn(v_s, '{"q1": true}'::jsonb);
  v_turn := (v_r ->> 'turn_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);

  select count(*) into v_n_pt from public.point_transactions;
  select count(*) into v_n_turn from public.turns;
  select status::text into v_status from public.surveys where id = v_s;
  select status::text into v_tstat from public.turns where id = v_turn;

  -- T1. Sai mã bí mật thì bị chặn
  begin
    perform public.fn_relay_signin_blocked('sai', v_s, v_filler);
    raise exception 'T1: sai bí mật phải FB003';
  exception when sqlstate 'FB003' then null;
  end;

  -- T2. Người chưa bắt đầu lượt, form không tồn tại: bỏ qua, không tạo thông báo
  v_r := public.fn_relay_signin_blocked(v_secret, v_s, v_other);
  assert v_r ->> 'result' = 'skipped', 'T2: người chưa có lượt phải skipped, nhận ' || v_r::text;
  v_r := public.fn_relay_signin_blocked(v_secret, gen_random_uuid(), v_filler);
  assert v_r ->> 'result' = 'skipped', 'T2: form không tồn tại phải skipped, nhận ' || v_r::text;
  v_r := public.fn_relay_signin_blocked(v_secret, v_s, null);
  assert v_r ->> 'result' = 'skipped', 'T2: thiếu người điền phải skipped, nhận ' || v_r::text;
  assert not exists (select 1 from public.notifications n where n.dedupe_key like 'relay_signin:' || v_s || ':%'),
    'T2: chưa được có thông báo';

  -- T3. Người điền có lượt: báo người đăng đúng 1 thông báo, đúng loại, đúng link, có cách sửa; ghi audit_log
  v_r := public.fn_relay_signin_blocked(v_secret, v_s, v_filler);
  assert v_r ->> 'result' = 'notified', 'T3: phải notified, nhận ' || v_r::text;
  assert (select count(*) from public.notifications n
          where n.dedupe_key like 'relay_signin:' || v_s || ':%') = 1, 'T3: phải có đúng 1 thông báo';
  assert exists (
    select 1 from public.notifications n
    where n.dedupe_key = 'relay_signin:' || v_s || ':' || to_char(now() at time zone 'Asia/Ho_Chi_Minh', 'YYYY-MM-DD')
      and n.user_id = v_poster
      and n.kind = 'survey_returned'
      and n.link = '/poster/surveys/' || v_s
      and n.read_at is null
      and n.body like '%SG1 form bắt đăng nhập%'
      and n.body like '%Giới hạn ở 1 câu trả lời%'
      and n.body like '%Không thu thập%'), 'T3: thông báo sai người nhận, loại, link hoặc nội dung';
  assert not exists (select 1 from public.notifications n
                     where n.dedupe_key like 'relay_signin:%' and n.user_id in (v_filler, v_other)),
    'T3: người điền không được nhận thông báo này';
  assert (select count(*) from public.audit_log a
          where a.action = 'relay_signin_blocked' and a.entity = 'survey' and a.entity_id = v_s and a.actor_id is null) = 1,
    'T3: phải ghi đúng 1 dòng audit_log';

  -- T4. Gọi lại trong ngày: không báo trùng, không ghi thêm audit_log
  v_r := public.fn_relay_signin_blocked(v_secret, v_s, v_filler);
  assert v_r ->> 'result' = 'already', 'T4: gọi lại phải already, nhận ' || v_r::text;
  assert (select count(*) from public.notifications n where n.dedupe_key like 'relay_signin:' || v_s || ':%') = 1,
    'T4: vẫn chỉ 1 thông báo';
  assert (select count(*) from public.audit_log a where a.action = 'relay_signin_blocked' and a.entity_id = v_s) = 1,
    'T4: vẫn chỉ 1 dòng audit_log';

  -- T5. Không đổi xu, lượt, form
  assert (select count(*) from public.point_transactions) = v_n_pt, 'T5: không được ghi sổ xu';
  assert (select count(*) from public.turns) = v_n_turn, 'T5: không được thêm lượt';
  assert (select status::text from public.surveys where id = v_s) = v_status, 'T5: không được đổi trạng thái form';
  assert (select status::text from public.turns where id = v_turn) = v_tstat, 'T5: không được đổi trạng thái lượt';

  -- T6. Quyền: chỉ authenticated (server gọi bằng phiên người điền), không cho anon
  assert has_function_privilege('authenticated', 'public.fn_relay_signin_blocked(text, uuid, uuid)', 'execute'),
    'T6: authenticated phải gọi được';
  assert not has_function_privilege('anon', 'public.fn_relay_signin_blocked(text, uuid, uuid)', 'execute'),
    'T6: anon không được gọi';
  assert (select p.prosecdef from pg_proc p where p.oid = 'public.fn_relay_signin_blocked(text, uuid, uuid)'::regprocedure),
    'T6: phải là security definer';
end;
$$;

rollback;
