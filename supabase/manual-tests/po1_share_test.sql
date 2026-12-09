-- Kiểm thử Batch PO1: chữ thông báo "Form đã được duyệt" dẫn tới thẻ chia sẻ; 3 thông báo còn lại giữ nguyên chữ A7.
-- Chạy sau khi đã chạy migration po1_share_notify_text. Đạt: "Success. No rows returned".
-- Không đạt: SQL Editor báo lỗi kèm mã P1 đến P4. Tự bọc begin/rollback: không lưu dữ liệu test.
begin;

do $$
declare
  v_dl   timestamptz := least(now() + interval '2 days', public.fn__max_deadline());
  v_ok6  boolean[] := array[true, true, true, true, true, true];
  v_a    uuid := gen_random_uuid();   -- quản trị
  v_p    uuid := gen_random_uuid();   -- người đăng form S (được duyệt, rồi tạm dừng)
  v_p2   uuid := gen_random_uuid();   -- người đăng form S2 (bị trả về)
  v_p3   uuid := gen_random_uuid();   -- người đăng form S3 (bị từ chối)
  v_s    uuid;
  v_s2   uuid;
  v_s3   uuid;
  v_r    jsonb;
  u      uuid;
begin
  foreach u in array array[v_a, v_p, v_p2, v_p3] loop
    insert into auth.users (id, email, aud, role) values (u, 'po1-' || u::text || '@fb.local', 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  update public.profiles set is_admin = true, is_team_member = true where id = v_a;
  perform set_config('request.jwt.claims', '', true);

  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule, submitted_at)
  values (v_p, 'pending_review', 'PO1 S', 'https://forms.office.com/r/PO1S', 4, 3, v_dl, true, now())
  returning id into v_s;
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule, submitted_at)
  values (v_p2, 'pending_review', 'PO1 S2', 'https://forms.office.com/r/PO1S2', 4, 2, v_dl, true, now())
  returning id into v_s2;
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule, submitted_at)
  values (v_p3, 'pending_review', 'PO1 S3', 'https://forms.office.com/r/PO1S3', 4, 2, v_dl, true, now())
  returning id into v_s3;

  -- P1. Duyệt form: thông báo survey_approved có chữ mới, link tới trang form (nơi có thẻ chia sẻ)
  perform set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  v_r := public.fn_admin_review_survey(v_s, 'approve', 4, null, v_ok6);
  assert v_r ->> 'result' = 'open', format('P1: S phải được duyệt: %s', v_r);
  assert (select count(*) from public.notifications
          where user_id = v_p and kind = 'survey_approved'
            and title = 'Form đã được duyệt'
            and body = '"PO1 S" đang mở. Bấm vào đây để lấy link chia sẻ cho bạn bè.'
            and body like '%link chia sẻ%'
            and link = '/poster/surveys/' || v_s
            and dedupe_key = 'survey:' || v_s || ':approved') = 1,
    'P1: thông báo duyệt phải có đúng chữ mới, link /poster/surveys/<id>';

  -- P2. Trả về: giữ nguyên chữ A7 (review_note do fn_admin_review_survey ghép thêm phần checklist)
  perform public.fn_admin_review_survey(v_s2, 'return', null, 'Form bắt đăng nhập Google', array[false, true, true, true, true, true]);
  assert (select count(*) from public.notifications
          where user_id = v_p2 and kind = 'survey_returned'
            and title = 'Form bị trả về, cần sửa'
            and body = format('"PO1 S2". Lý do: %s', (select review_note from public.surveys where id = v_s2))
            and body like '%Form bắt đăng nhập Google%'
            and link = '/poster/surveys/' || v_s2) = 1,
    'P2: thông báo trả về phải giữ nguyên chữ A7';

  -- P3. Từ chối: giữ nguyên chữ A7
  perform public.fn_admin_review_survey(v_s3, 'reject', null, 'Chủ đề hỏi thông tin nhạy cảm', v_ok6);
  assert (select count(*) from public.notifications
          where user_id = v_p3 and kind = 'survey_rejected'
            and title = 'Form bị từ chối'
            and body = format('"PO1 S3". Lý do: %s', (select review_note from public.surveys where id = v_s3))
            and body like '%Chủ đề hỏi thông tin nhạy cảm%'
            and link = '/poster/surveys/' || v_s3
            and dedupe_key = 'survey:' || v_s3 || ':rejected') = 1,
    'P3: thông báo từ chối phải giữ nguyên chữ A7';

  -- P4. Tạm dừng vì chưa đối soát quá 48 giờ: giữ nguyên chữ A7
  perform set_config('request.jwt.claims', '', true);
  update public.surveys set status = 'paused', paused_reason = 'unreconciled_48h' where id = v_s;
  assert (select count(*) from public.notifications
          where user_id = v_p and kind = 'survey_paused'
            and title = 'Form tạm dừng vì chưa đối soát'
            and body = format('"PO1 S" có lượt chờ quá %s giờ mà bạn chưa dán mã. Dán mã từ bảng phản hồi để form mở lại.',
                              public.fn__config('pause_hours'))
            and link = '/poster/surveys/' || v_s || '/reconcile') = 1,
    'P4: thông báo tạm dừng phải giữ nguyên chữ A7';

  -- Trigger vẫn gắn đúng chỗ, client không gọi trực tiếp hàm trigger
  assert exists (select 1 from pg_trigger where tgname = 'surveys_notify' and tgrelid = 'public.surveys'::regclass),
    'P4: trigger surveys_notify phải còn';
  assert not has_function_privilege('authenticated', 'public.tg_notify_survey()', 'execute')
     and not has_function_privilege('anon', 'public.tg_notify_survey()', 'execute'),
    'P4: client không gọi được tg_notify_survey';
end;
$$;

rollback;
