-- Kiểm thử fn_my_turns, fn_my_wallet. Tự bọc begin/rollback.
-- Đạt: "Success. No rows returned". Không đạt: báo lỗi kèm mã Q1 đến Q4.
begin;

do $$
declare
  v_po uuid := gen_random_uuid();
  v_fi uuid := gen_random_uuid();
  u    uuid;
  v_s  uuid;
  v_r  jsonb;
  v_t  uuid;
begin
  foreach u in array array[v_po, v_fi] loop
    insert into auth.users (id, email, aud, role) values (u, 'q-' || u::text || '@cqcl.local', 'authenticated', 'authenticated');
    update public.profiles
       set school = 'UEH', year_of_study = 3, major_group = 'CNTT',
           confirmed_18_at = now(), agreed_terms_at = now(), agreed_data_at = now(), onboarded_at = now()
     where id = u;
    insert into public.wallets (user_id) values (u) on conflict do nothing;
  end loop;
  insert into public.point_batches (user_id, source, amount_original, remaining, is_locked, expires_at, source_ref)
  values (v_po, 'earned', 30, 30, false, now() + interval '60 days', 'test:q');
  insert into public.point_transactions (user_id, type, amount, reference_code) values (v_po, 'earn', 30, 'test:q');

  perform set_config('request.jwt.claims', json_build_object('sub', v_po, 'role', 'authenticated')::text, true);
  v_s := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'Test Q', 'form_url', 'https://forms.gle/q',
    'prefill_url', 'https://docs.google.com/forms/d/e/q/viewform?entry.1=CQCLCODE',
    'declared_minutes', 4, 'turns_needed', 3, 'deadline', (least(now() + interval '3 days', public.fn__max_deadline()))::text,
    'screening_questions', '[{"id": "q1", "text": "a", "pass_answer": true}]'::jsonb, 'ack_72h_rule', true));
  perform public.fn_submit_survey(v_s);
  perform set_config('request.jwt.claims', '{}', true);
  perform public.fn_review_survey(v_s, 'approve', 4, 'test');

  -- Q1. Người điền bắt đầu lượt: fn_my_turns có 1 lượt filling kèm link đã thay mã
  perform set_config('request.jwt.claims', json_build_object('sub', v_fi, 'role', 'authenticated')::text, true);
  v_r := public.fn_start_turn(v_s, '{"q1": true}'::jsonb);
  v_t := (v_r ->> 'turn_id')::uuid;
  v_r := public.fn_my_turns();
  assert jsonb_array_length(v_r) = 1 and v_r -> 0 ->> 'status' = 'filling'
     and v_r -> 0 ->> 'form_url' like '%entry.1=' || (v_r -> 0 ->> 'code'), format('Q1: %s', v_r);

  -- Q2. Quá giờ giữ chỗ: hiện hold_expired và không còn link
  update public.turns set hold_until = now() - interval '1 minute' where id = v_t;
  v_r := public.fn_my_turns();
  assert v_r -> 0 ->> 'status' = 'hold_expired' and v_r -> 0 -> 'form_url' = 'null'::jsonb, format('Q2: %s', v_r);

  -- Q3. Người khác không thấy lượt này
  perform set_config('request.jwt.claims', json_build_object('sub', v_po, 'role', 'authenticated')::text, true);
  assert jsonb_array_length(public.fn_my_turns()) = 0, 'Q3: người đăng không được thấy lượt của người khác';

  -- Q4. Ví người đăng: dùng được 30 - 3 = 27, đang nằm trong quỹ 3, có giao dịch hold
  v_r := public.fn_my_wallet();
  assert (v_r ->> 'available')::integer = 27 and (v_r ->> 'in_funds')::integer = 3
     and jsonb_array_length(v_r -> 'transactions') >= 2, format('Q4: %s', v_r);
end;
$$;

rollback;
