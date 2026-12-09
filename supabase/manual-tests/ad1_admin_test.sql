-- Kiểm thử Batch AD1: thông báo form chờ duyệt cho người quản trị, danh sách mọi form, số form chờ duyệt.
-- Chạy sau khi đã chạy migration ad1_admin_notify_all_forms. Đạt: "Success. No rows returned".
-- Không đạt: SQL Editor báo lỗi kèm mã T1 đến T8.
-- Tự bọc begin/rollback: tài khoản, form, thông báo test không được lưu lại.
-- Chỉ đếm thông báo của tài khoản test (người quản trị thật cũng nhận thông báo về form test trong giao dịch này,
-- nhưng rollback nên không lưu gì).
begin;

do $$
declare
  v_dl     timestamptz := least(now() + interval '2 days', public.fn__max_deadline());
  v_ok6    boolean[] := array[true, true, true, true, true, true];
  v_a1     uuid := gen_random_uuid();   -- quản trị 1
  v_a2     uuid := gen_random_uuid();   -- quản trị 2
  v_p      uuid := gen_random_uuid();   -- người đăng thường
  v_p2     uuid := gen_random_uuid();   -- người đăng thường thứ hai (form lệch trường của quản trị)
  v_s      uuid;
  v_s4     uuid;
  v_s6     uuid;
  v_base1  integer;
  v_r      jsonb;
  v_row    jsonb;
  v_n      integer;
  v_kind   text;
  u        uuid;
begin
  foreach u in array array[v_a1, v_a2, v_p, v_p2] loop
    insert into auth.users (id, email, aud, role) values (u, 'ad1-' || u::text || '@fb.local', 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  update public.profiles set is_admin = true, is_team_member = true where id in (v_a1, v_a2);
  perform set_config('request.jwt.claims', '', true);

  -- Số form chờ duyệt có sẵn (dữ liệu thật) mà quản trị 1 không phải người đăng, để T8 so phần tăng thêm
  select count(*) into v_base1 from public.surveys where status = 'pending_review' and poster_id <> v_a1;

  -- T1. Form của người đăng thường chuyển sang chờ duyệt: mỗi quản trị đúng 1 thông báo, người đăng 0
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule)
  values (v_p, 'draft', 'AD1 S', 'https://forms.office.com/r/AD1S', 4, 3, v_dl, true)
  returning id into v_s;
  assert (select count(*) from public.notifications where user_id in (v_a1, v_a2, v_p)) = 0,
    'T1: form nháp không được tạo thông báo';
  update public.surveys set status = 'pending_review', submitted_at = now() where id = v_s;
  assert (select count(*) from public.notifications where user_id = v_a1 and kind = 'admin_survey_pending'
          and link = '/admin' and title = 'Form mới chờ duyệt'
          and dedupe_key like 'admin:survey:' || v_s || ':pending:' || v_a1 || ':%'
          and body like '"AD1 S" của ad1-' || v_p || '@fb.local gửi duyệt lúc %. Cam kết duyệt trong 12 giờ (08:00–22:00).') = 1,
    'T1: quản trị 1 phải có đúng 1 thông báo đúng chữ, đúng link';
  assert (select count(*) from public.notifications where user_id = v_a2 and kind = 'admin_survey_pending') = 1,
    'T1: quản trị 2 phải có đúng 1 thông báo';
  assert (select count(*) from public.notifications where user_id = v_p) = 0,
    'T1: người đăng không nhận thông báo admin_survey_pending';

  -- T2. Update lặp lại không tạo thêm: đổi cột khác, đặt lại cùng trạng thái, và chạy lại cùng sự kiện (cùng submitted_at)
  update public.surveys set title = 'AD1 S' where id = v_s;
  update public.surveys set status = 'pending_review' where id = v_s;
  update public.surveys set status = 'draft' where id = v_s;
  update public.surveys set status = 'pending_review' where id = v_s;
  assert (select count(*) from public.notifications where user_id in (v_a1, v_a2) and kind = 'admin_survey_pending') = 2,
    'T2: update lặp hoặc chạy lại cùng sự kiện không được tạo thông báo trùng';

  -- T3. Bị trả về rồi gửi lại (submitted_at mới): mỗi quản trị thêm đúng 1 thông báo
  update public.surveys set status = 'returned', review_note = 'AD1 trả về' where id = v_s;
  assert (select count(*) from public.notifications where user_id in (v_a1, v_a2) and kind = 'admin_survey_pending') = 2,
    'T3: trả về không tạo thông báo cho quản trị';
  update public.surveys set status = 'pending_review', submitted_at = now() + interval '1 minute' where id = v_s;
  assert (select count(*) from public.notifications where user_id = v_a1 and kind = 'admin_survey_pending') = 2
     and (select count(*) from public.notifications where user_id = v_a2 and kind = 'admin_survey_pending') = 2,
    'T3: gửi lại sau khi bị trả về thì mỗi quản trị thêm 1 thông báo';

  -- T4. Quản trị tự đăng form (tạo thẳng ở trạng thái chờ duyệt, nhánh INSERT): quản trị đó 0, quản trị kia 1.
  --     Form test có tiền tố [Form test].
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule, submitted_at, is_test)
  values (v_a1, 'pending_review', 'AD1 S4', 'https://forms.office.com/r/AD1S4', 4, 3, v_dl, true, now(), true)
  returning id into v_s4;
  assert (select count(*) from public.notifications where user_id = v_a1 and dedupe_key like 'admin:survey:' || v_s4 || ':%') = 0,
    'T4: quản trị không nhận thông báo về form của chính mình';
  assert (select count(*) from public.notifications where user_id = v_a2 and dedupe_key like 'admin:survey:' || v_s4 || ':%'
          and body like '[Form test] "AD1 S4"%') = 1,
    'T4: quản trị kia nhận đúng 1 thông báo, có tiền tố [Form test]';

  -- T5. Người thường gọi 2 hàm mới: FB015. Anon không có quyền.
  perform set_config('request.jwt.claims', json_build_object('sub', v_p, 'role', 'authenticated')::text, true);
  begin
    perform public.fn_admin_list_surveys();
    raise exception 'T5: fn_admin_list_surveys phải FB015';
  exception when sqlstate 'FB015' then null;
  end;
  begin
    perform public.fn_admin_pending_count();
    raise exception 'T5: fn_admin_pending_count phải FB015';
  exception when sqlstate 'FB015' then null;
  end;
  assert not has_function_privilege('anon', 'public.fn_admin_list_surveys()', 'execute')
     and not has_function_privilege('anon', 'public.fn_admin_pending_count()', 'execute'),
    'T5: anon không gọi được 2 hàm mới';
  assert not has_function_privilege('authenticated', 'public.tg_notify_admin_survey_pending()', 'execute'),
    'T5: không ai gọi trực tiếp hàm trigger';

  -- T6. Form đang mở tuyển trường UEL (quản trị học UEH): có trong fn_admin_list_surveys với mismatch chứa school,
  --     không có trong fn_list_surveys_for_me của quản trị
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule,
                              submitted_at, target_criteria)
  values (v_p2, 'pending_review', 'AD1 S6', 'https://forms.office.com/r/AD1S6', 4, 3, v_dl, true, now(), '{"schools": ["UEL"]}')
  returning id into v_s6;
  perform set_config('request.jwt.claims', json_build_object('sub', v_a2, 'role', 'authenticated')::text, true);
  v_r := public.fn_admin_review_survey(v_s6, 'approve', 4, null, v_ok6);
  assert v_r ->> 'result' = 'open', format('T6: S6 phải được duyệt: %s', v_r);
  perform set_config('request.jwt.claims', json_build_object('sub', v_a1, 'role', 'authenticated')::text, true);
  v_r := public.fn_admin_list_surveys();
  select e into v_row from jsonb_array_elements(v_r) e where e ->> 'id' = v_s6::text;
  assert v_row is not null, 'T6: S6 phải có trong fn_admin_list_surveys';
  assert v_row ->> 'status' = 'open' and (v_row -> 'mismatch') ? 'school' and not (v_row -> 'mismatch') ? 'year'
     and not (v_row -> 'mismatch') ? 'no_slot' and not (v_row ->> 'is_self')::boolean,
    format('T6: S6 phải mở, mismatch có school, không có year và no_slot: %s', v_row);
  assert v_row ->> 'poster_email' = 'ad1-' || v_p2 || '@fb.local' and (v_row ->> 'accepted')::integer = 0
     and (v_row ->> 'fund_free')::integer >= 3 and v_row ? 'boost_left' and v_row ? 'share_slug',
    format('T6: dòng S6 thiếu trường: %s', v_row);
  assert not exists (select 1 from jsonb_array_elements(public.fn_list_surveys_for_me()) e where e ->> 'id' = v_s6::text),
    'T6: S6 không được có trong Khám phá của quản trị';
  -- Form của chính quản trị: is_self = true. Form nháp không có trong danh sách.
  assert (select (e ->> 'is_self')::boolean from jsonb_array_elements(v_r) e where e ->> 'id' = v_s4::text),
    'T6: form của chính quản trị phải có is_self = true';
  update public.surveys set status = 'draft' where id = v_s;
  assert not exists (select 1 from jsonb_array_elements(public.fn_admin_list_surveys()) e where e ->> 'id' = v_s::text),
    'T6: form nháp không có trong danh sách';
  update public.surveys set status = 'pending_review' where id = v_s;
  -- Thứ tự: form chờ duyệt đứng trước form đang mở
  v_r := public.fn_admin_list_surveys();
  assert (select min(o) filter (where e ->> 'status' = 'open') > max(o) filter (where e ->> 'status' = 'pending_review')
          from jsonb_array_elements(v_r) with ordinality as t(e, o)),
    'T6: form chờ duyệt phải đứng trước form đang mở';
  assert jsonb_array_length(v_r) <= 300, 'T6: tối đa 300 dòng';

  -- T7. Đủ 10 loại thông báo chèn được qua fn__notify (9 loại cũ của A7 và admin_survey_pending)
  perform set_config('request.jwt.claims', '', true);
  foreach v_kind in array array['survey_approved', 'survey_returned', 'survey_rejected', 'survey_paused',
                                'turns_pending', 'reconcile_reminder', 'turn_accepted', 'turn_rejected',
                                'appeal_result', 'admin_survey_pending'] loop
    assert public.fn__notify(v_p2, v_kind, 'AD1 ' || v_kind, '', '/turns', 'ad1-test:' || v_p2 || ':' || v_kind),
      format('T7: không chèn được loại %s', v_kind);
  end loop;
  assert (select count(*) from public.notifications where user_id = v_p2 and dedupe_key like 'ad1-test:%') = 10,
    'T7: phải có đủ 10 dòng';
  begin
    perform public.fn__notify(v_p2, 'khong_co_loai_nay', 'x', '', null, 'ad1-test:bad');
    raise exception 'T7: loại lạ phải bị ràng buộc chặn';
  exception when check_violation then null;
  end;

  -- T8. fn_admin_pending_count: quản trị 1 thấy S (của người đăng thường), không tính S4 (của chính mình);
  --     quản trị 2 thấy cả S và S4
  perform set_config('request.jwt.claims', json_build_object('sub', v_a1, 'role', 'authenticated')::text, true);
  v_n := public.fn_admin_pending_count();
  assert v_n = v_base1 + 1, format('T8: quản trị 1 phải thấy %s form chờ duyệt, đang %s', v_base1 + 1, v_n);
  perform set_config('request.jwt.claims', json_build_object('sub', v_a2, 'role', 'authenticated')::text, true);
  assert public.fn_admin_pending_count()
         = (select count(*) from public.surveys where status = 'pending_review' and poster_id <> v_a2),
    'T8: quản trị 2 đếm sai';
  assert (select count(*) from public.surveys where id in (v_s, v_s4) and status = 'pending_review') = 2,
    'T8: chuẩn bị sai';
  perform set_config('request.jwt.claims', '', true);
end;
$$;

rollback;
