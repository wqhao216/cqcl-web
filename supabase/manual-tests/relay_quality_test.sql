begin;

-- Kiểm thử Phần 6 của growth_features: điền trên Fillback, câu bẫy, từ chối lượt, tự duyệt sau 72 giờ.
-- File tự bọc begin/rollback, không để lại dữ liệu. Đạt: không có lỗi.
do $$
declare
  v_poster uuid := gen_random_uuid();
  v_f1     uuid := gen_random_uuid();
  v_f2     uuid := gen_random_uuid();
  v_f3     uuid := gen_random_uuid();
  v_f4     uuid := gen_random_uuid();
  v_new    uuid := gen_random_uuid();
  v_secret text;
  v_s      uuid;
  v_s2     uuid;
  v_s3     uuid;
  v_r      jsonb;
  v_t      uuid[] := '{}';
  v_c      text[] := '{}';
  v_traps  jsonb := '[{"entry":"111","title":"Hãy chọn Không","kind":"one","answers":["Không"]},
                      {"entry":"222","title":"Chọn A và B","kind":"many","answers":["A","B"]}]';
  u        uuid;
begin
  foreach u in array array[v_poster, v_f1, v_f2, v_f3, v_f4, v_new] loop
    insert into auth.users (id, email, aud, role) values (u, 'r-' || u::text || '@fb.local', 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  select value into v_secret from public.app_secrets where name = 'plugin';
  perform public.credit_purchase(v_poster, 'RELAY TEST');

  -- R1. Nháp: chọn điền trên Fillback + câu bẫy
  perform set_config('request.jwt.claims', json_build_object('sub', v_poster)::text, true);
  v_s := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'relay', 'form_url', 'https://docs.google.com/forms/d/e/1FAIpQLSfRELAYTESTFORMID000/viewform',
    'declared_minutes', 5, 'turns_needed', 5, 'deadline', (least(now() + interval '7 days', public.fn__max_deadline()))::text,
    'screening_questions', '[{"id":"q1","text":"Bạn là sinh viên?","pass_answer":true}]'::jsonb, 'ack_72h_rule', true));
  perform set_config('request.jwt.claims', json_build_object('sub', v_f1)::text, true);
  begin
    perform public.fn_set_survey_fill(v_s, 'relay', '1FAIpQLSfRELAYTESTFORMID000', v_traps);
    raise exception 'R1: người khác phải PT003';
  exception when sqlstate 'PT003' then null;
  end;
  perform set_config('request.jwt.claims', json_build_object('sub', v_poster)::text, true);
  begin
    perform public.fn_set_survey_fill(v_s, 'relay', 'ngắn', v_traps);
    raise exception 'R1: mã form sai phải PT004';
  exception when sqlstate 'PT004' then null;
  end;
  begin
    perform public.fn_set_survey_fill(v_s, 'relay', '1FAIpQLSfRELAYTESTFORMID000', '[{"entry":"1","kind":"one","answers":[]}]');
    raise exception 'R1: câu bẫy thiếu đáp án phải PT004';
  exception when sqlstate 'PT004' then null;
  end;
  v_r := public.fn_set_survey_fill(v_s, 'relay', '1FAIpQLSfRELAYTESTFORMID000', v_traps);
  assert (v_r ->> 'traps')::int = 2, 'R1: phải lưu 2 câu bẫy';
  assert (select fill_mode = 'relay' and has_attention_check and 'attention_check_failed' = any (allowed_reject_reasons)
          from public.surveys where id = v_s), 'R1: phải bật kiểm tra sự tập trung';
  assert jsonb_array_length(public.fn_get_survey_traps(v_s)) = 2, 'R1: chủ form đọc lại được câu bẫy';
  assert not has_table_privilege('authenticated', 'public.survey_traps', 'select'), 'R1: client không đọc được bảng câu bẫy';
  assert (public.fn_my_surveys() -> 0 ->> 'fill_mode') = 'relay', 'R1: fn_my_surveys có fill_mode';

  -- R2. Gửi duyệt không cần link điền sẵn; mở form
  v_r := public.fn_submit_survey(v_s);
  assert v_r ->> 'result' = 'pending_review', 'R2: relay không cần prefill, nhận ' || v_r::text;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
  perform public.fn_review_survey(v_s, 'approve', 5, null);
  assert (select status = 'open' from public.surveys where id = v_s), 'R2: form phải mở';
  assert (public.fn_get_survey_by_slug((select share_slug from public.surveys where id = v_s)) ->> 'fill_mode') = 'relay',
         'R2: trang chia sẻ có fill_mode';

  -- 4 người bắt đầu điền
  foreach u in array array[v_f1, v_f2, v_f3, v_f4] loop
    perform set_config('request.jwt.claims', json_build_object('sub', u)::text, true);
    v_r := public.fn_start_turn(v_s, '{"q1": true}'::jsonb);
    v_t := v_t || (v_r ->> 'turn_id')::uuid; v_c := v_c || (v_r ->> 'code');
  end loop;
  update public.turns set started_at = now() - interval '10 minutes' where id = any (v_t);
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);

  -- R3. Ngữ cảnh cho server: sai bí mật bị chặn, đúng thì có câu bẫy và ngưỡng 1 (form Ngắn)
  begin
    perform public.fn_relay_context('sai', v_s, v_f1);
    raise exception 'R3: sai bí mật phải PT003';
  exception when sqlstate 'PT003' then null;
  end;
  v_r := public.fn_relay_context(v_secret, v_s, v_f1);
  assert v_r ->> 'result' = 'ok' and v_r ->> 'code' = v_c[1] and (v_r ->> 'trap_limit')::int = 1
         and jsonb_array_length(v_r -> 'traps') = 2, 'R3: ngữ cảnh sai ' || v_r::text;
  assert public.fn_relay_context(v_secret, v_s, v_poster) ->> 'result' = 'no_turn', 'R3: người chưa bắt đầu là no_turn';

  -- R4. Sai câu bẫy: tự từ chối, không cộng điểm
  v_r := public.fn_relay_trap_failed(v_secret, v_s, v_c[1], 1);
  assert v_r ->> 'result' = 'rejected', 'R4: phải rejected, nhận ' || v_r::text;
  assert (select status = 'rejected' and reject_reason = 'attention_check_failed' and decided_by = 'auto_check'
          from public.turns where id = v_t[1]), 'R4: lượt phải bị từ chối tự động';
  assert not exists (select 1 from public.point_transactions where user_id = v_f1 and type = 'earn'), 'R4: không được cộng điểm';

  -- R5. Đúng câu bẫy và gửi hộ thành công: server báo graded = true → tự duyệt
  v_r := public.fn_plugin_submit(v_secret, v_s, v_c[2], now(), true);
  assert v_r ->> 'result' = 'accepted', 'R5: phải accepted, nhận ' || v_r::text;

  -- R6. Robot chưa chấm (graded = false) mà form có câu bẫy: để chủ form xem
  v_r := public.fn_plugin_submit(v_secret, v_s, v_c[3], now());
  assert v_r ->> 'result' = 'flagged', 'R6: phải flagged, nhận ' || v_r::text;
  v_r := public.fn_plugin_submit(v_secret, v_s, v_c[4], now());
  assert v_r ->> 'result' = 'flagged', 'R6: lượt 4 cũng phải chờ';

  -- R6b. Chủ form thấy 2 lượt chờ, người khác bị chặn
  perform set_config('request.jwt.claims', json_build_object('sub', v_poster)::text, true);
  assert jsonb_array_length(public.fn_survey_pending_turns(v_s)) = 2, 'R6b: phải có 2 lượt chờ';
  perform set_config('request.jwt.claims', json_build_object('sub', v_f1)::text, true);
  begin
    perform public.fn_survey_pending_turns(v_s);
    raise exception 'R6b: người khác phải PT003';
  exception when sqlstate 'PT003' then null;
  end;

  -- R7. Chủ form từ chối: người khác bị bỏ qua, lý do chưa khai báo bị bỏ qua, lý do hợp lệ thì từ chối
  perform set_config('request.jwt.claims', json_build_object('sub', v_f1)::text, true);
  v_r := public.fn_reject_turns(array[v_t[3]], 'attention_check_failed', null);
  assert v_r -> 'skipped' -> 0 ->> 'reason' = 'NOT_OWNER', 'R7: người khác phải NOT_OWNER';
  perform set_config('request.jwt.claims', json_build_object('sub', v_poster)::text, true);
  v_r := public.fn_reject_turns(array[v_t[3]], 'criteria_mismatch', null);
  assert v_r -> 'skipped' -> 0 ->> 'reason' = 'REASON_NOT_ALLOWED', 'R7: lý do chưa khai báo phải bị chặn';
  v_r := public.fn_reject_turns(array[v_t[3], v_t[2]], 'attention_check_failed', 'Sai câu 7');
  assert jsonb_array_length(v_r -> 'rejected') = 1 and v_r -> 'skipped' -> 0 ->> 'reason' = 'INVALID_STATE',
         'R7: chỉ từ chối được lượt chờ duyệt, nhận ' || v_r::text;
  assert (select status = 'rejected' and decided_by = 'poster' and reject_note = 'Sai câu 7' from public.turns where id = v_t[3]),
         'R7: lượt 3 phải bị từ chối';

  -- R8. Quá 72 giờ chưa xem: tự duyệt
  update public.turns set submitted_at = now() - interval '73 hours' where id = v_t[4];
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
  -- Chưa khớp mã (chỉ bấm "Tôi đã gửi") hoặc có cờ: không tự duyệt
  update public.turns set matched_at = null where id = v_t[4];
  -- Kiểm đúng lượt của test (tác vụ định kỳ chạy trên cả dữ liệu thật, không so tổng số)
  perform public.fn_auto_accept_due(v_secret);
  assert (select status from public.turns where id = v_t[4]) = 'pending_review', 'R8: chưa khớp mã thì không tự duyệt';
  update public.turns set matched_at = now() - interval '73 hours', flag_speed = true where id = v_t[4];
  perform public.fn_auto_accept_due(v_secret);
  assert (select status from public.turns where id = v_t[4]) = 'pending_review', 'R8: có cờ điền nhanh thì không tự duyệt';
  update public.turns set flag_speed = false where id = v_t[4];
  v_r := public.fn_auto_accept_due(v_secret);
  assert (v_r ->> 'accepted')::int >= 1, 'R8: phải tự duyệt ít nhất lượt của test, nhận ' || v_r::text;
  assert (select status = 'accepted' and decided_by = 'auto_72h' from public.turns where id = v_t[4]), 'R8: decided_by auto_72h';
  assert coalesce(current_setting('request.jwt.claim.sub', true), '') = '', 'R8: phải trả lại auth.uid() như cũ';

  -- R9. Gửi duyệt: nền tảng khác không cần link điền sẵn; Google Form mở ngoài thì cần
  perform set_config('request.jwt.claims', json_build_object('sub', v_poster)::text, true);
  v_s2 := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'ms forms', 'form_url', 'https://forms.office.com/r/AbCdEf123',
    'declared_minutes', 5, 'turns_needed', 2, 'deadline', (least(now() + interval '7 days', public.fn__max_deadline()))::text,
    'screening_questions', '[{"id":"q1","text":"Bạn là sinh viên?","pass_answer":true}]'::jsonb, 'ack_72h_rule', true));
  begin
    perform public.fn_set_survey_fill(v_s2, 'link', null, v_traps);
  exception when others then raise exception 'R9: link không lỗi khi gửi câu bẫy (bị bỏ qua)';
  end;
  assert jsonb_array_length(public.fn_get_survey_traps(v_s2)) = 0, 'R9: form ngoài không có robot thì không lưu câu bẫy';
  update public.surveys set status = 'closed', close_reason = 'owner_closed' where id = v_s;
  v_r := public.fn_submit_survey(v_s2);
  assert v_r ->> 'result' in ('pending_review', 'insufficient_points'), 'R9: MS Forms gửi duyệt được, nhận ' || v_r::text;

  update public.surveys set status = 'rejected', review_note = 'test' where id = v_s2;
  v_s3 := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'gg no prefill', 'form_url', 'https://forms.gle/abc123',
    'declared_minutes', 5, 'turns_needed', 2, 'deadline', (least(now() + interval '7 days', public.fn__max_deadline()))::text,
    'screening_questions', '[{"id":"q1","text":"Bạn là sinh viên?","pass_answer":true}]'::jsonb, 'ack_72h_rule', true));
  -- Google Form không điền trong app được: người điền dán mã như form ngoài Google, không bắt link điền sẵn
  v_r := public.fn_submit_survey(v_s3);
  assert v_r ->> 'result' in ('pending_review', 'insufficient_points'), 'R9: Google Form dán mã gửi duyệt được, nhận ' || v_r::text;

  -- R11. Người mới chưa điền lượt nào: 10 xu khởi đầu dùng được ngay, đăng được form 10 lượt Ngắn
  perform set_config('request.jwt.claims', json_build_object('sub', v_new)::text, true);
  assert exists (select 1 from public.point_batches where user_id = v_new and source = 'starter' and not is_locked
                 and amount_original = 10), 'R11: 10 xu ban đầu phải dùng được ngay';
  u := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'form đầu tiên', 'form_url', 'https://forms.office.com/r/NewUser1',
    'declared_minutes', 4, 'turns_needed', 10, 'deadline', (least(now() + interval '7 days', public.fn__max_deadline()))::text,
    'screening_questions', '[{"id":"q1","text":"Bạn là sinh viên?","pass_answer":true}]'::jsonb, 'ack_72h_rule', true));
  v_r := public.fn_submit_survey(u);
  assert v_r ->> 'result' = 'pending_review', 'R11: người mới phải gửi duyệt được, nhận ' || v_r::text;
  assert (select not is_locked and expires_at > now() + interval '29 days' from public.point_batches
          where user_id = v_new and source = 'starter'), 'R11: 10 xu hạn 30 ngày';

  -- R12. Câu sàng lọc không bắt buộc: 0 câu gửi duyệt được; quá 2 câu bị chặn
  -- Mỗi tài khoản 1 form chờ duyệt kể cả khi có gói: gỡ form R9 ra trước
  update public.surveys set status = 'rejected', review_note = 'test' where id = v_s3;
  perform set_config('request.jwt.claims', json_build_object('sub', v_poster)::text, true);
  u := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'không sàng lọc', 'form_url', 'https://forms.office.com/r/NoScreen1',
    'declared_minutes', 4, 'turns_needed', 1, 'deadline', (least(now() + interval '7 days', public.fn__max_deadline()))::text,
    'screening_questions', '[]'::jsonb, 'ack_72h_rule', true));
  v_r := public.fn_submit_survey(u);
  assert v_r ->> 'result' in ('pending_review', 'insufficient_points'), 'R12: 0 câu sàng lọc phải gửi duyệt được, nhận ' || v_r::text;
  u := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'ba câu', 'form_url', 'https://forms.office.com/r/ThreeQ1',
    'declared_minutes', 4, 'turns_needed', 1, 'deadline', (least(now() + interval '7 days', public.fn__max_deadline()))::text,
    'screening_questions', '[{"id":"q1","text":"a","pass_answer":true},{"id":"q2","text":"b","pass_answer":true},{"id":"q3","text":"c","pass_answer":true}]'::jsonb,
    'ack_72h_rule', true));
  begin
    perform public.fn_submit_survey(u);
    raise exception 'R12: 3 câu sàng lọc phải bị chặn';
  exception when sqlstate 'PT004' then null;
  end;

  -- R10. Quyền
  assert has_function_privilege('anon', 'public.fn_relay_context(text, uuid, uuid)', 'execute'), 'R10: server gọi được ngữ cảnh';
  assert not has_function_privilege('anon', 'public.fn_reject_turns(uuid[], public.reject_reason, text)', 'execute'), 'R10: anon không từ chối được';
  assert not has_function_privilege('anon', 'public.fn_set_survey_fill(uuid, text, text, jsonb)', 'execute'), 'R10: anon không đổi cách điền được';
end;
$$;

rollback;
