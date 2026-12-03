begin;

-- Kiểm thử migration growth_features: robot Google Form, mua gói, góp ý, quản trị.
-- File tự bọc begin/rollback, không để lại dữ liệu. Đạt: Success. No rows returned.
do $$
declare
  v_poster uuid := gen_random_uuid();
  v_f1     uuid := gen_random_uuid();
  v_f2     uuid := gen_random_uuid();
  v_admin  uuid := gen_random_uuid();
  v_secret text;
  v_s      uuid;
  v_r      jsonb;
  v_t1     uuid;
  v_c1     text;
  v_t2     uuid;
  v_c2     text;
  v_p      jsonb;
  v_p2     jsonb;
  v_n      integer;
  u        uuid;
begin
  foreach u in array array[v_poster, v_f1, v_f2, v_admin] loop
    insert into auth.users (id, email, aud, role) values (u, 'g-' || u::text || '@fb.local', 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  update public.profiles set is_admin = true, is_team_member = true where id = v_admin;
  select value into v_secret from public.app_secrets where name = 'plugin';

  perform public.credit_purchase(v_poster, 'GROWTH TEST');
  insert into public.surveys (poster_id, status, title, form_url, prefill_url, declared_minutes,
                              turns_needed, deadline, ack_72h_rule)
  values (v_poster, 'pending_review', 'test growth',
          'https://docs.google.com/forms/d/e/OLD/viewform',
          'https://docs.google.com/forms/d/e/OLD/viewform?entry.1=CQCLCODE',
          5, 3, now() + interval '7 days', true)
  returning id into v_s;
  perform public.hold_to_fund(v_s, 3, 'survey:' || v_s::text || ':open');
  update public.surveys set status = 'open', approved_minutes = 5, share_slug = 'G' || substr(v_s::text, 1, 6), opened_at = now()
   where id = v_s;

  -- G1. Kết nối form: người khác bị chặn, chủ form ghi được, tiêu đề đã có thì giữ nguyên
  perform set_config('request.jwt.claims', json_build_object('sub', v_f1)::text, true);
  begin
    perform public.fn_connect_google_form(v_s, 'FORMID', '1a2b', 'https://docs.google.com/forms/d/e/NEW/viewform?entry.6699=CQCLCODE',
                                          'https://docs.google.com/forms/d/e/NEW/viewform');
    raise exception 'G1: người khác phải bị PT003';
  exception when sqlstate 'PT003' then null;
  end;
  perform set_config('request.jwt.claims', json_build_object('sub', v_poster)::text, true);
  perform public.fn_connect_google_form(v_s, 'FORMID', '1a2b', 'https://docs.google.com/forms/d/e/NEW/viewform?entry.6699=CQCLCODE',
                                        'https://docs.google.com/forms/d/e/NEW/viewform', 'Tên mới', 'Mục tiêu mới');
  assert (select google_form_id = 'FORMID' and title = 'test growth' and strpos(prefill_url, 'NEW') > 0
          and form_connected_at is not null from public.surveys where id = v_s), 'G1: phải lưu kết nối, giữ tiêu đề cũ';
  v_r := public.fn_my_surveys();
  assert (v_r -> 0 ->> 'form_connected')::boolean, 'G1: fn_my_surveys phải có form_connected';

  -- G2. Sai mã bí mật bị chặn; chưa có lượt thì không cần đọc form
  begin
    perform public.fn_plugin_targets('sai');
    raise exception 'G2: sai bí mật phải bị PT003';
  exception when sqlstate 'PT003' then null;
  end;
  assert jsonb_array_length(public.fn_plugin_targets(v_secret)) = 0, 'G2: chưa có lượt thì danh sách rỗng';

  -- Hai người bắt đầu điền
  perform set_config('request.jwt.claims', json_build_object('sub', v_f1)::text, true);
  v_r := public.fn_start_turn(v_s, '{}'::jsonb);
  v_t1 := (v_r ->> 'turn_id')::uuid; v_c1 := v_r ->> 'code';
  assert strpos(v_r ->> 'form_url', v_c1) > 0 and strpos(v_r ->> 'form_url', 'NEW') > 0, 'CHUẨN BỊ: link điền sẵn mới phải có mã';
  perform set_config('request.jwt.claims', json_build_object('sub', v_f2)::text, true);
  v_r := public.fn_start_turn(v_s, '{}'::jsonb);
  v_t2 := (v_r ->> 'turn_id')::uuid; v_c2 := v_r ->> 'code';
  assert jsonb_array_length(public.fn_plugin_targets(v_secret)) = 1, 'G2: có lượt đang điền thì phải có 1 form cần đọc';

  -- G3. Lượt điền đủ thời gian: robot báo, tự duyệt, cộng điểm, mốc T0 là giờ gửi thật
  update public.turns set started_at = now() - interval '10 minutes' where id = v_t1;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
  v_r := public.fn_plugin_submit(v_secret, v_s, lower(' ' || v_c1 || ' '), now() - interval '5 minutes');
  assert v_r ->> 'result' = 'accepted', 'G3: phải accepted, nhận ' || v_r::text;
  assert (select status = 'accepted' and submit_source = 'reconcile' and not flag_speed
                 and elapsed_seconds between 290 and 310 from public.turns where id = v_t1), 'G3: lượt phải accepted, T0 thật';
  assert exists (select 1 from public.point_transactions where user_id = v_f1 and type = 'earn'
                 and reference_code = 'turn:' || v_t1::text), 'G3: phải cộng điểm earn';
  assert coalesce(current_setting('request.jwt.claim.sub', true), '') = '', 'G3: phải trả lại auth.uid() như cũ';

  -- G4. Lượt điền quá nhanh: báo đã gửi nhưng để chủ form xem
  update public.turns set started_at = now() - interval '1 minute' where id = v_t2;
  v_r := public.fn_plugin_submit(v_secret, v_s, v_c2, now() - interval '30 seconds');
  assert v_r ->> 'result' = 'flagged', 'G4: phải flagged, nhận ' || v_r::text;
  assert (select status = 'pending_review' and flag_speed from public.turns where id = v_t2), 'G4: lượt phải chờ duyệt, có cờ';

  -- G5. Mã lạ: ghi sự kiện not_found
  v_r := public.fn_plugin_submit(v_secret, v_s, 'ZZZZZZ', now());
  assert v_r ->> 'result' = 'not_found', 'G5: phải not_found';
  assert exists (select 1 from public.plugin_events where survey_id = v_s and code = 'ZZZZZZ' and result = 'not_found'), 'G5: phải ghi plugin_events';

  -- G6. Báo lại mã đã duyệt: không cộng điểm lần hai
  v_r := public.fn_plugin_submit(v_secret, v_s, v_c1, now());
  assert v_r ->> 'result' = 'accepted', 'G6: báo lại vẫn trả accepted';
  select count(*) into v_n from public.point_transactions where user_id = v_f1 and type = 'earn';
  assert v_n = 1, 'G6: chỉ được 1 giao dịch earn';
  perform public.fn_plugin_mark_synced(v_secret, v_s, null);
  assert (select form_synced_at is not null from public.surveys where id = v_s), 'G6: phải ghi form_synced_at';

  -- G7. Mua Gói Tăng tốc: tạo đơn, bấm lại ra đúng đơn cũ, người thường không duyệt được, quản trị duyệt cộng 100 điểm
  perform set_config('request.jwt.claims', json_build_object('sub', v_f1)::text, true);
  v_p := public.fn_create_purchase_request('boost100');
  assert (v_p ->> 'amount_vnd')::int = 45000 and v_p ->> 'transfer_code' ~ '^FB[A-Z2-9]{6}$', 'G7: giá 45.000đ, mã FBxxxxxx';
  v_p2 := public.fn_create_purchase_request('boost100');
  assert v_p2 ->> 'id' = v_p ->> 'id', 'G7: bấm lại phải trả đơn cũ';
  perform public.fn_mark_purchase_submitted((v_p ->> 'id')::uuid);
  assert jsonb_array_length(public.fn_my_purchase_requests()) = 1, 'G7: người mua thấy 1 đơn';
  begin
    perform public.fn_admin_confirm_purchase((v_p ->> 'id')::uuid);
    raise exception 'G7: người thường phải bị PT015';
  exception when sqlstate 'PT015' then null;
  end;
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin)::text, true);
  v_r := public.fn_admin_confirm_purchase((v_p ->> 'id')::uuid);
  assert v_r ->> 'status' = 'paid', 'G7: phải paid';
  assert exists (select 1 from public.point_batches where user_id = v_f1 and source = 'purchased' and amount_original = 100),
    'G7: phải cộng lô 100 điểm mua';
  v_r := public.fn_admin_confirm_purchase((v_p ->> 'id')::uuid);
  assert (v_r ->> 'duplicate')::boolean, 'G7: duyệt lại không cộng thêm';
  assert jsonb_array_length(public.fn_admin_list_purchases()) >= 1, 'G7: quản trị thấy đơn';

  -- G8. Tuyển bổ sung: dưới 5 lượt bị chặn, 20 lượt giá 40.000đ
  perform set_config('request.jwt.claims', json_build_object('sub', v_poster)::text, true);
  begin
    perform public.fn_create_purchase_request('recruit', 3, v_s);
    raise exception 'G8: dưới 5 lượt phải PT004';
  exception when sqlstate 'PT004' then null;
  end;
  v_p := public.fn_create_purchase_request('recruit', 20, v_s, 'cần gấp');
  assert (v_p ->> 'amount_vnd')::int = 40000, 'G8: 20 lượt phải 40.000đ';
  perform set_config('request.jwt.claims', json_build_object('sub', v_f2)::text, true);
  begin
    perform public.fn_create_purchase_request('recruit', 20, v_s);
    raise exception 'G8: form người khác phải PT003';
  exception when sqlstate 'PT003' then null;
  end;

  -- G9. Góp ý: chấm sao lượt của mình (gửi 2 lần vẫn 1 dòng), lượt người khác bị chặn, rỗng bị chặn
  perform set_config('request.jwt.claims', json_build_object('sub', v_f1)::text, true);
  perform public.fn_submit_feedback('turn', 4, null, null, v_t1, '/s/x');
  perform public.fn_submit_feedback('turn', 5, null, 'Dễ dùng', v_t1, '/s/x');
  assert (select count(*) = 1 and max(rating) = 5 from public.feedback where user_id = v_f1 and kind = 'turn'), 'G9: 1 dòng, sao 5';
  perform public.fn_submit_feedback('nps', null, 9, null, null, '/account');
  begin
    perform public.fn_submit_feedback('turn', 3, null, null, v_t2, null);
    raise exception 'G9: lượt người khác phải PT003';
  exception when sqlstate 'PT003' then null;
  end;
  begin
    perform public.fn_submit_feedback('general', null, null, '   ', null, null);
    raise exception 'G9: góp ý rỗng phải PT004';
  exception when sqlstate 'PT004' then null;
  end;

  -- G10. Số liệu quản trị: loại thành viên nhóm, người thường không xem được
  begin
    perform public.fn_admin_metrics();
    raise exception 'G10: người thường phải PT015';
  exception when sqlstate 'PT015' then null;
  end;
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin)::text, true);
  v_r := public.fn_admin_metrics();
  assert (v_r -> 'turns' ->> 'accepted')::int >= 1 and (v_r -> 'turns' ->> 'auto_verified')::int >= 1, 'G10: phải đếm lượt tự duyệt';
  assert (v_r -> 'purchases' ->> 'revenue_vnd')::int >= 45000, 'G10: phải đếm doanh thu';
  assert (v_r -> 'feedback' ->> 'nps')::int = 100, 'G10: NPS 1 người chấm 9 phải là 100';
  assert jsonb_array_length(v_r -> 'daily') = 14, 'G10: chuỗi 14 ngày';
  assert jsonb_array_length(public.fn_admin_list_feedback()) >= 2, 'G10: quản trị đọc được góp ý';

  -- G11. Quyền: anon chỉ gọi được 3 hàm robot, không gọi được hàm quản trị
  assert has_function_privilege('anon', 'public.fn_plugin_submit(text, uuid, text, timestamptz)', 'execute'), 'G11: anon gọi được fn_plugin_submit';
  assert not has_function_privilege('anon', 'public.fn_admin_metrics()', 'execute'), 'G11: anon không gọi được fn_admin_metrics';
  assert not has_function_privilege('authenticated', 'public.fn__act_as(uuid)', 'execute'), 'G11: không ai gọi trực tiếp fn__act_as';
  assert not has_table_privilege('authenticated', 'public.app_secrets', 'select'), 'G11: không ai đọc app_secrets';
end;
$$;

rollback;
