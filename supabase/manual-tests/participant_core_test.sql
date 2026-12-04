begin;

-- Kiểm thử RPC vòng lõi (M5, M6-03). File tự bọc begin/rollback: chạy thẳng trên SQL Editor
-- của database đã có migration 6, không để lại dữ liệu.
-- Đạt: Success. No rows returned. Không đạt: SQL Editor báo lỗi kèm mã tình huống R1 đến R12.
do $$
declare
  v_poster  uuid := gen_random_uuid();
  v_fill    uuid := gen_random_uuid();
  v_screen  uuid := gen_random_uuid();
  v_other   uuid := gen_random_uuid();
  v_late    uuid := gen_random_uuid();
  v_users   uuid[];
  v_school  text;
  v_s       uuid;
  v_r       jsonb;
  v_turn    uuid;
  v_code    text;
  v_late_t  uuid;
  v_late_c  text;
  v_n       integer;
  v_m       integer;
  u         uuid;
begin
  -- Chuẩn bị: 5 tài khoản đã hoàn tất hồ sơ qua đúng 2 hàm onboarding.
  -- v_other học UFM (không khớp tiêu chí UEH), 4 người còn lại học UEH.
  v_users := array[v_poster, v_fill, v_screen, v_other, v_late];
  foreach u in array v_users loop
    insert into auth.users (id, email, aud, role)
    values (u, 'test-' || u::text || '@cqcl.local', 'authenticated', 'authenticated');
    v_school := case when u = v_other then 'UFM' else 'UEH' end;
    update public.profiles set school = v_school, year_of_study = 3, major_group = 'CNTT' where id = u;
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;

  -- Người đăng có 100 điểm mua; bài 6 phút (2 điểm/lượt), 3 lượt, giữ trước 6 điểm, rồi mở bài
  perform public.credit_purchase(v_poster, 'CQCL TESTM6');
  insert into public.surveys (poster_id, status, title, form_url, prefill_url, declared_minutes,
                              turns_needed, deadline, ack_72h_rule, target_criteria, screening_questions)
  values (v_poster, 'pending_review', 'test m6',
          'https://docs.google.com/forms/d/e/TEST/viewform',
          'https://docs.google.com/forms/d/e/TEST/viewform?entry.1=CQCLCODE',
          6, 3, least(now() + interval '7 days', public.fn__max_deadline()), true,
          '{"schools": ["UEH"]}'::jsonb,
          '[{"id": "q1", "text": "Bạn đang đi làm thêm?", "pass_answer": true}]'::jsonb)
  returning id into v_s;
  perform public.hold_to_fund(v_s, 6, 'survey:' || v_s::text || ':open');
  update public.surveys
     set status = 'open', approved_minutes = 6, share_slug = 'TM6' || substr(v_s::text, 1, 5), opened_at = now()
   where id = v_s;
  assert public.fund_free_points(v_s) = 6, 'CHUẨN BỊ: quỹ phải là 6';

  -- R1. Người đăng không điền bài của chính mình
  perform set_config('request.jwt.claims', json_build_object('sub', v_poster)::text, true);
  begin
    perform public.fn_start_turn(v_s, '{"q1": true}'::jsonb);
    raise exception 'R1: phải báo PT008 nhưng không báo';
  exception when sqlstate 'PT008' then null;
  end;

  -- R2. Hồ sơ không khớp tiêu chí (UFM vào bài chỉ nhận UEH)
  perform set_config('request.jwt.claims', json_build_object('sub', v_other)::text, true);
  begin
    perform public.fn_start_turn(v_s, '{"q1": true}'::jsonb);
    raise exception 'R2: phải báo PT018 nhưng không báo';
  exception when sqlstate 'PT018' then null;
  end;

  -- R3. Trượt câu sàng lọc: trả screened_out, ghi screening_results, không tạo lượt; gọi lại báo PT011
  perform set_config('request.jwt.claims', json_build_object('sub', v_screen)::text, true);
  v_r := public.fn_start_turn(v_s, '{"q1": false}'::jsonb);
  assert v_r ->> 'result' = 'screened_out', 'R3: phải trả screened_out';
  assert exists (select 1 from public.screening_results where survey_id = v_s and user_id = v_screen and not passed),
    'R3: phải ghi screening_results passed = false';
  assert not exists (select 1 from public.turns where survey_id = v_s and filler_id = v_screen),
    'R3: không được tạo lượt';
  begin
    perform public.fn_start_turn(v_s, '{"q1": true}'::jsonb);
    raise exception 'R3: gọi lại phải báo PT011 nhưng không báo';
  exception when sqlstate 'PT011' then null;
  end;

  -- R4. Thiếu câu trả lời thì báo PT004 và không ghi gì
  perform set_config('request.jwt.claims', json_build_object('sub', v_fill)::text, true);
  begin
    perform public.fn_start_turn(v_s, '{}'::jsonb);
    raise exception 'R4: phải báo PT004 nhưng không báo';
  exception when sqlstate 'PT004' then null;
  end;
  assert not exists (select 1 from public.screening_results where survey_id = v_s and user_id = v_fill),
    'R4: không được ghi screening_results khi thiếu câu trả lời';

  -- R5. Bắt đầu lượt: mã 6 ký tự đúng bộ chữ, link điền sẵn đã thay mã, khóa 2 điểm trong quỹ
  v_r := public.fn_start_turn(v_s, '{"q1": true}'::jsonb);
  assert v_r ->> 'result' = 'started', format('R5: phải trả started, đang là %s', v_r ->> 'result');
  v_turn := (v_r ->> 'turn_id')::uuid;
  v_code := v_r ->> 'code';
  assert v_code ~ '^[A-HJKMNP-Z2-9]{6}$', 'R5: mã sai định dạng';
  assert v_r ->> 'form_url' = 'https://docs.google.com/forms/d/e/TEST/viewform?entry.1=' || v_code,
    'R5: link điền sẵn phải thay CQCLCODE bằng mã lượt';
  assert (v_r ->> 'points')::integer = 2, 'R5: bài 6 phút phải là 2 điểm';
  assert public.fund_free_points(v_s) = 4, 'R5: quỹ còn trống phải là 4';

  -- R6. Gọi lại khi đang điền: trả lại đúng lượt cũ (resumed), không tạo lượt mới
  v_r := public.fn_start_turn(v_s, '{"q1": true}'::jsonb);
  assert v_r ->> 'result' = 'resumed' and (v_r ->> 'turn_id')::uuid = v_turn and v_r ->> 'code' = v_code,
    'R6: phải trả resumed đúng lượt và đúng mã';
  select count(*) into v_n from public.turns where survey_id = v_s and filler_id = v_fill;
  assert v_n = 1, 'R6: chỉ được có 1 lượt';

  -- R7. Báo đã gửi ngay: chuyển pending_review, có cờ tốc độ; gọi lại trả trạng thái hiện tại
  v_r := public.fn_report_submitted(v_turn);
  assert v_r ->> 'result' = 'pending_review', 'R7: phải trả pending_review';
  assert v_r -> 'flags' = '["speed"]'::jsonb, format('R7: flags phải là ["speed"], đang là %s', v_r -> 'flags');
  assert (select submit_source from public.turns where id = v_turn) = 'filler', 'R7: submit_source phải là filler';
  v_r := public.fn_report_submitted(v_turn);
  assert v_r ->> 'result' = 'pending_review', 'R7: gọi lại phải trả pending_review';

  -- R8. Người khác không báo được lượt không phải của mình
  perform set_config('request.jwt.claims', json_build_object('sub', v_late)::text, true);
  begin
    perform public.fn_report_submitted(v_turn);
    raise exception 'R8: phải báo PT003 nhưng không báo';
  exception when sqlstate 'PT003' then null;
  end;

  -- Chuẩn bị R9: v_late bắt đầu lượt rồi để quá giờ giữ chỗ, không báo đã gửi
  v_r := public.fn_start_turn(v_s, '{"q1": true}'::jsonb);
  v_late_t := (v_r ->> 'turn_id')::uuid;
  v_late_c := v_r ->> 'code';
  update public.turns set hold_until = now() - interval '1 minute' where id = v_late_t;
  assert public.fund_free_points(v_s) = 4, 'R9: lượt quá giờ giữ chỗ không còn khóa điểm, quỹ phải là 4';

  -- R9. Người đăng dán mã: chữ thường và khoảng trắng vẫn khớp; mã lặp; ô trống và mã lạ vào ignored;
  --     lượt quá giờ của v_late được ghi nhận bổ sung; người khác không đối soát được
  begin
    perform public.fn_reconcile(v_s, array[v_code]);
    raise exception 'R9: người không phải chủ bài phải bị chặn PT003';
  exception when sqlstate 'PT003' then null;
  end;
  perform set_config('request.jwt.claims', json_build_object('sub', v_poster)::text, true);
  v_r := public.fn_reconcile(v_s, array[' ' || lower(v_code) || ' ', v_code, '', 'ZZZZZZ', v_late_c]);
  assert jsonb_array_length(v_r -> 'matched_flagged') = 1
     and (v_r -> 'matched_flagged' -> 0 ->> 'turn_id')::uuid = v_turn,
    'R9: lượt có cờ tốc độ phải vào matched_flagged';
  assert jsonb_array_length(v_r -> 'matched') = 0, 'R9: matched phải rỗng';
  assert jsonb_array_length(v_r -> 'late_recorded') = 1
     and (v_r -> 'late_recorded' -> 0 ->> 'turn_id')::uuid = v_late_t,
    'R9: lượt quá giờ của v_late phải vào late_recorded';
  assert v_r -> 'duplicates' = jsonb_build_array(jsonb_build_object('code', v_code, 'rows', 2)),
    format('R9: duplicates sai: %s', v_r -> 'duplicates');
  assert (v_r ->> 'ignored')::integer = 2, format('R9: ignored phải là 2, đang là %s', v_r ->> 'ignored');
  assert jsonb_array_length(v_r -> 'not_found') = 0, 'R9: not_found phải rỗng';
  assert (select submit_source from public.turns where id = v_late_t) = 'reconcile',
    'R9: lượt ghi nhận bổ sung phải có submit_source = reconcile';
  assert (select last_paste_at from public.surveys where id = v_s) is not null, 'R9: phải ghi last_paste_at';
  assert public.fund_free_points(v_s) = 2, 'R9: quỹ còn trống phải là 2';

  -- R10. Chấp nhận 2 lượt: điểm từ quỹ sang ví người điền; lượt đầu tiên mở khóa 10 điểm khởi đầu
  v_r := public.fn_accept_turns(array[v_turn, v_late_t]);
  assert jsonb_array_length(v_r -> 'accepted') = 2, format('R10: phải chấp nhận 2 lượt: %s', v_r);
  assert public.wallet_available(v_fill) = 12, 'R10: ví người điền phải dùng được 12 (2 kiếm được + 10 mở khóa)';
  assert (select expires_at from public.point_batches where user_id = v_fill and source = 'starter')
         between now() + interval '29 days' and now() + interval '31 days',
    'R10: lô khởi đầu phải có hạn khoảng 30 ngày từ lúc mở khóa';
  assert (select expires_at from public.point_batches where user_id = v_fill and source = 'earned')
         > now() + interval '23 months',
    'R10: lô kiếm được phải có hạn 24 tháng';
  assert (select sum(points_remaining) from public.fund_allocations where survey_id = v_s) = 2,
    'R10: quỹ bài phải còn 2 sau khi trả 4 điểm';
  assert (select status from public.turns where id = v_turn) = 'accepted'
     and (select decided_by from public.turns where id = v_turn) = 'poster',
    'R10: lượt phải accepted, decided_by = poster';

  -- R11. Gọi lại cùng danh sách không cộng thêm; người khác không chấp nhận được
  v_r := public.fn_accept_turns(array[v_turn, v_late_t]);
  assert jsonb_array_length(v_r -> 'accepted') = 0 and jsonb_array_length(v_r -> 'skipped') = 2,
    'R11: lần hai phải bỏ qua cả 2 lượt';
  assert public.wallet_available(v_fill) = 12, 'R11: ví người điền phải giữ nguyên 12';
  select count(*) into v_n from public.point_transactions where user_id = v_fill and type = 'earn';
  assert v_n = 1, 'R11: người điền chỉ có 1 dòng earn';

  -- R12. Sổ điểm khớp lô điểm cho cả 5 tài khoản
  foreach u in array v_users loop
    select coalesce(sum(amount), 0) into v_n from public.point_transactions where user_id = u;
    select coalesce(sum(remaining), 0) into v_m from public.point_batches where user_id = u;
    assert v_n = v_m, format('R12: tài khoản %s có tổng sổ %s khác tổng lô %s', u, v_n, v_m);
  end loop;
end;
$$;

rollback;
