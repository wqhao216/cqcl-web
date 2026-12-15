-- Kiểm thử Batch GH2: gia hạn kèm sửa nội dung, cần duyệt lại (fn_request_extension, fn_admin_review_extension,
-- fn_cancel_extension, fn_admin_queue_extensions, luật 1 form, fn__reopen_closed_survey).
-- Chạy SAU migration 20261212090000_gh2_extend_review.sql. Đạt: "Success. No rows returned".
-- Không đạt: SQL Editor báo lỗi kèm mã H0 đến H9.
-- Sau file này, chạy lại supabase/manual-tests/gh1_extend_test.sql: phải vẫn qua (fn_extend_survey đổi sang dùng
-- fn__reopen_closed_survey, hành vi không đổi).
-- Tự bọc begin/rollback: tài khoản, form, lượt, xu, thông báo, audit_log test không được lưu lại.
-- Phải chạy trước mốc app_settings.max_deadline (Batch PX1: 23:59 ngày 25/12/2026) ít nhất 3 giờ.
begin;

create function pg_temp.gh2_as(p_user uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
end;
$$;

-- Dòng form để so "không đổi cột nào" (bỏ updated_at)
create function pg_temp.gh2_row(p_id uuid) returns jsonb language sql as $$
  select to_jsonb(s) - 'updated_at' from public.surveys s where s.id = p_id;
$$;

do $$
declare
  v_dl    timestamptz := least(now() + interval '2 days', public.fn__max_deadline());
  v_ok6   boolean[] := array[true, true, true, true, true, true];
  v_tag   text := replace(gen_random_uuid()::text, '-', '');
  v_adm   uuid := gen_random_uuid();   -- quản trị
  v_p     uuid := gen_random_uuid();   -- người đăng form M
  v_q     uuid := gen_random_uuid();   -- người khác
  v_g     uuid := gen_random_uuid();   -- trượt câu sàng lọc cũ, chưa có lượt
  v_w     uuid := gen_random_uuid();   -- chưa điền gì
  v_f1    uuid := gen_random_uuid();
  v_f2    uuid := gen_random_uuid();
  v_f3    uuid := gen_random_uuid();
  v_m     uuid;
  v_n     uuid;
  v_t3    uuid;
  v_t     uuid;
  v_ext   uuid;
  v_ext2  uuid;
  v_r     jsonb;
  v_row   jsonb;
  v_snap  jsonb;
  v_msg   text;
  v_cnt   integer;
  v_cnt2  integer;
  v_ntx   integer;
  u       uuid;
begin
  -- ==========================================================================
  -- H0. Chuẩn bị
  -- ==========================================================================
  if now() > public.fn__max_deadline() - interval '3 hours' then
    raise exception 'H0: test cần chạy trước mốc max_deadline ít nhất 3 giờ (đang %)', public.fn__max_deadline();
  end if;
  assert to_regprocedure('public.fn_request_extension(uuid, uuid, integer, timestamptz, text, jsonb, boolean)') is not null
     and to_regprocedure('public.fn__reopen_closed_survey(uuid, integer, timestamptz, text)') is not null,
    'H0: chưa chạy migration GH2';

  foreach u in array array[v_adm, v_p, v_q, v_g, v_w, v_f1, v_f2, v_f3] loop
    insert into auth.users (id, email, aud, role) values (u, 'gh2-' || u::text || '@example.test', 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform pg_temp.gh2_as(u);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  update public.profiles set is_admin = true where id = v_adm;

  -- Ví người đăng 50 xu
  perform pg_temp.gh2_as(v_adm);
  perform public.fn_admin_adjust(v_p, 50 - public.wallet_available(v_p), 'GH2 kiểm thử: đặt số dư ví', gen_random_uuid());

  -- Form M: Ngắn 5 phút (1 xu), 4 lượt, 1 câu sàng lọc (đạt khi trả lời Có)
  perform pg_temp.gh2_as(v_p);
  v_m := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'GH2 M', 'objective', 'Mô tả cũ', 'form_url', 'https://forms.office.com/r/GH2M' || v_tag,
    'declared_minutes', 5, 'turns_needed', 4, 'deadline', v_dl::text, 'ack_72h_rule', true,
    'screening_questions', jsonb_build_array(jsonb_build_object('id', 'q1', 'text', 'Bạn có uống cà phê?', 'pass_answer', true))));
  perform public.fn_submit_survey(v_m);
  perform pg_temp.gh2_as(v_adm);
  v_r := public.fn_admin_review_survey(v_m, 'approve', 5, null, v_ok6);
  assert v_r ->> 'result' = 'open', format('H0: M phải mở: %s', v_r);

  -- f1, f2, f3 gửi lượt; g trượt câu sàng lọc (không có lượt)
  foreach u in array array[v_f1, v_f2, v_f3] loop
    perform pg_temp.gh2_as(u);
    v_r := public.fn_start_turn(v_m, '{"q1": true}'::jsonb);
    v_t := (v_r ->> 'turn_id')::uuid;
    perform public.fn_report_submitted(v_t);
    if u = v_f3 then v_t3 := v_t; end if;
  end loop;
  perform pg_temp.gh2_as(v_g);
  v_r := public.fn_start_turn(v_m, '{"q1": false}'::jsonb);
  assert v_r ->> 'result' = 'screened_out', format('H0: g phải trượt câu sàng lọc: %s', v_r);

  -- p chấp nhận f1, f2; f3 còn chờ đối soát. Đóng M.
  perform pg_temp.gh2_as(v_p);
  v_r := public.fn_accept_turns(array(select t.id from public.turns t where t.survey_id = v_m and t.filler_id in (v_f1, v_f2)));
  assert jsonb_array_length(v_r -> 'accepted') = 2, format('H0: phải chấp nhận 2 lượt: %s', v_r);
  perform public.fn_close_survey(v_m, 'owner_closed');
  assert (select status from public.surveys where id = v_m) = 'closed', 'H0: M phải đóng';
  assert public.wallet_available(v_p) = 47, format('H0: ví p phải là 47: %s', public.wallet_available(v_p));

  -- ==========================================================================
  -- H1. Các trường hợp bị chặn khi gửi yêu cầu
  -- ==========================================================================
  -- Còn lượt chờ đối soát (f3) mà sửa tiêu chí: FB031 (Hạo chốt 11/12)
  begin
    perform public.fn_request_extension(gen_random_uuid(), v_m, 10, v_dl, null,
      jsonb_build_object('target_criteria', jsonb_build_object('years', jsonb_build_array(3))), true);
    raise exception 'H1: còn lượt chờ mà sửa tiêu chí phải báo FB031';
  exception when sqlstate 'FB031' then
    get stacked diagnostics v_msg = message_text;
  end;
  assert v_msg like 'DECIDE_TURNS_FIRST: Form còn 1 lượt%', format('H1: câu báo FB031 chưa đúng: %s', v_msg);
  -- Không có gì khác bản cũ
  begin
    perform public.fn_request_extension(gen_random_uuid(), v_m, 10, v_dl, null,
      jsonb_build_object('title', 'GH2 M', 'declared_minutes', 5), true);
    raise exception 'H1: không có gì đổi phải báo FB004';
  exception when sqlstate 'FB004' then
    get stacked diagnostics v_msg = message_text;
  end;
  assert v_msg like '%Không có gì cần duyệt%', format('H1: câu báo không có gì đổi chưa đúng: %s', v_msg);
  -- Trường không sửa được
  begin
    perform public.fn_request_extension(gen_random_uuid(), v_m, 10, v_dl, null,
      jsonb_build_object('form_url', 'https://forms.office.com/r/khac'), true);
    raise exception 'H1: đổi link phải báo FB004';
  exception when sqlstate 'FB004' then null;
  end;
  -- Thời lượng ngoài 3–15 phút
  begin
    perform public.fn_request_extension(gen_random_uuid(), v_m, 10, v_dl, null, jsonb_build_object('declared_minutes', 20), true);
    raise exception 'H1: 20 phút phải báo FB004';
  exception when sqlstate 'FB004' then null;
  end;
  -- Người khác
  perform pg_temp.gh2_as(v_q);
  begin
    perform public.fn_request_extension(gen_random_uuid(), v_m, 10, v_dl, null, jsonb_build_object('declared_minutes', 8), true);
    raise exception 'H1: người khác gửi yêu cầu phải báo FB003';
  exception when sqlstate 'FB003' then null;
  end;
  assert not exists (select 1 from public.survey_extensions where survey_id = v_m), 'H1: các lần bị chặn không tạo yêu cầu';

  -- ==========================================================================
  -- H2. Gửi yêu cầu đổi thời lượng 5 → 8 phút, thêm 10 lượt: form vẫn Đã đóng, ví chưa trừ, luật 1 form
  -- ==========================================================================
  perform pg_temp.gh2_as(v_adm);
  v_cnt := public.fn_admin_pending_count();
  perform pg_temp.gh2_as(v_p);
  v_snap := pg_temp.gh2_row(v_m);
  select count(*) into v_ntx from public.point_transactions t where t.user_id = v_p;
  v_ext := gen_random_uuid();
  v_r := public.fn_request_extension(v_ext, v_m, 10, v_dl, 'Mô tả mới',
    jsonb_build_object('title', 'GH2 M mới', 'declared_minutes', 8), true);
  assert v_r ->> 'result' = 'pending' and (v_r ->> 'needed')::int = 20, format('H2: phải trả pending, cần 20 xu: %s', v_r);
  assert pg_temp.gh2_row(v_m) = v_snap, 'H2: gửi yêu cầu không được đổi cột nào của form';
  assert public.wallet_available(v_p) = 47
     and (select count(*) from public.point_transactions t where t.user_id = v_p) = v_ntx,
    'H2: gửi yêu cầu không trừ ví';
  assert exists (select 1 from public.survey_extensions e
                 where e.id = v_ext and e.kind = 'review' and e.status = 'pending' and e.add_turns = 10
                   and e.changes = jsonb_build_object('title', 'GH2 M mới', 'declared_minutes', 8)
                   and e.before = jsonb_build_object('title', 'GH2 M', 'declared_minutes', 5)
                   and e.declared_minutes = 8 and e.objective_changed and e.new_objective = 'Mô tả mới'),
    'H2: survey_extensions phải ghi yêu cầu pending kèm changes, before';
  -- Gọi lại cùng mã: trả kết quả cũ
  v_r := public.fn_request_extension(v_ext, v_m, 10, v_dl, 'Mô tả mới', jsonb_build_object('declared_minutes', 8), true);
  assert (v_r ->> 'duplicate')::boolean and (select count(*) from public.survey_extensions where survey_id = v_m) = 1,
    format('H2: gọi lại phải trả kết quả cũ: %s', v_r);
  -- Yêu cầu thứ hai khi đang có yêu cầu chờ: FB002
  begin
    perform public.fn_request_extension(gen_random_uuid(), v_m, 5, v_dl, null, jsonb_build_object('declared_minutes', 9), true);
    raise exception 'H2: yêu cầu thứ hai phải báo FB002';
  exception when sqlstate 'FB002' then null;
  end;
  -- Gia hạn ngay (GH1) khi đang có yêu cầu chờ: FB002
  begin
    perform public.fn_extend_survey(gen_random_uuid(), v_m, 5, v_dl, null, true, null);
    raise exception 'H2: gia hạn ngay khi có yêu cầu chờ phải báo FB002';
  exception when sqlstate 'FB002' then
    get stacked diagnostics v_msg = message_text;
  end;
  assert v_msg like '%yêu cầu gia hạn chờ duyệt%', format('H2: câu báo chưa đúng: %s', v_msg);
  -- Luật 1 form: yêu cầu chờ duyệt chiếm suất
  v_n := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'GH2 N', 'form_url', 'https://forms.office.com/r/GH2N' || v_tag, 'declared_minutes', 4, 'turns_needed', 3,
    'deadline', v_dl::text, 'ack_72h_rule', true));
  begin
    perform public.fn_submit_survey(v_n);
    raise exception 'H2: gửi duyệt form khác khi có yêu cầu gia hạn chờ phải báo FB005';
  exception when sqlstate 'FB005' then null;
  end;
  assert public.fn__active_survey_count(v_p) = 1, 'H2: fn__active_survey_count phải đếm form có yêu cầu chờ';
  -- Người đăng thấy yêu cầu chờ; quản trị có thông báo và hàng chờ
  select x into v_row from jsonb_array_elements(public.fn_my_surveys()) x where x ->> 'id' = v_m::text;
  assert v_row -> 'extension_pending' ->> 'id' = v_ext::text and (v_row ->> 'undecided_turns')::int = 1,
    format('H2: fn_my_surveys phải có extension_pending: %s', v_row);
  assert exists (select 1 from public.notifications n
                 where n.user_id = v_adm and n.kind = 'admin_extension_pending'
                   and n.dedupe_key = 'admin:extension:' || v_ext::text || ':' || v_adm::text),
    'H2: quản trị phải nhận thông báo admin_extension_pending';
  perform pg_temp.gh2_as(v_adm);
  assert public.fn_admin_pending_count() = v_cnt + 1, 'H2: số việc chờ của quản trị phải cộng yêu cầu gia hạn';
  select x into v_row from jsonb_array_elements(public.fn_admin_queue_extensions()) x where x ->> 'id' = v_ext::text;
  assert v_row is not null and v_row -> 'changes' ->> 'declared_minutes' = '8' and (v_row ->> 'poster_available')::int = 47
     and not (v_row ->> 'is_self')::boolean and v_row ->> 'poster_email' like 'gh2-%',
    format('H2: hàng chờ quản trị thiếu thông tin: %s', v_row);

  -- ==========================================================================
  -- H3. Quản trị duyệt với 8 phút: form Đang mở, 2 xu mỗi lượt, ví giảm 20, quỹ trống 20, lượt cũ giữ xu cũ
  -- ==========================================================================
  v_r := public.fn_admin_review_extension(v_ext, 'approve', 8, null, v_ok6);
  assert v_r ->> 'result' = 'open' and (v_r ->> 'points_per_turn')::int = 2 and (v_r ->> 'held')::int = 20
     and (v_r ->> 'turns_needed')::int = 13,
    format('H3: duyệt phải trả open, 2 xu mỗi lượt, giữ 20, mục tiêu 13: %s', v_r);
  assert (select status = 'open' and declared_minutes = 8 and approved_minutes = 8 and points_per_turn = 2
                 and title = 'GH2 M mới' and objective = 'Mô tả mới' and turns_needed = 13 and deadline = v_dl
                 and close_reason is null and share_slug = v_snap ->> 'share_slug'
          from public.surveys where id = v_m),
    'H3: M phải Đang mở với thời lượng, tiêu đề, mô tả, mục tiêu mới; link chia sẻ giữ nguyên';
  assert public.wallet_available(v_p) = 27, format('H3: ví p phải còn 27: %s', public.wallet_available(v_p));
  assert public.fund_free_points(v_m) = 20, format('H3: quỹ trống phải là 20: %s', public.fund_free_points(v_m));
  assert (select points from public.turns where id = v_t3) = 1, 'H3: lượt cũ của f3 giữ 1 xu';
  assert exists (select 1 from public.point_transactions t where t.user_id = v_p and t.type = 'hold' and t.amount = -20
                   and t.reference_code = 'survey:' || v_m::text || ':extend:' || v_ext::text),
    'H3: sổ xu phải có dòng giữ trước 20 xu với mã gia hạn';
  assert exists (select 1 from public.survey_extensions e where e.id = v_ext and e.status = 'approved'
                   and e.approved_minutes = 8 and e.held = 20 and e.reviewed_by = v_adm and e.new_turns_needed = 13),
    'H3: yêu cầu phải thành approved';
  assert exists (select 1 from public.notifications n where n.user_id = v_p and n.kind = 'survey_approved'
                   and n.title = 'Gia hạn được duyệt' and n.body = '“GH2 M mới” đã mở lại với 10 lượt mới.'
                   and n.dedupe_key = 'survey:' || v_m::text || ':extension:' || v_ext::text || ':approved'),
    'H3: người đăng phải nhận thông báo Gia hạn được duyệt';
  assert exists (select 1 from public.audit_log a where a.action = 'survey_extension_approve' and a.entity_id = v_m
                   and a.actor_id = v_adm),
    'H3: audit_log phải có survey_extension_approve';
  -- Duyệt lần 2: FB002, không trừ thêm
  begin
    perform public.fn_admin_review_extension(v_ext, 'approve', 8, null, v_ok6);
    raise exception 'H3: duyệt lần 2 phải báo FB002';
  exception when sqlstate 'FB002' then null;
  end;
  assert public.wallet_available(v_p) = 27, 'H3: duyệt lần 2 không được trừ thêm xu';
  -- Người đã gửi lượt ở đợt trước không thấy M; người chưa điền thấy
  perform pg_temp.gh2_as(v_f1);
  assert not exists (select 1 from jsonb_array_elements(public.fn_list_surveys_for_me()) x where x ->> 'id' = v_m::text),
    'H3: f1 đã gửi lượt không được thấy M';
  perform pg_temp.gh2_as(v_w);
  assert exists (select 1 from jsonb_array_elements(public.fn_list_surveys_for_me()) x where x ->> 'id' = v_m::text),
    'H3: w chưa điền phải thấy M sau khi mở lại';
  -- Lượt cũ được chấp nhận với số xu cũ
  perform pg_temp.gh2_as(v_p);
  v_r := public.fn_accept_turns(array[v_t3]);
  assert (select status = 'accepted' and points = 1 from public.turns where id = v_t3), 'H3: lượt f3 được chấp nhận với 1 xu';

  -- Đóng M để thử các nhánh tiếp theo
  perform public.fn_close_survey(v_m, 'owner_closed');
  assert public.wallet_available(v_p) = 47, format('H3: đóng M xong ví phải về 47: %s', public.wallet_available(v_p));

  -- ==========================================================================
  -- H4. Quản trị trả về: form vẫn Đã đóng, không đổi cột nào, người đăng thấy lý do
  -- ==========================================================================
  v_snap := pg_temp.gh2_row(v_m);
  v_ext := gen_random_uuid();
  v_r := public.fn_request_extension(v_ext, v_m, 5, v_dl, null,
    jsonb_build_object('screening_questions', jsonb_build_array(
      jsonb_build_object('id', 'q1', 'text', 'Bạn có uống trà?', 'pass_answer', false))), true);
  assert v_r ->> 'result' = 'pending', format('H4: phải gửi được yêu cầu đổi câu sàng lọc: %s', v_r);
  perform pg_temp.gh2_as(v_adm);
  begin
    perform public.fn_admin_review_extension(v_ext, 'return', null, 'ngắn', array[true, true, true, true, true, false]);
    raise exception 'H4: trả về với lý do dưới 5 ký tự phải báo FB004';
  exception when sqlstate 'FB004' then null;
  end;
  v_r := public.fn_admin_review_extension(v_ext, 'return', null, 'GH2: câu sàng lọc chưa rõ', array[true, true, true, true, true, false]);
  assert v_r ->> 'result' = 'returned', format('H4: phải trả về: %s', v_r);
  assert pg_temp.gh2_row(v_m) = v_snap, 'H4: trả về không được đổi cột nào của form';
  assert public.wallet_available(v_p) = 47, 'H4: trả về không đổi ví';
  perform pg_temp.gh2_as(v_p);
  select x into v_row from jsonb_array_elements(public.fn_my_surveys()) x where x ->> 'id' = v_m::text;
  assert v_row -> 'extension_pending' = 'null'::jsonb and v_row -> 'extension_last' ->> 'status' = 'returned'
     and v_row -> 'extension_last' ->> 'review_note' like 'GH2: câu sàng lọc chưa rõ%',
    format('H4: người đăng phải thấy lý do trả về: %s', v_row -> 'extension_last');
  assert exists (select 1 from public.notifications n where n.user_id = v_p and n.kind = 'survey_returned'
                   and n.dedupe_key = 'survey:' || v_m::text || ':extension:' || v_ext::text || ':returned'),
    'H4: người đăng phải nhận thông báo yêu cầu bị trả về';
  perform pg_temp.gh2_as(v_adm);
  begin
    perform public.fn_admin_review_extension(v_ext, 'approve', 8, null, v_ok6);
    raise exception 'H4: duyệt yêu cầu đã trả về phải báo FB002';
  exception when sqlstate 'FB002' then null;
  end;

  -- ==========================================================================
  -- H5. Rút yêu cầu
  -- ==========================================================================
  perform pg_temp.gh2_as(v_p);
  v_ext := gen_random_uuid();
  perform public.fn_request_extension(v_ext, v_m, 5, v_dl, null, jsonb_build_object('title', 'GH2 M rút'), true);
  perform pg_temp.gh2_as(v_q);
  begin
    perform public.fn_cancel_extension(v_ext);
    raise exception 'H5: người khác rút yêu cầu phải báo FB003';
  exception when sqlstate 'FB003' then null;
  end;
  perform pg_temp.gh2_as(v_p);
  v_r := public.fn_cancel_extension(v_ext);
  assert v_r ->> 'result' = 'cancelled' and (select status from public.survey_extensions where id = v_ext) = 'cancelled',
    format('H5: rút yêu cầu phải thành cancelled: %s', v_r);
  assert public.fn__active_survey_count(v_p) = 0, 'H5: rút xong không còn chiếm suất 1 form';
  begin
    perform public.fn_cancel_extension(v_ext);
    raise exception 'H5: rút lần 2 phải báo FB002';
  exception when sqlstate 'FB002' then null;
  end;

  -- ==========================================================================
  -- H6. Ví không đủ lúc duyệt: yêu cầu returned, form không đổi
  -- ==========================================================================
  v_ext := gen_random_uuid();
  v_r := public.fn_request_extension(v_ext, v_m, 5, v_dl, null,
    jsonb_build_object('screening_questions', jsonb_build_array(
      jsonb_build_object('id', 'q1', 'text', 'Bạn có uống trà?', 'pass_answer', false))), true);
  assert v_r ->> 'result' = 'pending' and (v_r ->> 'needed')::int = 10, format('H6: phải gửi được yêu cầu: %s', v_r);
  perform pg_temp.gh2_as(v_adm);
  perform public.fn_admin_adjust(v_p, -42, 'GH2 kiểm thử: giảm ví còn 5 xu', gen_random_uuid());
  v_snap := pg_temp.gh2_row(v_m);
  select count(*) into v_ntx from public.point_transactions t where t.user_id = v_p;
  v_r := public.fn_admin_review_extension(v_ext, 'approve', 8, null, v_ok6);
  assert v_r ->> 'result' = 'returned' and v_r ->> 'reason' = 'insufficient_points' and (v_r ->> 'needed')::int = 10
     and (v_r ->> 'available')::int = 5, format('H6: thiếu xu phải trả về: %s', v_r);
  assert pg_temp.gh2_row(v_m) = v_snap, 'H6: thiếu xu thì form không đổi cột nào';
  assert (select count(*) from public.point_transactions t where t.user_id = v_p) = v_ntx, 'H6: thiếu xu không ghi sổ xu';
  assert (select status = 'returned' and review_note = 'Không đủ xu để giữ trước: cần 10 xu, đang có 5 xu.'
          from public.survey_extensions where id = v_ext),
    'H6: yêu cầu phải returned kèm câu thiếu xu';
  perform public.fn_admin_adjust(v_p, 42, 'GH2 kiểm thử: trả lại ví 47 xu', gen_random_uuid());

  -- ==========================================================================
  -- H7. Câu sàng lọc đổi: người từng trượt câu cũ mà chưa có lượt thấy lại form và được hỏi câu mới
  -- ==========================================================================
  perform pg_temp.gh2_as(v_p);
  v_ext2 := gen_random_uuid();
  v_r := public.fn_request_extension(v_ext2, v_m, 5, v_dl, null,
    jsonb_build_object('screening_questions', jsonb_build_array(
      jsonb_build_object('id', 'q1', 'text', 'Bạn có uống trà?', 'pass_answer', false))), true);
  assert v_r ->> 'result' = 'pending', format('H7: phải gửi được yêu cầu: %s', v_r);
  perform pg_temp.gh2_as(v_adm);
  v_r := public.fn_admin_review_extension(v_ext2, 'approve', 8, 'Đã mở thử', v_ok6);
  assert v_r ->> 'result' = 'open' and (v_r ->> 'turns_needed')::int = 8, format('H7: duyệt phải mở lại, mục tiêu 3 + 5: %s', v_r);
  assert public.wallet_available(v_p) = 37, format('H7: ví p phải còn 37: %s', public.wallet_available(v_p));
  assert not exists (select 1 from public.screening_results r where r.survey_id = v_m and r.user_id = v_g),
    'H7: kết quả sàng lọc cũ của g (chưa có lượt) phải bị xóa';
  assert exists (select 1 from public.screening_results r where r.survey_id = v_m and r.user_id = v_f1),
    'H7: kết quả sàng lọc của người đã có lượt giữ nguyên';
  perform pg_temp.gh2_as(v_g);
  assert exists (select 1 from jsonb_array_elements(public.fn_list_surveys_for_me()) x where x ->> 'id' = v_m::text),
    'H7: g phải thấy lại M';
  v_r := public.fn_start_turn(v_m, '{"q1": false}'::jsonb);
  assert v_r ->> 'result' = 'started', format('H7: g trả lời câu mới (đạt khi Không) phải bắt đầu được: %s', v_r);
  perform pg_temp.gh2_as(v_f2);
  assert not exists (select 1 from jsonb_array_elements(public.fn_list_surveys_for_me()) x where x ->> 'id' = v_m::text),
    'H7: f2 đã gửi lượt ở đợt trước không được thấy M';

  -- ==========================================================================
  -- H8. Form đang mở không gửi được yêu cầu kèm sửa
  -- ==========================================================================
  perform pg_temp.gh2_as(v_p);
  begin
    perform public.fn_request_extension(gen_random_uuid(), v_m, 5, v_dl, null, jsonb_build_object('title', 'GH2 M khác'), true);
    raise exception 'H8: form đang mở gửi yêu cầu kèm sửa phải báo FB002';
  exception when sqlstate 'FB002' then
    get stacked diagnostics v_msg = message_text;
  end;
  assert v_msg like '%đóng form trước%', format('H8: câu báo chưa đúng: %s', v_msg);

  -- ==========================================================================
  -- H9. Quyền, ràng buộc, mã lỗi
  -- ==========================================================================
  assert has_function_privilege('authenticated', 'public.fn_request_extension(uuid, uuid, integer, timestamptz, text, jsonb, boolean)', 'execute')
     and not has_function_privilege('anon', 'public.fn_request_extension(uuid, uuid, integer, timestamptz, text, jsonb, boolean)', 'execute'),
    'H9: chỉ authenticated gọi được fn_request_extension';
  assert has_function_privilege('authenticated', 'public.fn_cancel_extension(uuid)', 'execute')
     and has_function_privilege('authenticated', 'public.fn_admin_queue_extensions()', 'execute')
     and has_function_privilege('authenticated', 'public.fn_admin_review_extension(uuid, text, integer, text, boolean[])', 'execute')
     and not has_function_privilege('anon', 'public.fn_admin_review_extension(uuid, text, integer, text, boolean[])', 'execute'),
    'H9: quyền các hàm GH2 chưa đúng';
  assert not has_function_privilege('authenticated', 'public.fn__reopen_closed_survey(uuid, integer, timestamptz, text)', 'execute')
     and not has_function_privilege('authenticated', 'public.fn__extension_changes(uuid, jsonb)', 'execute')
     and not has_function_privilege('authenticated', 'public.fn__active_survey_count(uuid, uuid)', 'execute'),
    'H9: hàm phụ không gọi thẳng được từ client';
  -- Người thường gọi hàm quản trị: FB015
  perform pg_temp.gh2_as(v_q);
  begin
    perform public.fn_admin_queue_extensions();
    raise exception 'H9: người thường đọc hàng chờ gia hạn phải báo FB015';
  exception when sqlstate 'FB015' then null;
  end;
  assert exists (select 1 from pg_catalog.pg_constraint c
                 where c.conrelid = 'public.notifications'::regclass and c.conname = 'notifications_kind_check'
                   and pg_catalog.pg_get_constraintdef(c.oid) like '%admin_extension_pending%'
                   and pg_catalog.pg_get_constraintdef(c.oid) like '%admin_survey_extended%'),
    'H9: notifications_kind_check phải có admin_extension_pending và giữ loại cũ';
  assert exists (select 1 from pg_catalog.pg_indexes where schemaname = 'public' and indexname = 'survey_extensions_one_pending'),
    'H9: thiếu chỉ mục 1 yêu cầu chờ mỗi form';
  assert not exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
                     where n.nspname = 'public'
                       and p.proname in ('fn_request_extension', 'fn_cancel_extension', 'fn_admin_queue_extensions',
                                         'fn_admin_review_extension', 'fn__reopen_closed_survey', 'fn__extension_changes',
                                         'fn_extend_survey')
                       and p.prosrc ~ '\mPT0[0-9]{2}\M'),
    'H9: hàm GH2 không được dùng mã lỗi PT0xx (Batch B2)';
end;
$$;

rollback;
