-- Kiểm thử Batch A2: nhãn tài khoản và form, điều chỉnh xu tay, số liệu quản trị loại test và tách seed.
-- Tự bọc begin/rollback nên không để lại dữ liệu. Chạy sau khi đã db push migration a2_labels_adjust.
-- Đạt: "Success. No rows returned". Không đạt: SQL Editor báo lỗi kèm mã X1 đến X12.
begin;

do $$
declare
  v_admin  uuid := gen_random_uuid();
  v_u      uuid := gen_random_uuid();  -- người dùng thật
  v_t      uuid := gen_random_uuid();  -- sẽ gắn nhãn test
  v_req    uuid := gen_random_uuid();
  v_s1     uuid;
  v_s2     uuid;
  v_s3     uuid;
  v_s4     uuid;
  v_r      jsonb;
  v_m0     jsonb;
  v_m1     jsonb;
  v_m2     jsonb;
  v_miss   text[];
  v_bal    integer;
  v_n      integer;
  u        uuid;
begin
  -- Chuẩn bị: 3 tài khoản đã hoàn tất hồ sơ (mỗi người có 10 xu khởi đầu, hạn 30 ngày)
  foreach u in array array[v_admin, v_u, v_t] loop
    insert into auth.users (id, email, aud, role) values (u, 'a2-' || u::text || '@fb.local', 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  update public.profiles set is_admin = true, is_team_member = true where id = v_admin;

  -- X1. Người không phải quản trị không gọi được hàm nào (FB015)
  perform set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  begin
    perform public.fn_admin_label_accounts(array['x@fb.local'], 'test');
    raise exception 'X1: fn_admin_label_accounts phải FB015';
  exception when sqlstate 'FB015' then null;
  end;
  begin
    perform public.fn_admin_set_survey_label(gen_random_uuid(), 'seed', true);
    raise exception 'X1: fn_admin_set_survey_label phải FB015';
  exception when sqlstate 'FB015' then null;
  end;
  begin
    perform public.fn_admin_find_user('x@fb.local');
    raise exception 'X1: fn_admin_find_user phải FB015';
  exception when sqlstate 'FB015' then null;
  end;
  begin
    perform public.fn_admin_adjust(v_u, 50, 'tự cộng cho mình', gen_random_uuid());
    raise exception 'X1: fn_admin_adjust phải FB015';
  exception when sqlstate 'FB015' then null;
  end;
  begin
    perform public.fn_admin_metrics();
    raise exception 'X1: fn_admin_metrics phải FB015';
  exception when sqlstate 'FB015' then null;
  end;
  assert public.wallet_available(v_u) = 10, 'X1: người thường gọi thử không được đổi số dư';
  assert not has_function_privilege('anon', 'public.fn_admin_adjust(uuid, integer, text, uuid)', 'execute'), 'X1: anon không gọi được fn_admin_adjust';
  assert not has_function_privilege('anon', 'public.fn_admin_label_accounts(text[], text)', 'execute'), 'X1: anon không gọi được fn_admin_label_accounts';
  assert not has_function_privilege('anon', 'public.fn_admin_set_survey_label(uuid, text, boolean)', 'execute'), 'X1: anon không gọi được fn_admin_set_survey_label';
  assert not has_function_privilege('anon', 'public.fn_admin_find_user(text)', 'execute'), 'X1: anon không gọi được fn_admin_find_user';
  assert not has_function_privilege('authenticated', 'public.tg_surveys_test_title()', 'execute'), 'X1: không ai gọi trực tiếp trigger';
  assert not has_column_privilege('authenticated', 'public.profiles', 'is_test', 'update'), 'X1: client không tự sửa profiles.is_test';
  assert not has_column_privilege('authenticated', 'public.surveys', 'is_test', 'update'), 'X1: client không tự sửa surveys.is_test';
  assert not has_column_privilege('authenticated', 'public.surveys', 'is_seed', 'insert'), 'X1: client không tự đặt surveys.is_seed';

  -- Từ đây là quản trị viên
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated')::text, true);
  v_m0 := public.fn_admin_metrics();

  -- X2. Cộng 5 xu: lô earned hạn 24 tháng, sổ ghi admin_adjust kèm lý do, audit_log có dòng
  v_r := public.fn_admin_adjust(v_u, 5, 'Bù lượt lỗi kỹ thuật', v_req);
  assert (v_r ->> 'duplicate')::boolean = false and (v_r ->> 'available')::int = 15, 'X2: cộng 5 xu phải ra 15, nhận ' || v_r::text;
  assert exists (select 1 from public.point_batches b where b.user_id = v_u and b.source = 'earned' and b.remaining = 5
                 and b.source_ref = 'admin:' || v_req::text
                 and b.expires_at between now() + interval '24 months' - interval '1 minute' and now() + interval '24 months'),
    'X2: phải có lô earned 5 xu hạn 24 tháng';
  assert exists (select 1 from public.point_transactions t where t.user_id = v_u and t.type = 'admin_adjust' and t.amount = 5
                 and t.reference_code = 'admin:' || v_req::text and t.reason = 'Bù lượt lỗi kỹ thuật' and t.actor_id = v_admin),
    'X2: sổ phải ghi admin_adjust 5 xu, lý do, người làm';
  assert exists (select 1 from public.audit_log a where a.action = 'admin_adjust' and a.entity_id = v_u and a.actor_id = v_admin
                 and a.reason = 'Bù lượt lỗi kỹ thuật' and (a.details ->> 'amount')::int = 5),
    'X2: audit_log phải có dòng điều chỉnh';

  -- X3. Gọi lại cùng p_request_id (bấm 2 lần): không ghi thêm, số dư giữ nguyên
  v_r := public.fn_admin_adjust(v_u, 5, 'Bù lượt lỗi kỹ thuật', v_req);
  assert (v_r ->> 'duplicate')::boolean, 'X3: lần 2 phải trả duplicate';
  select count(*) into v_n from public.point_transactions t where t.reference_code = 'admin:' || v_req::text;
  assert v_n = 1, 'X3: sổ chỉ được có 1 dòng cho 1 mã yêu cầu, đang có ' || v_n;
  assert public.wallet_available(v_u) = 15, 'X3: số dư phải giữ 15';
  select count(*) into v_n from public.audit_log a where a.action = 'admin_adjust' and a.entity_id = v_u;
  assert v_n = 1, 'X3: audit_log chỉ 1 dòng';

  -- X4. Trừ quá số dư: FB001, không trừ gì
  begin
    perform public.fn_admin_adjust(v_u, -16, 'Thu hồi xu cộng nhầm', gen_random_uuid());
    raise exception 'X4: trừ quá số dư phải FB001';
  exception when sqlstate 'FB001' then null;
  end;
  assert public.wallet_available(v_u) = 15, 'X4: trừ lỗi thì số dư phải giữ 15';

  -- X5. Trừ 12 xu: lô gần hết hạn trước (10 xu khởi đầu hạn 30 ngày), rồi 2 xu từ lô earned 24 tháng
  v_r := public.fn_admin_adjust(v_u, -12, 'Thu hồi xu cộng nhầm', gen_random_uuid());
  assert (v_r ->> 'available')::int = 3, 'X5: còn 3 xu, nhận ' || v_r::text;
  assert (select remaining from public.point_batches where user_id = v_u and source = 'starter') = 0, 'X5: lô khởi đầu phải bị trừ hết trước';
  assert (select remaining from public.point_batches where user_id = v_u and source = 'earned') = 3, 'X5: lô earned còn 3';
  assert exists (select 1 from public.point_transactions t where t.user_id = v_u and t.type = 'admin_adjust' and t.amount = -12
                 and jsonb_array_length(t.batch_breakdown) = 2), 'X5: sổ ghi -12 kèm 2 lô';
  -- Trừ đúng bằng số dư thì được, về 0 (không âm)
  perform public.fn_admin_adjust(v_u, -3, 'Thu hồi phần còn lại', gen_random_uuid());
  assert public.wallet_available(v_u) = 0, 'X5: trừ hết phải về 0';
  begin
    perform public.fn_admin_adjust(v_u, -1, 'Thu hồi thêm 1 xu', gen_random_uuid());
    raise exception 'X5: số dư 0 mà trừ tiếp phải FB001';
  exception when sqlstate 'FB001' then null;
  end;

  -- X6. Tự điều chỉnh cho chính mình: FB016
  begin
    perform public.fn_admin_adjust(v_admin, 50, 'Tự cộng cho mình', gen_random_uuid());
    raise exception 'X6: tự điều chỉnh phải FB016';
  exception when sqlstate 'FB016' then null;
  end;
  assert public.wallet_available(v_admin) = 10, 'X6: số dư quản trị viên phải giữ nguyên';

  -- X7. Thiếu dữ liệu: lý do dưới 5 ký tự, số xu 0, thiếu mã yêu cầu
  begin
    perform public.fn_admin_adjust(v_u, 5, ' abc ', gen_random_uuid());
    raise exception 'X7: lý do dưới 5 ký tự phải FB004';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_admin_adjust(v_u, 0, 'Lý do đủ dài', gen_random_uuid());
    raise exception 'X7: 0 xu phải FB004';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_admin_adjust(v_u, 5, 'Lý do đủ dài', null);
    raise exception 'X7: thiếu p_request_id phải FB004';
  exception when sqlstate 'FB004' then null;
  end;

  -- X8. Tra người dùng theo email (không phân biệt hoa thường)
  v_r := public.fn_admin_find_user(upper('a2-' || v_u::text || '@fb.local'));
  assert (v_r ->> 'id')::uuid = v_u and (v_r ->> 'available')::int = 0 and not (v_r ->> 'is_self')::boolean, 'X8: phải tìm ra người dùng';
  assert public.fn_admin_find_user('khong-co@fb.local') is null, 'X8: email không có thì trả null';

  -- X9. Gắn nhãn tài khoản: trả về email không tìm thấy, bấm lại không ghi audit thêm, nhãn sai thì FB004
  v_miss := public.fn_admin_label_accounts(
    array['  ' || upper('a2-' || v_t::text || '@fb.local') || ' ', 'khong-co@fb.local', ''], 'test');
  assert v_miss = array['khong-co@fb.local'], 'X9: phải trả đúng email không tìm thấy, nhận ' || coalesce(v_miss::text, 'null');
  assert (select is_test and not is_team_member from public.profiles where id = v_t), 'X9: tài khoản phải có is_test';
  perform public.fn_admin_label_accounts(array['a2-' || v_t::text || '@fb.local'], 'test');
  select count(*) into v_n from public.audit_log a where a.action = 'label_test' and a.entity_id = v_t;
  assert v_n = 1, 'X9: gắn lại nhãn đã có không ghi thêm audit, đang có ' || v_n;
  begin
    perform public.fn_admin_label_accounts(array['a2-' || v_u::text || '@fb.local'], 'admin');
    raise exception 'X9: nhãn lạ phải FB004';
  exception when sqlstate 'FB004' then null;
  end;
  v_m1 := public.fn_admin_metrics();
  assert (v_m1 -> 'users' ->> 'signed_up')::int = (v_m0 -> 'users' ->> 'signed_up')::int - 1,
    'X9: gắn test xong thì số người đăng ký phải giảm 1';

  -- X10. Tiêu đề bắt đầu "[TEST]" tự có is_test, khi tạo và khi đổi tiêu đề
  insert into public.surveys (poster_id, title) values (v_u, 'A2 form thật') returning id into v_s1;
  insert into public.surveys (poster_id, title) values (v_t, 'A2 form của tài khoản test') returning id into v_s2;
  insert into public.surveys (poster_id, title) values (v_u, '  [test] A2 thử') returning id into v_s3;
  insert into public.surveys (poster_id, title) values (v_u, 'A2 form seed') returning id into v_s4;
  assert (select is_test from public.surveys where id = v_s3), 'X10: tiêu đề [test] khi tạo phải is_test';
  assert not (select is_test from public.surveys where id = v_s1), 'X10: form thường không is_test';
  update public.surveys set title = '[TEST] đổi tên' where id = v_s4;
  assert (select is_test from public.surveys where id = v_s4), 'X10: đổi tiêu đề sang [TEST] phải is_test';

  -- X11. Gắn nhãn form: bật seed, tắt test (quản trị tắt tay được), không tìm thấy thì FB002
  v_r := public.fn_admin_set_survey_label(v_s4, 'test', false);
  assert not (v_r ->> 'is_test')::boolean, 'X11: tắt test phải được';
  v_r := public.fn_admin_set_survey_label(v_s4, 'seed', true);
  assert (v_r ->> 'is_seed')::boolean and not (v_r ->> 'is_test')::boolean, 'X11: bật seed phải được';
  assert exists (select 1 from public.audit_log a where a.action = 'label_seed' and a.entity_id = v_s4 and a.actor_id = v_admin),
    'X11: audit_log phải có dòng gắn seed';
  begin
    perform public.fn_admin_set_survey_label(gen_random_uuid(), 'seed', true);
    raise exception 'X11: form không có phải FB002';
  exception when sqlstate 'FB002' then null;
  end;
  begin
    perform public.fn_admin_set_survey_label(v_s4, 'team', true);
    raise exception 'X11: nhãn form lạ phải FB004';
  exception when sqlstate 'FB004' then null;
  end;

  -- X12. Số liệu: chỉ đếm form thật và lượt thật; form test, tài khoản test không tính; seed tách riêng
  insert into public.turns (survey_id, filler_id, code, points, hold_until) values
    (v_s1, v_t, 'AAAAA2', 1, now() + interval '1 hour'),   -- tài khoản test điền form thật: không tính
    (v_s3, v_t, 'AAAAA3', 1, now() + interval '1 hour'),   -- form test: không tính
    (v_s4, v_t, 'AAAAA4', 1, now() + interval '1 hour'),   -- tài khoản test điền form seed: không tính
    (v_s4, v_admin, 'AAAAA5', 1, now() + interval '1 hour'); -- thành viên nhóm: không tính
  -- Người dùng thật thứ hai điền form (chưa onboarding vẫn là người đăng ký thật)
  u := gen_random_uuid();
  insert into auth.users (id, email, aud, role) values (u, 'a2-' || u::text || '@fb.local', 'authenticated', 'authenticated');
  insert into public.turns (survey_id, filler_id, code, points, hold_until) values
    (v_s1, u, 'BBBBB7', 1, now() + interval '1 hour'),     -- tính vào số chính
    (v_s3, u, 'BBBBB3', 1, now() + interval '1 hour'),     -- form test: không tính
    (v_s4, u, 'BBBBB4', 1, now() + interval '1 hour');     -- form seed: tính vào 'seed'
  v_m2 := public.fn_admin_metrics();

  select coalesce(sum(value::int), 0) into v_n from jsonb_each_text(v_m2 -> 'surveys');
  assert v_n = (select coalesce(sum(value::int), 0) from jsonb_each_text(v_m1 -> 'surveys')) + 1,
    'X12: số form chính chỉ tăng 1 (form thật), không tính form test, form của tài khoản test và form seed';
  assert (v_m2 -> 'turns' ->> 'started')::int = (v_m1 -> 'turns' ->> 'started')::int + 1,
    'X12: số lượt chính chỉ tăng 1, nhận ' || (v_m2 -> 'turns')::text;
  select coalesce(sum(value::int), 0) into v_n from jsonb_each_text(v_m2 -> 'seed' -> 'surveys');
  assert v_n = (select coalesce(sum(value::int), 0) from jsonb_each_text(v_m1 -> 'seed' -> 'surveys')) + 1,
    'X12: form seed phải nằm trong khóa seed';
  assert (v_m2 -> 'seed' -> 'turns' ->> 'started')::int = (v_m1 -> 'seed' -> 'turns' ->> 'started')::int + 1,
    'X12: lượt form seed chỉ tính lượt của người dùng thật';
  assert (v_m2 -> 'users' ->> 'signed_up')::int = (v_m1 -> 'users' ->> 'signed_up')::int + 1,
    'X12: người dùng thật mới phải được đếm';
  assert (v_m2 -> 'excluded' ->> 'test_surveys')::int = (v_m1 -> 'excluded' ->> 'test_surveys')::int + 1,
    'X12: excluded.test_surveys phải tăng 1 (form [test])';
  assert jsonb_array_length(v_m2 -> 'daily') = 14, 'X12: vẫn giữ chuỗi 14 ngày';
end;
$$;

rollback;
