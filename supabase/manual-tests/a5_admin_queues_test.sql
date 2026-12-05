-- Kiểm thử Batch A5: hàng chờ của người trực, duyệt form trên web, quyết định lượt mốc 120 giờ.
-- Chạy sau khi đã db push migration a5_admin_queues. Đạt: "Success. No rows returned". Không đạt: báo lỗi kèm mã H1 đến H9.
-- Tự bọc begin/rollback: tài khoản, form, lượt test không được lưu lại.
-- Production có thể đã có dữ liệu thật trong hàng chờ: test chỉ kiểm tra các dòng test tự tạo.
begin;

do $$
declare
  v_dl     timestamptz := least(now() + interval '2 days', public.fn__max_deadline());
  v_a      uuid := gen_random_uuid();   -- quản trị
  v_u      uuid := gen_random_uuid();   -- người dùng thường
  v_p      uuid := gen_random_uuid();   -- người đăng form S (sẽ duyệt)
  v_p0     uuid := gen_random_uuid();   -- người đăng form S0 (chờ lâu hơn, sẽ trả về)
  v_p2     uuid := gen_random_uuid();   -- người đăng form S2 (đang mở, chứa các lượt)
  v_f      uuid[] := array[gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid(),
                           gen_random_uuid(), gen_random_uuid()];
  v_s      uuid;
  v_s0     uuid;
  v_sa     uuid;
  v_s2     uuid;
  v_t      uuid[];
  v_d      bigint;
  v_r      jsonb;
  v_q      jsonb;
  v_ok6    boolean[] := array[true, true, true, true, true, true];
  v_before integer;
  v_n      integer;
  v_fn     text;
  u        uuid;
begin
  foreach u in array array[v_a, v_u, v_p, v_p0, v_p2] || v_f loop
    insert into auth.users (id, email, aud, role) values (u, 'a5-' || u::text || '@fb.local', 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  update public.profiles set is_admin = true, is_team_member = true where id = v_a;
  perform set_config('request.jwt.claims', '', true);

  -- Form chờ duyệt: S0 gửi 5 giờ trước, S gửi 2 giờ trước, SA của chính quản trị. S có câu sàng lọc và câu bẫy.
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule,
                              submitted_at, screening_questions)
  values (v_p, 'pending_review', 'A5 S', 'https://forms.office.com/r/A5S', 4, 3, v_dl, true, now() - interval '2 hours',
          '[{"id": "q1", "text": "Bạn đang đi làm thêm?", "pass_answer": true}]'::jsonb)
  returning id into v_s;
  insert into public.survey_traps (survey_id, traps)
  values (v_s, '[{"entry": "123456", "title": "Chọn Rất đồng ý", "kind": "one", "answers": ["Rất đồng ý"]}]'::jsonb);
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule, submitted_at)
  values (v_p0, 'pending_review', 'A5 S0', 'https://forms.office.com/r/A5S0', 8, 2, v_dl, true, now() - interval '5 hours')
  returning id into v_s0;
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule, submitted_at)
  values (v_a, 'pending_review', 'A5 SA', 'https://forms.office.com/r/A5SA', 4, 2, v_dl, true, now() - interval '1 hour')
  returning id into v_sa;

  -- S2 đang mở, 6 lượt × 1 xu, chứa các lượt cho hàng chờ b, c, d, e
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule)
  values (v_p2, 'pending_review', 'A5 S2', 'https://forms.office.com/r/A5S2', 4, 6, v_dl, true) returning id into v_s2;
  perform public.hold_to_fund(v_s2, 6, 'survey:' || v_s2::text || ':open');
  update public.surveys set status = 'open', approved_minutes = 4, share_slug = 'A5' || substr(id::text, 1, 8), opened_at = now()
   where id = v_s2;
  -- người điền 1: có cờ tốc độ, 80 giờ (hàng b); 2: chưa khớp mã, không cờ, 80 giờ (hàng c);
  -- 3: chưa khớp mã, 10 giờ (chưa vào hàng nào); 4, 5: ops_review (hàng d); 6: bị từ chối rồi khiếu nại (hàng e)
  insert into public.turns (survey_id, filler_id, code, status, points, started_at, hold_until, submitted_at,
                            submit_source, matched_at, flag_speed, ops_reasons)
  values (v_s2, v_f[1], 'HHHHH2', 'pending_review', 1, now() - interval '82 hours', now() - interval '81 hours', now() - interval '80 hours', 'filler', now() - interval '79 hours', true, '{}'),
         (v_s2, v_f[2], 'HHHHH3', 'pending_review', 1, now() - interval '82 hours', now() - interval '81 hours', now() - interval '80 hours', 'filler', null, false, '{}'),
         (v_s2, v_f[3], 'HHHHH4', 'pending_review', 1, now() - interval '12 hours', now() - interval '11 hours', now() - interval '10 hours', 'filler', null, false, '{}'),
         (v_s2, v_f[4], 'HHHHH5', 'ops_review', 1, now() - interval '125 hours', now() - interval '124 hours', now() - interval '122 hours', 'filler', null, false, '{unmatched}'),
         (v_s2, v_f[5], 'HHHHH6', 'ops_review', 1, now() - interval '125 hours', now() - interval '124 hours', now() - interval '121 hours', 'filler', null, false, '{unmatched}'),
         (v_s2, v_f[6], 'HHHHH7', 'pending_review', 1, now() - interval '3 hours', now() - interval '2 hours', now() - interval '1 hour', 'filler', null, false, '{}');
  v_t := array(select id from public.turns where survey_id = v_s2 order by code);   -- v_t[i] là lượt của người điền i
  perform set_config('request.jwt.claims', json_build_object('sub', v_p2, 'role', 'authenticated')::text, true);
  perform public.fn_reject_turns(array[v_t[6]], 'code_not_found', null);
  perform set_config('request.jwt.claims', json_build_object('sub', v_f[6], 'role', 'authenticated')::text, true);
  v_d := (public.fn_submit_appeal(v_t[6], 'Em có điền đủ') ->> 'dispute_id')::bigint;

  -- H1. Người không phải quản trị (đã đăng nhập hoặc chưa) gọi bất kỳ hàm nào cũng bị chặn
  foreach u in array array[v_u, null::uuid] loop
    perform set_config('request.jwt.claims',
      case when u is null then '' else json_build_object('sub', u, 'role', 'authenticated')::text end, true);
    foreach v_fn in array array[
      'select public.fn_admin_queue_surveys()', 'select public.fn_admin_queue_flagged()',
      'select public.fn_admin_queue_unmatched()', 'select public.fn_admin_queue_ops()',
      'select public.fn_admin_queue_disputes()',
      format('select public.fn_admin_review_survey(%L, ''approve'', 4, null, %L)', v_s, v_ok6),
      format('select public.fn_ops_decide_turn(%L, true, ''không phải quản trị'')', v_t[4])] loop
      begin
        execute v_fn;
        raise exception 'H1: % gọi được %', coalesce(u::text, 'khách'), v_fn;
      exception when sqlstate 'FB015' then null;
      end;
    end loop;
  end loop;
  assert not has_function_privilege('anon', 'public.fn_admin_queue_surveys()', 'execute')
     and not has_function_privilege('anon', 'public.fn_ops_decide_turn(uuid, boolean, text)', 'execute'),
    'H1: anon không được cấp quyền gọi';
  assert not has_function_privilege('authenticated', 'public.fn__admin_turn_row(uuid, uuid)', 'execute'),
    'H1: fn__admin_turn_row là nội bộ';

  -- H2. Hàng chờ a: S0 (chờ lâu hơn) đứng trước S; đủ thông tin cho checklist; SA đánh dấu is_self
  perform set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  v_q := public.fn_admin_queue_surveys();
  assert (select min(o) from jsonb_array_elements(v_q) with ordinality e(x, o) where x ->> 'id' = v_s0::text)
       < (select min(o) from jsonb_array_elements(v_q) with ordinality e(x, o) where x ->> 'id' = v_s::text),
    'H2: form chờ lâu hơn phải đứng trước';
  select x into v_r from jsonb_array_elements(v_q) x where x ->> 'id' = v_s::text;
  assert v_r ->> 'title' = 'A5 S' and v_r ->> 'form_url' = 'https://forms.office.com/r/A5S' and v_r ->> 'fill_mode' = 'link'
     and (v_r ->> 'declared_minutes')::int = 4 and (v_r ->> 'turns_needed')::int = 3
     and v_r ->> 'poster_email' = 'a5-' || v_p::text || '@fb.local'
     and jsonb_array_length(v_r -> 'screening_questions') = 1 and jsonb_array_length(v_r -> 'traps') = 1
     and (v_r ->> 'waited_minutes')::int between 119 and 121 and v_r ? 'deadline' and v_r ? 'target_criteria'
     and not (v_r ->> 'is_self')::boolean,
    format('H2: dữ liệu form S sai: %s', v_r);
  assert (select (x ->> 'is_self')::boolean from jsonb_array_elements(v_q) x where x ->> 'id' = v_sa::text),
    'H2: form của chính quản trị phải is_self';

  -- H3. Tự duyệt bị chặn; duyệt thiếu ô checklist bị chặn; trả về không lý do bị chặn
  begin
    perform public.fn_admin_review_survey(v_sa, 'approve', 4, null, v_ok6);
    raise exception 'H3: tự duyệt form của mình phải bị chặn';
  exception when sqlstate 'FB016' then null;
  end;
  begin
    perform public.fn_admin_review_survey(v_s, 'approve', 4, null, array[true, true, true, true, true, false]);
    raise exception 'H3: thiếu 1 ô checklist phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_admin_review_survey(v_s, 'approve', 4, null, array[true, true, true]);
    raise exception 'H3: checklist không đủ 6 ô phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_admin_review_survey(v_s0, 'return', null, '  ', v_ok6);
    raise exception 'H3: trả về không lý do phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_admin_review_survey(v_s0, 'reject', null, 'ok', v_ok6);
    raise exception 'H3: từ chối lý do quá ngắn phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  assert (select status from public.surveys where id = v_sa) = 'pending_review', 'H3: form tự duyệt phải giữ nguyên';

  -- H4. Duyệt S (t = 4 phút → 1 xu/lượt, 3 lượt): ví người đăng giảm đúng 3 xu, form mở và hiện trong danh sách
  v_before := public.wallet_available(v_p);
  v_r := public.fn_admin_review_survey(v_s, 'approve', 4, 'chạy thử 4 phút', v_ok6);
  assert v_r ->> 'result' = 'open', format('H4: phải open: %s', v_r);
  assert public.wallet_available(v_p) = v_before - 3, format('H4: ví người đăng phải giảm 3 xu (trước %s, sau %s)',
    v_before, public.wallet_available(v_p));
  assert public.fund_free_points(v_s) = 3, 'H4: quỹ form phải có 3 xu';
  assert (select status = 'open' and approved_minutes = 4 and points_per_turn = 1 and reviewed_by = v_a
            and review_note like 'Checklist duyệt: đạt đủ 6/6 bước.%'
          from public.surveys where id = v_s), 'H4: form phải open, ghi người duyệt và checklist vào review_note';
  assert exists (select 1 from public.audit_log where action = 'admin_review_survey' and entity_id = v_s and actor_id = v_a
                 and details -> 'checklist' = to_jsonb(v_ok6)), 'H4: phải ghi audit_log kèm checklist';
  assert not exists (select 1 from jsonb_array_elements(public.fn_admin_queue_surveys()) x where x ->> 'id' = v_s::text),
    'H4: form đã duyệt phải rời hàng chờ';
  perform set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  assert exists (select 1 from jsonb_array_elements(public.fn_list_surveys_for_me()) e where e ->> 'id' = v_s::text),
    'H4: form đã duyệt phải hiện trong danh sách của người điền';

  -- H5. Trả về S0 kèm lý do: review_note ghi lý do và các bước chưa đạt
  perform set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  v_r := public.fn_admin_review_survey(v_s0, 'return', null, 'Form bắt đăng nhập Google',
                                       array[false, true, true, true, true, true]);
  assert v_r ->> 'result' = 'returned', format('H5: phải returned: %s', v_r);
  assert (select review_note like 'Form bắt đăng nhập Google · Checklist chưa đạt: (1) link mở được%'
          from public.surveys where id = v_s0), 'H5: review_note phải có lý do và bước chưa đạt';

  -- H6. Hàng chờ b và c: lượt có cờ quá 72 giờ ở b, lượt chưa khớp không cờ quá 72 giờ ở c, lượt 10 giờ không ở đâu
  v_q := public.fn_admin_queue_flagged();
  assert exists (select 1 from jsonb_array_elements(v_q) x where x ->> 'turn_id' = v_t[1]::text
                 and x -> 'flags' = '["speed"]'::jsonb and (x ->> 'waited_hours')::int = 80
                 and x ->> 'filler_email' = 'a5-' || v_f[1]::text || '@fb.local'), format('H6: hàng b thiếu lượt có cờ: %s', v_q);
  assert not exists (select 1 from jsonb_array_elements(v_q) x where x ->> 'turn_id' in (v_t[2]::text, v_t[3]::text)),
    'H6: hàng b chỉ có lượt có cờ quá 72 giờ';
  v_q := public.fn_admin_queue_unmatched();
  assert exists (select 1 from jsonb_array_elements(v_q) x where x ->> 'turn_id' = v_t[2]::text
                 and x ->> 'matched_at' is null and not (x ->> 'poster_pasted_since')::boolean),
    format('H6: hàng c thiếu lượt chưa khớp: %s', v_q);
  assert not exists (select 1 from jsonb_array_elements(v_q) x where x ->> 'turn_id' in (v_t[1]::text, v_t[3]::text)),
    'H6: hàng c không có lượt có cờ và lượt chưa quá 72 giờ';

  -- H7. Hàng chờ e: khiếu nại đang mở có trong hàng; quyết định bằng fn_ops_resolve_appeal thì rời hàng
  --     (làm trước hàng d: form còn khiếu nại mở thì gợi ý của hàng d là "theo nhật ký")
  v_q := public.fn_admin_queue_disputes();
  assert exists (select 1 from jsonb_array_elements(v_q) x where (x ->> 'id')::bigint = v_d and x ->> 'code' = 'HHHHH7'
                 and x ->> 'message' = 'Em có điền đủ'), format('H7: hàng e thiếu khiếu nại: %s', v_q);
  perform public.fn_ops_resolve_appeal(v_d, false, 'Không có mã của lượt trong bảng phản hồi');
  assert not exists (select 1 from jsonb_array_elements(public.fn_admin_queue_disputes()) x where (x ->> 'id')::bigint = v_d),
    'H7: khiếu nại đã quyết định phải rời hàng chờ';
  -- H8. Hàng chờ d: 2 lượt ops_review, chờ lâu hơn đứng trước, có gợi ý. Người đăng dán mã sau T0 thì gợi ý từ chối.
  update public.surveys set last_paste_at = now() - interval '100 hours' where id = v_s2;
  v_q := public.fn_admin_queue_ops();
  assert (select min(o) from jsonb_array_elements(v_q) with ordinality e(x, o) where x ->> 'turn_id' = v_t[4]::text)
       < (select min(o) from jsonb_array_elements(v_q) with ordinality e(x, o) where x ->> 'turn_id' = v_t[5]::text),
    'H8: lượt chờ lâu hơn phải đứng trước';
  assert (select x ->> 'suggest' = 'reject' and x -> 'ops_reasons' = '["unmatched"]'::jsonb
          from jsonb_array_elements(v_q) x where x ->> 'turn_id' = v_t[4]::text), format('H8: gợi ý sai: %s', v_q);

  -- H9. Quyết định lượt mốc 120 giờ: chấp nhận cộng xu 1 lần; từ chối theo lý do 1; không xử lý lượt của mình
  update public.profiles set is_admin = true where id = v_f[4];
  perform set_config('request.jwt.claims', json_build_object('sub', v_f[4], 'role', 'authenticated')::text, true);
  begin
    perform public.fn_ops_decide_turn(v_t[4], true, 'lượt của chính mình');
    raise exception 'H9: quản trị là người điền phải bị chặn';
  exception when sqlstate 'FB016' then null;
  end;
  update public.profiles set is_admin = false where id = v_f[4];
  perform set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  begin
    perform public.fn_ops_decide_turn(v_t[4], true, 'ok');
    raise exception 'H9: lý do quá ngắn phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  v_r := public.fn_ops_decide_turn(v_t[4], true, 'Người đăng chưa dán mã dù đã được nhắc');
  assert v_r ->> 'result' = 'accepted', format('H9: phải accepted: %s', v_r);
  assert (select status = 'accepted' and decided_by = 'ops' and decided_by_user = v_a from public.turns where id = v_t[4]),
    'H9: lượt phải accepted, decided_by ops';
  v_r := public.fn_ops_decide_turn(v_t[4], true, 'Gọi lại lần hai');
  assert v_r ->> 'result' = 'already_decided', 'H9: gọi lại phải already_decided';
  select count(*) into v_n from public.point_transactions
   where user_id = v_f[4] and type = 'earn' and reference_code = 'turn:' || v_t[4]::text;
  assert v_n = 1, format('H9: phải có đúng 1 giao dịch earn, đang %s', v_n);
  assert exists (select 1 from public.audit_log where action = 'ops_accept_turn' and entity_id = v_t[4] and actor_id = v_a
                 and reason is not null), 'H9: phải ghi audit_log kèm lý do';

  v_before := public.fund_free_points(v_s2);
  v_r := public.fn_ops_decide_turn(v_t[5], false, 'Người đăng đã dán mã, không có mã của lượt');
  assert v_r ->> 'result' = 'rejected', format('H9: phải rejected: %s', v_r);
  assert (select status = 'rejected' and reject_reason = 'code_not_found' and decided_by = 'ops'
            and dispute_until > now() + interval '47 hours' from public.turns where id = v_t[5]),
    'H9: từ chối theo lý do 1, mở 48 giờ khiếu nại';
  assert public.fund_free_points(v_s2) = v_before, 'H9: từ chối xong xu vẫn khóa trong hạn khiếu nại';
  assert not exists (select 1 from jsonb_array_elements(public.fn_admin_queue_ops()) x
                     where x ->> 'turn_id' in (v_t[4]::text, v_t[5]::text)), 'H9: lượt đã quyết định phải rời hàng chờ';
  begin
    perform public.fn_ops_decide_turn(v_t[2], true, 'lượt chưa tới mốc 120 giờ');
    raise exception 'H9: lượt chưa ở ops_review phải bị chặn';
  exception when sqlstate 'FB002' then null;
  end;

end;
$$;

rollback;
