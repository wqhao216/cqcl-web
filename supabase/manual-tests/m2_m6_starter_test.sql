begin;

-- Từ bản growth_features, 10 xu khởi đầu không còn khóa (trigger starter_unlocked mở ngay khi cấp).
-- File này kiểm thử cơ chế khóa cũ (vẫn dùng cho lô mua bị khóa chờ hoàn tiền), nên tắt trigger trong giao dịch thử.
do $$ begin
  if exists (select 1 from pg_trigger where tgname = 'starter_unlocked') then
    execute 'alter table public.point_batches disable trigger starter_unlocked';
  end if;
end $$;

-- Kiểm thử M2-02 (ví + 10 điểm khởi đầu bị khóa) và M6-03 (cộng điểm, mở khóa điểm khởi đầu).
-- Chỉ gọi các hàm đã có sẵn trong migration 4, 5, 6 và migration đọc của Uyên, không viết lại logic.
-- File tự bọc begin/rollback: chạy thẳng trên SQL Editor của database thật, không để lại dữ liệu.
-- Đạt: Success. No rows returned. Không đạt: SQL Editor báo lỗi kèm mã tình huống S1 đến S9.
do $$
declare
  v_poster uuid := gen_random_uuid();
  v_fill   uuid := gen_random_uuid();
  v_users  uuid[];
  v_s1     uuid;
  v_s2     uuid;
  v_pts1   integer;
  v_pts2   integer;
  v_turn1  uuid;
  v_turn2  uuid;
  v_code1  text;
  v_code2  text;
  v_batch  uuid;
  v_amt    integer;
  v_rem    integer;
  v_locked boolean;
  v_ref    text;
  v_exp    timestamptz;
  v_exp0   timestamptz;
  v_r      jsonb;
  v_n      integer;
  u        uuid;
begin
  -- Chuẩn bị: 1 người đăng và 1 người điền, cùng học UEH, hoàn tất hồ sơ qua đúng 2 hàm onboarding
  v_users := array[v_poster, v_fill];
  foreach u in array v_users loop
    insert into auth.users (id, email, aud, role)
    values (u, 'test-' || u::text || '@cqcl.local', 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;

  -- S1. fn_complete_onboarding tạo đúng 1 ví và đúng 1 lô 10 điểm khởi đầu đang khóa
  select count(*) into v_n from public.wallets where user_id = v_fill;
  assert v_n = 1, format('S1: người điền phải có đúng 1 dòng wallets, đang có %s', v_n);
  select count(*) into v_n from public.point_batches where user_id = v_fill and source = 'starter';
  assert v_n = 1, format('S1: phải có đúng 1 lô starter, đang có %s', v_n);

  select id, amount_original, remaining, is_locked, expires_at, source_ref
    into v_batch, v_amt, v_rem, v_locked, v_exp, v_ref
  from public.point_batches
  where user_id = v_fill and source = 'starter';
  assert v_amt = 10, format('S1: lô starter phải là 10 điểm, đang là %s', v_amt);
  assert v_rem = 10, format('S1: lô starter phải còn 10 điểm, đang còn %s', v_rem);
  assert v_locked, 'S1: lô starter phải đang khóa (is_locked = true)';
  assert v_exp is null, format('S1: lô starter chưa được có hạn, đang là %s', v_exp);
  assert v_ref = 'starter:' || v_fill::text,
    format('S1: source_ref phải là starter:<uid>, đang là %s', v_ref);

  -- S2. Sổ điểm có đúng 1 dòng starter_grant 10 điểm
  select count(*) into v_n from public.point_transactions
  where user_id = v_fill and type = 'starter_grant';
  assert v_n = 1, format('S2: phải có đúng 1 dòng sổ starter_grant, đang có %s', v_n);
  select amount, reference_code into v_amt, v_ref from public.point_transactions
  where user_id = v_fill and type = 'starter_grant';
  assert v_amt = 10, format('S2: dòng starter_grant phải là 10 điểm, đang là %s', v_amt);
  assert v_ref = 'starter:' || v_fill::text,
    format('S2: reference_code phải là starter:<uid>, đang là %s', v_ref);

  -- S3. Điểm khởi đầu đang khóa thì chưa dùng được
  assert public.wallet_available(v_fill) = 0,
    format('S3: điểm dùng được phải là 0, đang là %s', public.wallet_available(v_fill));
  perform set_config('request.jwt.claims', json_build_object('sub', v_fill, 'role', 'authenticated')::text, true);
  v_r := public.fn_my_wallet();
  assert (v_r ->> 'available')::integer = 0, format('S3: fn_my_wallet available phải là 0: %s', v_r);
  assert (v_r ->> 'locked')::integer = 10, format('S3: fn_my_wallet locked phải là 10: %s', v_r);

  -- S4. Gọi lại fn_complete_onboarding không sinh ví, lô hay dòng sổ trùng
  v_r := public.fn_complete_onboarding();
  assert v_r ->> 'result' = 'onboarded',
    format('S4: phải trả onboarded, đang là %s', v_r ->> 'result');
  select count(*) into v_n from public.wallets where user_id = v_fill;
  assert v_n = 1, format('S4: vẫn phải có đúng 1 dòng wallets, đang có %s', v_n);
  select count(*) into v_n from public.point_batches where user_id = v_fill and source = 'starter';
  assert v_n = 1, format('S4: vẫn phải có đúng 1 lô starter, đang có %s', v_n);
  select count(*) into v_n from public.point_transactions
  where user_id = v_fill and type = 'starter_grant';
  assert v_n = 1, format('S4: vẫn phải có đúng 1 dòng starter_grant, đang có %s', v_n);
  select remaining into v_rem from public.point_batches where id = v_batch;
  assert v_rem = 10, format('S4: lô starter vẫn phải còn 10 điểm, đang còn %s', v_rem);

  -- S5. Chặn ở tầng database: unique index point_batches_one_starter_per_user
  begin
    insert into public.point_batches
      (user_id, source, amount_original, remaining, is_locked, expires_at, source_ref)
    values (v_fill, 'starter', 10, 10, true, null, 'starter:' || v_fill::text || ':trung');
    raise exception 'S5: database phải chặn lô starter thứ hai bằng unique_violation nhưng không chặn';
  exception when unique_violation then null;
  end;
  select count(*) into v_n from public.point_batches where user_id = v_fill and source = 'starter';
  assert v_n = 1, format('S5: sau khi bị chặn vẫn phải còn đúng 1 lô starter, đang có %s', v_n);

  -- Chuẩn bị bài thứ nhất (như file mẫu): người đăng có 100 điểm mua;
  -- bài 6 phút (2 điểm mỗi lượt), 3 lượt, giữ trước 6 điểm, rồi mở bài
  perform set_config('request.jwt.claims', json_build_object('sub', v_poster, 'role', 'authenticated')::text, true);
  perform public.credit_purchase(v_poster, 'CQCL TESTSTARTER');
  insert into public.surveys (poster_id, status, title, form_url, prefill_url, declared_minutes,
                              turns_needed, deadline, ack_72h_rule, target_criteria, screening_questions)
  values (v_poster, 'pending_review', 'test starter 1',
          'https://docs.google.com/forms/d/e/TESTS1/viewform',
          'https://docs.google.com/forms/d/e/TESTS1/viewform?entry.1=CQCLCODE',
          6, 3, least(now() + interval '7 days', public.fn__max_deadline()), true,
          '{"schools": ["UEH"]}'::jsonb,
          '[{"id": "q1", "text": "Bạn đang đi làm thêm?", "pass_answer": true}]'::jsonb)
  returning id into v_s1;
  perform public.hold_to_fund(v_s1, 6, 'survey:' || v_s1::text || ':open');
  update public.surveys
     set status = 'open', approved_minutes = 6, share_slug = 'TS1' || substr(v_s1::text, 1, 5), opened_at = now()
   where id = v_s1;
  select points_per_turn into v_pts1 from public.surveys where id = v_s1;
  assert v_pts1 = 2, format('CHUẨN BỊ: bài 1 phải là 2 điểm mỗi lượt, đang là %s', v_pts1);
  assert public.fund_free_points(v_s1) = 6, 'CHUẨN BỊ: quỹ bài 1 phải là 6';

  -- S6. Lượt đầu tiên được chấp nhận: cộng điểm kiếm được và mở khóa 10 điểm khởi đầu
  perform set_config('request.jwt.claims', json_build_object('sub', v_fill, 'role', 'authenticated')::text, true);
  v_r := public.fn_start_turn(v_s1, '{"q1": true}'::jsonb);
  assert v_r ->> 'result' = 'started', format('S6: phải bắt đầu được lượt: %s', v_r);
  v_turn1 := (v_r ->> 'turn_id')::uuid;
  v_code1 := v_r ->> 'code';
  assert (v_r ->> 'points')::integer = v_pts1, format('S6: lượt phải là %s điểm', v_pts1);
  v_r := public.fn_report_submitted(v_turn1);
  assert v_r ->> 'result' = 'pending_review', format('S6: phải trả pending_review: %s', v_r);

  perform set_config('request.jwt.claims', json_build_object('sub', v_poster, 'role', 'authenticated')::text, true);
  v_r := public.fn_reconcile(v_s1, array[v_code1]);
  -- Lượt báo gửi ngay nên có cờ tốc độ: khớp vào matched_flagged. Đếm cả 2 nhóm cho khỏi phụ thuộc cờ.
  assert jsonb_array_length(v_r -> 'matched') + jsonb_array_length(v_r -> 'matched_flagged') = 1,
    format('S6: mã của lượt phải khớp đúng 1 dòng: %s', v_r);
  v_r := public.fn_accept_turns(array[v_turn1]);
  assert jsonb_array_length(v_r -> 'accepted') = 1, format('S6: phải chấp nhận được lượt: %s', v_r);

  select count(*) into v_n from public.point_batches where user_id = v_fill and source = 'earned';
  assert v_n = 1, format('S6: phải có đúng 1 lô earned, đang có %s', v_n);
  select remaining, expires_at into v_rem, v_exp from public.point_batches
  where user_id = v_fill and source = 'earned';
  assert v_rem = v_pts1, format('S6: lô earned phải còn %s điểm, đang còn %s', v_pts1, v_rem);
  assert v_exp > now() + interval '23 months',
    format('S6: lô earned phải có hạn 24 tháng, đang là %s', v_exp);

  select is_locked, expires_at into v_locked, v_exp from public.point_batches where id = v_batch;
  assert not v_locked, 'S6: lô starter phải được mở khóa (is_locked = false)';
  assert v_exp between now() + interval '29 days' and now() + interval '31 days',
    format('S6: lô starter phải có hạn khoảng 30 ngày kể từ lúc mở khóa, đang là %s', v_exp);

  select count(*) into v_n from public.point_transactions
  where user_id = v_fill and type = 'starter_unlock';
  assert v_n = 1, format('S6: phải có đúng 1 dòng sổ starter_unlock, đang có %s', v_n);
  select amount, reference_code into v_amt, v_ref from public.point_transactions
  where user_id = v_fill and type = 'starter_unlock';
  assert v_amt = 0, format('S6: dòng starter_unlock phải có amount = 0, đang là %s', v_amt);
  assert v_ref = 'starter:' || v_fill::text,
    format('S6: reference_code của starter_unlock phải là starter:<uid>, đang là %s', v_ref);
  assert public.wallet_available(v_fill) = 10 + v_pts1,
    format('S6: ví phải dùng được %s, đang là %s', 10 + v_pts1, public.wallet_available(v_fill));

  -- Chuẩn bị bài thứ hai: 4 phút (1 điểm mỗi lượt), 3 lượt, giữ trước 3 điểm
  select expires_at into v_exp0 from public.point_batches where id = v_batch;
  insert into public.surveys (poster_id, status, title, form_url, prefill_url, declared_minutes,
                              turns_needed, deadline, ack_72h_rule, target_criteria, screening_questions)
  values (v_poster, 'pending_review', 'test starter 2',
          'https://docs.google.com/forms/d/e/TESTS2/viewform',
          'https://docs.google.com/forms/d/e/TESTS2/viewform?entry.1=CQCLCODE',
          4, 3, least(now() + interval '7 days', public.fn__max_deadline()), true,
          '{"schools": ["UEH"]}'::jsonb,
          '[{"id": "q1", "text": "Bạn đang đi làm thêm?", "pass_answer": true}]'::jsonb)
  returning id into v_s2;
  perform public.hold_to_fund(v_s2, 3, 'survey:' || v_s2::text || ':open');
  update public.surveys
     set status = 'open', approved_minutes = 4, share_slug = 'TS2' || substr(v_s2::text, 1, 5), opened_at = now()
   where id = v_s2;
  select points_per_turn into v_pts2 from public.surveys where id = v_s2;
  assert v_pts2 = 1, format('CHUẨN BỊ: bài 2 phải là 1 điểm mỗi lượt, đang là %s', v_pts2);

  -- S7. Lượt thứ hai được chấp nhận: không mở khóa lại, không đổi hạn lô starter
  perform set_config('request.jwt.claims', json_build_object('sub', v_fill, 'role', 'authenticated')::text, true);
  v_r := public.fn_start_turn(v_s2, '{"q1": true}'::jsonb);
  assert v_r ->> 'result' = 'started', format('S7: phải bắt đầu được lượt bài 2: %s', v_r);
  v_turn2 := (v_r ->> 'turn_id')::uuid;
  v_code2 := v_r ->> 'code';
  v_r := public.fn_report_submitted(v_turn2);
  assert v_r ->> 'result' = 'pending_review', format('S7: phải trả pending_review: %s', v_r);

  perform set_config('request.jwt.claims', json_build_object('sub', v_poster, 'role', 'authenticated')::text, true);
  v_r := public.fn_reconcile(v_s2, array[v_code2]);
  assert jsonb_array_length(v_r -> 'matched') + jsonb_array_length(v_r -> 'matched_flagged') = 1,
    format('S7: mã của lượt bài 2 phải khớp đúng 1 dòng: %s', v_r);
  v_r := public.fn_accept_turns(array[v_turn2]);
  assert jsonb_array_length(v_r -> 'accepted') = 1, format('S7: phải chấp nhận được lượt bài 2: %s', v_r);

  select is_locked, expires_at into v_locked, v_exp from public.point_batches where id = v_batch;
  assert not v_locked, 'S7: lô starter vẫn phải đang mở';
  assert v_exp = v_exp0,
    format('S7: hạn lô starter không được đổi, trước là %s, sau là %s', v_exp0, v_exp);
  select count(*) into v_n from public.point_transactions
  where user_id = v_fill and type = 'starter_unlock';
  assert v_n = 1, format('S7: vẫn chỉ được có 1 dòng starter_unlock, đang có %s', v_n);
  select count(*) into v_n from public.point_transactions where user_id = v_fill and type = 'earn';
  assert v_n = 2, format('S7: phải có 2 dòng earn, đang có %s', v_n);
  assert public.wallet_available(v_fill) = 10 + v_pts1 + v_pts2,
    format('S7: ví phải dùng được %s, đang là %s',
           10 + v_pts1 + v_pts2, public.wallet_available(v_fill));

  -- S8. Chấp nhận lại lượt đầu tiên: bỏ qua với lý do ALREADY_DECIDED, ví không đổi
  v_r := public.fn_accept_turns(array[v_turn1]);
  assert jsonb_array_length(v_r -> 'accepted') = 0, format('S8: không được chấp nhận lại: %s', v_r);
  assert jsonb_array_length(v_r -> 'skipped') = 1
     and v_r -> 'skipped' -> 0 ->> 'reason' = 'ALREADY_DECIDED',
    format('S8: phải bỏ qua với lý do ALREADY_DECIDED: %s', v_r);
  assert public.wallet_available(v_fill) = 10 + v_pts1 + v_pts2,
    format('S8: ví không được đổi, phải là %s, đang là %s',
           10 + v_pts1 + v_pts2, public.wallet_available(v_fill));

  -- S9. Người điền xem ví: không còn điểm nào bị khóa
  perform set_config('request.jwt.claims', json_build_object('sub', v_fill, 'role', 'authenticated')::text, true);
  v_r := public.fn_my_wallet();
  assert (v_r ->> 'available')::integer = 10 + v_pts1 + v_pts2,
    format('S9: available phải là %s: %s', 10 + v_pts1 + v_pts2, v_r);
  assert (v_r ->> 'locked')::integer = 0, format('S9: locked phải là 0: %s', v_r);
end;
$$;

rollback;
