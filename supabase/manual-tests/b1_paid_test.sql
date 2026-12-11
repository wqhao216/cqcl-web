-- Kiểm thử Batch B1a: Gói Tăng tốc bán suất lượt (T15 đến T20 của Product Document, ví dụ Bảng 6).
-- Chạy sau khi đã db push migration b1a_paid_turns. Đạt: "Success. No rows returned". Không đạt: báo lỗi kèm mã P0 đến P9.
-- Tự bọc begin/rollback: tài khoản, form, lượt, đơn, giao dịch test không được lưu lại.
-- Cờ thu tiền app_settings.paid_enabled KHÔNG bị đổi: test gọi hàm nội bộ fn__create_boost_order (bỏ qua bước kiểm cờ),
-- còn RPC fn_create_boost_order được kiểm là vẫn bị chặn vì cờ tắt.
-- P7, P8 gọi fn_run_deadlines và fn_run_boost_orders: chạy trên cả dữ liệu thật trong giao dịch này nhưng rollback.
-- Đếm người phù hợp có tính cả người dùng thật có lượt gần đây; test kiểm trước số đó đủ nhỏ (Chuẩn bị).
begin;

do $$
declare
  v_secret text;
  v_dl     timestamptz := least(now() + interval '5 days', public.fn__max_deadline());
  v_a      uuid := gen_random_uuid();   -- quản trị
  v_pS     uuid := gen_random_uuid();   -- form S: Ngắn, ví dụ Bảng 6 và T19
  v_pM     uuid := gen_random_uuid();   -- form M: Vừa
  v_pL     uuid := gen_random_uuid();   -- form L: Dài, T18 và T20
  v_pF     uuid := gen_random_uuid();   -- form F: thiếu cung (T15), sai lệch thanh toán (T17)
  v_pG     uuid := gen_random_uuid();   -- form G: có câu sàng lọc, quản trị đạt cung
  v_pG2    uuid := gen_random_uuid();   -- form G2: có câu sàng lọc, quản trị không đạt cung
  v_f      uuid[] := '{}';
  v_s      uuid; v_m uuid; v_l uuid; v_fs uuid; v_g uuid; v_g2 uuid; v_h uuid;
  v_oS     uuid; v_oM uuid; v_oL uuid; v_oF uuid; v_oG uuid; v_oG2 uuid; v_fix uuid;
  v_t      uuid[];
  v_tid    uuid;
  v_r      jsonb;
  v_m0     jsonb;
  v_m1     jsonb;
  v_e0     integer;
  v_n      integer;
  v_w0     integer;
  v_w1     integer;
  v_cap    integer;
  v_txt    text;
  u        uuid;
  i        integer;
begin
  select value into v_secret from public.app_secrets where name = 'plugin';
  assert v_secret is not null, 'Chuẩn bị: thiếu app_secrets.plugin';
  assert coalesce((select value from public.app_settings where name = 'paid_enabled'), 'false') = 'false',
    'Chuẩn bị: cờ thu tiền paid_enabled phải đang tắt';

  for i in 1 .. 62 loop
    v_f := v_f || gen_random_uuid();
  end loop;
  foreach u in array array[v_a, v_pS, v_pM, v_pL, v_pF, v_pG, v_pG2] || v_f loop
    insert into auth.users (id, email, aud, role) values (u, 'b1-' || u::text || '@fb.local', 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  update public.profiles set is_admin = true, is_team_member = true where id = v_a;
  perform set_config('request.jwt.claims', '', true);

  -- Người điền có 1 lần bấm Bắt đầu hôm qua (ở form phụ H) để được tính là người phù hợp
  insert into public.surveys (poster_id, status, title, declared_minutes, turns_needed, deadline)
  values (v_a, 'draft', 'B1 H', 4, 1, v_dl) returning id into v_h;
  i := 0;
  foreach u in array v_f loop
    i := i + 1;
    insert into public.turns (survey_id, filler_id, code, status, points, started_at, hold_until)
    values (v_h, u, 'HB' || translate(lpad(i::text, 4, '0'), '01', 'AB'), 'hold_expired', 1,
            now() - interval '1 day', now() - interval '23 hours');
  end loop;

  -- Form: S Ngắn 10 lượt Free (10 xu), M Vừa 2 lượt (4 xu), L Dài 3 lượt (9 xu), F Ngắn, G và G2 có câu sàng lọc
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule)
  values (v_pS, 'pending_review', 'B1 S', 'https://forms.office.com/r/B1S', 4, 10, v_dl, true) returning id into v_s;
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule)
  values (v_pM, 'pending_review', 'B1 M', 'https://forms.office.com/r/B1M', 7, 2, v_dl, true) returning id into v_m;
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule)
  values (v_pL, 'pending_review', 'B1 L', 'https://forms.office.com/r/B1L', 12, 3, v_dl, true) returning id into v_l;
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule)
  values (v_pF, 'pending_review', 'B1 F', 'https://forms.office.com/r/B1F', 4, 2, v_dl, true) returning id into v_fs;
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule,
                              screening_questions)
  values (v_pG, 'pending_review', 'B1 G', 'https://forms.office.com/r/B1G', 4, 2, v_dl, true,
          '[{"id": "q1", "text": "Bạn đang đi làm thêm?", "pass_answer": true}]'::jsonb) returning id into v_g;
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule,
                              screening_questions)
  values (v_pG2, 'pending_review', 'B1 G2', 'https://forms.office.com/r/B1G2', 4, 2, v_dl, true,
          '[{"id": "q1", "text": "Bạn đang đi làm thêm?", "pass_answer": true}]'::jsonb) returning id into v_g2;
  perform public.hold_to_fund(v_s, 10, 'survey:' || v_s || ':open');
  perform public.hold_to_fund(v_m, 4, 'survey:' || v_m || ':open');
  perform public.hold_to_fund(v_l, 9, 'survey:' || v_l || ':open');
  perform public.hold_to_fund(v_fs, 2, 'survey:' || v_fs || ':open');
  perform public.hold_to_fund(v_g, 2, 'survey:' || v_g || ':open');
  perform public.hold_to_fund(v_g2, 2, 'survey:' || v_g2 || ':open');
  update public.surveys
     set status = 'open', share_slug = 'B1' || substr(id::text, 1, 8), opened_at = now(),
         approved_minutes = case id when v_m then 7 when v_l then 12 else 4 end
   where id in (v_s, v_m, v_l, v_fs, v_g, v_g2);
  assert (select points_per_turn from public.surveys where id = v_m) = 2
     and (select points_per_turn from public.surveys where id = v_l) = 3, 'Chuẩn bị: M là 2 xu, L là 3 xu mỗi lượt';

  -- P0. Quyền, cờ thu tiền, luồng cũ đã bỏ
  assert not has_table_privilege('authenticated', 'public.boost_orders', 'select')
     and not has_table_privilege('anon', 'public.boost_orders', 'select')
     and not has_table_privilege('authenticated', 'public.boost_orders', 'insert'), 'P0: client không đọc ghi trực tiếp boost_orders';
  assert not has_function_privilege('authenticated', 'public.fn__create_boost_order(uuid, uuid, integer)', 'execute')
     and not has_function_privilege('authenticated', 'public.fn__grant_paid_turn(uuid)', 'execute')
     and not has_function_privilege('anon', 'public.fn_create_boost_order(uuid, integer)', 'execute')
     and has_function_privilege('authenticated', 'public.fn_create_boost_order(uuid, integer)', 'execute'),
    'P0: quyền hàm đơn gói sai';
  assert to_regprocedure('public.fn_admin_confirm_purchase(uuid)') is null
     and to_regprocedure('public.fn_create_purchase_request(uuid, integer, text)') is null
     and not exists (select 1 from pg_trigger where tgname = 'boost_bonus'), 'P0: luồng cũ cộng lô purchased phải bị bỏ';
  perform set_config('request.jwt.claims', json_build_object('sub', v_pS, 'role', 'authenticated')::text, true);
  begin
    perform public.fn_create_boost_order(v_s, 1);
    raise exception 'P0: cờ thu tiền tắt thì RPC tạo đơn phải bị chặn';
  exception when sqlstate 'FB002' then null;
  end;
  begin
    perform public.fn_run_boost_orders('sai-ma');
    raise exception 'P0: sai mã bí mật phải bị chặn';
  exception when others then
    if sqlerrm like 'P0:%' then raise; end if;
  end;

  -- P1 (T15). Thiếu cung: không cấp QR, ghi offer_blocked, lưu ảnh chụp số liệu cung
  v_r := public.fn__boost_supply(v_fs, 150);
  v_e0 := (v_r ->> 'eligible')::int;
  assert v_e0 >= 62, format('P1: 62 người điền test phải được tính, đang %s', v_e0);
  assert v_e0 < 120, format('Chuẩn bị: production có %s người phù hợp, quá nhiều để test thiếu cung', v_e0);
  assert (v_r ->> 'required')::int = 300, format('P1: 5 gói Ngắn cần 2 x 150 = 300 người: %s', v_r);
  -- Ai không được tính: tài khoản test, thành viên nhóm, người đã có lượt ở form, người trong danh sách loại trừ,
  -- người không bấm Bắt đầu trong 3 ngày, người không khớp tiêu chí
  update public.profiles set is_test = true where id = v_f[62];
  assert (public.fn__boost_supply(v_fs, 1) ->> 'eligible')::int = v_e0 - 1, 'P1: tài khoản test không được tính';
  update public.profiles set is_test = false, is_team_member = true where id = v_f[62];
  assert (public.fn__boost_supply(v_fs, 1) ->> 'eligible')::int = v_e0 - 1, 'P1: thành viên nhóm không được tính';
  update public.profiles set is_team_member = false where id = v_f[62];
  update public.surveys set excluded_emails = array[(select email from public.profiles where id = v_f[61])] where id = v_fs;
  assert (public.fn__boost_supply(v_fs, 1) ->> 'eligible')::int = v_e0 - 1, 'P1: người trong danh sách loại trừ không được tính';
  update public.surveys set excluded_emails = '{}' where id = v_fs;
  update public.turns set started_at = now() - interval '4 days' where survey_id = v_h and filler_id = v_f[60];
  assert (public.fn__boost_supply(v_fs, 1) ->> 'eligible')::int = v_e0 - 1, 'P1: không bấm Bắt đầu trong 3 ngày thì không tính';
  update public.turns set started_at = now() - interval '1 day' where survey_id = v_h and filler_id = v_f[60];
  update public.surveys set target_criteria = '{"years": [4]}'::jsonb where id = v_fs;
  assert (public.fn__boost_supply(v_fs, 1) ->> 'eligible')::int <= v_e0 - 62, 'P1: không khớp tiêu chí hồ sơ thì không tính';
  update public.surveys set target_criteria = '{}'::jsonb where id = v_fs;
  v_r := public.fn__create_boost_order(v_pF, v_fs, 5);
  assert v_r ->> 'status' = 'supply_failed' and v_r ->> 'transfer_code' is null, format('P1: thiếu cung phải supply_failed, không QR: %s', v_r);
  v_oF := (v_r ->> 'id')::uuid;
  assert (select transfer_code is null and qr_expires_at is null and (supply_snapshot ->> 'required')::int = 300
                 and (supply_snapshot ->> 'eligible')::int = v_e0
          from public.boost_orders where id = v_oF), 'P1: đơn không có mã QR, có ảnh chụp số liệu cung';
  assert exists (select 1 from public.events where name = 'offer_blocked' and user_id = v_pF and survey_id = v_fs
                 and props ->> 'order_id' = v_oF::text), 'P1: phải ghi offer_blocked';
  assert (select turns_needed from public.surveys where id = v_fs) = 2, 'P1: mục tiêu form không đổi';

  -- P2. Đơn đủ cung cho S, M, L: cấp QR ngay (không có câu sàng lọc), đúng giá và số lượt từng mức
  v_r := public.fn__create_boost_order(v_pS, v_s, 1);
  v_oS := (v_r ->> 'id')::uuid;
  assert v_r ->> 'status' = 'awaiting_payment' and v_r ->> 'transfer_code' ~ '^FB[A-HJ-NP-Z2-9]{6}$'
     and (v_r ->> 'turns')::int = 30 and (v_r ->> 'amount_vnd')::int = 45000 and (v_r ->> 'unit_price_vnd')::int = 1500,
    format('P2: S 1 gói Ngắn = 30 lượt, 45.000đ, 1.500đ/lượt, có QR: %s', v_r);
  -- QR1: hạn QR đọc từ app_config.boost_qr_minutes (25 phút), không còn 24 giờ
  assert (select qr_expires_at = now() + make_interval(mins => public.fn__config('boost_qr_minutes'))
          from public.boost_orders where id = v_oS), 'P2: QR hiệu lực đúng boost_qr_minutes phút';
  v_r := public.fn__create_boost_order(v_pS, v_s, 1);
  assert (v_r ->> 'id')::uuid = v_oS and (v_r ->> 'existing')::boolean, 'P2: bấm lại trả đơn đang chờ, không tạo đơn mới';
  v_r := public.fn__create_boost_order(v_pM, v_m, 1);
  v_oM := (v_r ->> 'id')::uuid;
  assert (v_r ->> 'turns')::int = 15 and (v_r ->> 'unit_price_vnd')::int = 3000, format('P2: M 1 gói Vừa = 15 lượt, 3.000đ: %s', v_r);
  v_r := public.fn__create_boost_order(v_pL, v_l, 1);
  v_oL := (v_r ->> 'id')::uuid;
  assert (v_r ->> 'turns')::int = 10 and (v_r ->> 'unit_price_vnd')::int = 4500, format('P2: L 1 gói Dài = 10 lượt, 4.500đ: %s', v_r);
  begin
    perform public.fn__create_boost_order(v_pS, v_s, 6);
    raise exception 'P2: 6 gói phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn__create_boost_order(v_pM, v_s, 1);
    raise exception 'P2: mua cho form người khác phải bị chặn';
  exception when sqlstate 'FB003' then null;
  end;
  perform set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  v_m0 := public.fn_admin_metrics();

  -- P3 (T17). Xác nhận chuyển khoản: bấm 2 lần chỉ tạo suất 1 lần; chuyển sai không kích hoạt
  perform set_config('request.jwt.claims', json_build_object('sub', v_pS, 'role', 'authenticated')::text, true);
  v_r := public.fn_mark_order_paid(v_oS);
  assert v_r ->> 'status' = 'awaiting_confirm', 'P3: bấm "Tôi đã chuyển khoản" sang Chờ xác nhận';
  v_r := public.fn_mark_order_paid(v_oS);
  assert v_r ->> 'status' = 'awaiting_confirm', 'P3: bấm lại không đổi';
  begin
    perform public.fn_admin_confirm_order(v_oS, 'VCB-S-001');
    raise exception 'P3: người thường không xác nhận được';
  exception when sqlstate 'FB015' then null;
  end;
  perform set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  v_r := public.fn_admin_confirm_order(v_oS, 'VCB-S-001');
  assert v_r ->> 'status' = 'delivering' and not (v_r ->> 'duplicate')::boolean, format('P3: xác nhận phải kích hoạt: %s', v_r);
  v_r := public.fn_admin_confirm_order(v_oS, 'VCB-S-001');
  assert (v_r ->> 'duplicate')::boolean, 'P3: xác nhận lần 2 trả duplicate';
  assert (select turns_needed from public.surveys where id = v_s) = 40, 'P3: mục tiêu S = 10 Free + 30 Paid, chỉ cộng 1 lần';
  assert public.fn__boost_left(v_s) = 30, 'P3: S có đúng 30 suất Paid, không tạo 2 lần';
  assert (select count(*) from public.audit_log where entity_id = v_oS and action = 'boost_confirm') = 1, 'P3: nhật ký xác nhận 1 dòng';
  assert (select delivery_ends_at <= now() + interval '7 days' and delivery_ends_at <= v_dl
          from public.boost_orders where id = v_oS), 'P3: thời gian giao tối đa 7 ngày, không quá hạn chót';
  begin
    perform public.fn_admin_confirm_order(v_oM, 'VCB-S-001');
    raise exception 'P3: giao dịch đã dùng cho đơn khác phải bị chặn';
  exception when sqlstate 'FB002' then null;
  end;
  perform public.fn_admin_confirm_order(v_oM, 'VCB-M-001');
  perform public.fn_admin_confirm_order(v_oL, 'VCB-L-001');
  update public.profiles set is_admin = true where id = v_pF;
  perform set_config('request.jwt.claims', json_build_object('sub', v_pF, 'role', 'authenticated')::text, true);
  v_oF := (public.fn__create_boost_order(v_pF, v_fs, 1) ->> 'id')::uuid;
  begin
    perform public.fn_admin_confirm_order(v_oF, 'VCB-F-SELF');
    raise exception 'P3: quản trị không xác nhận đơn của chính mình';
  exception when sqlstate 'FB016' then null;
  end;
  update public.profiles set is_admin = false where id = v_pF;
  -- Chuyển 40.000đ thay vì 45.000đ: Sai lệch thanh toán, không kích hoạt, hoàn đủ khoản đã nhận
  perform set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  v_r := public.fn_admin_payment_mismatch(v_oF, 40000, 'Chuyển thiếu 5.000đ');
  assert v_r ->> 'status' = 'payment_mismatch' and (v_r ->> 'refund_vnd')::int = 40000, format('P3: sai lệch, hoàn 40.000đ: %s', v_r);
  assert (select turns_needed from public.surveys where id = v_fs) = 2 and public.fn__boost_left(v_fs) = 0,
    'P3: chuyển sai không tạo suất, không tăng mục tiêu';
  begin
    perform public.fn_admin_confirm_order(v_oF, 'VCB-F-001');
    raise exception 'P3: đơn sai lệch không xác nhận được';
  exception when sqlstate 'FB002' then null;
  end;
  assert public.fn_admin_payment_mismatch(v_oF, 40000, 'Chuyển thiếu 5.000đ') ->> 'result' = 'already_decided', 'P3: ghi sai lệch lần 2 không đổi';
  assert public.fn_admin_mark_refunded(v_oF, 'HOAN-F-001') ->> 'result' = 'refunded', 'P3: ghi đã hoàn khoản sai lệch';
  assert public.fn_admin_mark_refunded(v_oF, 'HOAN-F-001') ->> 'result' = 'already_refunded', 'P3: ghi đã hoàn lần 2 không đổi';
  -- Đơn thứ hai cho S khi đơn đầu còn 30 suất trống: cần 2 x (30 + 30) = 120 người
  v_r := public.fn__create_boost_order(v_pS, v_s, 1);
  assert v_r ->> 'status' = 'supply_failed' and (v_r #>> '{supply,required}')::int = 120
     and (v_r #>> '{supply,open_paid_slots}')::int = 30, format('P3: đơn thứ hai tính cả suất Paid còn trống: %s', v_r);

  -- P4 (T16). Trần 5 gói toàn hệ thống: vượt trần thì chặn trước khi hiện QR; QR hết hạn thì nhả trần
  v_cap := public.fn__boost_cap_used();
  assert v_cap >= 3 and v_cap < 5, format('Chuẩn bị: S, M, L đang giao chiếm 3 gói, đang %s', v_cap);
  insert into public.boost_orders (survey_id, buyer_id, packs, points_per_turn, turns, unit_price_vnd, amount_vnd,
                                   status, transfer_code, qr_expires_at)
  values (v_fs, v_pF, 5 - v_cap, 1, (5 - v_cap) * 30, 1500, (5 - v_cap) * 45000,
          'awaiting_payment', public.fn__new_transfer_code(), now() + interval '1 hour')
  returning id into v_fix;
  assert public.fn__boost_cap_used() = 5, 'P4: trần đã đầy 5 gói';
  begin
    perform public.fn__create_boost_order(v_pG, v_g, 1);
    raise exception 'P4: vượt trần 5 gói phải bị chặn';
  exception when sqlstate 'FB023' then null;
  end;
  assert not exists (select 1 from public.boost_orders where survey_id = v_g), 'P4: bị chặn thì không tạo đơn, không có QR';
  update public.boost_orders set qr_expires_at = now() - interval '1 minute' where id = v_fix;
  v_r := public.fn_run_boost_orders(v_secret);
  assert (select status from public.boost_orders where id = v_fix) = 'payment_expired', format('P4: QR quá 24 giờ thành Hết hạn thanh toán: %s', v_r);
  perform set_config('request.jwt.claims', json_build_object('sub', v_pF, 'role', 'authenticated')::text, true);
  begin
    perform public.fn_mark_order_paid(v_fix);
    raise exception 'P4: đơn hết hạn không bấm đã chuyển khoản được';
  exception when sqlstate 'FB002' then null;
  end;
  -- Form có câu sàng lọc: dừng ở Chờ kiểm tra cung, quản trị đạt mới có QR
  v_r := public.fn__create_boost_order(v_pG, v_g, 1);
  v_oG := (v_r ->> 'id')::uuid;
  assert v_r ->> 'status' = 'supply_check' and v_r ->> 'transfer_code' is null and (v_r #>> '{supply,upper_bound}')::boolean,
    format('P4: form có câu sàng lọc phải chờ kiểm tra cung: %s', v_r);
  update public.boost_orders set qr_expires_at = now() + interval '1 hour', status = 'awaiting_payment' where id = v_fix;
  perform set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  begin
    perform public.fn_admin_review_supply(v_oG, true, 'Tỷ lệ trượt sàng lọc thấp');
    raise exception 'P4: đạt cung khi trần đầy phải bị chặn';
  exception when sqlstate 'FB023' then null;
  end;
  update public.boost_orders set status = 'payment_expired' where id = v_fix;
  v_r := public.fn_admin_review_supply(v_oG, true, 'Tỷ lệ trượt sàng lọc thấp');
  assert v_r ->> 'status' = 'awaiting_payment' and v_r ->> 'transfer_code' is not null, format('P4: đạt cung thì có QR: %s', v_r);
  assert public.fn_admin_review_supply(v_oG, false, 'Bấm lại') ->> 'result' = 'already_decided', 'P4: quyết định lại không đổi';
  v_oG2 := (public.fn__create_boost_order(v_pG2, v_g2, 1) ->> 'id')::uuid;
  v_r := public.fn_admin_review_supply(v_oG2, false, 'Câu sàng lọc loại phần lớn người phù hợp');
  assert v_r ->> 'status' = 'supply_failed' and v_r ->> 'transfer_code' is null, 'P4: không đạt cung thì không có QR';
  assert exists (select 1 from public.events where name = 'offer_blocked' and survey_id = v_g2), 'P4: không đạt cung ghi offer_blocked';
  assert exists (select 1 from public.audit_log where entity_id = v_oG2 and action = 'boost_supply_fail'), 'P4: nhật ký quyết định cung';

  -- P5 (T18). Form L: suất Paid dùng trước, hết suất mới dùng quỹ Free; lượt Paid Dài nhận 6 xu, lượt Free 3 xu
  for i in 1 .. 11 loop
    perform set_config('request.jwt.claims', json_build_object('sub', v_f[i], 'role', 'authenticated')::text, true);
    v_r := public.fn_start_turn(v_l, '{}'::jsonb);
    assert v_r ->> 'result' = 'started', format('P5: người %s bắt đầu ở L: %s', i, v_r);
  end loop;
  v_t := array(select t.id from public.turns t join unnest(v_f[1:11]) with ordinality x(uid, n) on x.uid = t.filler_id
               where t.survey_id = v_l order by x.n);
  assert (select count(*) from public.turns where survey_id = v_l and source = 'paid' and order_id = v_oL) = 10
     and (select source from public.turns where id = v_t[11]) = 'free', 'P5: 10 lượt đầu Paid, lượt 11 Free';
  assert public.fund_free_points(v_l) = 6, format('P5: chỉ lượt Free khóa quỹ (9 - 3 = 6), đang %s', public.fund_free_points(v_l));
  begin
    update public.turns set source = 'free', order_id = null where id = v_t[1];
    raise exception 'P5: nguồn của lượt không đổi được';
  exception when sqlstate 'FB002' then null;
  end;
  perform set_config('request.jwt.claims', json_build_object('sub', v_f[1], 'role', 'authenticated')::text, true);
  perform public.fn_report_submitted(v_t[1]);
  perform set_config('request.jwt.claims', json_build_object('sub', v_f[11], 'role', 'authenticated')::text, true);
  perform public.fn_report_submitted(v_t[11]);
  v_w0 := public.wallet_available(v_pL);
  perform set_config('request.jwt.claims', json_build_object('sub', v_pL, 'role', 'authenticated')::text, true);
  v_r := public.fn_accept_turns(array[v_t[1], v_t[11]]);
  assert jsonb_array_length(v_r -> 'accepted') = 2, format('P5: chấp nhận 2 lượt: %s', v_r);
  assert (select sum(amount) from public.point_transactions where user_id = v_f[1] and type = 'paid_grant' and turn_id = v_t[1]) = 6
     and (select count(*) from public.point_transactions where user_id = v_f[1] and type = 'paid_grant' and turn_id = v_t[1]
          and order_id = v_oL and reference_code in ('paid:' || v_t[1] || ':base', 'paid:' || v_t[1] || ':bonus')) = 2,
    'P5: lượt Paid Dài nhận 3 + 3 xu, 2 dòng paid_grant gắn mã lượt và mã đơn';
  assert not exists (select 1 from public.point_transactions where turn_id = v_t[1] and type = 'earn'), 'P5: lượt Paid không có dòng earn từ quỹ';
  assert (select sum(amount) from public.point_transactions where user_id = v_f[11] and turn_id = v_t[11] and type = 'earn') = 3
     and not exists (select 1 from public.point_transactions where turn_id = v_t[11] and type = 'paid_grant'),
    'P5: lượt Free nhận 3 xu từ quỹ, không có thưởng';
  assert public.wallet_available(v_pL) = v_w0, 'P5: người mua không bị trừ xu';
  perform public.fn_accept_turns(array[v_t[1]]);
  assert (select count(*) from public.point_transactions where turn_id = v_t[1] and type = 'paid_grant') = 2, 'P5: chấp nhận lại không cấp lần 2';
  -- Lượt Paid hết giờ giữ chỗ, suất đã có người khác lấy: báo muộn không được ghi, không tự đổi sang quỹ Free
  update public.turns set hold_until = now() - interval '1 minute' where id = v_t[2];
  perform set_config('request.jwt.claims', json_build_object('sub', v_f[12], 'role', 'authenticated')::text, true);
  v_r := public.fn_start_turn(v_l, '{}'::jsonb);
  assert (select source from public.turns where id = (v_r ->> 'turn_id')::uuid) = 'paid', 'P5: suất Paid trả về đơn thì người sau dùng';
  perform set_config('request.jwt.claims', json_build_object('sub', v_f[2], 'role', 'authenticated')::text, true);
  v_r := public.fn_report_submitted(v_t[2]);
  assert v_r ->> 'result' = 'late_unrecorded' and public.fund_free_points(v_l) = 6,
    format('P5: báo muộn khi hết suất Paid phải late_unrecorded, không lấy quỹ Free: %s', v_r);
  -- Form M: lượt Paid Vừa nhận 2 + 2 xu; danh sách "Hợp với bạn" có nhãn Tăng tốc
  perform set_config('request.jwt.claims', json_build_object('sub', v_f[13], 'role', 'authenticated')::text, true);
  assert (select (e ->> 'boosted')::boolean from jsonb_array_elements(public.fn_list_surveys_for_me()) e
          where e ->> 'id' = v_m::text), 'P5: form còn suất Paid phải có nhãn Tăng tốc';
  v_tid := (public.fn_start_turn(v_m, '{}'::jsonb) ->> 'turn_id')::uuid;
  perform public.fn_report_submitted(v_tid);
  perform set_config('request.jwt.claims', json_build_object('sub', v_pM, 'role', 'authenticated')::text, true);
  perform public.fn_accept_turns(array[v_tid]);
  assert (select sum(amount) from public.point_transactions where turn_id = v_tid and type = 'paid_grant') = 4, 'P5: lượt Paid Vừa nhận 2 + 2 xu';

  -- P6 (T19 và Bảng 6). Form S Ngắn mục tiêu 40 (10 Free + 1 gói 30 Paid). 23 lượt Paid được chấp nhận trong 7 ngày,
  --     1 lượt Paid còn chờ lúc hết thời gian giao. Hoàn (30 - 23) x 1.500đ = 10.500đ, chạy lại không hoàn lần hai.
  for i in 1 .. 24 loop
    perform set_config('request.jwt.claims', json_build_object('sub', v_f[i], 'role', 'authenticated')::text, true);
    perform public.fn_start_turn(v_s, '{}'::jsonb);
  end loop;
  v_t := array(select t.id from public.turns t join unnest(v_f[1:24]) with ordinality x(uid, n) on x.uid = t.filler_id
               where t.survey_id = v_s order by x.n);
  assert (select count(*) from public.turns where survey_id = v_s and source = 'paid') = 24
     and public.fund_free_points(v_s) = 10, 'P6: 24 lượt đầu đều Paid, quỹ Free 10 xu còn nguyên';
  for i in 1 .. 24 loop
    perform set_config('request.jwt.claims', json_build_object('sub', v_f[i], 'role', 'authenticated')::text, true);
    perform public.fn_report_submitted(v_t[i]);
  end loop;
  v_w0 := public.wallet_available(v_pS);
  perform set_config('request.jwt.claims', json_build_object('sub', v_pS, 'role', 'authenticated')::text, true);
  v_r := public.fn_accept_turns(v_t[1:23]);
  assert jsonb_array_length(v_r -> 'accepted') = 23, format('P6: chấp nhận 23 lượt Paid: %s', v_r -> 'skipped');
  assert (select sum(pt.amount) from public.point_transactions pt join public.turns t on t.id = pt.turn_id
          where t.survey_id = v_s and pt.type = 'paid_grant') = 46, 'P6: hệ thống cấp 23 x 2 = 46 xu';
  assert public.wallet_available(v_pS) = v_w0 and public.fund_free_points(v_s) = 10, 'P6: người mua và quỹ Free không bị trừ';
  -- Hết 7 ngày: đóng giao; lượt 24 còn chờ nên chưa quyết toán
  update public.boost_orders set delivery_ends_at = now() - interval '1 minute' where id = v_oS;
  perform public.fn_run_boost_orders(v_secret);
  assert (select status = 'awaiting_settlement' and refund_vnd is null from public.boost_orders where id = v_oS),
    'P6: hết thời gian giao còn lượt chờ thì Chờ quyết toán, chưa hoàn';
  -- Lượt mới sau khi hết thời gian giao dùng quỹ Free
  perform set_config('request.jwt.claims', json_build_object('sub', v_f[25], 'role', 'authenticated')::text, true);
  v_r := public.fn_start_turn(v_s, '{}'::jsonb);
  assert (select source from public.turns where id = (v_r ->> 'turn_id')::uuid) = 'free', 'P6: hết suất Paid thì lượt mới là Free';
  -- Lượt 24 bị từ chối: còn hạn khiếu nại thì chưa quyết toán; hết hạn thì quyết toán, tính vào phần hoàn
  perform set_config('request.jwt.claims', json_build_object('sub', v_pS, 'role', 'authenticated')::text, true);
  perform public.fn_reject_turns(array[v_t[24]], 'code_not_found', null);
  perform public.fn_run_boost_orders(v_secret);
  assert (select status from public.boost_orders where id = v_oS) = 'awaiting_settlement', 'P6: lượt còn hạn khiếu nại thì chưa quyết toán';
  update public.turns set dispute_until = now() - interval '1 minute' where id = v_t[24];
  v_r := public.fn_run_boost_orders(v_secret);
  assert (select status = 'refund_due' and delivered_turns = 23 and refund_vnd = 10500 and amount_vnd - refund_vnd = 34500
          from public.boost_orders where id = v_oS), format('P6: quyết toán 23/30, hoàn 10.500đ, giữ 34.500đ: %s', v_r);
  select settled_at::text into v_txt from public.boost_orders where id = v_oS;
  perform public.fn_run_boost_orders(v_secret);
  perform public.fn_run_boost_orders(v_secret);
  assert (select status = 'refund_due' and refund_vnd = 10500 and settled_at::text = v_txt from public.boost_orders where id = v_oS)
     and (select count(*) from public.audit_log where entity_id = v_oS and action = 'boost_settle') = 1,
    'P6: chạy lại fn_run_boost_orders không quyết toán, không hoàn lần hai';
  perform set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  assert public.fn_admin_mark_refunded(v_oS, 'HOAN-S-001') ->> 'status' = 'completed', 'P6: ghi đã hoàn thì Hoàn tất';
  assert public.fn_admin_mark_refunded(v_oS, 'HOAN-S-002') ->> 'result' = 'already_refunded', 'P6: ghi đã hoàn lần 2 không đổi';
  -- Bảng 6: form nhận tiếp 7 lượt Free (7 xu chuyển từ quỹ), đóng form thì 3 xu còn trong quỹ về ví người đăng
  for i in 25 .. 31 loop
    perform set_config('request.jwt.claims', json_build_object('sub', v_f[i], 'role', 'authenticated')::text, true);
    if i > 25 then perform public.fn_start_turn(v_s, '{}'::jsonb); end if;
    perform public.fn_report_submitted((select id from public.turns where survey_id = v_s and filler_id = v_f[i]));
  end loop;
  perform set_config('request.jwt.claims', json_build_object('sub', v_pS, 'role', 'authenticated')::text, true);
  v_r := public.fn_accept_turns(array(select id from public.turns where survey_id = v_s and source = 'free'));
  assert jsonb_array_length(v_r -> 'accepted') = 7, format('P6: chấp nhận 7 lượt Free: %s', v_r);
  assert (select sum(pt.amount) from public.point_transactions pt join public.turns t on t.id = pt.turn_id
          where t.survey_id = v_s and pt.type = 'earn') = 7, 'P6: 7 xu chuyển từ quỹ sang người điền';
  assert public.fund_free_points(v_s) = 3, 'P6: quỹ còn 3 xu';
  v_w0 := public.wallet_available(v_pS);
  perform public.fn_close_survey(v_s, 'owner_closed');
  assert public.wallet_available(v_pS) = v_w0 + 3, 'P6: đóng form thì 3 xu còn trong quỹ về ví người đăng';
  assert (select sum(pt.amount) from public.point_transactions pt join public.turns t on t.id = pt.turn_id
          where t.survey_id = v_s and pt.type = 'paid_grant') = 46, 'P6: tổng xu hệ thống cấp vẫn 46';

  -- P7 (T20). Lượt Paid đến mốc 120 giờ, vận hành chấp nhận: tính là đã giao, không hoàn cho lượt đó
  perform set_config('request.jwt.claims', json_build_object('sub', v_f[3], 'role', 'authenticated')::text, true);
  v_tid := (select id from public.turns where survey_id = v_l and filler_id = v_f[3]);
  perform public.fn_report_submitted(v_tid);
  update public.turns set submitted_at = now() - interval '121 hours' where id = v_tid;
  perform public.fn_run_deadlines(v_secret);
  assert (select status from public.turns where id = v_tid) = 'ops_review', 'P7: lượt Paid quá 120 giờ sang ops_review';
  perform set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  v_r := public.fn_ops_decide_turn(v_tid, true, 'Người đăng chưa dán mã dù đã được nhắc');
  assert v_r ->> 'result' = 'accepted', format('P7: vận hành chấp nhận: %s', v_r);
  assert (select sum(amount) from public.point_transactions where turn_id = v_tid and type = 'paid_grant') = 6, 'P7: lượt Paid Dài nhận 6 xu';
  -- Đóng giao đơn L: các lượt Paid đang điền hết giờ giữ chỗ, quyết toán 2 lượt đã giao (lượt 1 và lượt 120 giờ)
  update public.turns set hold_until = now() - interval '1 minute'
   where order_id = v_oL and status = 'filling';
  update public.boost_orders set delivery_ends_at = now() - interval '1 minute' where id = v_oL;
  perform public.fn_run_boost_orders(v_secret);
  assert (select status = 'refund_due' and delivered_turns = 2 and refund_vnd = 8 * 4500 from public.boost_orders where id = v_oL),
    format('P7: L giao 2/10, lượt 120 giờ tính đã giao, hoàn 8 x 4.500đ: %s',
           (select to_jsonb(o) - 'supply_snapshot' from public.boost_orders o where o.id = v_oL));

  -- P8. Số liệu quản trị đọc từ boost_orders
  v_m1 := public.fn_admin_metrics();
  assert (v_m1 #>> '{purchases,paid}')::int = (v_m0 #>> '{purchases,paid}')::int + 3
     and (v_m1 #>> '{purchases,revenue_vnd}')::int = (v_m0 #>> '{purchases,revenue_vnd}')::int + 135000,
    format('P8: 3 đơn đã nhận tiền, 135.000đ: trước %s, sau %s', v_m0 -> 'purchases', v_m1 -> 'purchases');
  assert (v_m1 #>> '{purchases,refund_vnd}')::int >= 10500 + 36000, 'P8: tổng tiền hoàn có đơn S và L';

  -- P9. Cờ thu tiền vẫn tắt sau toàn bộ test
  assert coalesce((select value from public.app_settings where name = 'paid_enabled'), 'false') = 'false', 'P9: cờ thu tiền phải vẫn tắt';
end;
$$;

rollback;
