-- Kiểm thử phần người đăng (bổ sung): fn_save_survey_draft, fn_my_surveys, fn_list_surveys_for_me,
-- fn_get_survey_by_slug, fn_close_survey, fn_refresh_survey_status.
-- Tự bọc begin/rollback. Đạt: "Success. No rows returned". Không đạt: báo lỗi kèm mã P1 đến P10.
begin;

do $$
declare
  v_po  uuid := gen_random_uuid();   -- người đăng, UEH
  v_fi  uuid := gen_random_uuid();   -- người điền, UEH năm 3 CNTT
  v_ot  uuid := gen_random_uuid();   -- người điền, UFM (không khớp tiêu chí)
  u     uuid;
  v_s   uuid;
  v_r   jsonb;
  v_slug text;
  v_before integer;
begin
  foreach u in array array[v_po, v_fi, v_ot] loop
    insert into auth.users (id, email, aud, role) values (u, 'p-' || u::text || '@cqcl.local', 'authenticated', 'authenticated');
    update public.profiles
       set school = case when u = v_ot then 'UFM' else 'UEH' end, year_of_study = 3, major_group = 'CNTT',
           confirmed_18_at = now(), agreed_terms_at = now(), agreed_data_at = now(), onboarded_at = now()
     where id = u;
    insert into public.wallets (user_id) values (u) on conflict do nothing;
  end loop;
  insert into public.point_batches (user_id, source, amount_original, remaining, is_locked, expires_at, source_ref)
  values (v_po, 'earned', 30, 30, false, now() + interval '60 days', 'test:pc');
  insert into public.point_transactions (user_id, type, amount, reference_code) values (v_po, 'earn', 30, 'test:pc');

  -- P1. Lưu nháp mới rồi sửa lại, không đổi status
  perform set_config('request.jwt.claims', json_build_object('sub', v_po, 'role', 'authenticated')::text, true);
  v_s := public.fn_save_survey_draft(null, '{"title": "Nháp"}'::jsonb);
  assert (select status from public.surveys where id = v_s) = 'draft', 'P1: bài mới phải là draft';
  perform public.fn_save_survey_draft(v_s, jsonb_build_object(
    'title', 'Test PC', 'objective', 'Thử', 'form_url', 'https://forms.gle/abc',
    'prefill_url', 'https://docs.google.com/forms/d/e/x/viewform?entry.1=CQCLCODE',
    'declared_minutes', 4, 'turns_needed', 3, 'deadline', (least(now() + interval '7 days', public.fn__max_deadline()))::text,
    'target_criteria', '{"schools": ["UEH"]}'::jsonb,
    'screening_questions', '[{"id": "q1", "text": "Bạn là sinh viên?", "pass_answer": true}]'::jsonb,
    'allowed_reject_reasons', '["criteria_mismatch"]'::jsonb, 'ack_72h_rule', true));
  assert (select title from public.surveys where id = v_s) = 'Test PC', 'P1: phải lưu tiêu đề mới';
  assert (select allowed_reject_reasons from public.surveys where id = v_s)
         @> '{code_not_found,criteria_mismatch}'::public.reject_reason[], 'P1: luôn có code_not_found';

  -- P2. Người khác không sửa được bài
  perform set_config('request.jwt.claims', json_build_object('sub', v_fi, 'role', 'authenticated')::text, true);
  begin
    perform public.fn_save_survey_draft(v_s, '{"title": "x"}'::jsonb);
    raise exception 'P2: phải báo PT003';
  exception when sqlstate 'PT003' then null;
  end;

  -- P3. Gửi duyệt và duyệt (4 phút = 1 điểm × 3 lượt = giữ 3), rồi không sửa nháp được nữa
  perform set_config('request.jwt.claims', json_build_object('sub', v_po, 'role', 'authenticated')::text, true);
  v_r := public.fn_submit_survey(v_s);
  assert v_r ->> 'result' = 'pending_review', format('P3: phải pending_review: %s', v_r);
  begin
    perform public.fn_save_survey_draft(v_s, '{"title": "x"}'::jsonb);
    raise exception 'P3: bài chờ duyệt phải báo PT002';
  exception when sqlstate 'PT002' then null;
  end;
  perform set_config('request.jwt.claims', '{}', true);
  v_r := public.fn_review_survey(v_s, 'approve', 4, 'test');
  assert v_r ->> 'result' = 'open', format('P3: duyệt phải open: %s', v_r);
  v_slug := v_r ->> 'share_slug';

  -- P4. fn_my_surveys của người đăng có số liệu quỹ
  perform set_config('request.jwt.claims', json_build_object('sub', v_po, 'role', 'authenticated')::text, true);
  v_r := public.fn_my_surveys();
  assert jsonb_array_length(v_r) = 1 and (v_r -> 0 ->> 'fund')::integer = 3 and (v_r -> 0 ->> 'accepted')::integer = 0,
    format('P4: my_surveys sai: %s', v_r);

  -- P5. Danh sách: người đăng không thấy bài mình; UEH thấy; UFM không thấy; không lộ form_url, pass_answer
  -- Chạy trên production nên danh sách còn có form thật đang mở: chỉ kiểm tra form test v_s, không đếm cả danh sách.
  assert not exists (select 1 from jsonb_array_elements(public.fn_list_surveys_for_me()) e
                     where e ->> 'id' = v_s::text), 'P5: người đăng không được thấy bài mình';
  perform set_config('request.jwt.claims', json_build_object('sub', v_ot, 'role', 'authenticated')::text, true);
  assert not exists (select 1 from jsonb_array_elements(public.fn_list_surveys_for_me()) e
                     where e ->> 'id' = v_s::text), 'P5: UFM không khớp tiêu chí';
  perform set_config('request.jwt.claims', json_build_object('sub', v_fi, 'role', 'authenticated')::text, true);
  v_r := public.fn_list_surveys_for_me();
  assert (select (e ->> 'points')::integer from jsonb_array_elements(v_r) e where e ->> 'id' = v_s::text) = 1,
    format('P5: UEH phải thấy bài test với 1 xu: %s', v_r);
  assert not (v_r::text ~ 'form_url|prefill_url|pass_answer|poster_id'), 'P5: không được lộ cột ẩn';

  -- P6. Trang slug: khách chưa đăng nhập xem được, không lộ pass_answer; slug lạ trả null
  perform set_config('request.jwt.claims', '{}', true);
  v_r := public.fn_get_survey_by_slug(v_slug);
  assert v_r ->> 'id' = v_s::text and (v_r ->> 'has_slot')::boolean and not (v_r ->> 'is_owner')::boolean,
    format('P6: slug sai: %s', v_r);
  assert not (v_r::text ~ 'form_url|prefill_url|pass_answer|poster_id'), 'P6: không được lộ cột ẩn';
  assert public.fn_get_survey_by_slug('khongco') is null, 'P6: slug lạ phải null';

  -- P7. Hết quỹ trống thì tạm dừng, có lại thì mở lại
  insert into public.turns (survey_id, filler_id, code, status, points, hold_until)
  select v_s, x.id, x.code, 'filling', 1, now() + interval '60 minutes'
  from (values (v_fi, 'AAAAA2'), (v_ot, 'AAAAA3'), (v_po, 'AAAAA4')) as x(id, code);
  perform public.fn_refresh_survey_status(v_s);
  assert (select status from public.surveys where id = v_s) = 'paused'
     and (select paused_reason from public.surveys where id = v_s) = 'insufficient_fund', 'P7: phải paused insufficient_fund';
  assert public.fn_get_survey_by_slug(v_slug) ->> 'status' = 'paused', 'P7: slug vẫn xem được khi tạm dừng';
  update public.turns set hold_until = now() - interval '1 minute' where survey_id = v_s and code = 'AAAAA4';
  perform public.fn_refresh_survey_status(v_s);
  assert (select status from public.surveys where id = v_s) = 'open', 'P7: quỹ có lại phải mở lại';

  -- P8. Người khác không đóng được; chủ bài đóng sớm thì hoàn điểm trống, bài biến khỏi slug
  perform set_config('request.jwt.claims', json_build_object('sub', v_fi, 'role', 'authenticated')::text, true);
  begin
    perform public.fn_close_survey(v_s, 'owner_closed');
    raise exception 'P8: phải báo PT003';
  exception when sqlstate 'PT003' then null;
  end;
  begin
    perform public.fn_close_survey(v_s, 'quota_met');
    raise exception 'P8: chưa đủ lượt phải báo PT002';
  exception when sqlstate 'PT002' then null;
  end;
  perform set_config('request.jwt.claims', json_build_object('sub', v_po, 'role', 'authenticated')::text, true);
  v_before := public.wallet_available(v_po);
  v_r := public.fn_close_survey(v_s, 'owner_closed');
  assert (v_r ->> 'released')::integer = 1, format('P8: phải hoàn 1 điểm trống: %s', v_r);
  assert public.wallet_available(v_po) = v_before + 1, 'P8: ví người đăng phải tăng 1';
  assert public.fn_get_survey_by_slug(v_slug) is null, 'P8: bài đã đóng thì slug trả null';

  -- P9. Gọi đóng lần hai không hoàn thêm
  v_r := public.fn_close_survey(v_s, 'owner_closed');
  assert (v_r ->> 'released')::integer = 0, 'P9: đóng lần hai không hoàn thêm';

  -- P10. Lượt đang giữ hết giờ sau khi đóng: refresh hoàn nốt phần trống
  update public.turns set hold_until = now() - interval '1 minute' where survey_id = v_s;
  perform public.fn_refresh_survey_status(v_s);
  assert public.fund_free_points(v_s) = 0, 'P10: bài đóng phải hoàn hết điểm trống';
  assert public.wallet_available(v_po) = v_before + 3, 'P10: ví người đăng phải nhận lại đủ 3';
end;
$$;

rollback;
