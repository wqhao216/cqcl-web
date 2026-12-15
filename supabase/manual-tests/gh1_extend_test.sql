-- Kiểm thử Batch GH1: nhận ra cùng Google Form theo mảng mã (Việc 1), chặn tạo form mới trùng form đã đóng (Việc 2),
-- người chỉ giữ chỗ rồi hết giờ thấy lại form (Việc 3), gia hạn form fn_extend_survey (Việc 4).
-- Chạy SAU migration 20261211090000_gh1_extend_survey.sql. Đạt: "Success. No rows returned".
-- Không đạt: SQL Editor báo lỗi kèm mã G0 đến G9.
-- Tự bọc begin/rollback: tài khoản, form, lượt, xu, thông báo, audit_log test không được lưu lại.
-- Link form có đuôi ngẫu nhiên nên không trùng form thật đang có trên database.
-- Phải chạy trước mốc app_settings.max_deadline (Batch PX1: 23:59 ngày 25/12/2026) ít nhất 3 giờ: sau mốc đó không còn
-- hạn chót hợp lệ để gửi duyệt hay gia hạn.
begin;

-- Đổi người đang gọi hàm (auth.uid()). Hàm tạm, mất khi rollback.
create function pg_temp.gh1_as(p_user uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
end;
$$;

do $$
declare
  v_dl     timestamptz := least(now() + interval '2 days', public.fn__max_deadline());
  v_ok6    boolean[] := array[true, true, true, true, true, true];
  v_tag    text := replace(gen_random_uuid()::text, '-', '');
  v_gx     text;   -- mã /d/e/ của Google Form X (Việc 1, 2)
  v_gy     text;   -- mã /d/e/ của Google Form Y (Việc 1, link dài và forms.gle)
  v_gm     text;   -- mã /d/e/ của Google Form M (Việc 4)
  v_sx     text;   -- link rút gọn forms.gle của X
  v_sy     text;   -- link rút gọn forms.gle của Y
  v_adm    uuid := gen_random_uuid();   -- quản trị
  v_p1     uuid := gen_random_uuid();   -- người đăng form X (đợt 1 relay, đợt 2 form gốc)
  v_q      uuid := gen_random_uuid();   -- người đăng khác, đăng lại form X
  v_r      uuid := gen_random_uuid();   -- người đăng form Y bằng link dài
  v_s2     uuid := gen_random_uuid();   -- người đăng khác, đăng form Y bằng forms.gle
  v_p3     uuid := gen_random_uuid();   -- người đăng có form bị từ chối (Việc 2)
  v_h      uuid := gen_random_uuid();   -- người đăng form HX (Việc 3, Có qua có lại)
  v_p      uuid := gen_random_uuid();   -- người đăng form M (Việc 4)
  v_p2     uuid := gen_random_uuid();   -- người đăng form O đang mở (Việc 4)
  v_u      uuid := gen_random_uuid();   -- đã điền đợt 1 của X
  v_v      uuid := gen_random_uuid();   -- giữ chỗ rồi hết giờ (Việc 3)
  v_w      uuid := gen_random_uuid();   -- chưa điền gì
  v_f      uuid[] := array(select gen_random_uuid() from generate_series(1, 32));
  v_all    uuid[];
  v_a uuid; v_b2 uuid; v_b uuid; v_c uuid; v_d uuid; v_e uuid; v_f1 uuid; v_f2 uuid;
  v_hx uuid; v_m uuid; v_z uuid; v_o uuid; v_order uuid;
  v_tm     uuid[] := '{}';
  v_to     uuid[] := '{}';
  v_t      uuid;
  v_code   text;
  v_r_     jsonb;
  v_row    jsonb;
  v_list   jsonb;
  v_msg    text;
  v_det    text;
  v_n      integer;
  v_n2     integer;
  v_opened timestamptz;
  v_slug   text;
  v_fund0  integer;
  v_req    uuid;
  v_ntx    integer;
  u        uuid;
  i        integer;
begin
  -- ==========================================================================
  -- G0. Chuẩn bị
  -- ==========================================================================
  if now() > public.fn__max_deadline() - interval '3 hours' then
    raise exception 'G0: test cần chạy trước mốc max_deadline ít nhất 3 giờ (đang %)', public.fn__max_deadline();
  end if;
  assert to_regprocedure('public.fn_extend_survey(uuid, uuid, integer, timestamptz, text, boolean, integer)') is not null,
    'G0: chưa chạy migration GH1 (không thấy fn_extend_survey)';

  v_gx := '1FAIpQLSgh1x' || v_tag;
  v_gy := '1FAIpQLSgh1y' || v_tag;
  v_gm := '1FAIpQLSgh1m' || v_tag;
  v_sx := 'https://forms.gle/Gh1x' || substr(v_tag, 1, 14);
  v_sy := 'https://forms.gle/Gh1y' || substr(v_tag, 1, 14);

  v_all := array[v_adm, v_p1, v_q, v_r, v_s2, v_p3, v_h, v_p, v_p2, v_u, v_v, v_w] || v_f;
  foreach u in array v_all loop
    insert into auth.users (id, email, aud, role) values (u, 'gh1-' || u::text || '@fb.local', 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform pg_temp.gh1_as(u);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  update public.profiles set is_admin = true where id = v_adm;

  -- ==========================================================================
  -- G1. Mảng mã form (fn__form_keys, cột form_keys)
  -- ==========================================================================
  assert public.fn__form_keys(v_sx, v_gx, null) = array['g:' || v_gx, 's:' || lower(substr(v_sx, 19))],
    format('G1: forms.gle + relay phải ra 2 mã: %s', public.fn__form_keys(v_sx, v_gx, null));
  assert public.fn__form_keys('https://docs.google.com/forms/d/e/' || v_gx || '/viewform', v_gx, v_gx) = array['g:' || v_gx],
    'G1: link dài, relay và mã công khai cùng id phải gộp còn 1 mã';
  assert public.fn__form_keys(null, null, null) is null and public.fn__form_keys(' ', '', ' ') is null,
    'G1: không có mã nào thì trả null';
  assert public.fn__form_keys(v_sy, null, v_gy) && public.fn__form_keys('https://docs.google.com/forms/d/e/' || v_gy || '/viewform', null, null),
    'G1: forms.gle có mã công khai phải giao với link dài cùng id';

  -- ==========================================================================
  -- G2. Việc 1: form A (đợt 1, điền trên Fillback, link forms.gle) có lượt đã gửi của u
  -- ==========================================================================
  perform pg_temp.gh1_as(v_p1);
  v_a := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'GH1 A', 'form_url', v_sx, 'declared_minutes', 4, 'turns_needed', 3, 'deadline', v_dl::text, 'ack_72h_rule', true));
  perform public.fn_set_survey_fill(v_a, 'relay', v_gx, '[]'::jsonb);
  v_r_ := public.fn_set_survey_public_id(v_a, v_gx);
  assert (select google_public_id from public.surveys where id = v_a) = v_gx, 'G2: phải lưu google_public_id';
  assert (select form_keys from public.surveys where id = v_a) = array['g:' || v_gx, 's:' || lower(substr(v_sx, 19))],
    format('G2: form_keys của A chưa đúng: %s', (select form_keys from public.surveys where id = v_a));
  v_r_ := public.fn_submit_survey(v_a);
  assert v_r_ ->> 'result' = 'pending_review', format('G2 chuẩn bị: A phải vào chờ duyệt: %s', v_r_);
  perform pg_temp.gh1_as(v_adm);
  v_r_ := public.fn_admin_review_survey(v_a, 'approve', 4, null, v_ok6);
  assert v_r_ ->> 'result' = 'open', format('G2 chuẩn bị: A phải mở: %s', v_r_);
  perform pg_temp.gh1_as(v_u);
  v_r_ := public.fn_start_turn(v_a, '{}'::jsonb);
  perform public.fn_report_submitted((v_r_ ->> 'turn_id')::uuid);
  perform pg_temp.gh1_as(v_p1);
  perform public.fn_close_survey(v_a, 'owner_closed');
  assert (select status from public.surveys where id = v_a) = 'closed', 'G2 chuẩn bị: A phải đóng';

  -- fn_set_survey_public_id: người khác FB003, mã sai FB004, form đã đóng FB002
  perform pg_temp.gh1_as(v_q);
  begin
    perform public.fn_set_survey_public_id(v_a, v_gx);
    raise exception 'G2: người khác ghi mã công khai phải báo FB003';
  exception when sqlstate 'FB003' then null;
  end;
  perform pg_temp.gh1_as(v_p1);
  begin
    perform public.fn_set_survey_public_id(v_a, v_gx);
    raise exception 'G2: ghi mã công khai cho form đã đóng phải báo FB002';
  exception when sqlstate 'FB002' then null;
  end;

  -- (a) Form B2 CÙNG người đăng, cùng link, điền trên form gốc (relay_form_id null, chưa có mã công khai).
  --     Luật mới (Việc 2) không cho tạo đợt này nữa, nên dựng như dữ liệu trước GH1: ghi thẳng bằng quyền postgres.
  v_b2 := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'GH1 B2', 'form_url', v_sx, 'declared_minutes', 4, 'turns_needed', 3, 'deadline', v_dl::text, 'ack_72h_rule', true));
  begin
    perform public.fn_set_survey_public_id(v_b2, 'ngan');
    raise exception 'G2: mã công khai sai dạng phải báo FB004';
  exception when sqlstate 'FB004' then null;
  end;
  assert (select form_keys from public.surveys where id = v_b2) = array['s:' || lower(substr(v_sx, 19))],
    'G2: B2 điền trên form gốc chỉ có mã theo link';
  assert (select form_key from public.surveys where id = v_b2) <> (select form_key from public.surveys where id = v_a),
    'G2 chuẩn bị: form_key cũ của A và B2 phải khác nhau (đúng lỗi FD1 bỏ sót)';
  update public.surveys set status = 'pending_review', submitted_at = now() where id = v_b2;
  perform public.hold_to_fund(v_b2, 3, 'survey:' || v_b2::text || ':open');
  update public.surveys
     set status = 'open', approved_minutes = 4, share_slug = 'gh1b2' || substr(v_tag, 1, 10), opened_at = now()
   where id = v_b2;

  perform pg_temp.gh1_as(v_u);
  assert public.fn__filled_before(v_u, v_b2), 'G2: fn__filled_before(u, B2) phải true (cùng Google Form, khác cách điền)';
  assert not exists (select 1 from jsonb_array_elements(public.fn_list_surveys_for_me()) x where x ->> 'id' = v_b2::text),
    'G2: u không được thấy B2 ở Khám phá';
  begin
    perform public.fn_start_turn(v_b2, '{}'::jsonb);
    raise exception 'G2: u bắt đầu B2 phải báo FB028';
  exception when sqlstate 'FB028' then null;
  end;
  perform pg_temp.gh1_as(v_w);
  assert exists (select 1 from jsonb_array_elements(public.fn_list_surveys_for_me()) x where x ->> 'id' = v_b2::text),
    'G2: w (chưa điền đợt nào) phải thấy B2';
  perform pg_temp.gh1_as(v_p1);
  perform public.fn_close_survey(v_b2, 'owner_closed');

  -- (b) Form B do TÀI KHOẢN KHÁC (q) đăng lại cùng link, điền trên form gốc: đi đủ đường gửi duyệt, duyệt
  perform pg_temp.gh1_as(v_q);
  v_b := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'GH1 B', 'form_url', v_sx, 'declared_minutes', 4, 'turns_needed', 3, 'deadline', v_dl::text, 'ack_72h_rule', true));
  v_r_ := public.fn_submit_survey(v_b);
  assert v_r_ ->> 'result' = 'pending_review', format('G2 chuẩn bị: B (q) phải gửi duyệt được khi A, B2 đã đóng: %s', v_r_);
  perform pg_temp.gh1_as(v_adm);
  v_r_ := public.fn_admin_review_survey(v_b, 'approve', 4, null, v_ok6);
  assert v_r_ ->> 'result' = 'open', format('G2 chuẩn bị: B phải mở: %s', v_r_);
  perform pg_temp.gh1_as(v_u);
  assert not exists (select 1 from jsonb_array_elements(public.fn_list_surveys_for_me()) x where x ->> 'id' = v_b::text),
    'G2: u không được thấy B của tài khoản khác (cùng Google Form)';
  begin
    perform public.fn_start_turn(v_b, '{}'::jsonb);
    raise exception 'G2: u bắt đầu B phải báo FB028';
  exception when sqlstate 'FB028' then null;
  end;
  assert not exists (select 1 from public.turns where survey_id = v_b and filler_id = v_u), 'G2: u không được có lượt ở B';
  perform pg_temp.gh1_as(v_w);
  assert exists (select 1 from jsonb_array_elements(public.fn_list_surveys_for_me()) x where x ->> 'id' = v_b::text),
    'G2: w phải thấy B';
  perform pg_temp.gh1_as(v_q);
  perform public.fn_close_survey(v_b, 'owner_closed');

  -- (c) Form C điền trên form gốc bằng link dài /d/e/<id>/viewform; form D của người khác dùng forms.gle nhưng đã lưu
  --     google_public_id = <id>: nhận ra là cùng form (D gửi duyệt bị FB027 khi C đang chờ duyệt)
  perform pg_temp.gh1_as(v_r);
  v_c := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'GH1 C', 'form_url', 'https://docs.google.com/forms/d/e/' || v_gy || '/viewform', 'declared_minutes', 4,
    'turns_needed', 3, 'deadline', v_dl::text, 'ack_72h_rule', true));
  v_r_ := public.fn_submit_survey(v_c);
  assert v_r_ ->> 'result' = 'pending_review', format('G2 chuẩn bị: C phải vào chờ duyệt: %s', v_r_);
  perform pg_temp.gh1_as(v_s2);
  v_d := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'GH1 D', 'form_url', v_sy, 'declared_minutes', 4, 'turns_needed', 3, 'deadline', v_dl::text, 'ack_72h_rule', true));
  assert not ((select form_keys from public.surveys where id = v_c) && (select form_keys from public.surveys where id = v_d)),
    'G2 chuẩn bị: chưa lưu mã công khai thì C và D chưa nhận ra nhau';
  perform public.fn_set_survey_public_id(v_d, v_gy);
  assert (select form_keys from public.surveys where id = v_c) && (select form_keys from public.surveys where id = v_d),
    'G2: lưu google_public_id rồi thì C và D phải cùng form';
  begin
    perform public.fn_submit_survey(v_d);
    raise exception 'G2: D gửi duyệt khi C (cùng Google Form, tài khoản khác) đang chờ duyệt phải báo FB027';
  exception when sqlstate 'FB027' then null;
  end;
  perform public.fn_set_survey_public_id(v_d, null);
  assert not ((select form_keys from public.surveys where id = v_c) && (select form_keys from public.surveys where id = v_d)),
    'G2: xóa mã công khai thì form_keys phải tính lại';

  -- ==========================================================================
  -- G3. Việc 2: tạo form mới cùng link với form ĐÃ ĐÓNG của chính mình → FB029, hướng sang Gia hạn
  -- ==========================================================================
  assert to_regprocedure('public.fn__check_form_duplicate(uuid, uuid, text, boolean)') is null
     and to_regprocedure('public.fn__check_form_duplicate(uuid, uuid, text, boolean, boolean)') is not null,
    'G3: chỉ còn 1 hàm fn__check_form_duplicate (5 tham số)';
  perform pg_temp.gh1_as(v_p1);
  v_e := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'GH1 E', 'form_url', v_sx, 'declared_minutes', 4, 'turns_needed', 3, 'deadline', v_dl::text, 'ack_72h_rule', true));
  v_row := public.fn_my_duplicate_form(v_sx, v_e, null);
  assert v_row ->> 'status' = 'closed' and (v_row ->> 'id')::uuid in (v_a, v_b2) and v_row ->> 'opened_at' is not null,
    format('G3: Kiểm tra link phải thấy form đã đóng của mình kèm ngày mở: %s', v_row);
  -- Link dài + mã đọc được khi bấm Kiểm tra: nhận ra A (A lưu mã công khai), không cần link giống chữ
  v_row := public.fn_my_duplicate_form('https://docs.google.com/forms/d/e/' || v_gx || '/viewform', v_e, v_gx);
  assert (v_row ->> 'id')::uuid = v_a, format('G3: link dài phải nhận ra A: %s', v_row);
  begin
    perform public.fn_submit_survey(v_e);
    raise exception 'G3: gửi duyệt E (cùng link form đã đóng của mình) phải báo FB029';
  exception when sqlstate 'FB029' then
    get stacked diagnostics v_msg = message_text, v_det = pg_exception_detail;
  end;
  assert v_det::uuid in (v_a, v_b2), format('G3: detail phải là id form cũ: %s', v_det);
  assert v_msg like 'USE_EXTEND: Bạn đã đăng form này trước đây (“GH1 %”, đã đóng). Gia hạn form cũ để người đã điền không phải điền lại.',
    format('G3: câu báo chưa đúng: %s', v_msg);
  assert (select status from public.surveys where id = v_e) = 'draft', 'G3: E phải vẫn là Nháp';
  -- Lúc duyệt (dữ liệu gửi trước GH1): câu báo cho người duyệt
  update public.surveys set status = 'pending_review', submitted_at = now() where id = v_e;
  perform pg_temp.gh1_as(v_adm);
  begin
    perform public.fn_admin_review_survey(v_e, 'approve', 4, null, v_ok6);
    raise exception 'G3: duyệt E phải báo FB029';
  exception when sqlstate 'FB029' then
    get stacked diagnostics v_msg = message_text;
  end;
  assert v_msg like 'USE_EXTEND: Chủ form có form “GH1 %” cùng link đã đóng. Trả về và hướng người đăng gia hạn form cũ.',
    format('G3: câu báo lúc duyệt chưa đúng: %s', v_msg);
  update public.surveys set status = 'draft', submitted_at = null where id = v_e;
  perform pg_temp.gh1_as(v_p1);
  perform public.fn_discard_survey(v_e);

  -- Form bị từ chối không chặn form mới cùng link (như FD1)
  perform pg_temp.gh1_as(v_p3);
  v_f1 := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'GH1 F1', 'form_url', 'https://forms.office.com/r/GH1F' || v_tag, 'declared_minutes', 4, 'turns_needed', 3,
    'deadline', v_dl::text, 'ack_72h_rule', true));
  perform public.fn_submit_survey(v_f1);
  perform pg_temp.gh1_as(v_adm);
  perform public.fn_admin_review_survey(v_f1, 'reject', null, 'G3: chủ đề không phù hợp', array[true, true, true, true, false, true]);
  perform pg_temp.gh1_as(v_p3);
  v_f2 := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'GH1 F2', 'form_url', 'https://forms.office.com/r/GH1F' || v_tag, 'declared_minutes', 4, 'turns_needed', 3,
    'deadline', v_dl::text, 'ack_72h_rule', true));
  assert public.fn_my_duplicate_form('https://forms.office.com/r/GH1F' || v_tag, v_f2, null) is null,
    'G3: form bị từ chối không hiện ở cảnh báo trùng';
  v_r_ := public.fn_submit_survey(v_f2);
  assert v_r_ ->> 'result' = 'pending_review', format('G3: form bị từ chối không được chặn form mới cùng link: %s', v_r_);

  -- ==========================================================================
  -- G4. Việc 3: người chỉ giữ chỗ rồi hết giờ được thấy lại form, bấm Bắt đầu thì nhận lại đúng mã cũ
  -- ==========================================================================
  perform pg_temp.gh1_as(v_h);
  v_hx := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'GH1 HX', 'form_url', 'https://forms.office.com/r/GH1HX' || v_tag, 'declared_minutes', 4, 'turns_needed', 5,
    'deadline', v_dl::text, 'ack_72h_rule', true));
  perform public.fn_submit_survey(v_hx);
  perform pg_temp.gh1_as(v_adm);
  v_r_ := public.fn_admin_review_survey(v_hx, 'approve', 4, null, v_ok6);
  assert v_r_ ->> 'result' = 'open', format('G4 chuẩn bị: HX phải mở: %s', v_r_);

  perform pg_temp.gh1_as(v_v);
  v_r_ := public.fn_start_turn(v_hx, '{}'::jsonb);
  v_code := v_r_ ->> 'code';
  assert not exists (select 1 from jsonb_array_elements(public.fn_list_surveys_for_me()) x where x ->> 'id' = v_hx::text),
    'G4: đang giữ chỗ thì không hiện HX';
  -- Hết giờ giữ chỗ, lượt vẫn ở filling (tác vụ định kỳ chưa chạy)
  update public.turns set hold_until = now() - interval '1 minute' where survey_id = v_hx and filler_id = v_v;
  assert exists (select 1 from jsonb_array_elements(public.fn_list_surveys_for_me()) x where x ->> 'id' = v_hx::text),
    'G4: hết giờ giữ chỗ thì v phải thấy lại HX';
  assert public.fn__eligible_for(v_v, v_hx), 'G4: fn__eligible_for phải cùng điều kiện với Khám phá';
  v_r_ := public.fn_start_turn(v_hx, '{}'::jsonb);
  assert v_r_ ->> 'result' = 'resumed' and v_r_ ->> 'code' = v_code, format('G4: bấm Bắt đầu phải nhận lại đúng mã cũ: %s', v_r_);
  assert (select count(*) from public.turns where survey_id = v_hx and filler_id = v_v) = 1, 'G4: không được tạo lượt thứ hai';
  -- Lượt hold_expired (tác vụ định kỳ đã chạy): quản trị thấy lại HX, nhãn taken không còn
  perform pg_temp.gh1_as(v_adm);
  v_r_ := public.fn_start_turn(v_hx, '{}'::jsonb);
  update public.turns set status = 'hold_expired', hold_until = now() - interval '1 minute'
   where survey_id = v_hx and filler_id = v_adm;
  assert exists (select 1 from jsonb_array_elements(public.fn_list_surveys_for_me()) x where x ->> 'id' = v_hx::text),
    'G4: lượt hold_expired thì quản trị phải thấy lại HX ở Khám phá';
  v_list := public.fn_admin_list_surveys();
  v_row := null;
  select x into v_row from jsonb_array_elements(v_list) x where x ->> 'id' = v_hx::text;
  assert (v_row is not null and not (v_row -> 'mismatch') ? 'taken') or (v_row is null and jsonb_array_length(v_list) >= 300),
    format('G4: nhãn taken không tính lượt hết giờ giữ chỗ: %s', v_row -> 'mismatch');
  -- Người đã gửi lượt vẫn không thấy (đối chứng)
  perform pg_temp.gh1_as(v_u);
  v_r_ := public.fn_start_turn(v_hx, '{}'::jsonb);
  perform public.fn_report_submitted((v_r_ ->> 'turn_id')::uuid);
  assert not exists (select 1 from jsonb_array_elements(public.fn_list_surveys_for_me()) x where x ->> 'id' = v_hx::text),
    'G4: người đã gửi lượt không được thấy lại HX';

  -- ==========================================================================
  -- G5. Việc 4 chuẩn bị: form M (Ngắn) đóng vì đủ 30/30, còn 2 lượt chờ, ví người đăng 20 xu
  -- ==========================================================================
  perform pg_temp.gh1_as(v_adm);
  v_n := 52 - public.wallet_available(v_p);
  if v_n <> 0 then
    perform public.fn_admin_adjust(v_p, v_n, 'GH1 kiểm thử: đặt số dư ví', gen_random_uuid());
  end if;
  perform pg_temp.gh1_as(v_p);
  v_m := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'GH1 M', 'objective', 'Mô tả cũ', 'form_url', 'https://docs.google.com/forms/d/e/' || v_gm || '/viewform',
    'declared_minutes', 4, 'turns_needed', 32, 'deadline', v_dl::text, 'ack_72h_rule', true));
  perform public.fn_submit_survey(v_m);
  perform pg_temp.gh1_as(v_adm);
  v_r_ := public.fn_admin_review_survey(v_m, 'approve', 4, null, v_ok6);
  assert v_r_ ->> 'result' = 'open' and (v_r_ ->> 'held')::int = 32, format('G5 chuẩn bị: M phải mở, giữ 32 xu: %s', v_r_);
  assert public.wallet_available(v_p) = 20, format('G5 chuẩn bị: ví p phải còn 20: %s', public.wallet_available(v_p));
  for i in 1..32 loop
    perform pg_temp.gh1_as(v_f[i]);
    v_r_ := public.fn_start_turn(v_m, '{}'::jsonb);
    v_t := (v_r_ ->> 'turn_id')::uuid;
    perform public.fn_report_submitted(v_t);
    v_tm := v_tm || v_t;
  end loop;
  perform pg_temp.gh1_as(v_p);
  v_r_ := public.fn_accept_turns(v_tm[1:30]);
  assert jsonb_array_length(v_r_ -> 'accepted') = 30, format('G5 chuẩn bị: phải chấp nhận 30 lượt: %s', v_r_);
  -- Đưa về ca "đủ 30/30 còn 2 lượt chờ" (ca thật xảy ra khi có lượt Paid hoặc lượt bị từ chối rồi khiếu nại)
  update public.surveys set turns_needed = 30 where id = v_m;
  perform public.fn_refresh_survey_status(v_m);
  assert (select status = 'closed' and close_reason = 'quota_met' from public.surveys where id = v_m),
    'G5 chuẩn bị: M phải đóng vì đủ lượt';
  assert public.wallet_available(v_p) = 20 and public.fund_free_points(v_m) = 0,
    format('G5 chuẩn bị: ví 20, quỹ trống 0: %s, %s', public.wallet_available(v_p), public.fund_free_points(v_m));
  select opened_at, share_slug into v_opened, v_slug from public.surveys where id = v_m;

  -- p từng điền form HX của h (p là người từng giúp h). h điền được M → nếu trigger Có qua có lại bắn khi M mở lại
  -- thì h sẽ có thông báo reciprocity_open cho M. Điền SAU khi M đóng để chưa có thông báo nào cho cặp (h, M).
  perform pg_temp.gh1_as(v_p);
  v_r_ := public.fn_start_turn(v_hx, '{}'::jsonb);
  perform public.fn_report_submitted((v_r_ ->> 'turn_id')::uuid);
  assert exists (select 1 from public.fn__helped_posters(v_p) hp where hp.poster_id = v_h),
    'G5 chuẩn bị: p phải là người từng giúp h';
  select count(*) into v_n from public.notifications n
  where (n.kind = 'reciprocity_open' and n.dedupe_key like 'recip:%:' || v_m::text)
     or (n.kind = 'survey_approved' and n.dedupe_key = 'survey:' || v_m::text || ':approved');

  -- ==========================================================================
  -- G6. Việc 4: các trường hợp bị chặn (không đổi gì)
  -- ==========================================================================
  -- Không phải chủ form
  perform pg_temp.gh1_as(v_q);
  begin
    perform public.fn_extend_survey(gen_random_uuid(), v_m, 10, v_dl, null, true, null);
    raise exception 'G6: người khác gia hạn phải báo FB003';
  exception when sqlstate 'FB003' then null;
  end;
  -- Form chờ duyệt, form đã bỏ: FB002
  perform pg_temp.gh1_as(v_p3);
  begin
    perform public.fn_extend_survey(gen_random_uuid(), v_f2, 10, v_dl, null, true, null);
    raise exception 'G6: gia hạn form chờ duyệt phải báo FB002';
  exception when sqlstate 'FB002' then
    get stacked diagnostics v_msg = message_text;
  end;
  assert v_msg like '%chờ duyệt%', format('G6: câu báo form chờ duyệt chưa rõ: %s', v_msg);
  perform pg_temp.gh1_as(v_p1);
  begin
    perform public.fn_extend_survey(gen_random_uuid(), v_e, 10, v_dl, null, true, null);
    raise exception 'G6: gia hạn form đã bỏ phải báo FB002';
  exception when sqlstate 'FB002' then null;
  end;
  perform pg_temp.gh1_as(v_p);
  -- Chưa xác nhận form đang nhận câu trả lời; số lượt 0; mục tiêu quá 500; hạn chót đã qua; hạn chót quá mốc
  begin
    perform public.fn_extend_survey(gen_random_uuid(), v_m, 10, v_dl, null, false, null);
    raise exception 'G6: chưa xác nhận form đang nhận câu trả lời phải báo FB004';
  exception when sqlstate 'FB004' then
    get stacked diagnostics v_msg = message_text;
  end;
  assert v_msg like '%Xác nhận form đang nhận câu trả lời%', format('G6: câu báo xác nhận chưa đúng: %s', v_msg);
  begin
    perform public.fn_extend_survey(gen_random_uuid(), v_m, 0, v_dl, null, true, null);
    raise exception 'G6: thêm 0 lượt phải báo FB004';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_extend_survey(gen_random_uuid(), v_m, 480, v_dl, null, true, null);
    raise exception 'G6: mục tiêu mới 512 lượt phải báo FB004';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_extend_survey(gen_random_uuid(), v_m, 10, now() - interval '1 hour', null, true, null);
    raise exception 'G6: hạn chót đã qua phải báo FB004';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_extend_survey(gen_random_uuid(), v_m, 10, public.fn__max_deadline() + interval '1 day', null, true, null);
    raise exception 'G6: hạn chót sau max_deadline phải báo FB021';
  exception when sqlstate 'FB021' then
    get stacked diagnostics v_msg = message_text;
  end;
  assert v_msg like 'DEADLINE_TOO_LATE:%', format('G6: phải là lỗi DEADLINE_TOO_LATE của fn__check_deadline: %s', v_msg);

  -- Ví 5 xu, xin 10 lượt: insufficient_points, max_add = 5, form vẫn Đã đóng, không ghi gì
  perform pg_temp.gh1_as(v_adm);
  perform public.fn_admin_adjust(v_p, -15, 'GH1 kiểm thử: giảm ví còn 5 xu', gen_random_uuid());
  perform pg_temp.gh1_as(v_p);
  select count(*) into v_ntx from public.point_transactions t where t.user_id = v_p;
  v_req := gen_random_uuid();
  v_r_ := public.fn_extend_survey(v_req, v_m, 10, v_dl, null, true, null);
  assert v_r_ ->> 'result' = 'insufficient_points' and (v_r_ ->> 'needed')::int = 10 and (v_r_ ->> 'available')::int = 5
     and (v_r_ ->> 'shortfall')::int = 5 and (v_r_ ->> 'max_add')::int = 5,
    format('G6: thiếu xu phải trả insufficient_points, max_add 5: %s', v_r_);
  assert (select status from public.surveys where id = v_m) = 'closed', 'G6: thiếu xu thì form vẫn Đã đóng';
  assert not exists (select 1 from public.survey_extensions where id = v_req), 'G6: thiếu xu không ghi survey_extensions';
  assert (select count(*) from public.point_transactions t where t.user_id = v_p) = v_ntx, 'G6: thiếu xu không ghi sổ xu';
  perform pg_temp.gh1_as(v_adm);
  perform public.fn_admin_adjust(v_p, 15, 'GH1 kiểm thử: trả lại ví 20 xu', gen_random_uuid());

  -- Đang có form khác Đang mở: FB005 (detail = id form đó)
  perform pg_temp.gh1_as(v_p);
  v_z := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'GH1 Z', 'form_url', 'https://forms.office.com/r/GH1Z' || v_tag, 'declared_minutes', 4, 'turns_needed', 3,
    'deadline', v_dl::text, 'ack_72h_rule', true));
  perform public.fn_submit_survey(v_z);
  perform pg_temp.gh1_as(v_adm);
  v_r_ := public.fn_admin_review_survey(v_z, 'approve', 4, null, v_ok6);
  assert v_r_ ->> 'result' = 'open', format('G6 chuẩn bị: Z phải mở: %s', v_r_);
  perform pg_temp.gh1_as(v_p);
  begin
    perform public.fn_extend_survey(gen_random_uuid(), v_m, 10, v_dl, null, true, null);
    raise exception 'G6: đang có form Z mở thì gia hạn M phải báo FB005';
  exception when sqlstate 'FB005' then
    get stacked diagnostics v_msg = message_text, v_det = pg_exception_detail;
  end;
  assert v_msg like '%“GH1 Z”%Mỗi tài khoản 1 form một lúc.' and v_det = v_z::text, format('G6: câu báo FB005 chưa đúng: %s / %s', v_msg, v_det);
  perform public.fn_close_survey(v_z, 'owner_closed');
  assert public.wallet_available(v_p) = 20, format('G6: đóng Z xong ví p phải về 20: %s', public.wallet_available(v_p));

  -- Còn lượt chờ quá 48 giờ chưa dán mã: FB030
  update public.turns set submitted_at = now() - interval '49 hours' where id = v_tm[31];
  begin
    perform public.fn_extend_survey(gen_random_uuid(), v_m, 10, v_dl, null, true, null);
    raise exception 'G6: còn lượt chờ quá 48 giờ phải báo FB030';
  exception when sqlstate 'FB030' then
    get stacked diagnostics v_msg = message_text;
  end;
  assert v_msg like 'RECONCILE_FIRST: Form còn 1 lượt chờ quá % giờ chưa đối soát.%', format('G6: câu báo FB030 chưa đúng: %s', v_msg);
  assert (select stale_pending from jsonb_to_recordset(public.fn_my_surveys()) as x(id uuid, stale_pending int) where x.id = v_m) = 1,
    'G6: fn_my_surveys phải báo 1 lượt chờ quá hạn đối soát';
  update public.turns set submitted_at = now() where id = v_tm[31];

  -- Sau các lần bị chặn: M vẫn đóng, chưa có lần gia hạn nào
  assert (select status from public.surveys where id = v_m) = 'closed'
     and not exists (select 1 from public.survey_extensions where survey_id = v_m),
    'G6: các lần bị chặn không được đổi form hay ghi lịch sử gia hạn';

  -- ==========================================================================
  -- G7. Việc 4: gia hạn M thêm 10 lượt (form có đơn gói đang giao từ đợt trước)
  -- ==========================================================================
  insert into public.boost_orders (survey_id, buyer_id, packs, points_per_turn, turns, unit_price_vnd, amount_vnd,
                                   status, transfer_code, bank_ref, activated_at, delivery_ends_at)
  values (v_m, v_p, 1, 1, 30, 1500, 45000, 'delivering', public.fn__new_transfer_code(), 'GH1' || v_tag,
          now() - interval '1 day', now() + interval '2 days')
  returning id into v_order;
  assert public.fn__boost_left(v_m) = 30, 'G7 chuẩn bị: đơn gói đang giao phải còn 30 suất';

  perform pg_temp.gh1_as(v_p);
  select count(*) into v_ntx from public.point_transactions t where t.user_id = v_p;
  v_req := gen_random_uuid();
  v_r_ := public.fn_extend_survey(v_req, v_m, 10, v_dl, 'GH1 mô tả mới', true, 12);
  assert v_r_ ->> 'result' = 'open' and (v_r_ ->> 'turns_needed')::int = 42 and (v_r_ ->> 'held')::int = 10
     and v_r_ ->> 'share_slug' = v_slug and (v_r_ ->> 'survey_id')::uuid = v_m,
    format('G7: gia hạn phải trả open, mục tiêu 42, giữ 10 xu, link cũ: %s', v_r_);
  assert (select status = 'open' and close_reason is null and closed_at is null and paused_reason is null
                 and turns_needed = 42 and opened_at = v_opened and share_slug = v_slug
                 and objective = 'GH1 mô tả mới' and deadline = v_dl
          from public.surveys where id = v_m),
    'G7: M phải Đang mở, close_reason null, mục tiêu 42, opened_at và link giữ nguyên, mô tả và hạn mới';
  assert public.wallet_available(v_p) = 10, format('G7: ví p phải còn 10: %s', public.wallet_available(v_p));
  assert public.fund_free_points(v_m) = 10, format('G7: quỹ trống phải là 10: %s', public.fund_free_points(v_m));
  assert (select count(*) from public.point_transactions t where t.user_id = v_p) = v_ntx + 1
     and exists (select 1 from public.point_transactions t where t.user_id = v_p and t.type = 'hold' and t.amount = -10
                   and t.reference_code = 'survey:' || v_m::text || ':extend:' || v_req::text),
    'G7: sổ xu phải có đúng 1 dòng giữ trước 10 xu với mã tham chiếu gia hạn';
  -- Đơn gói của đợt trước kết thúc giao lượt, không sống lại
  assert (select status = 'awaiting_settlement' and delivery_closed_at is not null from public.boost_orders where id = v_order),
    'G7: đơn gói delivering phải chuyển awaiting_settlement';
  assert public.fn__boost_left(v_m) = 0, 'G7: fn__boost_left phải về 0';
  -- Lịch sử gia hạn và nhật ký
  assert exists (select 1 from public.survey_extensions x
                 where x.id = v_req and x.survey_id = v_m and x.poster_id = v_p and x.kind = 'quick' and x.status = 'applied'
                   and x.add_turns = 10 and x.before_status = 'closed' and x.before_close_reason = 'quota_met'
                   and x.before_turns_needed = 30 and x.new_turns_needed = 42 and x.new_deadline = v_dl
                   and x.points_per_turn = 1 and x.held = 10 and x.estimated_minutes = 12 and x.objective_changed),
    'G7: survey_extensions phải ghi đủ số trước, sau';
  assert (select count(*) from public.audit_log a where a.action = 'survey_extend' and a.entity_id = v_m
            and a.actor_id = v_p and (a.details ->> 'held')::int = 10
            and a.details ->> 'reference' = 'survey:' || v_m::text || ':extend:' || v_req::text) = 1,
    'G7: audit_log phải có 1 dòng survey_extend';
  -- Báo quản trị: có câu ước tính vì 12 phút (Dài) vượt bậc xu đã chốt (4 phút, Ngắn)
  assert exists (select 1 from public.notifications n
                 where n.user_id = v_adm and n.kind = 'admin_survey_extended' and n.link = '/admin'
                   and n.dedupe_key = 'admin:survey:' || v_m::text || ':extend:' || v_req::text || ':' || v_adm::text
                   and n.body like '“GH1 M” của gh1-%@fb.local vừa gia hạn thêm 10 lượt, hạn %'
                   and n.body like '%Ước tính lúc gia hạn: 12 phút, lúc duyệt: 4 phút. Nên mở thử form.'),
    'G7: quản trị phải nhận thông báo admin_survey_extended kèm câu ước tính';
  assert not exists (select 1 from public.notifications n where n.user_id = v_p and n.kind = 'admin_survey_extended'),
    'G7: người đăng không nhận thông báo quản trị';
  -- Mở lại đi qua Tạm dừng: không có reciprocity_open hay survey_approved mới cho M (dù h điền được M)
  assert public.fn__eligible_for(v_h, v_m), 'G7 chuẩn bị: h phải điền được M (để phép thử thông báo có nghĩa)';
  select count(*) into v_n2 from public.notifications n
  where (n.kind = 'reciprocity_open' and n.dedupe_key like 'recip:%:' || v_m::text)
     or (n.kind = 'survey_approved' and n.dedupe_key = 'survey:' || v_m::text || ':approved');
  assert v_n2 = v_n, format('G7: mở lại không được tạo reciprocity_open hay survey_approved mới: trước %s, sau %s', v_n, v_n2);
  assert not exists (select 1 from public.notifications n where n.kind = 'survey_paused' and n.dedupe_key like 'survey:' || v_m::text || ':%'),
    'G7: đi qua Tạm dừng (hết quỹ) không tạo thông báo tạm dừng';
  -- fn_my_surveys: trường mới
  select x into v_row from jsonb_array_elements(public.fn_my_surveys()) x where x ->> 'id' = v_m::text;
  assert (v_row ->> 'points_per_turn')::int = 1 and (v_row ->> 'inflight')::int = 2 and (v_row ->> 'extensions')::int = 1
     and v_row ->> 'opened_at' is not null and v_row -> 'closed_at' = 'null'::jsonb and (v_row ->> 'stale_pending')::int = 0,
    format('G7: fn_my_surveys thiếu trường mới: %s', v_row);

  -- Gọi lại cùng p_request_id: không trừ thêm xu, trả kết quả cũ
  v_r_ := public.fn_extend_survey(v_req, v_m, 10, v_dl, 'GH1 mô tả mới', true, 12);
  assert (v_r_ ->> 'duplicate')::boolean and v_r_ ->> 'result' = 'open' and (v_r_ ->> 'turns_needed')::int = 42
     and (v_r_ ->> 'held')::int = 10, format('G7: gọi lại phải trả kết quả cũ kèm duplicate: %s', v_r_);
  assert public.wallet_available(v_p) = 10 and (select count(*) from public.point_transactions t where t.user_id = v_p) = v_ntx + 1
     and (select turns_needed from public.surveys where id = v_m) = 42
     and (select count(*) from public.survey_extensions where survey_id = v_m) = 1,
    'G7: gọi lại không được trừ thêm xu hay đổi mục tiêu';
  begin
    perform public.fn_extend_survey(v_req, v_z, 10, v_dl, null, true, null);
    raise exception 'G7: dùng lại mã yêu cầu cho form khác phải báo FB004';
  exception when sqlstate 'FB004' then null;
  end;

  -- Người đã gửi lượt ở đợt trước không thấy M; người chưa điền thấy và bắt đầu được
  foreach u in array array[v_f[1], v_f[31]] loop
    perform pg_temp.gh1_as(u);
    assert not exists (select 1 from jsonb_array_elements(public.fn_list_surveys_for_me()) x where x ->> 'id' = v_m::text),
      format('G7: %s đã gửi lượt ở đợt trước không được thấy M', u);
  end loop;
  perform pg_temp.gh1_as(v_w);
  assert exists (select 1 from jsonb_array_elements(public.fn_list_surveys_for_me()) x where x ->> 'id' = v_m::text),
    'G7: w chưa điền phải thấy M sau khi mở lại';
  v_r_ := public.fn_start_turn(v_m, '{}'::jsonb);
  assert v_r_ ->> 'result' = 'started', format('G7: w phải bắt đầu được M: %s', v_r_);

  -- ==========================================================================
  -- G8. Việc 4: form ĐANG MỞ 10/20 (Vừa, 2 xu mỗi lượt), thêm 5 → mục tiêu 25, quỹ tăng đúng 10 xu
  -- ==========================================================================
  perform pg_temp.gh1_as(v_adm);
  v_n := 60 - public.wallet_available(v_p2);
  if v_n <> 0 then
    perform public.fn_admin_adjust(v_p2, v_n, 'GH1 kiểm thử: đặt số dư ví', gen_random_uuid());
  end if;
  perform pg_temp.gh1_as(v_p2);
  v_o := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'GH1 O', 'form_url', 'https://forms.office.com/r/GH1O' || v_tag, 'declared_minutes', 8, 'turns_needed', 20,
    'deadline', v_dl::text, 'ack_72h_rule', true));
  perform public.fn_submit_survey(v_o);
  perform pg_temp.gh1_as(v_adm);
  v_r_ := public.fn_admin_review_survey(v_o, 'approve', 8, null, v_ok6);
  assert v_r_ ->> 'result' = 'open' and (v_r_ ->> 'points_per_turn')::int = 2, format('G8 chuẩn bị: O phải mở, 2 xu mỗi lượt: %s', v_r_);
  for i in 1..10 loop
    perform pg_temp.gh1_as(v_f[i]);
    v_r_ := public.fn_start_turn(v_o, '{}'::jsonb);
    v_t := (v_r_ ->> 'turn_id')::uuid;
    perform public.fn_report_submitted(v_t);
    v_to := v_to || v_t;
  end loop;
  perform pg_temp.gh1_as(v_p2);
  perform public.fn_accept_turns(v_to);
  assert (select count(*) from public.turns where survey_id = v_o and status = 'accepted') = 10
     and (select status from public.surveys where id = v_o) = 'open', 'G8 chuẩn bị: O phải Đang mở 10/20';
  select coalesce(sum(points_remaining), 0) into v_fund0 from public.fund_allocations where survey_id = v_o;
  select count(*) into v_ntx from public.point_transactions t where t.user_id = v_p2;
  -- Hạn chót sớm hơn hạn cũ: FB004, không đổi gì
  begin
    perform public.fn_extend_survey(gen_random_uuid(), v_o, 5, v_dl - interval '1 hour', null, true, null);
    raise exception 'G8: hạn chót sớm hơn hạn cũ phải báo FB004';
  exception when sqlstate 'FB004' then
    get stacked diagnostics v_msg = message_text;
  end;
  assert v_msg like '%không được sớm hơn hạn cũ%', format('G8: câu báo hạn chót sớm chưa đúng: %s', v_msg);
  v_req := gen_random_uuid();
  v_r_ := public.fn_extend_survey(v_req, v_o, 5, null, null, true, null);
  assert v_r_ ->> 'result' = 'open' and (v_r_ ->> 'turns_needed')::int = 25 and (v_r_ ->> 'held')::int = 10,
    format('G8: thêm 5 lượt phải ra mục tiêu 25, giữ 10 xu: %s', v_r_);
  assert (select turns_needed = 25 and deadline = v_dl and objective is null and status = 'open' from public.surveys where id = v_o),
    'G8: mục tiêu 25, hạn chót và mô tả giữ nguyên';
  assert (select coalesce(sum(points_remaining), 0) from public.fund_allocations where survey_id = v_o) = v_fund0 + 10,
    'G8: quỹ phải tăng đúng 5 × 2 = 10 xu';
  assert public.wallet_available(v_p2) = 10 and (select count(*) from public.point_transactions t where t.user_id = v_p2) = v_ntx + 1,
    format('G8: ví p2 phải còn 10 và có đúng 1 dòng giữ trước: %s', public.wallet_available(v_p2));
  assert exists (select 1 from public.survey_extensions x where x.id = v_req and x.before_status = 'open'
                   and x.before_turns_needed = 20 and x.new_turns_needed = 25 and not x.objective_changed),
    'G8: survey_extensions phải ghi lần thêm lượt của form đang mở';

  -- ==========================================================================
  -- G9. Quyền, ràng buộc, mã lỗi
  -- ==========================================================================
  assert has_function_privilege('authenticated', 'public.fn_extend_survey(uuid, uuid, integer, timestamptz, text, boolean, integer)', 'execute')
     and not has_function_privilege('anon', 'public.fn_extend_survey(uuid, uuid, integer, timestamptz, text, boolean, integer)', 'execute'),
    'G9: chỉ authenticated gọi được fn_extend_survey';
  assert has_function_privilege('authenticated', 'public.fn_set_survey_public_id(uuid, text)', 'execute')
     and not has_function_privilege('anon', 'public.fn_set_survey_public_id(uuid, text)', 'execute'),
    'G9: chỉ authenticated gọi được fn_set_survey_public_id';
  assert has_function_privilege('authenticated', 'public.fn__form_keys(text, text, text)', 'execute'),
    'G9: authenticated cần execute fn__form_keys (cột sinh tính bằng quyền người ghi)';
  assert not has_function_privilege('authenticated', 'public.fn__check_form_duplicate(uuid, uuid, text, boolean, boolean)', 'execute')
     and not has_function_privilege('authenticated', 'public.fn__filled_before(uuid, uuid)', 'execute'),
    'G9: hàm phụ không gọi thẳng được từ client';
  assert has_function_privilege('authenticated', 'public.fn_my_duplicate_form(text, uuid, text)', 'execute')
     and not has_function_privilege('anon', 'public.fn_my_duplicate_form(text, uuid, text)', 'execute'),
    'G9: quyền fn_my_duplicate_form bị đổi';
  assert not has_table_privilege('authenticated', 'public.survey_extensions', 'select')
     and not has_table_privilege('authenticated', 'public.survey_extensions', 'insert')
     and (select relrowsecurity from pg_catalog.pg_class where oid = 'public.survey_extensions'::regclass),
    'G9: survey_extensions phải bật RLS, client không đọc ghi thẳng';
  assert not has_column_privilege('authenticated', 'public.surveys', 'google_public_id', 'update'),
    'G9: client không ghi thẳng surveys.google_public_id';
  assert exists (select 1 from pg_catalog.pg_constraint c
                 where c.conrelid = 'public.notifications'::regclass and c.conname = 'notifications_kind_check'
                   and pg_catalog.pg_get_constraintdef(c.oid) like '%admin_survey_extended%'
                   and pg_catalog.pg_get_constraintdef(c.oid) like '%reciprocity_back%'),
    'G9: notifications_kind_check phải có admin_survey_extended và giữ các loại cũ';
  assert not exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
                     where n.nspname = 'public'
                       and p.proname in ('fn_extend_survey', 'fn_set_survey_public_id', 'fn__check_form_duplicate',
                                         'fn_my_duplicate_form', 'fn__form_keys')
                       and p.prosrc ~ '\mPT0[0-9]{2}\M'),
    'G9: hàm GH1 không được dùng mã lỗi PT0xx (Batch B2)';
end;
$$;

rollback;
