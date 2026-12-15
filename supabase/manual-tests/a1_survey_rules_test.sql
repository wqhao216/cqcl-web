-- Kiểm thử Batch A1: hạn chót muộn nhất, giới hạn 1 form (kể cả khi có gói), duyệt form Dài, quyền hàm mới.
-- Tự bọc begin/rollback nên không để lại dữ liệu. Chạy được tới trước mốc hạn chót (23:59 25/12/2026, Batch PX1).
-- Đạt: "Success. No rows returned". Không đạt: SQL Editor báo lỗi kèm mã A1 đến A13.
begin;

do $$
declare
  v_po     uuid := gen_random_uuid();
  v_s1     uuid;
  v_s2     uuid;
  v_s3     uuid;
  v_r      jsonb;
  v_msg    text;
  v_old    text;
  v_ok     timestamptz := least(now() + interval '2 days', public.fn__max_deadline());
  v_fields jsonb;
begin
  -- Chuẩn bị: 1 người đăng đã hoàn tất hồ sơ, có 10 xu khởi đầu và Gói Tăng tốc (lô mua còn hạn)
  insert into auth.users (id, email, aud, role)
  values (v_po, 'a1-' || v_po::text || '@fb.local', 'authenticated', 'authenticated');
  update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = v_po;
  perform set_config('request.jwt.claims', json_build_object('sub', v_po, 'role', 'authenticated')::text, true);
  perform public.fn_accept_terms(true, true, true);
  perform public.fn_complete_onboarding();
  perform public.credit_purchase(v_po, 'A1 TEST');

  v_fields := jsonb_build_object(
    'title', 'A1 form 1', 'form_url', 'https://forms.office.com/r/A1Form1',
    'declared_minutes', 4, 'turns_needed', 3, 'deadline', v_ok::text,
    'screening_questions', '[]'::jsonb, 'ack_72h_rule', true);

  -- A1. Mốc lấy từ app_settings: 23:59:59 ngày 25/12/2026 giờ VN (Batch PX1 nới từ 15/12)
  assert public.fn__max_deadline() = '2026-12-25 23:59:59+07'::timestamptz,
    'A1: app_settings.max_deadline phải là 2026-12-25 23:59:59+07 (đã chạy migration PX1 chưa?)';

  -- A2. Lưu nháp hạn 26/12 bị chặn FB021, câu báo ghi rõ mốc
  begin
    perform public.fn_save_survey_draft(null, v_fields || jsonb_build_object('deadline', '2026-12-26T00:00:00+07:00'));
    raise exception 'A2: lưu nháp hạn 26/12 phải báo FB021';
  exception when sqlstate 'FB021' then
    get stacked diagnostics v_msg = message_text;
    assert position('23:59 ngày 25/12/2026' in v_msg) > 0, 'A2: câu báo phải ghi rõ mốc, nhận: ' || v_msg;
  end;

  -- A3. Đúng mốc 23:59:59 25/12 thì lưu được
  v_s3 := public.fn_save_survey_draft(null, v_fields || jsonb_build_object(
    'title', 'A1 form 3', 'form_url', 'https://forms.office.com/r/A1Form3', 'deadline', '2026-12-25T23:59:59+07:00'));
  assert (select deadline from public.surveys where id = v_s3) = '2026-12-25 23:59:59+07'::timestamptz,
    'A3: hạn đúng mốc phải lưu được';

  -- A4. Ghi thẳng vào bảng (như client có quyền cột deadline) cũng bị trigger chặn
  begin
    insert into public.surveys (poster_id, title, deadline) values (v_po, 'ghi thẳng', '2026-12-26T00:00:00+07:00');
    raise exception 'A4: insert hạn 26/12 phải báo FB021';
  exception when sqlstate 'FB021' then null;
  end;
  begin
    update public.surveys set deadline = '2026-12-26T00:00:00+07:00' where id = v_s3;
    raise exception 'A4: update hạn 26/12 phải báo FB021';
  exception when sqlstate 'FB021' then null;
  end;

  -- A5. Đổi mốc trong app_settings thì giới hạn đổi theo (mốc chỉ đặt ở 1 chỗ)
  select value into v_old from public.app_settings where name = 'max_deadline';
  update public.app_settings set value = '2026-12-31 23:59:59+07' where name = 'max_deadline';
  update public.surveys set deadline = '2026-12-26T12:00:00+07:00' where id = v_s3;
  update public.app_settings set value = v_old where name = 'max_deadline';
  assert (select deadline from public.surveys where id = v_s3) = '2026-12-26 12:00:00+07'::timestamptz,
    'A5: nới mốc thì phải lưu được hạn 26/12';

  -- A6. Form 3 giờ mang hạn quá mốc như dữ liệu cũ: gửi duyệt và duyệt đều bị chặn FB021
  begin
    perform public.fn_submit_survey(v_s3);
    raise exception 'A6: gửi duyệt hạn 26/12 phải báo FB021';
  exception when sqlstate 'FB021' then null;
  end;
  update public.surveys set status = 'pending_review' where id = v_s3;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
  begin
    perform public.fn_review_survey(v_s3, 'approve', 4, null);
    raise exception 'A6: duyệt hạn 26/12 phải báo FB021';
  exception when sqlstate 'FB021' then null;
  end;
  -- Đổi trạng thái không ghi cột deadline nên không vướng trigger
  update public.surveys set status = 'draft' where id = v_s3;
  perform set_config('request.jwt.claims', json_build_object('sub', v_po, 'role', 'authenticated')::text, true);

  -- A7. Có gói, form 1 Chờ duyệt: form 2 gửi duyệt bị FB005
  assert public.has_active_boost(v_po), 'A7: chuẩn bị, người đăng phải có Gói Tăng tốc';
  v_s1 := public.fn_save_survey_draft(null, v_fields);
  v_r := public.fn_submit_survey(v_s1);
  assert v_r ->> 'result' = 'pending_review', 'A7: form 1 phải gửi duyệt được, nhận ' || v_r::text;
  v_s2 := public.fn_save_survey_draft(null, v_fields || jsonb_build_object(
    'title', 'A1 form 2', 'form_url', 'https://forms.office.com/r/A1Form2'));
  begin
    perform public.fn_submit_survey(v_s2);
    raise exception 'A7: form 1 chờ duyệt, có gói vẫn phải báo FB005';
  exception when sqlstate 'FB005' then
    get stacked diagnostics v_msg = message_text;
    assert position('1 form' in v_msg) > 0, 'A7: câu báo phải nói rõ 1 form, nhận: ' || v_msg;
  end;

  -- A8. Form 1 Đang mở: form 2 vẫn bị FB005
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
  v_r := public.fn_review_survey(v_s1, 'approve', 4, 'A1 test');
  assert v_r ->> 'result' = 'open', 'A8: chuẩn bị, form 1 phải mở, nhận ' || v_r::text;
  perform set_config('request.jwt.claims', json_build_object('sub', v_po, 'role', 'authenticated')::text, true);
  begin
    perform public.fn_submit_survey(v_s2);
    raise exception 'A8: form 1 đang mở, có gói vẫn phải báo FB005';
  exception when sqlstate 'FB005' then null;
  end;

  -- A9. Form 1 Tạm dừng: form 2 vẫn bị FB005
  update public.surveys set status = 'paused', paused_reason = 'insufficient_fund' where id = v_s1;
  begin
    perform public.fn_submit_survey(v_s2);
    raise exception 'A9: form 1 tạm dừng, có gói vẫn phải báo FB005';
  exception when sqlstate 'FB005' then null;
  end;

  -- A10. Form 1 Đã đóng: form 2 gửi duyệt được
  update public.surveys
     set status = 'closed', paused_reason = null, close_reason = 'owner_closed', closed_at = now()
   where id = v_s1;
  v_r := public.fn_submit_survey(v_s2);
  assert v_r ->> 'result' = 'pending_review', 'A10: form 1 đã đóng thì form 2 phải gửi duyệt được, nhận ' || v_r::text;

  -- A11. Dữ liệu cũ có 2 form Chờ duyệt: duyệt không mở form thứ hai (FB005)
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
  update public.surveys set deadline = v_ok where id = v_s3;
  update public.surveys set status = 'pending_review' where id = v_s3;
  begin
    perform public.fn_review_survey(v_s2, 'approve', 4, null);
    raise exception 'A11: đang có form khác chờ duyệt thì duyệt phải báo FB005';
  exception when sqlstate 'FB005' then null;
  end;
  update public.surveys set status = 'draft' where id = v_s3;

  -- A12. Duyệt chốt thời lượng 3 đến 15 phút: 16 bị FB004, 12 phút (form Dài) mở được với 3 xu mỗi lượt
  begin
    perform public.fn_review_survey(v_s2, 'approve', 16, null);
    raise exception 'A12: chốt 16 phút phải báo FB004';
  exception when sqlstate 'FB004' then null;
  end;
  v_r := public.fn_review_survey(v_s2, 'approve', 12, 'A1 form Dài');
  assert v_r ->> 'result' = 'open' and (v_r ->> 'points_per_turn')::int = 3,
    'A12: form 12 phút phải mở với 3 xu mỗi lượt, nhận ' || v_r::text;

  -- A13. Quyền: hàm phụ không mở cho client; fn_submit_survey chỉ cho authenticated; fn_review_survey chưa grant
  assert not has_function_privilege('authenticated', 'public.fn__max_deadline()', 'execute'), 'A13: fn__max_deadline phải nội bộ';
  assert not has_function_privilege('authenticated', 'public.fn__check_deadline(timestamptz)', 'execute'), 'A13: fn__check_deadline phải nội bộ';
  assert not has_function_privilege('authenticated', 'public.fn__active_survey_count(uuid, uuid)', 'execute'), 'A13: fn__active_survey_count phải nội bộ';
  assert has_function_privilege('authenticated', 'public.fn_submit_survey(uuid)', 'execute'), 'A13: authenticated phải gọi được fn_submit_survey';
  assert not has_function_privilege('anon', 'public.fn_submit_survey(uuid)', 'execute'), 'A13: anon không gọi được fn_submit_survey';
  assert not has_function_privilege('authenticated', 'public.fn_review_survey(uuid, text, integer, text)', 'execute'), 'A13: fn_review_survey chưa grant';
end;
$$;

rollback;
