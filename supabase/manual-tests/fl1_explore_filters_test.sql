-- Kiểm thử Batch FL1: bộ lọc trang Khám phá (cột surveys.topic, 4 cột mới của fn_list_surveys_for_me,
-- fn_admin_list_surveys có topic, fn_admin_set_survey_topic, sự kiện explore_filter của fn_track).
-- Chạy sau khi đã chạy migration 20261210170000_fl1_explore_filters.sql. Đạt: "Success. No rows returned".
-- Không đạt: SQL Editor báo lỗi kèm mã T0 đến T7.
-- Tự bọc begin/rollback: tài khoản, form, lượt, sự kiện test không được lưu lại.
begin;

-- Hàm tạm (chỉ sống trong phiên này, rollback cũng xóa): tạo form điền trên Fillback, gửi duyệt và mở.
create function pg_temp.fl1_open(p_poster uuid, p_title text, p_n integer, p_turns integer, p_criteria jsonb)
returns uuid language plpgsql as $f$
declare
  v_id text := '1FAIpQLSfFL1EXPLORETESTFORM' || lpad(p_n::text, 4, '0');
  v_s  uuid;
  v_r  jsonb;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_poster, 'role', 'authenticated')::text, true);
  v_s := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', p_title, 'form_url', 'https://docs.google.com/forms/d/e/' || v_id || '/viewform',
    'declared_minutes', 5, 'turns_needed', p_turns,
    'deadline', (least(now() + interval '7 days', public.fn__max_deadline()))::text,
    'target_criteria', p_criteria,
    'screening_questions', '[{"id":"q1","text":"Bạn là sinh viên?","pass_answer":true}]'::jsonb,
    'ack_72h_rule', true));
  perform public.fn_set_survey_fill(v_s, 'relay', v_id, '[]'::jsonb);
  v_r := public.fn_submit_survey(v_s);
  if v_r ->> 'result' is distinct from 'pending_review' then
    raise exception 'Chuẩn bị: gửi duyệt "%" phải pending_review, nhận %', p_title, v_r;
  end if;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
  perform public.fn_review_survey(v_s, 'approve', 5, null);
  if not (select s.status = 'open' from public.surveys s where s.id = v_s) then
    raise exception 'Chuẩn bị: form "%" chưa mở', p_title;
  end if;
  return v_s;
end;
$f$;

do $$
declare
  v_users   uuid[] := array(select gen_random_uuid() from generate_series(1, 13));
  -- Vai trò: 1 người đăng form chính · 2, 3, 4 người đăng form khác · 5 người điền thử (cũng có form riêng)
  --          6 quản trị · 7 đến 13 người có lượt trên form chính
  v_p       uuid;
  v_f       uuid;
  v_admin   uuid;
  v_s       uuid;   -- form chính: người điền thử phải thấy
  v_taken   uuid;   -- người điền thử đã bắt đầu lượt
  v_school  uuid;   -- chỉ cho trường UEL (người điền thử ở UEH)
  v_nofund  uuid;   -- hết quỹ
  v_own     uuid;   -- form của chính người điền thử
  v_list    jsonb;
  v_e       jsonb;
  v_r       jsonb;
  v_con     text;
  v_n       integer;
  v_n_notif bigint;
  v_n_audit bigint;
  v_before  record;
  v_after   record;
  u         uuid;
  i         integer := 0;
begin
  -- T0. Migration FL1 đã chạy chưa
  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'surveys' and column_name = 'topic')
     or not exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
                    where n.nspname = 'public' and p.proname = 'fn_admin_set_survey_topic')
     or not exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
                    where n.nspname = 'public' and p.proname = 'fn_track' and p.prosrc like '%explore_filter%')
     or not exists (select 1 from pg_catalog.pg_constraint c
                    where c.conrelid = 'public.events'::regclass and c.conname = 'events_name_check'
                      and pg_catalog.pg_get_constraintdef(c.oid) like '%explore_filter%') then
    raise exception 'T0: database chưa có migration FL1. Chạy TOÀN BỘ file supabase/migrations/20261210170000_fl1_explore_filters.sql (dán cả file vào một tab mới, không bôi đen dòng nào, rồi bấm Run), sau đó mới chạy file test này.';
  end if;

  -- Chuẩn bị tài khoản: hồ sơ UEH năm 3 CNTT, đồng ý điều khoản, xong onboarding, có xu
  foreach u in array v_users loop
    i := i + 1;
    insert into auth.users (id, email, aud, role)
    values (u, format('fl1-user-%s-%s@example.test', i, left(u::text, 8)), 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  perform set_config('request.jwt.claims', '', true);
  v_p := v_users[1];
  v_f := v_users[5];
  v_admin := v_users[6];
  update public.profiles set is_admin = true where id = v_admin;
  foreach u in array v_users[1:5] loop
    perform public.credit_purchase(u, 'FL1 TEST ' || u::text);
  end loop;

  -- Chuẩn bị form
  v_s      := pg_temp.fl1_open(v_users[1], 'FL1 form chính mua sắm', 1, 10, '{}'::jsonb);
  v_taken  := pg_temp.fl1_open(v_users[2], 'FL1 form đã điền', 2, 5, '{}'::jsonb);
  v_school := pg_temp.fl1_open(v_users[3], 'FL1 form trường khác', 3, 5, '{"schools": ["UEL"]}'::jsonb);
  v_nofund := pg_temp.fl1_open(v_users[4], 'FL1 form hết quỹ', 4, 1, '{}'::jsonb);
  v_own    := pg_temp.fl1_open(v_f, 'FL1 form của người điền thử', 5, 5, '{}'::jsonb);

  -- Người điền thử bắt đầu lượt ở form "đã điền"; người 7 giữ suất duy nhất của form "hết quỹ"
  perform set_config('request.jwt.claims', json_build_object('sub', v_f, 'role', 'authenticated')::text, true);
  perform public.fn_start_turn(v_taken, '{"q1": true}'::jsonb);
  perform set_config('request.jwt.claims', json_build_object('sub', v_users[7], 'role', 'authenticated')::text, true);
  perform public.fn_start_turn(v_nofund, '{"q1": true}'::jsonb);
  perform set_config('request.jwt.claims', '', true);

  -- 7 lượt trên form chính (ghi thẳng vào bảng, không đi qua quỹ, chỉ để đếm):
  -- 3 accepted, 1 pending_review, 1 filling còn giờ giữ, 1 filling quá giờ, 1 rejected → filled = 5, accepted = 3
  insert into public.turns (survey_id, filler_id, code, status, points, hold_until, submitted_at, submit_source,
                            decided_by, decided_at, reject_reason, rejected_at)
  values
    (v_s, v_users[7],  'AAAAA2', 'accepted',       1, now() - interval '2 hours', now(), 'filler', 'poster', now(), null, null),
    (v_s, v_users[8],  'AAAAA3', 'accepted',       1, now() - interval '2 hours', now(), 'filler', 'poster', now(), null, null),
    (v_s, v_users[9],  'AAAAA4', 'accepted',       1, now() - interval '2 hours', now(), 'filler', 'poster', now(), null, null),
    (v_s, v_users[10], 'AAAAA5', 'pending_review', 1, now() - interval '2 hours', now(), 'filler', null, null, null, null),
    (v_s, v_users[11], 'AAAAA6', 'filling',        1, now() + interval '30 minutes', null, null, null, null, null, null),
    (v_s, v_users[12], 'AAAAA7', 'filling',        1, now() - interval '5 minutes', null, null, null, null, null, null),
    (v_s, v_users[13], 'AAAAA8', 'rejected',       1, now() - interval '2 hours', now(), 'filler', null, null,
     'code_not_found', now());

  -- T1. Cột topic: gán mã hợp lệ được, mã lạ bị ràng buộc surveys_topic_check chặn
  update public.surveys set topic = 'mua_sam' where id = v_s;
  assert (select topic from public.surveys where id = v_s) = 'mua_sam', 'T1: phải gán được mua_sam';
  begin
    update public.surveys set topic = 'abc' where id = v_s;
    raise exception 'T1: gán abc phải bị chặn';
  exception when check_violation then
    get stacked diagnostics v_con = constraint_name;
    assert v_con = 'surveys_topic_check', 'T1: phải bị chặn bởi surveys_topic_check, nhận ' || coalesce(v_con, 'null');
  end;
  update public.surveys set topic = null where id = v_s;

  -- T2. fn_list_surveys_for_me của người điền thử: đủ khóa cũ và 4 khóa mới, số đếm đúng
  perform set_config('request.jwt.claims', json_build_object('sub', v_f, 'role', 'authenticated')::text, true);
  v_list := public.fn_list_surveys_for_me();
  assert jsonb_array_length(v_list) > 0, 'T2: danh sách không được rỗng';
  assert not exists (
    select 1 from jsonb_array_elements(v_list) e
    where not (e ?& array['id', 'share_slug', 'title', 'objective', 'minutes', 'points', 'target_criteria', 'deadline',
                          'has_attention_check', 'allowed_reject_reasons', 'boosted', 'fill_mode',
                          'topic', 'turns_needed', 'filled', 'accepted'])),
    'T2: mỗi phần tử phải có đủ khóa cũ và topic, turns_needed, filled, accepted';
  assert not exists (select 1 from jsonb_array_elements(v_list) e where e ? 'rank_score' or e ? 'slot'),
    'T2: không được lộ cột xếp hạng nội bộ';
  select e into v_e from jsonb_array_elements(v_list) e where e ->> 'id' = v_s::text;
  assert v_e is not null, 'T2: form chính phải có trong danh sách';
  assert (v_e ->> 'filled')::integer = 5, 'T2: filled phải là 5, nhận ' || coalesce(v_e ->> 'filled', 'null');
  assert (v_e ->> 'accepted')::integer = 3, 'T2: accepted phải là 3, nhận ' || coalesce(v_e ->> 'accepted', 'null');
  assert (v_e ->> 'turns_needed')::integer = 10, 'T2: turns_needed phải là 10';
  assert v_e -> 'topic' = 'null'::jsonb, 'T2: topic chưa gán phải là null';

  -- T3. Điều kiện hiển thị không đổi
  assert not exists (select 1 from jsonb_array_elements(v_list) e where e ->> 'id' = v_own::text),
    'T3: form của chính mình không được hiện';
  assert not exists (select 1 from jsonb_array_elements(v_list) e where e ->> 'id' = v_taken::text),
    'T3: form đã bắt đầu điền không được hiện';
  assert not exists (select 1 from jsonb_array_elements(v_list) e where e ->> 'id' = v_school::text),
    'T3: form lệch trường không được hiện';
  assert not exists (select 1 from jsonb_array_elements(v_list) e where e ->> 'id' = v_nofund::text),
    'T3: form hết quỹ không được hiện';
  -- Form trường khác vẫn hiện với người đúng trường (điều kiện lệch trường thật sự là lý do ẩn)
  update public.profiles set school = 'UEL' where id = v_users[8];
  perform set_config('request.jwt.claims', json_build_object('sub', v_users[8], 'role', 'authenticated')::text, true);
  assert exists (select 1 from jsonb_array_elements(public.fn_list_surveys_for_me()) e where e ->> 'id' = v_school::text),
    'T3: form trường UEL phải hiện với người học UEL';
  update public.profiles set school = 'UEH' where id = v_users[8];

  -- T4. fn_admin_set_survey_topic
  select count(*) into v_n_notif from public.notifications;
  select status::text as status, approved_minutes, deadline, points_per_turn, turns_needed into v_before
    from public.surveys where id = v_s;

  perform set_config('request.jwt.claims', json_build_object('sub', v_f, 'role', 'authenticated')::text, true);
  begin
    perform public.fn_admin_set_survey_topic(v_s, 'giai_tri');
    raise exception 'T4: người không phải quản trị phải bị chặn';
  -- NOT_ADMIN: FB015 (Batch B2 đã đổi PT015 thành FB015 trong database, file migration cũ vẫn ghi PT015)
  exception when sqlstate 'FB015' then null;
  end;

  perform set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated')::text, true);
  select count(*) into v_n_audit from public.audit_log a where a.action = 'survey_topic_set' and a.entity_id = v_s;
  v_r := public.fn_admin_set_survey_topic(v_s, 'giai_tri');
  assert v_r ->> 'topic' = 'giai_tri' and v_r ->> 'id' = v_s::text, 'T4: kết quả sai: ' || v_r::text;
  assert (select topic from public.surveys where id = v_s) = 'giai_tri', 'T4: topic phải là giai_tri';
  assert (select count(*) from public.audit_log a
          where a.action = 'survey_topic_set' and a.entity = 'survey' and a.entity_id = v_s and a.actor_id = v_admin
            and a.details ->> 'to' = 'giai_tri' and a.details -> 'from' = 'null'::jsonb) = v_n_audit + 1,
    'T4: gán giai_tri phải thêm đúng 1 dòng audit_log (from null, to giai_tri)';

  -- Gán lại đúng chủ đề đang có: không ghi thêm audit_log
  v_r := public.fn_admin_set_survey_topic(v_s, 'giai_tri');
  assert not (v_r ->> 'changed')::boolean, 'T4: gán lại cùng chủ đề phải changed = false';
  assert (select count(*) from public.audit_log a where a.action = 'survey_topic_set' and a.entity_id = v_s) = v_n_audit + 1,
    'T4: gán lại cùng chủ đề không được ghi thêm audit_log';

  -- T5. fn_admin_list_surveys có khóa topic đúng giá trị
  v_list := public.fn_admin_list_surveys();
  assert not exists (select 1 from jsonb_array_elements(v_list) e where not (e ? 'topic')),
    'T5: mỗi dòng phải có khóa topic';
  assert exists (select 1 from jsonb_array_elements(v_list) e where e ->> 'id' = v_s::text and e ->> 'topic' = 'giai_tri'),
    'T5: form chính phải có topic giai_tri';
  assert exists (select 1 from jsonb_array_elements(v_list) e where e ->> 'id' = v_taken::text and e -> 'topic' = 'null'::jsonb),
    'T5: form chưa gán phải có topic null';

  -- T4 (tiếp). Chuỗi rỗng: về tự đoán (null)
  v_r := public.fn_admin_set_survey_topic(v_s, '  ');
  assert v_r -> 'topic' = 'null'::jsonb, 'T4: gán chuỗi rỗng phải trả topic null: ' || v_r::text;
  assert (select topic from public.surveys where id = v_s) is null, 'T4: topic phải về null';
  assert (select count(*) from public.audit_log a where a.action = 'survey_topic_set' and a.entity_id = v_s) = v_n_audit + 2,
    'T4: gán rỗng phải thêm đúng 1 dòng audit_log';
  assert exists (select 1 from public.audit_log a where a.action = 'survey_topic_set' and a.entity_id = v_s
                 and a.details ->> 'from' = 'giai_tri' and a.details -> 'to' = 'null'::jsonb),
    'T4: audit_log phải ghi from giai_tri, to null';

  begin
    perform public.fn_admin_set_survey_topic(v_s, 'xyz');
    raise exception 'T4: chủ đề lạ phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_admin_set_survey_topic(gen_random_uuid(), 'khac');
    raise exception 'T4: form không tồn tại phải bị chặn';
  exception when sqlstate 'FB003' then null;
  end;
  assert (select count(*) from public.audit_log a where a.action = 'survey_topic_set' and a.entity_id = v_s) = v_n_audit + 2,
    'T4: lần gán lỗi không được ghi audit_log';

  assert (select count(*) from public.notifications) = v_n_notif, 'T4: sửa chủ đề không được tạo thông báo';
  select status::text as status, approved_minutes, deadline, points_per_turn, turns_needed into v_after
    from public.surveys where id = v_s;
  assert v_after.status = v_before.status, 'T4: không được đổi trạng thái form';
  assert v_after.approved_minutes is not distinct from v_before.approved_minutes, 'T4: không được đổi approved_minutes';
  assert v_after.deadline is not distinct from v_before.deadline, 'T4: không được đổi hạn chót';
  assert v_after.points_per_turn = v_before.points_per_turn and v_after.turns_needed = v_before.turns_needed,
    'T4: không được đổi xu mỗi lượt hay mục tiêu';

  -- T6. Sự kiện explore_filter (người điền thử)
  perform set_config('request.jwt.claims', json_build_object('sub', v_f, 'role', 'authenticated')::text, true);
  v_r := public.fn_track('explore_filter', null,
    '{"sort":"gap","chips":["gap"],"topic":null,"q_len":0,"shown":2,"total":9}'::jsonb);
  assert (v_r ->> 'recorded')::boolean, 'T6: phải ghi được sự kiện: ' || v_r::text;
  assert (select count(*) from public.events e where e.name = 'explore_filter' and e.user_id = v_f) = 1,
    'T6: phải có đúng 1 dòng explore_filter';
  assert exists (select 1 from public.events e where e.name = 'explore_filter' and e.user_id = v_f
                 and e.survey_id is null and e.props ->> 'sort' = 'gap' and (e.props ->> 'total')::integer = 9),
    'T6: props phải được lưu nguyên, không gắn form';
  begin
    perform public.fn_track('explore_filter', v_s, '{"sort":"gap"}'::jsonb);
    raise exception 'T6: gắn form phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_track('explore_filter', null, '{"sort":"ngau_nhien"}'::jsonb);
    raise exception 'T6: sort lạ phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_track('explore_filter', null, '{"chips":[]}'::jsonb);
    raise exception 'T6: thiếu sort phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_track('explore_filter', null, '{"sort":"goi_y","q":"mua sam"}'::jsonb);
    raise exception 'T6: props có khóa q phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_track('explore_filter', null, '{"sort":"goi_y","search":"mua sam"}'::jsonb);
    raise exception 'T6: props có khóa lạ phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  -- Gọi tới lần thứ 60 vẫn ghi; lần thứ 61 trong cùng giờ thì bỏ qua, không báo lỗi
  for v_n in 2 .. 60 loop
    v_r := public.fn_track('explore_filter', null, '{"sort":"goi_y","chips":[],"topic":null,"q_len":3,"shown":4,"total":9}'::jsonb);
    assert (v_r ->> 'recorded')::boolean, format('T6: lần thứ %s phải ghi được', v_n);
  end loop;
  v_r := public.fn_track('explore_filter', null, '{"sort":"goi_y","chips":[],"topic":null,"q_len":3,"shown":4,"total":9}'::jsonb);
  assert not (v_r ->> 'recorded')::boolean, 'T6: lần thứ 61 phải recorded = false';
  assert (select count(*) from public.events e where e.name = 'explore_filter' and e.user_id = v_f) = 60,
    'T6: chỉ được có 60 dòng explore_filter';
  -- Giới hạn tính riêng từng người
  perform set_config('request.jwt.claims', json_build_object('sub', v_users[8], 'role', 'authenticated')::text, true);
  v_r := public.fn_track('explore_filter', null, '{"sort":"xu"}'::jsonb);
  assert (v_r ->> 'recorded')::boolean, 'T6: người khác vẫn ghi được';

  -- T7. Các sự kiện cũ vẫn chạy (người điền thử, form v_own là form của chính họ)
  perform set_config('request.jwt.claims', json_build_object('sub', v_f, 'role', 'authenticated')::text, true);
  v_r := public.fn_track('visit', null, '{"path": "/surveys"}'::jsonb);
  assert (v_r ->> 'recorded')::boolean, 'T7: visit phải ghi được';
  v_r := public.fn_track('fill_mode_choice', v_own, '{"recommended": "relay", "chosen": "relay"}'::jsonb);
  assert (v_r ->> 'recorded')::boolean, 'T7: fill_mode_choice cho form của mình phải ghi được';
  begin
    perform public.fn_track('fill_mode_choice', v_s, '{"chosen": "link"}'::jsonb);
    raise exception 'T7: fill_mode_choice cho form người khác phải bị chặn';
  exception when sqlstate 'FB003' then null;
  end;
  v_r := public.fn_track('offer_view', v_own, '{"moment": "b"}'::jsonb);
  assert (v_r ->> 'recorded')::boolean, 'T7: offer_view lần đầu phải ghi được';
  v_r := public.fn_track('offer_view', v_own, '{"moment": "b"}'::jsonb);
  assert not (v_r ->> 'recorded')::boolean, 'T7: offer_view lặp trong 1 giờ không ghi thêm';
  begin
    perform public.fn_track('offer_view', v_s, '{"moment": "b"}'::jsonb);
    raise exception 'T7: offer_view cho form người khác phải bị chặn';
  exception when sqlstate 'FB003' then null;
  end;
  begin
    perform public.fn_track('offer_view', v_own, '{}'::jsonb);
    raise exception 'T7: offer_view thiếu thời điểm phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_track('explore_filters', null, '{"sort":"gap"}'::jsonb);
    raise exception 'T7: tên lạ phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;

  -- Quyền
  assert has_function_privilege('authenticated', 'public.fn_admin_set_survey_topic(uuid, text)', 'execute')
     and not has_function_privilege('anon', 'public.fn_admin_set_survey_topic(uuid, text)', 'execute'),
    'Quyền: fn_admin_set_survey_topic chỉ cho authenticated';
  assert (select p.prosecdef from pg_catalog.pg_proc p where p.oid = 'public.fn_admin_set_survey_topic(uuid, text)'::regprocedure),
    'Quyền: fn_admin_set_survey_topic phải là security definer';
  assert has_function_privilege('authenticated', 'public.fn_track(text, uuid, jsonb)', 'execute')
     and not has_function_privilege('anon', 'public.fn_track(text, uuid, jsonb)', 'execute'),
    'Quyền: fn_track phải giữ nguyên';
  assert has_function_privilege('authenticated', 'public.fn_list_surveys_for_me()', 'execute')
     and not has_function_privilege('anon', 'public.fn_list_surveys_for_me()', 'execute'),
    'Quyền: fn_list_surveys_for_me phải giữ nguyên';
  assert not has_column_privilege('authenticated', 'public.surveys', 'topic', 'UPDATE'),
    'Quyền: người dùng không được ghi thẳng cột topic';
end;
$$;

rollback;
