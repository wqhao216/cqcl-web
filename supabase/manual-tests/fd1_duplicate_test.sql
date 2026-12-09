-- Kiểm thử Batch FD1: chặn form trùng link (mã form), bỏ form Nháp/Trả về, chặn điền lại ở đợt sau.
-- Chạy sau khi đã chạy migration fd1_duplicate_form_guard. Đạt: "Success. No rows returned".
-- Không đạt: SQL Editor báo lỗi kèm mã D1 đến D8.
-- Tự bọc begin/rollback: tài khoản, form, lượt, audit_log test không được lưu lại.
-- Link form có đuôi ngẫu nhiên nên không trùng form thật đang có trên database.
begin;

do $$
declare
  v_dl    timestamptz := least(now() + interval '2 days', public.fn__max_deadline());
  v_ok6   boolean[] := array[true, true, true, true, true, true];
  v_tag   text := replace(gen_random_uuid()::text, '-', '');
  v_gid   text;                 -- mã /d/e/<id> của Google Form test
  v_u1a   text; v_u1b text; v_u1c text;   -- 3 dạng link của cùng form U1
  v_u2    text;                 -- form ngoài Google (MS Forms)
  v_adm   uuid := gen_random_uuid();   -- quản trị
  v_p     uuid := gen_random_uuid();   -- người đăng chính
  v_q     uuid := gen_random_uuid();   -- người đăng khác (cùng nhóm)
  v_r     uuid := gen_random_uuid();   -- người đăng thứ ba (D5)
  v_f1    uuid := gen_random_uuid();   -- đã điền đợt 1 (báo đã gửi)
  v_f2    uuid := gen_random_uuid();   -- chưa điền đợt 1
  v_f3    uuid := gen_random_uuid();   -- đợt 1 chỉ bắt đầu, không gửi
  v_f4    uuid := gen_random_uuid();   -- đợt 1 trượt câu bẫy trong Fillback (câu trả lời không tới Google)
  v_a uuid; v_b uuid; v_c uuid; v_e uuid; v_f uuid; v_g uuid; v_h uuid;
  v_t     uuid;
  v_r_    jsonb;
  v_list  jsonb;
  v_row   jsonb;
  v_msg   text;
  v_det   text;
  v_snap  jsonb;
  v_slug  text;
  u       uuid;
begin
  v_gid := '1FAIpQLSfd1' || v_tag;
  v_u1a := 'https://docs.google.com/forms/d/e/' || v_gid || '/viewform';
  v_u1b := v_u1a || '?usp=sf_link';
  v_u1c := 'https://docs.google.com/forms/u/1/d/e/' || v_gid || '/viewform#x';
  v_u2  := 'https://forms.office.com/r/FD1' || v_tag;

  foreach u in array array[v_adm, v_p, v_q, v_r, v_f1, v_f2, v_f3, v_f4] loop
    insert into auth.users (id, email, aud, role) values (u, 'fd1-' || u::text || '@fb.local', 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  update public.profiles set is_admin = true where id = v_adm;

  -- ==========================================================================
  -- D1. Mã form
  -- ==========================================================================
  assert public.fn__form_key(v_u1a, null) = 'g:' || v_gid, format('D1: /d/e/ phải ra g:<id>: %s', public.fn__form_key(v_u1a, null));
  assert public.fn__form_key(v_u1b, null) = public.fn__form_key(v_u1a, null), 'D1: có ?usp=sf_link phải cùng mã';
  assert public.fn__form_key(v_u1c, null) = public.fn__form_key(v_u1a, null), 'D1: có /u/1/ và # phải cùng mã';
  assert public.fn__form_key('https://docs.google.com/forms/d/e/1FAIpQLSkhac' || v_tag || '/viewform', null)
         <> public.fn__form_key(v_u1a, null), 'D1: 2 id khác nhau phải khác mã';
  assert public.fn__form_key('https://forms.gle/AbCd' || v_tag, v_gid) = 'g:' || v_gid, 'D1: có relay_form_id thì dùng g:<relay_form_id>';
  assert public.fn__form_key('https://docs.google.com/forms/d/1EditId' || v_tag || '/edit', null) = 'ge:1EditId' || v_tag,
    'D1: link sửa /d/<id>/edit phải ra ge:<id>';
  assert public.fn__form_key('https://forms.gle/AbCdEf', null) = 's:abcdef', 'D1: forms.gle phải ra s:<mã viết thường>';
  assert public.fn__form_key('https://www.Tally.so/r/wAbc/?ref=1#top', null) = 'u:tally.so/r/wAbc',
    format('D1: nền tảng khác phải ra u:host+path: %s', public.fn__form_key('https://www.Tally.so/r/wAbc/?ref=1#top', null));
  assert public.fn__form_key(null, null) is null and public.fn__form_key('  ', null) is null, 'D1: link trống phải ra null';

  -- ==========================================================================
  -- D2. Ca thật 09/12: form A bị trả về, tạo form B cùng link ở Nháp, gửi duyệt B bị chặn; bỏ A thì B qua.
  -- ==========================================================================
  perform set_config('request.jwt.claims', json_build_object('sub', v_p, 'role', 'authenticated')::text, true);
  v_a := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'FD1 form A', 'form_url', v_u1a, 'declared_minutes', 4, 'turns_needed', 3,
    'deadline', v_dl::text, 'ack_72h_rule', true));
  assert (select form_key from public.surveys where id = v_a) = 'g:' || v_gid, 'D1: cột form_key phải tự tính khi lưu nháp';
  v_r_ := public.fn_submit_survey(v_a);
  assert v_r_ ->> 'result' = 'pending_review', format('D2 chuẩn bị: A phải vào chờ duyệt: %s', v_r_);
  perform set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated')::text, true);
  v_r_ := public.fn_admin_review_survey(v_a, 'return', null, 'D2: link chưa mở được', array[false, true, true, true, true, true]);
  assert (select status from public.surveys where id = v_a) = 'returned', 'D2 chuẩn bị: A phải bị trả về';

  perform set_config('request.jwt.claims', json_build_object('sub', v_p, 'role', 'authenticated')::text, true);
  v_b := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'FD1 form B', 'form_url', v_u1b, 'declared_minutes', 4, 'turns_needed', 3,
    'deadline', v_dl::text, 'ack_72h_rule', true));
  v_snap := (select jsonb_object_agg(x.id, jsonb_build_array(public.wallet_available(x.id),
              (select count(*) from public.point_transactions t where t.user_id = x.id)))
             from unnest(array[v_p, v_q, v_r, v_f1, v_f2, v_f3, v_f4]) as x(id));
  begin
    perform public.fn_submit_survey(v_b);
    raise exception 'D2: gửi duyệt B khi A (cùng link) đang Trả về phải báo FB026';
  exception when sqlstate 'FB026' then
    get stacked diagnostics v_msg = message_text, v_det = pg_exception_detail;
  end;
  assert v_det = v_a::text, format('D2: lỗi phải kèm id form A ở detail: %s', v_det);
  assert v_msg like '%“FD1 form A”%' and v_msg like '%Trả về%' and v_msg like '%bỏ form đó trước%',
    format('D2: câu báo chưa đúng: %s', v_msg);
  assert (select status from public.surveys where id = v_b) = 'draft', 'D2: B phải vẫn là Nháp';

  -- Bỏ A rồi gửi lại B thì qua
  v_r_ := public.fn_discard_survey(v_a);
  assert v_r_ ->> 'result' = 'discarded', format('D2: bỏ A phải trả discarded: %s', v_r_);
  assert (select discarded_at from public.surveys where id = v_a) is not null, 'D2: A phải có discarded_at';
  v_r_ := public.fn_submit_survey(v_b);
  assert v_r_ ->> 'result' = 'pending_review', format('D2: bỏ A xong, B phải gửi duyệt được: %s', v_r_);

  -- ==========================================================================
  -- D7. fn_discard_survey: người khác gọi NOT_OWNER; form chờ duyệt/đang mở lỗi; form đã bỏ biến mất, không sửa được
  -- ==========================================================================
  perform set_config('request.jwt.claims', json_build_object('sub', v_q, 'role', 'authenticated')::text, true);
  begin
    perform public.fn_discard_survey(v_a);
    raise exception 'D7: người khác bỏ form phải báo FB003';
  exception when sqlstate 'FB003' then null;
  end;
  perform set_config('request.jwt.claims', json_build_object('sub', v_p, 'role', 'authenticated')::text, true);
  begin
    perform public.fn_discard_survey(v_b);
    raise exception 'D7: bỏ form đang chờ duyệt phải báo FB002';
  exception when sqlstate 'FB002' then
    get stacked diagnostics v_msg = message_text;
  end;
  assert v_msg like '%rút form về Nháp trước%', format('D7: câu báo khi bỏ form chờ duyệt chưa đúng: %s', v_msg);
  -- Bỏ lại form đã bỏ: không lỗi, không ghi thêm audit_log
  v_r_ := public.fn_discard_survey(v_a);
  assert v_r_ ->> 'result' = 'discarded', 'D7: bỏ lại form đã bỏ phải trả discarded';
  assert (select count(*) from public.audit_log where entity = 'survey' and entity_id = v_a and action = 'survey_discard') = 1,
    'D7: bỏ form chỉ ghi 1 dòng audit_log';
  assert not exists (select 1 from jsonb_array_elements(public.fn_my_surveys()) x where x ->> 'id' = v_a::text),
    'D7: form đã bỏ không được hiện trong fn_my_surveys';
  assert exists (select 1 from jsonb_array_elements(public.fn_my_surveys()) x where x ->> 'id' = v_b::text),
    'D7: form chưa bỏ vẫn phải hiện trong fn_my_surveys';
  begin
    perform public.fn_save_survey_draft(v_a, jsonb_build_object('title', 'sửa lại'));
    raise exception 'D7: lưu nháp form đã bỏ phải báo FB002';
  exception when sqlstate 'FB002' then
    get stacked diagnostics v_msg = message_text;
  end;
  assert v_msg like '%Form này đã bị bỏ.%', format('D7: câu báo lưu nháp form đã bỏ chưa đúng: %s', v_msg);
  begin
    perform public.fn_submit_survey(v_a);
    raise exception 'D7: gửi duyệt form đã bỏ phải báo FB002';
  exception when sqlstate 'FB002' then null;
  end;
  assert not has_function_privilege('anon', 'public.fn_discard_survey(uuid)', 'execute')
     and has_function_privilege('authenticated', 'public.fn_discard_survey(uuid)', 'execute'),
    'D7: chỉ authenticated gọi được fn_discard_survey';

  -- Cảnh báo sớm: fn_my_duplicate_form thấy B (chờ duyệt), không thấy A (đã bỏ)
  v_row := public.fn_my_duplicate_form(v_u1c, null, null);
  assert v_row ->> 'id' = v_b::text, format('D7: fn_my_duplicate_form phải trả form B: %s', v_row);
  assert public.fn_my_duplicate_form(v_u1c, v_b, null) is null, 'D7: loại trừ B thì không còn form trùng (A đã bỏ)';

  -- Duyệt B: form đang mở
  perform set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated')::text, true);
  v_r_ := public.fn_admin_review_survey(v_b, 'approve', 4, null, v_ok6);
  assert v_r_ ->> 'result' = 'open', format('D3 chuẩn bị: B phải mở được: %s', v_r_);

  perform set_config('request.jwt.claims', json_build_object('sub', v_p, 'role', 'authenticated')::text, true);
  begin
    perform public.fn_discard_survey(v_b);
    raise exception 'D7: bỏ form đang mở phải báo FB002';
  exception when sqlstate 'FB002' then null;
  end;
  assert (select discarded_at from public.surveys where id = v_b) is null, 'D7: form đang mở không được có discarded_at';

  -- ==========================================================================
  -- D3. Form đang mở + form mới cùng link: lỗi trùng FB025 (không phải FB005 chung chung)
  -- ==========================================================================
  v_c := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'FD1 form C', 'form_url', v_u1c, 'declared_minutes', 4, 'turns_needed', 3,
    'deadline', v_dl::text, 'ack_72h_rule', true));
  begin
    perform public.fn_submit_survey(v_c);
    raise exception 'D3: gửi duyệt C khi B cùng link đang mở phải báo FB025';
  exception when sqlstate 'FB025' then
    get stacked diagnostics v_msg = message_text, v_det = pg_exception_detail;
  end;
  assert v_det = v_b::text, format('D3: lỗi phải kèm id form B: %s', v_det);
  assert v_msg like '%“FD1 form B” đang mở%' and v_msg like '%đóng form cũ trước%', format('D3: câu báo chưa đúng: %s', v_msg);
  assert (select status from public.surveys where id = v_c) = 'draft', 'D3: C phải vẫn là Nháp';

  -- ==========================================================================
  -- D4. Tài khoản khác gửi duyệt cùng link khi form của p đang mở: FB027, không lộ tiêu đề hay id
  -- ==========================================================================
  perform set_config('request.jwt.claims', json_build_object('sub', v_q, 'role', 'authenticated')::text, true);
  v_e := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'FD1 form E', 'form_url', v_u1c, 'declared_minutes', 4, 'turns_needed', 3,
    'deadline', v_dl::text, 'ack_72h_rule', true));
  begin
    perform public.fn_submit_survey(v_e);
    raise exception 'D4: tài khoản khác gửi duyệt cùng link phải báo FB027';
  exception when sqlstate 'FB027' then
    get stacked diagnostics v_msg = message_text, v_det = pg_exception_detail;
  end;
  assert v_msg like '%đang được một tài khoản khác đăng%', format('D4: câu báo chưa đúng: %s', v_msg);
  assert v_msg not like '%FD1 form B%' and v_msg not like '%' || v_b::text || '%' and v_msg not like '%fd1-%',
    format('D4: câu báo không được lộ tiêu đề, id hay email của người kia: %s', v_msg);
  assert coalesce(v_det, '') = '', format('D4: detail phải rỗng: %s', v_det);
  -- Cảnh báo sớm chỉ nhìn form của chính mình: q không thấy form B của p
  assert public.fn_my_duplicate_form(v_u1a, v_e, null) is null, 'D4: fn_my_duplicate_form không được trả form của người khác';

  -- ==========================================================================
  -- D5. fn_review_survey chặn khi trùng phát sinh sau lúc gửi duyệt (dữ liệu cũ, chèn thẳng)
  -- ==========================================================================
  v_f := public.fn_save_survey_draft(null, jsonb_build_object(
    'title', 'FD1 form F', 'form_url', v_u2, 'declared_minutes', 4, 'turns_needed', 3,
    'deadline', v_dl::text, 'ack_72h_rule', true));
  v_r_ := public.fn_submit_survey(v_f);
  assert v_r_ ->> 'result' = 'pending_review', format('D5 chuẩn bị: F phải vào chờ duyệt: %s', v_r_);
  -- (a) Form khác của chính q cùng link, chèn thẳng ở Chờ duyệt (như dữ liệu trước FD1)
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule, submitted_at)
  values (v_q, 'pending_review', 'FD1 form H', v_u2 || '/', 4, 3, v_dl, true, now()) returning id into v_h;
  perform set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated')::text, true);
  begin
    perform public.fn_admin_review_survey(v_f, 'approve', 4, null, v_ok6);
    raise exception 'D5: duyệt F khi chủ form có H cùng link đang chờ duyệt phải báo FB025';
  exception when sqlstate 'FB025' then null;
  end;
  update public.surveys set status = 'rejected', review_note = 'D5 dọn' where id = v_h;
  -- (b) Form của tài khoản khác (r) cùng link, chèn thẳng ở Chờ duyệt
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule, submitted_at)
  values (v_r, 'pending_review', 'FD1 form G', v_u2 || '?src=nhom', 4, 3, v_dl, true, now()) returning id into v_g;
  begin
    perform public.fn_admin_review_survey(v_f, 'approve', 4, null, v_ok6);
    raise exception 'D5: duyệt F khi tài khoản khác có G cùng link đang chờ duyệt phải báo FB027';
  exception when sqlstate 'FB027' then null;
  end;
  assert (select status from public.surveys where id = v_f) = 'pending_review', 'D5: F phải vẫn chờ duyệt';
  -- Trả về và từ chối không bị chặn bởi trùng link
  v_r_ := public.fn_admin_review_survey(v_g, 'reject', null, 'D5: trùng link với form khác', array[true, true, true, true, true, false]);
  assert v_r_ ->> 'result' = 'rejected', format('D5: từ chối G không được bị chặn: %s', v_r_);

  -- D8 sau D2 đến D5: các lần bị chặn và bỏ form không đổi ví, không ghi sổ xu.
  -- (Riêng p: lần duyệt B đã giữ 3 xu vào quỹ, đúng luật; nên so p sau khi trừ đúng 3 xu và 1 dòng giữ trước.)
  assert public.wallet_available(v_q) = (v_snap -> v_q::text ->> 0)::integer
     and (select count(*) from public.point_transactions t where t.user_id = v_q) = (v_snap -> v_q::text ->> 1)::integer,
    'D8: ví và sổ xu của q không được đổi';
  assert public.wallet_available(v_r) = (v_snap -> v_r::text ->> 0)::integer
     and (select count(*) from public.point_transactions t where t.user_id = v_r) = (v_snap -> v_r::text ->> 1)::integer,
    'D8: ví và sổ xu của r không được đổi';
  assert public.wallet_available(v_p) = (v_snap -> v_p::text ->> 0)::integer - 3,
    format('D8: ví p chỉ được giảm đúng 3 xu giữ trước cho B: trước %s, sau %s', v_snap -> v_p::text ->> 0, public.wallet_available(v_p));
  assert not exists (select 1 from public.point_transactions t where t.user_id = v_p
                     and t.survey_id in (v_a, v_c)), 'D8: form A (đã bỏ) và C (bị chặn) không được có dòng sổ xu';

  -- ==========================================================================
  -- D6. Đợt mới cùng link sau khi B đóng: duyệt được; người đã điền đợt cũ bị chặn; người chưa điền vẫn điền
  -- ==========================================================================
  -- Đợt 1 (B): f1 báo đã gửi; f3 chỉ bắt đầu; f4 bắt đầu, gửi, trượt câu bẫy trong Fillback (không tới Google)
  perform set_config('request.jwt.claims', json_build_object('sub', v_f1, 'role', 'authenticated')::text, true);
  v_r_ := public.fn_start_turn(v_b, '{}'::jsonb);
  perform public.fn_report_submitted((v_r_ ->> 'turn_id')::uuid);
  perform set_config('request.jwt.claims', json_build_object('sub', v_f3, 'role', 'authenticated')::text, true);
  perform public.fn_start_turn(v_b, '{}'::jsonb);
  perform set_config('request.jwt.claims', json_build_object('sub', v_f4, 'role', 'authenticated')::text, true);
  v_r_ := public.fn_start_turn(v_b, '{}'::jsonb);
  v_t := (v_r_ ->> 'turn_id')::uuid;
  perform public.fn_report_submitted(v_t);
  -- Giống fn_relay_trap_failed ghi (route relay không gửi câu trả lời về Google khi trượt câu bẫy)
  update public.turns
     set status = 'rejected', reject_reason = 'attention_check_failed', reject_note = 'Sai 1 câu kiểm tra sự tập trung',
         rejected_at = now(), decided_by = 'auto_check', decided_at = now()
   where id = v_t;

  perform set_config('request.jwt.claims', json_build_object('sub', v_p, 'role', 'authenticated')::text, true);
  perform public.fn_close_survey(v_b, 'owner_closed');
  assert (select status from public.surveys where id = v_b) = 'closed', 'D6 chuẩn bị: B phải đóng';

  -- Form C (cùng link, đang Nháp) gửi duyệt được vì B đã đóng
  v_r_ := public.fn_submit_survey(v_c);
  assert v_r_ ->> 'result' = 'pending_review', format('D6: C phải gửi duyệt được khi B đã đóng: %s', v_r_);
  perform set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated')::text, true);
  v_r_ := public.fn_admin_review_survey(v_c, 'approve', 4, null, v_ok6);
  assert v_r_ ->> 'result' = 'open', format('D6: C phải duyệt được: %s', v_r_);
  v_slug := v_r_ ->> 'share_slug';

  -- Quản trị thấy nhãn trùng: C trùng với B (đóng) và E (Nháp của q), không tính A (đã bỏ); A vẫn hiện, xếp sau cùng
  v_list := public.fn_admin_list_surveys();
  select x into v_row from jsonb_array_elements(v_list) x where x ->> 'id' = v_c::text;
  assert jsonb_array_length(v_row -> 'duplicates') = 2
     and exists (select 1 from jsonb_array_elements(v_row -> 'duplicates') d where d ->> 'id' = v_b::text)
     and exists (select 1 from jsonb_array_elements(v_row -> 'duplicates') d where d ->> 'id' = v_e::text)
     and not exists (select 1 from jsonb_array_elements(v_row -> 'duplicates') d where d ->> 'id' = v_a::text),
    format('D6: duplicates của C phải gồm B và E, không gồm A: %s', v_row -> 'duplicates');
  -- Danh sách tối đa 300 form; database thật có từ 300 form trở lên thì A (xếp sau cùng) có thể bị cắt, bỏ qua ý này
  v_row := null;
  select x into v_row from jsonb_array_elements(v_list) x where x ->> 'id' = v_a::text;
  assert (v_row is not null and v_row ->> 'discarded_at' is not null and jsonb_array_length(v_row -> 'duplicates') = 0)
      or (v_row is null and jsonb_array_length(v_list) >= 300),
    format('D6: A (đã bỏ) phải hiện với discarded_at, không gắn nhãn trùng: %s', v_row);

  -- f1 (đã báo gửi ở đợt 1): không thấy C, không bắt đầu được, trang chia sẻ báo filled_before
  perform set_config('request.jwt.claims', json_build_object('sub', v_f1, 'role', 'authenticated')::text, true);
  assert not exists (select 1 from jsonb_array_elements(public.fn_list_surveys_for_me()) x where x ->> 'id' = v_c::text),
    'D6: f1 đã điền đợt 1 không được thấy C trong danh sách';
  assert (public.fn_get_survey_by_slug(v_slug) ->> 'filled_before')::boolean, 'D6: trang chia sẻ phải báo filled_before cho f1';
  v_snap := (select jsonb_object_agg(x.id, jsonb_build_array(public.wallet_available(x.id),
              (select count(*) from public.point_transactions t where t.user_id = x.id)))
             from unnest(array[v_p, v_f1]) as x(id));
  begin
    perform public.fn_start_turn(v_c, '{}'::jsonb);
    raise exception 'D6: f1 bắt đầu lượt ở C phải báo FB028';
  exception when sqlstate 'FB028' then
    get stacked diagnostics v_msg = message_text;
  end;
  assert v_msg = 'FILLED_BEFORE: Bạn đã điền form này ở một đợt trước nên không điền lại được.', format('D6: câu báo chưa đúng: %s', v_msg);
  assert not exists (select 1 from public.turns where survey_id = v_c and filler_id = v_f1), 'D6: f1 không được có lượt ở C';
  assert v_snap = (select jsonb_object_agg(x.id, jsonb_build_array(public.wallet_available(x.id),
              (select count(*) from public.point_transactions t where t.user_id = x.id)))
             from unnest(array[v_p, v_f1]) as x(id)), 'D8: lần bắt đầu bị chặn không được đổi ví hay sổ xu';

  -- f2 (chưa điền), f3 (chỉ bắt đầu), f4 (trượt câu bẫy trong Fillback): vẫn thấy C và bắt đầu được
  foreach u in array array[v_f2, v_f3, v_f4] loop
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    assert exists (select 1 from jsonb_array_elements(public.fn_list_surveys_for_me()) x where x ->> 'id' = v_c::text),
      format('D6: %s phải thấy C trong danh sách', u);
    assert not (public.fn_get_survey_by_slug(v_slug) ->> 'filled_before')::boolean, format('D6: %s không được bị báo filled_before', u);
    v_r_ := public.fn_start_turn(v_c, '{}'::jsonb);
    assert v_r_ ->> 'result' = 'started', format('D6: %s phải bắt đầu được lượt ở C: %s', u, v_r_);
  end loop;

  -- Quản trị chưa điền đợt nào: không có lý do filled_before
  perform set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated')::text, true);
  select x into v_row from jsonb_array_elements(public.fn_admin_list_surveys()) x where x ->> 'id' = v_c::text;
  assert not (v_row -> 'mismatch') ? 'filled_before', 'D6: quản trị chưa điền thì không có filled_before';

  -- Quyền: hàm phụ không gọi thẳng được từ client
  assert not has_function_privilege('authenticated', 'public.fn__filled_before(uuid, uuid)', 'execute')
     and not has_function_privilege('authenticated', 'public.fn__check_form_duplicate(uuid, uuid, text, boolean)', 'execute')
     and has_function_privilege('authenticated', 'public.fn_my_duplicate_form(text, uuid, text)', 'execute')
     and not has_function_privilege('anon', 'public.fn_my_duplicate_form(text, uuid, text)', 'execute'),
    'Quyền hàm FD1 chưa đúng';
end;
$$;

rollback;
