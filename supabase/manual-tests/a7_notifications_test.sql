-- Kiểm thử Batch A7: mục Thông báo trên web.
-- Chạy sau khi đã db push migration a7_notifications. Đạt: "Success. No rows returned". Không đạt: báo lỗi kèm mã N1 đến N9.
-- Tự bọc begin/rollback: tài khoản, form, lượt, thông báo test không được lưu lại.
-- N4, N5 gọi fn_run_deadlines: tác vụ chạy trên cả dữ liệu thật trong giao dịch này nhưng rollback nên không lưu gì.
-- Chỉ kiểm thông báo của tài khoản test (không đếm toàn bảng).
begin;

do $$
declare
  v_secret text;
  v_dl     timestamptz := least(now() + interval '2 days', public.fn__max_deadline());
  v_ok6    boolean[] := array[true, true, true, true, true, true];
  v_a      uuid := gen_random_uuid();   -- quản trị
  v_p      uuid := gen_random_uuid();   -- người đăng form S (được duyệt, có lượt)
  v_p2     uuid := gen_random_uuid();   -- người đăng form S2 (bị trả về)
  v_p3     uuid := gen_random_uuid();   -- người đăng form S3 (bị từ chối)
  v_f      uuid[] := array[gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid()];
  v_s      uuid;
  v_s2     uuid;
  v_s3     uuid;
  v_t      uuid[];
  v_d      bigint;
  v_id     bigint;
  v_r      jsonb;
  v_n      integer;
  v_txt    text;
  u        uuid;
begin
  select value into v_secret from public.app_secrets where name = 'plugin';
  assert v_secret is not null, 'Chuẩn bị: thiếu app_secrets.plugin';
  assert (select value from public.app_config where key = 'pause_hours') = 48, 'Chuẩn bị: pause_hours phải là 48';

  foreach u in array array[v_a, v_p, v_p2, v_p3] || v_f loop
    insert into auth.users (id, email, aud, role) values (u, 'a7-' || u::text || '@fb.local', 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  update public.profiles set is_admin = true, is_team_member = true where id = v_a;
  perform set_config('request.jwt.claims', '', true);

  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule, submitted_at)
  values (v_p, 'pending_review', 'A7 S', 'https://forms.office.com/r/A7S', 4, 6, v_dl, true, now() - interval '1 hour')
  returning id into v_s;
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule, submitted_at)
  values (v_p2, 'pending_review', 'A7 S2', 'https://forms.office.com/r/A7S2', 4, 2, v_dl, true, now() - interval '1 hour')
  returning id into v_s2;
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule, submitted_at)
  values (v_p3, 'pending_review', 'A7 S3', 'https://forms.office.com/r/A7S3', 4, 2, v_dl, true, now() - interval '1 hour')
  returning id into v_s3;

  -- N1. Client không ghi trực tiếp bảng notifications và không gọi được fn__notify
  assert has_table_privilege('authenticated', 'public.notifications', 'select'), 'N1: authenticated phải đọc được (qua RLS)';
  assert not has_table_privilege('authenticated', 'public.notifications', 'insert')
     and not has_table_privilege('authenticated', 'public.notifications', 'update')
     and not has_table_privilege('authenticated', 'public.notifications', 'delete')
     and not has_table_privilege('anon', 'public.notifications', 'select')
     and not has_table_privilege('anon', 'public.notifications', 'insert'), 'N1: client không được ghi notifications';
  assert not has_function_privilege('authenticated', 'public.fn__notify(uuid, text, text, text, text, text)', 'execute')
     and not has_function_privilege('anon', 'public.fn__notify(uuid, text, text, text, text, text)', 'execute'),
    'N1: client không được gọi fn__notify';
  assert not has_function_privilege('anon', 'public.fn_mark_notifications_read(bigint[])', 'execute')
     and not has_function_privilege('anon', 'public.fn_my_notifications(integer)', 'execute'),
    'N1: anon không gọi hàm thông báo';
  assert (select relrowsecurity from pg_class where oid = 'public.notifications'::regclass), 'N1: RLS phải bật';
  perform set_config('request.jwt.claims', json_build_object('sub', v_p, 'role', 'authenticated')::text, true);
  begin
    set local role authenticated;
    insert into public.notifications (user_id, kind, title, dedupe_key) values (v_p, 'survey_approved', 'giả', 'a7-fake');
    raise exception 'N1: authenticated insert được notifications';
  exception when insufficient_privilege then null;
  end;
  begin
    set local role authenticated;
    perform public.fn__notify(v_p, 'survey_approved', 'giả', '', null, 'a7-fake');
    raise exception 'N1: authenticated gọi được fn__notify';
  exception when insufficient_privilege then null;
  end;

  -- N2. Duyệt, trả về, từ chối form: người đăng có thông báo đúng loại, có lý do, đúng link
  perform set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  v_r := public.fn_admin_review_survey(v_s, 'approve', 4, null, v_ok6);
  assert v_r ->> 'result' = 'open', format('N2: S phải được duyệt: %s', v_r);
  perform public.fn_admin_review_survey(v_s2, 'return', null, 'Form bắt đăng nhập Google', array[false, true, true, true, true, true]);
  perform public.fn_admin_review_survey(v_s3, 'reject', null, 'Chủ đề hỏi thông tin nhạy cảm', v_ok6);
  assert (select count(*) from public.notifications where user_id = v_p and kind = 'survey_approved'
          and link = '/poster/surveys/' || v_s and dedupe_key = 'survey:' || v_s || ':approved') = 1,
    'N2: người đăng S phải có đúng 1 thông báo được duyệt';
  assert (select count(*) from public.notifications where user_id = v_p2 and kind = 'survey_returned'
          and body like '%Form bắt đăng nhập Google%' and link = '/poster/surveys/' || v_s2) = 1,
    'N2: người đăng S2 phải có thông báo bị trả về kèm lý do';
  assert (select count(*) from public.notifications where user_id = v_p3 and kind = 'survey_rejected'
          and body like '%Chủ đề hỏi thông tin nhạy cảm%') = 1,
    'N2: người đăng S3 phải có thông báo bị từ chối kèm lý do';
  -- Chạy lại sự kiện duyệt (form quay về chờ duyệt rồi mở lại): không có thông báo thứ hai
  update public.surveys set status = 'pending_review' where id = v_s;
  update public.surveys set status = 'open' where id = v_s;
  assert (select count(*) from public.notifications where user_id = v_p and kind = 'survey_approved') = 1,
    'N2: duyệt lại không được tạo thông báo trùng';

  -- Lượt chờ duyệt ở S: người điền 1 đến 4 báo gửi 7 giờ trước, người điền 5 báo gửi 1 giờ trước
  insert into public.turns (survey_id, filler_id, code, status, points, started_at, hold_until, submitted_at, submit_source)
  values (v_s, v_f[1], 'NNNNN2', 'pending_review', 1, now() - interval '8 hours', now() - interval '7 hours', now() - interval '7 hours', 'filler'),
         (v_s, v_f[2], 'NNNNN3', 'pending_review', 1, now() - interval '8 hours', now() - interval '7 hours', now() - interval '7 hours', 'filler'),
         (v_s, v_f[3], 'NNNNN4', 'pending_review', 1, now() - interval '8 hours', now() - interval '7 hours', now() - interval '7 hours', 'filler'),
         (v_s, v_f[4], 'NNNNN5', 'pending_review', 1, now() - interval '8 hours', now() - interval '7 hours', now() - interval '7 hours', 'filler'),
         (v_s, v_f[5], 'NNNNN6', 'pending_review', 1, now() - interval '2 hours', now() - interval '1 hour', now() - interval '1 hour', 'filler');
  v_t := array(select id from public.turns where survey_id = v_s order by code);  -- v_t[i] là lượt của người điền i

  -- N3. Có lượt chờ đối soát: gom theo form, 1 thông báo; chạy lại không tạo thêm
  v_r := public.fn_run_deadlines(v_secret);
  select count(*) into v_n from public.notifications where user_id = v_p and kind = 'turns_pending';
  assert v_n = 1, format('N3: phải có đúng 1 thông báo lượt chờ cho S, đang %s (%s)', v_n, v_r);
  assert (select title = 'Có 5 lượt chờ đối soát' and link = '/poster/surveys/' || v_s || '/reconcile'
          from public.notifications where user_id = v_p and kind = 'turns_pending'),
    'N3: thông báo gom 5 lượt chờ của form, link tới trang đối soát';
  perform public.fn_run_deadlines(v_secret);
  perform public.fn_run_deadlines(v_secret);
  assert (select count(*) from public.notifications where user_id = v_p and kind = 'turns_pending') = 1,
    'N3: chạy lại không được tạo thông báo lượt chờ trùng';

  -- N4. Mỗi form tối đa 1 thông báo lượt chờ trong 6 giờ, kể cả khi có lượt mới qua mốc 6 giờ
  --     Lần báo trước là 2 giờ trước; lượt 5 qua mốc 6 giờ 30 phút trước (sau lần báo đó)
  update public.notifications set created_at = now() - interval '2 hours'
   where user_id = v_p and kind = 'turns_pending';
  update public.turns set submitted_at = now() - interval '6 hours 30 minutes' where id = v_t[5];
  perform public.fn_run_deadlines(v_secret);
  assert (select count(*) from public.notifications where user_id = v_p and kind = 'turns_pending') = 1,
    'N4: lượt mới qua mốc nhưng chưa đủ 6 giờ từ lần báo trước thì không báo thêm';
  -- Lùi lần báo trước về 6 giờ 1 phút trước: có lượt mới qua mốc nên được báo lần hai, đúng 1 lần
  update public.notifications set created_at = now() - interval '6 hours 1 minute'
   where user_id = v_p and kind = 'turns_pending';
  perform public.fn_run_deadlines(v_secret);
  perform public.fn_run_deadlines(v_secret);
  assert (select count(*) from public.notifications where user_id = v_p and kind = 'turns_pending') = 2,
    'N4: qua 6 giờ và có lượt mới qua mốc thì báo đúng 1 lần nữa';
  -- Lùi cả lần báo thứ hai: quá 6 giờ nhưng không có lượt nào mới qua mốc kể từ lần báo đó thì không báo lại
  update public.notifications set created_at = now() - interval '6 hours 1 minute'
   where user_id = v_p and kind = 'turns_pending';
  perform public.fn_run_deadlines(v_secret);
  assert (select count(*) from public.notifications where user_id = v_p and kind = 'turns_pending') = 2,
    'N4: cùng nhóm lượt đã báo thì không báo lại';

  -- N5. Mốc 48 giờ: người đăng chưa dán mã kể từ T0 thì form tạm dừng và có thông báo tạm dừng (không nhắc thêm);
  --     người đăng đã dán mã sau T0 thì form không dừng, có 1 thông báo nhắc. Chạy lại không trùng.
  update public.turns set submitted_at = now() - interval '49 hours' where id = any (v_t[1:4]);
  perform public.fn_run_deadlines(v_secret);
  assert (select status = 'paused' and paused_reason = 'unreconciled_48h' from public.surveys where id = v_s),
    'N5: S phải tạm dừng vì chưa đối soát';
  assert (select count(*) from public.notifications where user_id = v_p and kind = 'survey_paused'
          and link = '/poster/surveys/' || v_s || '/reconcile') = 1, 'N5: phải có 1 thông báo form tạm dừng';
  assert (select count(*) from public.notifications where user_id = v_p and kind = 'reconcile_reminder') = 0,
    'N5: form vừa tạm dừng thì không nhắc thêm';
  perform public.fn_run_deadlines(v_secret);
  assert (select count(*) from public.notifications where user_id = v_p and kind = 'survey_paused') = 1,
    'N5: chạy lại không tạo thông báo tạm dừng trùng';
  update public.surveys set last_paste_at = now() where id = v_s;
  perform public.fn_run_deadlines(v_secret);
  assert (select status = 'open' from public.surveys where id = v_s), 'N5: đã dán mã thì form mở lại';
  perform public.fn_run_deadlines(v_secret);
  assert (select count(*) from public.notifications where user_id = v_p and kind = 'reconcile_reminder'
          and link = '/poster/surveys/' || v_s || '/reconcile') = 1,
    'N5: có lượt quá 48 giờ mà form không dừng thì nhắc người đăng đúng 1 lần';

  -- N6. Lượt được chấp nhận (kèm số xu), bị từ chối (kèm lý do và hạn khiếu nại)
  perform set_config('request.jwt.claims', json_build_object('sub', v_p, 'role', 'authenticated')::text, true);
  v_r := public.fn_accept_turns(array[v_t[1]]);
  assert jsonb_array_length(v_r -> 'accepted') = 1, format('N6: phải chấp nhận lượt 1: %s', v_r);
  perform public.fn_reject_turns(array[v_t[2], v_t[3]], 'code_not_found', null);
  assert (select count(*) from public.notifications where user_id = v_f[1] and kind = 'turn_accepted'
          and title = 'Lượt được chấp nhận, +1 xu' and link = '/wallet') = 1,
    'N6: người điền 1 phải có thông báo được chấp nhận kèm số xu';
  select body into v_txt from public.notifications where user_id = v_f[2] and kind = 'turn_rejected';
  assert v_txt like '%NNNNN3%' and v_txt like '%Câu trả lời không có mã lượt%' and v_txt like '%khiếu nại tới%',
    format('N6: thông báo từ chối phải có mã lượt, lý do, hạn khiếu nại: %s', v_txt);
  assert v_txt like '%' || to_char((select dispute_until from public.turns where id = v_t[2]) at time zone 'Asia/Ho_Chi_Minh',
                                   'HH24:MI DD/MM') || '%', 'N6: hạn khiếu nại theo giờ Việt Nam';
  -- Chạy lại: chấp nhận lại lượt đã chấp nhận, và lượt bật qua lại trạng thái, đều không tạo thông báo trùng
  perform public.fn_accept_turns(array[v_t[1]]);
  update public.turns set status = 'pending_review' where id = v_t[1];
  update public.turns set status = 'accepted' where id = v_t[1];
  assert (select count(*) from public.notifications where user_id = v_f[1] and kind = 'turn_accepted') = 1,
    'N6: chạy lại không tạo thông báo chấp nhận trùng';

  -- N7. Kết quả khiếu nại: chấp nhận (kèm số xu) và giữ từ chối; không thêm thông báo "lượt được chấp nhận"
  perform set_config('request.jwt.claims', json_build_object('sub', v_f[2], 'role', 'authenticated')::text, true);
  v_d := (public.fn_submit_appeal(v_t[2], 'Em có giữ mã') ->> 'dispute_id')::bigint;
  perform set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  perform public.fn_ops_resolve_appeal(v_d, true, 'Mã có trong bảng phản hồi');
  v_r := public.fn_ops_resolve_appeal(v_d, true, 'Mã có trong bảng phản hồi');   -- chạy lại
  assert (select count(*) from public.notifications where user_id = v_f[2] and kind = 'appeal_result'
          and title = 'Khiếu nại được chấp nhận, +1 xu' and body like '%Mã có trong bảng phản hồi%') = 1,
    'N7: người điền 2 phải có đúng 1 thông báo khiếu nại được chấp nhận';
  assert (select count(*) from public.notifications where user_id = v_f[2] and kind = 'turn_accepted') = 0,
    'N7: không thêm thông báo lượt được chấp nhận khi chấp nhận qua khiếu nại';
  perform set_config('request.jwt.claims', json_build_object('sub', v_f[3], 'role', 'authenticated')::text, true);
  v_d := (public.fn_submit_appeal(v_t[3], 'Em có giữ mã') ->> 'dispute_id')::bigint;
  perform set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  perform public.fn_ops_resolve_appeal(v_d, false, 'Không thấy mã trong bảng');
  assert (select count(*) from public.notifications where user_id = v_f[3] and kind = 'appeal_result'
          and title = 'Khiếu nại không được chấp nhận' and link = '/turns') = 1,
    'N7: người điền 3 phải có thông báo giữ từ chối';
  assert (select count(*) from public.notifications where user_id = v_f[3] and kind = 'turn_rejected') = 1,
    'N7: giữ từ chối không tạo thêm thông báo lượt bị từ chối';

  -- N8. fn__notify cùng dedupe_key lần hai trả false, không thêm dòng
  assert public.fn__notify(v_f[4], 'turn_accepted', 'Thử', '', '/wallet', 'a7-test:' || v_f[4]), 'N8: lần đầu phải tạo';
  assert not public.fn__notify(v_f[4], 'turn_accepted', 'Thử', '', '/wallet', 'a7-test:' || v_f[4]), 'N8: lần hai không tạo';
  assert (select count(*) from public.notifications where dedupe_key = 'a7-test:' || v_f[4]) = 1, 'N8: chỉ 1 dòng';

  -- N9. Người A (người điền 1) không đọc được thông báo của người B (người đăng)
  perform set_config('request.jwt.claims', json_build_object('sub', v_f[1], 'role', 'authenticated')::text, true);
  select id into v_id from public.notifications where user_id = v_p and kind = 'survey_approved';
  set local role authenticated;
  select count(*) into v_n from public.notifications where user_id = v_p;
  assert v_n = 0, format('N9: A đọc trực tiếp được %s thông báo của B', v_n);
  select count(*) into v_n from public.notifications;
  assert v_n = 1, format('N9: A chỉ thấy 1 thông báo của mình, đang thấy %s', v_n);
  v_r := public.fn_my_notifications(200);
  assert jsonb_array_length(v_r) = 1 and v_r -> 0 ->> 'kind' = 'turn_accepted', format('N9: fn_my_notifications sai: %s', v_r);
  assert public.fn_notifications_unread() = 1, 'N9: A có 1 thông báo chưa đọc';
  -- A đánh dấu đã đọc thông báo của B: không đổi gì
  assert public.fn_mark_notifications_read(array[v_id]) = 0, 'N9: A không đánh dấu được thông báo của B';
  -- A đánh dấu đã đọc hết: chỉ thông báo của A
  assert public.fn_mark_notifications_read(null) = 1, 'N9: đánh dấu đã đọc hết chỉ đổi 1 dòng của A';
  assert public.fn_notifications_unread() = 0, 'N9: sau đó A còn 0 chưa đọc';
  reset role;
  assert (select read_at is null from public.notifications where id = v_id), 'N9: thông báo của B vẫn chưa đọc';
  perform set_config('request.jwt.claims', json_build_object('sub', v_p, 'role', 'authenticated')::text, true);
  assert public.fn_notifications_unread() >= 1, 'N9: B vẫn còn thông báo chưa đọc';
  assert public.fn_mark_notifications_read(array[v_id]) = 1, 'N9: B đánh dấu được thông báo của mình';
  assert public.fn_mark_notifications_read(array[v_id]) = 0, 'N9: đánh dấu lại không đổi gì';
  perform set_config('request.jwt.claims', '', true);
  begin
    perform public.fn_mark_notifications_read(null);
    raise exception 'N9: chưa đăng nhập phải bị chặn';
  exception when sqlstate 'FB003' then null;
  end;
end;
$$;

rollback;
