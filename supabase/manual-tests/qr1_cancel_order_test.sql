-- Kiểm thử Batch QR1: mã QR 25 phút (boost_qr_minutes), người mua và quản trị hủy đơn chưa báo chuyển khoản.
-- Chạy SAU migration 20261213150000_qr1_cancel_order_qr_minutes.sql, ở tab khác của SQL Editor.
-- Đạt: "Success. No rows returned". Không đạt: SQL Editor báo lỗi kèm mã Q0 đến Q10.
-- Tự bọc begin/rollback: tài khoản, form, đơn, sự kiện, nhật ký và cấu hình đổi trong test không được lưu lại.
-- Email test dùng miền example.test. Test tự đặt boost_offer_cards = 'on', boost_system_cap = 1000 và đổi boost_qr_minutes
-- trong giao dịch; rollback xong mọi giá trị về như trước. Test KHÔNG đổi paid_enabled: chỉ gọi hàm nội bộ
-- fn__create_boost_order (bỏ qua bước kiểm cờ thu tiền), giống test B1a.
-- Lưu ý: trong một giao dịch now() không đổi, nên hạn QR được so đúng bằng now() + 25 phút.
begin;

create function pg_temp.qr1_as(p_user uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    case when p_user is null then '{}' else json_build_object('sub', p_user, 'role', 'authenticated')::text end, true);
end;
$$;

create function pg_temp.qr1_user(p_tag text) returns uuid language plpgsql as $$
declare
  u uuid := gen_random_uuid();
begin
  insert into auth.users (id, email, aud, role)
  values (u, 'qr1-' || p_tag || '-' || left(u::text, 8) || '@example.test', 'authenticated', 'authenticated');
  update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
  perform pg_temp.qr1_as(u);
  perform public.fn_accept_terms(true, true, true);
  perform public.fn_complete_onboarding();
  return u;
end;
$$;

-- Form Dài (12 phút, 3 xu/lượt) đang mở, mục tiêu 10, quỹ p_fund xu từ ví người đăng. 1 gói = 10 lượt, cần 20 người phù hợp.
create function pg_temp.qr1_form(p_poster uuid, p_title text, p_fund integer, p_screening jsonb default '[]'::jsonb)
returns uuid language plpgsql as $$
declare
  v_id uuid;
begin
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline,
                              ack_72h_rule, submitted_at, screening_questions)
  values (p_poster, 'pending_review', p_title,
          'https://forms.office.com/r/QR1' || replace(gen_random_uuid()::text, '-', ''),
          12, 10, public.fn__max_deadline(), true, now(), p_screening)
  returning id into v_id;
  if p_fund > 0 then
    perform public.hold_to_fund(v_id, p_fund, 'survey:' || v_id || ':open');
  end if;
  update public.surveys
     set status = 'open', approved_minutes = 12, opened_at = now() - interval '1 day',
         share_slug = 'QR1' || substr(v_id::text, 1, 8)
   where id = v_id;
  return v_id;
end;
$$;

create function pg_temp.qr1_set(p_name text, p_value text) returns void language sql as $$
  insert into public.app_settings (name, value) values (p_name, p_value)
  on conflict (name) do update set value = excluded.value;
$$;

do $$
declare
  v_admin  uuid := pg_temp.qr1_user('admin');    -- quản trị, cũng là người mua (form G)
  v_admin2 uuid := pg_temp.qr1_user('admin2');   -- quản trị thứ hai (ghi sai lệch đơn của người khác)
  v_p1     uuid := pg_temp.qr1_user('p1');       -- form A: QR 25 phút, hủy, tạo lại, thẻ TT3
  v_p2     uuid := pg_temp.qr1_user('p2');       -- form B: đơn đã báo chuyển khoản
  v_p3     uuid := pg_temp.qr1_user('p3');       -- form C: QR quá hạn mà cron chưa chạy
  v_p4     uuid := pg_temp.qr1_user('p4');       -- form D: có câu sàng lọc, hủy ở bước kiểm tra cung
  v_p5     uuid := pg_temp.qr1_user('p5');       -- form E: hủy rồi lỡ chuyển khoản
  v_p6     uuid := pg_temp.qr1_user('p6');       -- form F: QR 1440 phút
  v_h      uuid;
  v_a uuid; v_b uuid; v_c uuid; v_d uuid; v_e uuid; v_f uuid; v_g uuid;
  v_o1 uuid; v_o2 uuid; v_o3 uuid;
  v_r      jsonb;
  v_cap0   integer;
  v_w0     integer;
  v_fund0  integer;
  v_tx0    bigint;
  v_n      integer;
  v_paid   boolean;
  i        integer;
  u        uuid;
begin
  update public.profiles set is_admin = true where id in (v_admin, v_admin2);
  perform pg_temp.qr1_set('boost_offer_cards', 'on');     -- 2 luật mua TT3 áp cho người dùng thật
  perform pg_temp.qr1_set('boost_offer_min_hours', '2');  -- form test lấy hạn chót muộn nhất; 2 giờ để chạy được tới 15/12
  perform pg_temp.qr1_set('boost_offer_low_slots', '2');
  update public.app_config set value = 1000 where key = 'boost_system_cap';
  update public.app_config set value = 25 where key = 'boost_qr_minutes';

  -- 25 người điền có lượt bấm Bắt đầu hôm qua: đủ cung cho 1 gói Dài (10 lượt × 2)
  insert into public.surveys (poster_id, status, title, declared_minutes, turns_needed, deadline)
  values (v_admin, 'draft', 'QR1 phụ', 4, 1, public.fn__max_deadline()) returning id into v_h;
  for i in 1 .. 25 loop
    u := pg_temp.qr1_user('f' || i);
    insert into public.turns (survey_id, filler_id, code, status, points, started_at, hold_until)
    values (v_h, u, 'QZ' || translate(lpad(i::text, 4, '0'), '0123456789', 'ABCDEFGHJK'), 'hold_expired', 1,
            now() - interval '1 day', now() - interval '23 hours');
  end loop;

  v_a := pg_temp.qr1_form(v_p1, 'QR1 A', 6);   -- quỹ 6 xu = 2 suất trống: mốc D của TT3
  v_b := pg_temp.qr1_form(v_p2, 'QR1 B', 3);
  v_c := pg_temp.qr1_form(v_p3, 'QR1 C', 3);
  v_d := pg_temp.qr1_form(v_p4, 'QR1 D', 3, '[{"id": "q1", "text": "Bạn đang đi làm thêm?", "pass_answer": true}]'::jsonb);
  v_e := pg_temp.qr1_form(v_p5, 'QR1 E', 3);
  v_f := pg_temp.qr1_form(v_p6, 'QR1 F', 3);
  v_g := pg_temp.qr1_form(v_admin, 'QR1 G', 3);
  perform pg_temp.qr1_as(null);

  -- Q0. Cấu hình, ràng buộc, quyền
  if (select value from public.app_config where key = 'boost_qr_minutes') is null then
    raise exception 'Q0: thiếu app_config.boost_qr_minutes';
  end if;
  if not exists (select 1 from pg_catalog.pg_constraint where conname = 'boost_orders_status_check'
                 and conrelid = 'public.boost_orders'::regclass
                 and pg_catalog.pg_get_constraintdef(oid) ~ 'cancelled') then
    raise exception 'Q0: ràng buộc boost_orders_status_check phải có cancelled';
  end if;
  if (select count(*) from pg_catalog.pg_constraint where conrelid = 'public.boost_orders'::regclass and contype = 'c'
        and pg_catalog.pg_get_constraintdef(oid) ~ 'supply_failed') <> 1 then
    raise exception 'Q0: phải còn đúng 1 ràng buộc danh sách trạng thái';
  end if;
  if not has_function_privilege('authenticated', 'public.fn_cancel_boost_order(uuid)', 'execute')
     or has_function_privilege('anon', 'public.fn_cancel_boost_order(uuid)', 'execute')
     or not has_function_privilege('authenticated', 'public.fn_admin_cancel_order(uuid, text)', 'execute')
     or has_function_privilege('anon', 'public.fn_admin_cancel_order(uuid, text)', 'execute')
     or has_function_privilege('authenticated', 'public.fn__issue_qr(uuid)', 'execute') then
    raise exception 'Q0: quyền hàm hủy đơn sai';
  end if;

  -- Q1. Đơn mới: QR hiệu lực đúng 25 phút; trả lại đơn đang chờ có cờ existing; TT3 coi form là có đơn
  v_r := public.fn__create_boost_order(v_p1, v_a, 1);
  v_o1 := (v_r ->> 'id')::uuid;
  if v_r ->> 'status' <> 'awaiting_payment' or (v_r ->> 'existing')::boolean then
    raise exception 'Q1: đơn A phải cấp QR ngay: %', v_r;
  end if;
  if (select qr_expires_at from public.boost_orders where id = v_o1) <> now() + interval '25 minutes' then
    raise exception 'Q1: QR phải hết hạn sau đúng 25 phút, đang: %',
      (select qr_expires_at - now() from public.boost_orders where id = v_o1);
  end if;
  v_r := public.fn__create_boost_order(v_p1, v_a, 3);
  if (v_r ->> 'id')::uuid <> v_o1 or not (v_r ->> 'existing')::boolean or (v_r ->> 'packs')::int <> 1 then
    raise exception 'Q1: chọn 3 gói khi đang có đơn 1 gói phải trả lại đơn cũ, existing = true: %', v_r;
  end if;
  -- Thẻ TT3 chỉ có phần mua gói khi cờ thu tiền bật (production đang bật). Cờ tắt thì bỏ qua 2 kiểm tra thẻ.
  v_paid := coalesce((select value from public.app_settings where name = 'paid_enabled'), 'false') = 'true';
  if v_paid and public.fn__boost_offer_for(v_p1, v_a) -> 'pack' ->> 'status' <> 'active_order' then
    raise exception 'Q1: thẻ TT3 phải thấy đơn đang chờ: %', public.fn__boost_offer_for(v_p1, v_a) -> 'pack';
  end if;

  -- Q2. Đặt boost_qr_minutes = 1440 thì đơn mới có QR 24 giờ; đặt lại 25
  update public.app_config set value = 1440 where key = 'boost_qr_minutes';
  v_r := public.fn__create_boost_order(v_p6, v_f, 1);
  if (select qr_expires_at from public.boost_orders where id = (v_r ->> 'id')::uuid) <> now() + interval '24 hours' then
    raise exception 'Q2: boost_qr_minutes = 1440 thì QR phải 24 giờ: %', v_r;
  end if;
  update public.app_config set value = 25 where key = 'boost_qr_minutes';

  -- Q3. Người mua hủy đơn chờ chuyển khoản: cancelled, ví và quỹ không đổi, trần giải phóng đúng 1 gói, tạo đơn mới được ngay
  v_cap0 := public.fn__boost_cap_used();
  v_w0 := public.wallet_available(v_p1);
  v_fund0 := public.fund_free_points(v_a);
  select count(*) into v_tx0 from public.point_transactions;
  perform pg_temp.qr1_as(v_p1);
  v_r := public.fn_cancel_boost_order(v_o1);
  if v_r ->> 'status' <> 'cancelled' or v_r ->> 'transfer_code' is not null then
    raise exception 'Q3: hủy phải ra cancelled, không trả mã chuyển khoản cho người mua: %', v_r;
  end if;
  if (select transfer_code is null or cancelled_at is null from public.boost_orders where id = v_o1) then
    raise exception 'Q3: phải giữ transfer_code trong bảng và ghi cancelled_at';
  end if;
  if public.wallet_available(v_p1) <> v_w0 or public.fund_free_points(v_a) <> v_fund0
     or (select count(*) from public.point_transactions) <> v_tx0 then
    raise exception 'Q3: hủy đơn không được đổi ví, quỹ hay sổ xu';
  end if;
  if (select status::text from public.surveys where id = v_a) <> 'open' or (select turns_needed from public.surveys where id = v_a) <> 10 then
    raise exception 'Q3: hủy đơn không được đổi form';
  end if;
  if public.fn__boost_cap_used() <> v_cap0 - 1 then
    raise exception 'Q3: trần phải giải phóng đúng 1 gói: trước %, sau %', v_cap0, public.fn__boost_cap_used();
  end if;
  if v_paid and coalesce(public.fn__boost_offer_for(v_p1, v_a) -> 'pack' ->> 'status', '') <> 'ok' then
    raise exception 'Q3: thẻ TT3 không được coi đơn đã hủy là đơn đang hoạt động, phải chào mua lại: %',
      public.fn__boost_offer_for(v_p1, v_a) -> 'pack';
  end if;
  -- Hủy lần hai: trả lại đơn, không ghi nhật ký lần hai
  v_r := public.fn_cancel_boost_order(v_o1);
  if v_r ->> 'status' <> 'cancelled' then
    raise exception 'Q3: hủy lần hai phải trả lại đơn đã hủy: %', v_r;
  end if;
  if (select count(*) from public.audit_log where entity_id = v_o1 and action = 'boost_order_cancelled' and actor_id = v_p1) <> 1 then
    raise exception 'Q3: phải có đúng 1 dòng audit_log boost_order_cancelled';
  end if;
  -- Tạo đơn mới cho cùng form ngay (công tắc TT3 đang 'on': không dính FB033, FB034), chọn lại 1 gói khác số gói cũ không cần
  begin
    v_r := public.fn__create_boost_order(v_p1, v_a, 1);
  exception when sqlstate 'FB033' or sqlstate 'FB034' then
    raise exception 'Q3: sau khi hủy phải tạo được đơn mới, đang bị %: %', sqlstate, sqlerrm;
  end;
  if (v_r ->> 'id')::uuid = v_o1 or (v_r ->> 'existing')::boolean or v_r ->> 'status' <> 'awaiting_payment' then
    raise exception 'Q3: phải là đơn mới, có QR: %', v_r;
  end if;

  -- Q4. Đơn đã báo chuyển khoản: hủy bị chặn FB002, câu báo nói rõ và có email hỗ trợ
  v_r := public.fn__create_boost_order(v_p2, v_b, 1);
  v_o2 := (v_r ->> 'id')::uuid;
  perform pg_temp.qr1_as(v_p2);
  perform public.fn_mark_order_paid(v_o2);
  begin
    perform public.fn_cancel_boost_order(v_o2);
    raise exception 'Q4: hủy đơn awaiting_confirm phải bị chặn';
  exception when sqlstate 'FB002' then
    if sqlerrm !~ 'đã báo chuyển khoản' or sqlerrm !~ 'fillback.team@gmail.com' then
      raise exception 'Q4: câu báo phải nói đã báo chuyển khoản và có email hỗ trợ: %', sqlerrm;
    end if;
  end;
  if (select status from public.boost_orders where id = v_o2) <> 'awaiting_confirm' then
    raise exception 'Q4: đơn phải giữ awaiting_confirm';
  end if;

  -- Q5. Hủy đơn của người khác: FB003
  perform pg_temp.qr1_as(v_p1);
  begin
    perform public.fn_cancel_boost_order(v_o2);
    raise exception 'Q5: hủy đơn của người khác phải bị chặn';
  exception when sqlstate 'FB003' then null;
  end;
  perform pg_temp.qr1_as(null);
  begin
    perform public.fn_cancel_boost_order(v_o2);
    raise exception 'Q5: chưa đăng nhập phải bị chặn';
  exception when sqlstate 'FB003' then null;
  end;

  -- Q6. QR quá hạn mà cron chưa chạy: tạo đơn mới (không trả đơn cũ), báo đã chuyển khoản thì báo hết hạn, vẫn hủy được
  v_r := public.fn__create_boost_order(v_p3, v_c, 1);
  v_o3 := (v_r ->> 'id')::uuid;
  update public.boost_orders set qr_expires_at = now() - interval '1 minute' where id = v_o3;
  perform pg_temp.qr1_as(v_p3);
  begin
    perform public.fn_mark_order_paid(v_o3);
    raise exception 'Q6: báo chuyển khoản khi QR quá hạn phải bị chặn';
  exception when sqlstate 'FB002' then
    if sqlerrm !~ 'hết hạn' then
      raise exception 'Q6: câu báo phải nói QR hết hạn: %', sqlerrm;
    end if;
  end;
  v_r := public.fn__create_boost_order(v_p3, v_c, 2);
  if (v_r ->> 'id')::uuid = v_o3 or (v_r ->> 'existing')::boolean or (v_r ->> 'packs')::int <> 2 then
    raise exception 'Q6: QR quá hạn thì phải tạo đơn mới: %', v_r;
  end if;
  v_r := public.fn_cancel_boost_order(v_o3);
  if v_r ->> 'status' <> 'cancelled' then
    raise exception 'Q6: đơn awaiting_payment quá hạn (cron chưa chuyển) vẫn hủy được: %', v_r;
  end if;

  -- Q7. Hủy ở bước kiểm tra cung (form có câu sàng lọc); quản trị duyệt cung sau đó không cấp QR
  v_r := public.fn__create_boost_order(v_p4, v_d, 1);
  if v_r ->> 'status' <> 'supply_check' then
    raise exception 'Q7: form có câu sàng lọc phải chờ kiểm tra cung: %', v_r;
  end if;
  perform pg_temp.qr1_as(v_p4);
  v_r := public.fn_cancel_boost_order((v_r ->> 'id')::uuid);
  if v_r ->> 'status' <> 'cancelled' then
    raise exception 'Q7: hủy đơn supply_check phải ra cancelled: %', v_r;
  end if;
  perform pg_temp.qr1_as(v_admin2);
  if public.fn_admin_review_supply((v_r ->> 'id')::uuid, true, 'Đủ người phù hợp') ->> 'result' <> 'already_decided' then
    raise exception 'Q7: đơn đã hủy thì duyệt cung phải trả already_decided';
  end if;
  if (select status from public.boost_orders where id = (v_r ->> 'id')::uuid) <> 'cancelled' then
    raise exception 'Q7: duyệt cung không được đổi đơn đã hủy';
  end if;

  -- Q8. Quản trị hủy: người không phải quản trị bị chặn; thiếu lý do FB004; hủy đơn của chính mình được
  v_r := public.fn__create_boost_order(v_admin, v_g, 1);
  perform pg_temp.qr1_as(v_p1);
  begin
    perform public.fn_admin_cancel_order((v_r ->> 'id')::uuid, 'Đơn treo giữ trần');
    raise exception 'Q8: người không phải quản trị phải bị chặn';
  exception when sqlstate 'FB015' or sqlstate 'PT015' then null;
  end;
  perform pg_temp.qr1_as(v_admin);
  begin
    perform public.fn_admin_cancel_order((v_r ->> 'id')::uuid, 'abc');
    raise exception 'Q8: lý do dưới 5 ký tự phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  v_r := public.fn_admin_cancel_order((v_r ->> 'id')::uuid, 'Đơn thử của quản trị');
  if v_r ->> 'result' <> 'cancelled' or v_r ->> 'status' <> 'cancelled' then
    raise exception 'Q8: quản trị hủy đơn của chính mình phải được: %', v_r;
  end if;
  if public.fn_admin_cancel_order((v_r ->> 'id')::uuid, 'Đơn thử của quản trị') ->> 'result' <> 'already_cancelled' then
    raise exception 'Q8: hủy lần hai phải trả already_cancelled';
  end if;
  if (select count(*) from public.audit_log where entity_id = (v_r ->> 'id')::uuid and action = 'boost_order_cancelled'
        and actor_id = v_admin and reason = 'Đơn thử của quản trị') <> 1 then
    raise exception 'Q8: phải có đúng 1 dòng audit_log kèm lý do';
  end if;
  begin
    perform public.fn_admin_cancel_order(v_o2, 'Thử hủy đơn đã báo chuyển khoản');
    raise exception 'Q8: quản trị không hủy được đơn awaiting_confirm';
  exception when sqlstate 'FB002' then null;
  end;
  if not exists (select 1 from jsonb_array_elements(public.fn_admin_list_orders(500)) x
                 where x ->> 'id' = v_r ->> 'id' and x ->> 'cancelled_at' is not null) then
    raise exception 'Q8: danh sách đơn quản trị phải có cancelled_at';
  end if;

  -- Q9. Người mua hủy rồi vẫn lỡ chuyển khoản: quản trị ghi sai lệch, hoàn đủ số đã nhận
  v_r := public.fn__create_boost_order(v_p5, v_e, 1);
  perform pg_temp.qr1_as(v_p5);
  perform public.fn_cancel_boost_order((v_r ->> 'id')::uuid);
  perform pg_temp.qr1_as(v_admin2);
  v_r := public.fn_admin_payment_mismatch((v_r ->> 'id')::uuid, 45000, 'Hủy đơn rồi vẫn chuyển khoản');
  if v_r ->> 'result' <> 'payment_mismatch' or (v_r ->> 'refund_vnd')::int <> 45000 then
    raise exception 'Q9: sai lệch trên đơn đã hủy phải ghi refund_vnd = 45000: %', v_r;
  end if;

  -- Q10. Cron sau đó không đụng đơn đã hủy; đơn quá hạn chưa hủy thì chuyển payment_expired như cũ
  update public.boost_orders set qr_expires_at = now() - interval '1 minute' where id = v_o1;
  select count(*) into v_n from public.boost_orders where status = 'cancelled' and survey_id in (v_a, v_c, v_d, v_g);
  perform public.fn__run_boost_orders_core();
  if (select count(*) from public.boost_orders where status = 'cancelled' and survey_id in (v_a, v_c, v_d, v_g)) <> v_n then
    raise exception 'Q10: cron không được đổi đơn đã hủy';
  end if;
end;
$$;

rollback;
