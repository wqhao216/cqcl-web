begin;

-- Từ bản growth_features, 10 xu khởi đầu không còn khóa (trigger starter_unlocked mở ngay khi cấp).
-- File này kiểm thử cơ chế khóa cũ (vẫn dùng cho lô mua bị khóa chờ hoàn tiền), nên tắt trigger trong giao dịch thử.
do $$ begin
  if exists (select 1 from pg_trigger where tgname = 'starter_unlocked') then
    execute 'alter table public.point_batches disable trigger starter_unlocked';
  end if;
end $$;

-- Kiểm thử hàm điểm lõi (M6). File tự bọc begin/rollback: chạy thẳng trên SQL Editor của database đã có migration 5, không để lại dữ liệu.
-- Đạt: không có lỗi. Không đạt: SQL Editor báo lỗi kèm mã tình huống T1 đến T8.
do $$
declare
  v_u      uuid := gen_random_uuid();
  v_s      uuid;
  v_s2     uuid;
  v_earned uuid;
  v_buy    uuid;
  v_r      jsonb;
  v_n      integer;
  v_m      integer;
begin
  -- Chuẩn bị: 1 tài khoản, hồ sơ, ví, lô 30 điểm kiếm được (hạn 10 ngày), 10 điểm khởi đầu đang khóa
  insert into auth.users (id, email, aud, role)
  values (v_u, 'test-' || v_u::text || '@cqcl.local', 'authenticated', 'authenticated');

  update public.profiles
     set school = 'UEH', year_of_study = 3, major_group = 'CNTT',
         confirmed_18_at = now(), agreed_terms_at = now(), agreed_data_at = now(), onboarded_at = now()
   where id = v_u;
  get diagnostics v_n = row_count;
  assert v_n = 1, 'CHUẨN BỊ: trigger chưa tạo hồ sơ cho tài khoản mới';

  insert into public.wallets (user_id) values (v_u);

  insert into public.point_batches (user_id, source, amount_original, remaining, is_locked, expires_at, source_ref)
  values (v_u, 'earned', 30, 30, false, now() + interval '10 days', 'test:earn')
  returning id into v_earned;
  insert into public.point_transactions (user_id, type, amount, reference_code)
  values (v_u, 'earn', 30, 'test:earn');

  insert into public.point_batches (user_id, source, amount_original, remaining, is_locked, expires_at, source_ref)
  values (v_u, 'starter', 10, 10, true, null, 'starter:' || v_u::text);
  insert into public.point_transactions (user_id, type, amount, reference_code)
  values (v_u, 'starter_grant', 10, 'starter:' || v_u::text);

  -- T1. credit_purchase gọi 2 lần chỉ cộng 1 lần
  v_r := public.credit_purchase(v_u, 'CQCL TEST01');
  assert (v_r ->> 'duplicate')::boolean = false, 'T1: lần đầu phải duplicate = false';
  v_buy := (v_r ->> 'batch_id')::uuid;
  v_r := public.credit_purchase(v_u, 'CQCL TEST01');
  assert (v_r ->> 'duplicate')::boolean = true, 'T1: lần hai phải duplicate = true';
  select count(*) into v_n from public.point_batches where user_id = v_u and source = 'purchased';
  assert v_n = 1, 'T1: phải có đúng 1 lô điểm mua';
  assert public.wallet_available(v_u) = 130, 'T1: số dư dùng được phải là 130, không tính 10 điểm khóa';

  -- T2. Giữ trước 80 điểm, trừ lô gần hết hạn trước, không đụng điểm khóa
  insert into public.surveys (poster_id, status, title, declared_minutes, turns_needed)
  values (v_u, 'pending_review', 'test', 6, 40)
  returning id into v_s;
  v_r := public.hold_to_fund(v_s, 80, 'survey:' || v_s::text || ':open');
  assert (v_r ->> 'held')::integer = 80, 'T2: phải giữ 80';
  assert (select remaining from public.point_batches where id = v_earned) = 0,
    'T2: lô hết hạn sớm phải bị trừ hết trước';
  assert (select remaining from public.point_batches where id = v_buy) = 50, 'T2: lô mua phải còn 50';
  assert (select remaining from public.point_batches where user_id = v_u and source = 'starter') = 10,
    'T2: điểm khởi đầu đang khóa không được dùng';
  assert (select sum(points_remaining) from public.fund_allocations where survey_id = v_s) = 80,
    'T2: quỹ bài phải là 80';
  assert public.fund_free_points(v_s) = 80, 'T2: quỹ còn trống phải là 80';

  -- T3. Gọi lại cùng mã tham chiếu không trừ thêm
  v_r := public.hold_to_fund(v_s, 80, 'survey:' || v_s::text || ':open');
  assert (v_r ->> 'duplicate')::boolean = true, 'T3: lần hai phải duplicate = true';
  assert public.wallet_available(v_u) = 50, 'T3: số dư dùng được phải giữ nguyên 50';

  -- T4. Không có số dư âm: giữ 1000 điểm phải báo FB001 và không đổi gì
  insert into public.surveys (poster_id, status, title, declared_minutes, turns_needed)
  values (v_u, 'pending_review', 'test 2', 6, 500)
  returning id into v_s2;
  begin
    perform public.hold_to_fund(v_s2, 1000, 'survey:' || v_s2::text || ':open');
    raise exception 'T4: phải báo thiếu điểm nhưng không báo';
  exception when sqlstate 'FB001' then
    null;
  end;
  assert public.wallet_available(v_u) = 50, 'T4: số dư phải giữ nguyên 50';
  assert not exists (select 1 from public.fund_allocations where survey_id = v_s2),
    'T4: không được có phần quỹ nào cho bài 2';

  -- T5. Hoàn về đúng lô gốc; lô gốc hết hạn thì tạo lô hoàn về 30 ngày; phần đang khóa ở lại quỹ
  insert into public.turns (survey_id, filler_id, code, status, points, hold_until, submitted_at, submit_source)
  values (v_s, v_u, 'TEST22', 'pending_review', 2, now() + interval '60 minutes', now(), 'filler');
  assert public.fund_free_points(v_s) = 78, 'T5: quỹ còn trống phải là 78 khi có 1 lượt chờ 2 điểm';
  update public.point_batches set expires_at = now() - interval '1 day' where id = v_earned;

  v_r := public.release_from_fund(v_s);
  assert (v_r ->> 'released')::integer = 78, 'T5: phải hoàn 78';
  assert (v_r ->> 'release_seq')::integer = 1, 'T5: release_seq phải là 1';
  assert (select remaining from public.point_batches where id = v_buy) = 100,
    'T5: lô mua còn hạn phải nhận lại 50, thành 100';
  assert (select remaining from public.point_batches where id = v_earned) = 0,
    'T5: lô đã hết hạn không được cộng lại';
  select coalesce(sum(remaining), 0) into v_n
  from public.point_batches
  where user_id = v_u and source = 'refund_extension'
    and expires_at between now() + interval '29 days' and now() + interval '31 days';
  assert v_n = 28, 'T5: phải có lô hoàn về 28 điểm, hạn khoảng 30 ngày';
  assert public.fund_free_points(v_s) = 0, 'T5: quỹ còn trống phải về 0';
  assert (select sum(points_remaining) from public.fund_allocations where survey_id = v_s) = 2,
    'T5: 2 điểm đang khóa phải ở lại quỹ';
  assert exists (select 1 from public.point_transactions
                 where user_id = v_u and type = 'release' and amount = 78
                   and reference_code = 'survey:' || v_s::text || ':release:1'),
    'T5: sổ phải có dòng release +78 đúng mã';

  -- T6. Hoàn lần nữa khi không còn gì: trả 0, không tăng release_seq
  v_r := public.release_from_fund(v_s);
  assert (v_r ->> 'released')::integer = 0, 'T6: lần hai phải hoàn 0';
  assert (select release_seq from public.surveys where id = v_s) = 1, 'T6: release_seq phải giữ 1';

  -- T7. Tổng sổ điểm khớp tổng các lô
  select coalesce(sum(amount), 0) into v_n from public.point_transactions where user_id = v_u;
  select coalesce(sum(remaining), 0) into v_m from public.point_batches where user_id = v_u;
  assert v_n = v_m, format('T7: tổng sổ %s khác tổng lô %s', v_n, v_m);
  assert v_n = 138, format('T7: tổng phải là 138, đang là %s', v_n);

  -- T8. Sổ điểm không cho sửa
  begin
    update public.point_transactions set amount = amount where user_id = v_u;
    raise exception 'T8: sổ điểm phải chặn sửa nhưng không chặn';
  exception when sqlstate 'FB020' then
    null;
  end;
end;
$$;

rollback;
