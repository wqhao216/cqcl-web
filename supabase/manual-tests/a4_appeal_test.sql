-- Kiểm thử Batch A4: khiếu nại lượt bị từ chối.
-- Chạy sau khi đã db push migration a4_appeal. Đạt: "Success. No rows returned". Không đạt: báo lỗi kèm mã G1 đến G11.
-- Tự bọc begin/rollback: tài khoản, form, lượt, khiếu nại test không được lưu lại.
-- G10, G11 gọi fn_run_deadlines: tác vụ chạy trên cả dữ liệu thật trong giao dịch này nhưng rollback nên không lưu gì.
begin;

do $$
declare
  v_secret text;
  v_dl     timestamptz := least(now() + interval '2 days', public.fn__max_deadline());
  v_a      uuid := gen_random_uuid();   -- quản trị
  v_p      uuid := gen_random_uuid();   -- người đăng form S (đang mở)
  v_p2     uuid := gen_random_uuid();   -- người đăng form S2 (sẽ đóng)
  v_f      uuid[] := array[gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid(),
                           gen_random_uuid(), gen_random_uuid(), gen_random_uuid()];
  v_s      uuid;
  v_s2     uuid;
  v_t      uuid[] := '{}';
  v_d1     bigint;
  v_d2     bigint;
  v_d3     bigint;
  v_d4     bigint;
  v_r      jsonb;
  v_n      integer;
  v_before integer;
  v_state  text;
  v_msg    text;
  u        uuid;
begin
  select value into v_secret from public.app_secrets where name = 'plugin';
  assert v_secret is not null, 'Chuẩn bị: thiếu app_secrets.plugin';
  assert (select value from public.app_config where key = 'appeal_hours') = 48, 'Chuẩn bị: appeal_hours phải là 48';
  assert not has_table_privilege('authenticated', 'public.disputes', 'select')
     and not has_table_privilege('anon', 'public.disputes', 'select'), 'Chuẩn bị: client không đọc trực tiếp disputes';

  -- Tài khoản: 1 quản trị, 2 người đăng, 7 người điền, đều đã hoàn tất hồ sơ
  foreach u in array array[v_a, v_p, v_p2] || v_f loop
    insert into auth.users (id, email, aud, role) values (u, 'a4-' || u::text || '@fb.local', 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  update public.profiles set is_admin = true, is_team_member = true where id = v_a;
  perform set_config('request.jwt.claims', '', true);

  -- S: 5 lượt × 1 xu, đang mở. S2: 3 lượt × 1 xu, đang mở (sẽ đóng ở G9)
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule)
  values (v_p, 'pending_review', 'A4 S', 'https://forms.office.com/r/A4S', 4, 5, v_dl, true) returning id into v_s;
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule)
  values (v_p2, 'pending_review', 'A4 S2', 'https://forms.office.com/r/A4S2', 4, 3, v_dl, true) returning id into v_s2;
  perform public.hold_to_fund(v_s, 5, 'survey:' || v_s::text || ':open');
  perform public.hold_to_fund(v_s2, 3, 'survey:' || v_s2::text || ':open');
  update public.surveys
     set status = 'open', approved_minutes = 4, share_slug = 'A4' || substr(id::text, 1, 8), opened_at = now()
   where id in (v_s, v_s2);

  -- Lượt chờ duyệt: người điền 1, 2, 3, 5 ở S; 4, 6 ở S2
  insert into public.turns (survey_id, filler_id, code, status, points, started_at, hold_until, submitted_at, submit_source)
  values (v_s,  v_f[1], 'GGGGG2', 'pending_review', 1, now() - interval '2 hours', now() - interval '1 hour', now() - interval '90 minutes', 'filler'),
         (v_s,  v_f[2], 'GGGGG3', 'pending_review', 1, now() - interval '2 hours', now() - interval '1 hour', now() - interval '90 minutes', 'filler'),
         (v_s,  v_f[3], 'GGGGG4', 'pending_review', 1, now() - interval '2 hours', now() - interval '1 hour', now() - interval '90 minutes', 'filler'),
         (v_s2, v_f[4], 'GGGGG5', 'pending_review', 1, now() - interval '2 hours', now() - interval '1 hour', now() - interval '90 minutes', 'filler'),
         (v_s,  v_f[5], 'GGGGG6', 'pending_review', 1, now() - interval '2 hours', now() - interval '1 hour', now() - interval '90 minutes', 'filler'),
         (v_s2, v_f[6], 'GGGGG7', 'pending_review', 1, now() - interval '2 hours', now() - interval '1 hour', now() - interval '90 minutes', 'filler');
  v_t := array(select id from public.turns where survey_id in (v_s, v_s2) order by code);  -- v_t[i] là lượt của người điền i
  assert public.fund_free_points(v_s) = 1, format('Chuẩn bị: S có 4 lượt chờ thì quỹ trống 1, đang %s', public.fund_free_points(v_s));

  -- G1. Người đăng từ chối: xu của lượt vẫn khóa trong quỹ, hạn khiếu nại = lúc từ chối + 48 giờ
  perform set_config('request.jwt.claims', json_build_object('sub', v_p, 'role', 'authenticated')::text, true);
  v_r := public.fn_reject_turns(array[v_t[1], v_t[2], v_t[3], v_t[5]], 'code_not_found', null);
  assert jsonb_array_length(v_r -> 'rejected') = 4, format('G1: phải từ chối 4 lượt: %s', v_r);
  assert (select bool_and(dispute_until = rejected_at + interval '48 hours') from public.turns where id = any (v_t)
          and status = 'rejected'), 'G1: dispute_until phải là rejected_at + 48 giờ';
  assert public.fund_free_points(v_s) = 1, 'G1: từ chối xong xu vẫn khóa, quỹ trống vẫn 1';
  perform set_config('request.jwt.claims', json_build_object('sub', v_p2, 'role', 'authenticated')::text, true);
  perform public.fn_reject_turns(array[v_t[4], v_t[6]], 'code_not_found', null);

  -- G2. Người điền 1 khiếu nại trong 48 giờ: được nhận, lượt sang disputed, có dòng Góp ý, quỹ không đổi
  perform set_config('request.jwt.claims', json_build_object('sub', v_f[1], 'role', 'authenticated')::text, true);
  v_r := public.fn_submit_appeal(v_t[1], 'Em đã điền đủ và giữ nguyên mã lượt');
  assert v_r ->> 'result' = 'opened', format('G2: phải opened: %s', v_r);
  v_d1 := (v_r ->> 'dispute_id')::bigint;
  assert (select status from public.turns where id = v_t[1]) = 'disputed', 'G2: lượt phải sang disputed';
  assert (select status = 'open' and filler_id = v_f[1] and survey_id = v_s from public.disputes where id = v_d1),
    'G2: dòng disputes phải open, đúng người điền và form';
  assert exists (select 1 from public.feedback where user_id = v_f[1] and turn_id = v_t[1] and kind = 'turn' and page = 'appeal'),
    'G2: phải có 1 dòng Góp ý kind turn';
  assert public.fund_free_points(v_s) = 1, 'G2: đang khiếu nại thì xu vẫn khóa';
  v_r := public.fn_my_turns();
  assert (select e ->> 'dispute_status' from jsonb_array_elements(v_r) e where e ->> 'id' = v_t[1]::text) = 'open',
    'G2: trang Lượt đã điền phải thấy khiếu nại đang mở';

  -- G3. Khiếu nại lần hai bị chặn
  begin
    perform public.fn_submit_appeal(v_t[1], 'Lần hai');
    raise exception 'G3: khiếu nại lần hai phải bị chặn';
  exception when sqlstate 'FB022' then null;
  end;

  -- G4. Người khác không khiếu nại hộ; lý do rỗng bị chặn
  perform set_config('request.jwt.claims', json_build_object('sub', v_f[2], 'role', 'authenticated')::text, true);
  begin
    perform public.fn_submit_appeal(v_t[1], 'Khiếu nại hộ');
    raise exception 'G4: người khác khiếu nại phải bị chặn';
  exception when sqlstate 'FB003' then null;
  end;
  begin
    perform public.fn_submit_appeal(v_t[2], '   ');
    raise exception 'G4: lý do rỗng phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  assert (select (e ->> 'appeal_until') is not null from jsonb_array_elements(public.fn_my_turns()) e
          where e ->> 'id' = v_t[2]::text), 'G4: lượt bị từ chối trong 48 giờ phải có appeal_until';

  -- G5. Sau 48 giờ bị chặn; xu của lượt hết khóa, về quỹ
  update public.turns set rejected_at = now() - interval '49 hours', dispute_until = now() - interval '1 hour'
   where id = v_t[5];
  perform set_config('request.jwt.claims', json_build_object('sub', v_f[5], 'role', 'authenticated')::text, true);
  begin
    perform public.fn_submit_appeal(v_t[5], 'Quá hạn');
    raise exception 'G5: quá 48 giờ phải bị chặn';
  exception when sqlstate 'FB017' then null;
  end;
  assert (select (e ->> 'appeal_until') is null from jsonb_array_elements(public.fn_my_turns()) e
          where e ->> 'id' = v_t[5]::text), 'G5: quá 48 giờ thì không còn appeal_until';
  assert public.fund_free_points(v_s) = 2, 'G5: hết hạn khiếu nại thì xu về quỹ (quỹ trống 2)';

  -- G6. Chỉ quản trị quyết định, và không xử lý khiếu nại liên quan đến chính mình
  perform set_config('request.jwt.claims', json_build_object('sub', v_p, 'role', 'authenticated')::text, true);
  begin
    perform public.fn_ops_resolve_appeal(v_d1, true, 'không phải quản trị');
    raise exception 'G6: không phải quản trị phải bị chặn';
  exception when sqlstate 'FB015' then null;
  end;
  update public.profiles set is_admin = true where id in (v_p, v_f[1]);
  begin
    perform public.fn_ops_resolve_appeal(v_d1, true, 'quản trị là người đăng');
    raise exception 'G6: quản trị là người đăng phải bị chặn';
  exception when sqlstate 'FB016' then null;
  end;
  perform set_config('request.jwt.claims', json_build_object('sub', v_f[1], 'role', 'authenticated')::text, true);
  begin
    perform public.fn_ops_resolve_appeal(v_d1, true, 'quản trị là người điền');
    raise exception 'G6: quản trị là người điền phải bị chặn';
  exception when sqlstate 'FB016' then null;
  end;
  update public.profiles set is_admin = false where id in (v_p, v_f[1]);
  perform set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  begin
    perform public.fn_ops_resolve_appeal(v_d1, true, 'ok');
    raise exception 'G6: lý do quá ngắn phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;

  -- G7. Chấp nhận: người điền được cộng xu đúng 1 lần, gọi lại không cộng nữa
  v_r := public.fn_ops_resolve_appeal(v_d1, true, 'Mã có trong bảng phản hồi, người đăng dán thiếu');
  assert v_r ->> 'result' = 'accepted', format('G7: phải accepted: %s', v_r);
  assert (select status = 'accepted' and decided_by = 'ops' and decided_by_user = v_a from public.turns where id = v_t[1]),
    'G7: lượt phải accepted, decided_by ops';
  assert (select status = 'accepted' and decided_by = v_a and decided_at is not null and decision_note is not null
          from public.disputes where id = v_d1), 'G7: khiếu nại phải ghi người quyết định, thời điểm, lý do';
  assert exists (select 1 from public.audit_log where action = 'appeal_accept' and entity_id = v_t[1] and actor_id = v_a),
    'G7: phải ghi audit_log';
  v_r := public.fn_ops_resolve_appeal(v_d1, true, 'Gọi lại lần hai');
  assert v_r ->> 'result' = 'already_decided', format('G7: gọi lại phải already_decided: %s', v_r);
  v_r := public.fn_ops_resolve_appeal(v_d1, false, 'Gọi lại với quyết định khác');
  assert v_r ->> 'result' = 'already_decided', 'G7: đã quyết định thì không đổi được';
  select count(*), coalesce(sum(amount), 0) into v_n, v_before from public.point_transactions
   where user_id = v_f[1] and type = 'earn' and reference_code = 'turn:' || v_t[1]::text;
  assert v_n = 1 and v_before = 1, format('G7: phải có đúng 1 giao dịch earn 1 xu, đang %s giao dịch %s xu', v_n, v_before);
  assert (select status from public.turns where id = v_t[1]) = 'accepted', 'G7: gọi lại không đổi lượt';
  assert public.fund_free_points(v_s) = 2, 'G7: xu của lượt đi từ quỹ sang ví người điền, quỹ trống vẫn 2';

  -- G8. Giữ từ chối (form đang mở): lượt về rejected chốt, xu về quỹ; gọi lại không tác động
  perform set_config('request.jwt.claims', json_build_object('sub', v_f[2], 'role', 'authenticated')::text, true);
  v_d2 := (public.fn_submit_appeal(v_t[2], 'Em đúng đối tượng') ->> 'dispute_id')::bigint;
  perform set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  v_r := public.fn_ops_resolve_appeal(v_d2, false, 'Không có mã của lượt trong bảng phản hồi');
  assert v_r ->> 'result' = 'rejected', format('G8: phải rejected: %s', v_r);
  assert (select status = 'rejected' and dispute_until <= now() from public.turns where id = v_t[2]),
    'G8: lượt phải về rejected, hết hạn khiếu nại';
  assert public.fund_free_points(v_s) = 3, 'G8: giữ từ chối thì xu về quỹ (quỹ trống 3)';
  v_r := public.fn_ops_resolve_appeal(v_d2, false, 'Gọi lại lần hai');
  assert v_r ->> 'result' = 'already_decided' and public.fund_free_points(v_s) = 3, 'G8: gọi lại không tác động';
  perform set_config('request.jwt.claims', json_build_object('sub', v_f[2], 'role', 'authenticated')::text, true);
  begin
    perform public.fn_submit_appeal(v_t[2], 'Khiếu nại lại');
    raise exception 'G8: đã có quyết định thì không khiếu nại lại';
  exception when sqlstate 'FB022' then null;
  end;
  assert not exists (select 1 from public.point_transactions where user_id = v_f[2] and type = 'earn'),
    'G8: người điền bị giữ từ chối không được cộng xu';

  -- G9. Giữ từ chối khi form đã đóng: xu về ví người đăng; gọi lại không hoàn thêm
  perform set_config('request.jwt.claims', json_build_object('sub', v_f[4], 'role', 'authenticated')::text, true);
  v_d4 := (public.fn_submit_appeal(v_t[4], 'Em có gửi form') ->> 'dispute_id')::bigint;
  perform set_config('request.jwt.claims', json_build_object('sub', v_p2, 'role', 'authenticated')::text, true);
  v_r := public.fn_close_survey(v_s2, 'owner_closed');
  assert (v_r ->> 'released')::integer = 1, format('G9: đóng form chỉ hoàn 1 xu trống (2 xu đang khóa): %s', v_r);
  v_before := public.wallet_available(v_p2);
  perform set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  v_r := public.fn_ops_resolve_appeal(v_d4, false, 'Không có mã của lượt trong bảng phản hồi');
  assert public.wallet_available(v_p2) = v_before + 1, 'G9: form đã đóng thì xu về ví người đăng';
  assert public.fund_free_points(v_s2) = 0, 'G9: quỹ form đã đóng không còn xu trống';
  v_r := public.fn_ops_resolve_appeal(v_d4, false, 'Gọi lại lần hai');
  assert public.wallet_available(v_p2) = v_before + 1, 'G9: gọi lại không hoàn thêm';

  -- G10. Form đã đóng, lượt bị từ chối không khiếu nại: hết 48 giờ thì tác vụ định kỳ hoàn xu về ví người đăng
  update public.turns set rejected_at = now() - interval '49 hours', dispute_until = now() - interval '1 hour'
   where id = v_t[6];
  v_r := public.fn_run_deadlines(v_secret);
  assert (v_r ->> 'funds_released')::integer >= 1, format('G10: tác vụ phải hoàn ít nhất 1 form: %s', v_r);
  assert public.wallet_available(v_p2) = v_before + 2, 'G10: xu của lượt hết hạn khiếu nại phải về ví người đăng';
  v_r := public.fn_run_deadlines(v_secret);
  assert public.wallet_available(v_p2) = v_before + 2, 'G10: chạy lại không hoàn thêm';

  -- G11. Tự chấp nhận (A3) đọc bảng disputes: form còn khiếu nại mở thì lượt quá 72 giờ không tự chấp nhận
  perform set_config('request.jwt.claims', json_build_object('sub', v_f[3], 'role', 'authenticated')::text, true);
  v_d3 := (public.fn_submit_appeal(v_t[3], 'Em làm đúng hướng dẫn') ->> 'dispute_id')::bigint;
  perform set_config('request.jwt.claims', '', true);
  insert into public.turns (survey_id, filler_id, code, status, points, started_at, hold_until, submitted_at,
                            submit_source, matched_at)
  values (v_s, v_f[7], 'GGGGG8', 'pending_review', 1, now() - interval '75 hours', now() - interval '74 hours',
          now() - interval '73 hours', 'filler', now() - interval '72 hours');
  perform public.fn_run_deadlines(v_secret);
  assert (select status from public.turns where survey_id = v_s and filler_id = v_f[7]) = 'pending_review',
    'G11: form còn khiếu nại mở thì không tự chấp nhận';
  perform set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  perform public.fn_ops_resolve_appeal(v_d3, false, 'Không có mã của lượt trong bảng phản hồi');
  perform set_config('request.jwt.claims', '', true);
  perform public.fn_run_deadlines(v_secret);
  assert (select status = 'accepted' and decided_by = 'auto_72h' from public.turns where survey_id = v_s and filler_id = v_f[7]),
    'G11: khiếu nại đã có quyết định thì lượt quá 72 giờ được tự chấp nhận';
end;
$$;

rollback;
