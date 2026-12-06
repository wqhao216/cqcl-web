-- Kiểm thử Batch PG: công tắc Paid GO trong docs/sql/paid-go-switch.sql (Khối A cấp quản trị, Khối B bật, Khối C tắt).
-- Chạy sau khi đã db push b1a, b1b. Đạt: "Success. No rows returned". Không đạt: báo lỗi kèm mã S1 đến S9
--   và dòng "NƠI LỖI" chỉ ra câu lệnh hỏng.
-- Tự bọc begin/rollback: tài khoản test, dòng nhật ký và giá trị cờ không được lưu lại. Cuối khối trả cờ
--   paid_enabled về đúng giá trị lúc bắt đầu và kiểm lại.
-- Thân 3 khối (phần nằm giữa "do $$" và "$$;") được CHÉP NGUYÊN VĂN từ docs/sql/paid-go-switch.sql vào 3 hằng
--   k_a, k_b, k_c dưới đây. Mỗi lần "chạy khối", test thay các ô 'DIEN_...' bằng giá trị thử rồi chạy bằng
--   execute 'do ...', đúng như khi Hạo điền ô và bấm Run. Sửa một khối trong paid-go-switch.sql thì chép lại
--   thân khối đó vào đây. Không tạo hàm nào (kể cả hàm tạm).
-- Lưu ý: Khối B kiểm sổ xu, số âm và vượt mục tiêu trên DỮ LIỆU THẬT. Production có lệch thì S4 báo PG_SWITCH_CHECK:
--   đó là lỗi dữ liệu thật (xem paid-go-checks.sql PG03 đến PG05), không phải lỗi của file test.
begin;

do $test$
declare
  -- ===================================================== Thân Khối A (nguyên văn)
  k_a constant text := $khoi$
declare
  -- ĐIỀN 3 dòng dưới, giữ nguyên dấu nháy đơn
  v_email_admin_lam  text := 'DIEN_EMAIL_QUAN_TRI_DANG_LAM';
  v_email_nguoi_nhan text := 'DIEN_EMAIL_NGUOI_NHAN';
  v_ly_do            text := 'DIEN_LY_DO';
  -- hết phần điền
  v_admin  uuid;
  v_n      integer;
  r        public.profiles%rowtype;
begin
  v_email_admin_lam  := lower(trim(v_email_admin_lam));
  v_email_nguoi_nhan := lower(trim(v_email_nguoi_nhan));
  v_ly_do            := trim(v_ly_do);
  if v_email_admin_lam like 'dien_%' or v_email_nguoi_nhan like 'dien_%' or v_ly_do like 'DIEN_%'
     or position('@' in v_email_admin_lam) = 0 or position('@' in v_email_nguoi_nhan) = 0 then
    raise exception 'PG_SWITCH_INPUT: Khối A chưa điền đủ email người làm, email người nhận và lý do';
  end if;
  if char_length(v_ly_do) < 5 then
    raise exception 'PG_SWITCH_INPUT: lý do phải từ 5 ký tự';
  end if;

  select count(*) into v_n from public.profiles p where lower(p.email) = v_email_admin_lam and p.is_admin;
  if v_n <> 1 then
    raise exception 'PG_SWITCH_NOT_ADMIN: % không phải quản trị (tìm thấy % tài khoản quản trị với email này)', v_email_admin_lam, v_n;
  end if;
  select p.id into v_admin from public.profiles p where lower(p.email) = v_email_admin_lam and p.is_admin;

  select count(*) into v_n from public.profiles p where lower(p.email) = v_email_nguoi_nhan;
  if v_n <> 1 then
    raise exception 'PG_SWITCH_TARGET: email % có % tài khoản (phải đúng 1). Người nhận đăng nhập Fillback bằng Google trước.', v_email_nguoi_nhan, v_n;
  end if;
  select * into r from public.profiles p where lower(p.email) = v_email_nguoi_nhan for update;
  if r.onboarded_at is null then
    raise exception 'PG_SWITCH_TARGET: % chưa hoàn tất hồ sơ. Người nhận làm xong bước hồ sơ rồi chạy lại.', v_email_nguoi_nhan;
  end if;
  if r.restricted then
    raise exception 'PG_SWITCH_TARGET: % đang bị hạn chế (profiles.restricted), không cấp quyền quản trị.', v_email_nguoi_nhan;
  end if;
  if r.id = v_admin then
    raise exception 'PG_SWITCH_TARGET: người làm và người nhận là một. Người làm đã là quản trị, không cần chạy.';
  end if;

  if r.is_admin and r.is_team_member then
    raise notice 'Khối A: % đã là quản trị và thành viên nhóm, không đổi gì.', v_email_nguoi_nhan;
    return;
  end if;

  update public.profiles set is_admin = true, is_team_member = true where id = r.id;
  insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
  values (v_admin, 'admin_grant_admin', 'profiles', r.id, v_ly_do,
          jsonb_build_object('email', r.email,
                             'is_admin_before', r.is_admin, 'is_team_member_before', r.is_team_member,
                             'via', 'docs/sql/paid-go-switch.sql khối A'));
end;
$khoi$;
  -- ===================================================== Thân Khối B (nguyên văn)
  k_b constant text := $khoi$
declare
  -- ĐIỀN 2 dòng dưới
  v_email_admin_lam text := 'DIEN_EMAIL_QUAN_TRI_DANG_LAM';
  v_ly_do           text := 'DIEN_LY_DO';
  -- hết phần điền
  v_admin    uuid;
  v_n        integer;
  v_cu       text;
  v_lech     text;
  v_am       text;
  v_vuot     text;
begin
  v_email_admin_lam := lower(trim(v_email_admin_lam));
  v_ly_do           := trim(v_ly_do);
  if v_email_admin_lam like 'dien_%' or v_ly_do like 'DIEN_%' or position('@' in v_email_admin_lam) = 0 then
    raise exception 'PG_SWITCH_INPUT: Khối B chưa điền email người làm và lý do';
  end if;
  if char_length(v_ly_do) < 5 then
    raise exception 'PG_SWITCH_INPUT: lý do phải từ 5 ký tự';
  end if;
  select count(*) into v_n from public.profiles p where lower(p.email) = v_email_admin_lam and p.is_admin;
  if v_n <> 1 then
    raise exception 'PG_SWITCH_NOT_ADMIN: % không phải quản trị (tìm thấy % tài khoản quản trị với email này)', v_email_admin_lam, v_n;
  end if;
  select p.id into v_admin from public.profiles p where lower(p.email) = v_email_admin_lam and p.is_admin;
  if not exists (select 1 from public.profiles where is_admin) then
    raise exception 'PG_SWITCH_NOT_ADMIN: chưa có quản trị nào để xác nhận tiền';
  end if;

  -- Khóa dòng cờ để hai người không bật/tắt cùng lúc
  select s.value into v_cu from public.app_settings s where s.name = 'paid_enabled' for update;
  if v_cu = 'true' then
    raise notice 'Khối B: thu tiền đang bật sẵn, không đổi gì.';
    return;
  end if;

  -- (như PG03) Sổ xu cân theo từng người
  select string_agg(x.user_id::text || ': ' || x.lech, '; ' order by x.user_id) into v_lech
  from (select u.user_id,
               coalesce((select sum(t.amount) from public.point_transactions t where t.user_id = u.user_id), 0)
               - coalesce((select sum(b.remaining) from public.point_batches b where b.user_id = u.user_id), 0) as lech
        from (select user_id from public.wallets
              union select user_id from public.point_batches
              union select user_id from public.point_transactions) u) x
  where x.lech <> 0;
  -- (như PG04) Không số âm: lô xu, phân bổ quỹ, quỹ trống của form, suất Paid còn lại của đơn
  select string_agg(dong, '; ') into v_am
  from (
    select 'lô ' || b.id::text || ' = ' || b.remaining as dong from public.point_batches b where b.remaining < 0
    union all
    select 'phân bổ quỹ ' || f.id::text || ' = ' || f.points_remaining from public.fund_allocations f where f.points_remaining < 0
    union all
    select 'quỹ trống form ' || s.id::text || ' = ' || public.fund_free_points(s.id)
      from public.surveys s
      where exists (select 1 from public.fund_allocations f where f.survey_id = s.id)
        and public.fund_free_points(s.id) < 0
    union all
    select 'suất đơn ' || o.id::text || ' = ' || (o.turns - c.n)
      from public.boost_orders o
      cross join lateral (select count(*) as n from public.turns t
                          where t.order_id = o.id
                            and (   (t.status = 'filling' and t.hold_until >= now())
                                 or t.status in ('pending_review', 'ops_review', 'disputed', 'accepted')
                                 or (t.status = 'rejected' and t.dispute_until > now()))) c
      where o.turns - c.n < 0
  ) neg;
  -- (như PG05) Lượt chấp nhận không vượt mục tiêu
  select string_agg(dong, '; ') into v_vuot
  from (
    select 'form ' || s.id::text || ' free ' || count(t.id) || '/' || s.turns_needed as dong
    from public.surveys s
    join public.turns t on t.survey_id = s.id and t.status = 'accepted' and t.source = 'free'
    group by s.id, s.turns_needed
    having count(t.id) > coalesce(s.turns_needed, 0)
    union all
    select 'đơn ' || o.id::text || ' ' || count(t.id) || '/' || o.turns
    from public.boost_orders o
    join public.turns t on t.order_id = o.id and t.status = 'accepted'
    group by o.id, o.turns
    having count(t.id) > o.turns
  ) over_;
  if v_lech is not null or v_am is not null or v_vuot is not null then
    raise exception 'PG_SWITCH_CHECK: KHÔNG bật. Lệch sổ xu: % | Số âm: % | Vượt mục tiêu: %',
      coalesce(left(v_lech, 300), 'không'), coalesce(left(v_am, 300), 'không'), coalesce(left(v_vuot, 300), 'không');
  end if;

  insert into public.app_settings (name, value) values ('paid_enabled', 'true')
  on conflict (name) do update set value = excluded.value;
  insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
  values (v_admin, 'paid_go_on', 'app_settings', null, v_ly_do,
          jsonb_build_object('name', 'paid_enabled', 'from', coalesce(v_cu, '(không có dòng)'), 'to', 'true',
                             'via', 'docs/sql/paid-go-switch.sql khối B'));
end;
$khoi$;
  -- ===================================================== Thân Khối C (nguyên văn)
  k_c constant text := $khoi$
declare
  -- ĐIỀN 2 dòng dưới
  v_email_admin_lam text := 'DIEN_EMAIL_QUAN_TRI_DANG_LAM';
  v_ly_do           text := 'DIEN_LY_DO';
  -- hết phần điền
  v_admin uuid;
  v_n     integer;
  v_cu    text;
begin
  v_email_admin_lam := lower(trim(v_email_admin_lam));
  v_ly_do           := trim(v_ly_do);
  if v_email_admin_lam like 'dien_%' or v_ly_do like 'DIEN_%' or position('@' in v_email_admin_lam) = 0 then
    raise exception 'PG_SWITCH_INPUT: Khối C chưa điền email người làm và lý do';
  end if;
  if char_length(v_ly_do) < 5 then
    raise exception 'PG_SWITCH_INPUT: lý do phải từ 5 ký tự';
  end if;
  select count(*) into v_n from public.profiles p where lower(p.email) = v_email_admin_lam and p.is_admin;
  if v_n <> 1 then
    raise exception 'PG_SWITCH_NOT_ADMIN: % không phải quản trị (tìm thấy % tài khoản quản trị với email này)', v_email_admin_lam, v_n;
  end if;
  select p.id into v_admin from public.profiles p where lower(p.email) = v_email_admin_lam and p.is_admin;

  select s.value into v_cu from public.app_settings s where s.name = 'paid_enabled' for update;
  if v_cu = 'false' then
    raise notice 'Khối C: thu tiền đang tắt sẵn, không đổi gì.';
    return;
  end if;

  insert into public.app_settings (name, value) values ('paid_enabled', 'false')
  on conflict (name) do update set value = excluded.value;
  insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
  values (v_admin, 'paid_go_off', 'app_settings', null, v_ly_do,
          jsonb_build_object('name', 'paid_enabled', 'from', coalesce(v_cu, '(không có dòng)'), 'to', 'false',
                             'via', 'docs/sql/paid-go-switch.sql khối C'));
end;
$khoi$;
  -- Ô cần điền trong các khối (kèm dấu nháy)
  o_admin  constant text := '''DIEN_EMAIL_QUAN_TRI_DANG_LAM''';
  o_nhan   constant text := '''DIEN_EMAIL_NGUOI_NHAN''';
  o_ly_do  constant text := '''DIEN_LY_DO''';

  v_goc   text := (select value from public.app_settings where name = 'paid_enabled');  -- null nếu không có dòng
  v_a     uuid := gen_random_uuid();   -- quản trị
  v_p     uuid := gen_random_uuid();   -- người thường, sẽ được cấp quản trị
  v_q     uuid := gen_random_uuid();   -- người chưa hoàn tất hồ sơ
  v_ea    text;
  v_ep    text;
  v_eq    text;
  u       uuid;
  v_msg   text;
  v_ctx   text;
begin
  v_ea := 'pgsw-' || v_a::text || '@fb.local';
  v_ep := 'pgsw-' || v_p::text || '@fb.local';
  v_eq := 'pgsw-' || v_q::text || '@fb.local';

  foreach u in array array[v_a, v_p] loop
    insert into auth.users (id, email, aud, role) values (u, 'pgsw-' || u::text || '@fb.local', 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  insert into auth.users (id, email, aud, role) values (v_q, v_eq, 'authenticated', 'authenticated');
  perform set_config('request.jwt.claims', '', true);
  update public.profiles set is_admin = true, is_team_member = true where id = v_a;

  -- Bắt đầu từ trạng thái tắt (trong giao dịch này), để kiểm bật thật sự
  update public.app_settings set value = 'false' where name = 'paid_enabled';
  if not found then
    insert into public.app_settings (name, value) values ('paid_enabled', 'false');
  end if;

  begin
    -- S1. Người không phải quản trị không bật được; cờ không đổi, không có nhật ký
    begin
      execute format('do %L', replace(replace(k_b, o_admin, quote_literal(v_ep)), o_ly_do, quote_literal('thử bật khi không phải quản trị')));
      raise exception 'S1: người thường phải bị chặn';
    exception when raise_exception then
      get stacked diagnostics v_msg = message_text;
      if v_msg not like 'PG_SWITCH_NOT_ADMIN%' then raise exception 'S1: sai lỗi: %', v_msg; end if;
    end;
    assert (select value from public.app_settings where name = 'paid_enabled') = 'false', 'S1: cờ phải vẫn tắt';
    assert not exists (select 1 from public.audit_log where actor_id = v_p), 'S1: không được ghi nhật ký';

    -- S2. Thiếu dữ liệu: chưa điền (chạy khối y nguyên), lý do dưới 5 ký tự
    begin
      execute format('do %L', k_b);
      raise exception 'S2: ô chưa điền phải bị chặn';
    exception when raise_exception then
      get stacked diagnostics v_msg = message_text;
      if v_msg not like 'PG_SWITCH_INPUT%' then raise exception 'S2: sai lỗi (chưa điền): %', v_msg; end if;
    end;
    begin
      execute format('do %L', replace(replace(k_b, o_admin, quote_literal(v_ea)), o_ly_do, quote_literal('abc ')));
      raise exception 'S2: lý do ngắn phải bị chặn';
    exception when raise_exception then
      get stacked diagnostics v_msg = message_text;
      if v_msg not like 'PG_SWITCH_INPUT%' then raise exception 'S2: sai lỗi (lý do ngắn): %', v_msg; end if;
    end;

    -- S3. Sổ xu lệch thì không bật: thêm một lô xu không có giao dịch tương ứng (chỉ trong khối con, bị hủy cùng lỗi)
    begin
      insert into public.point_batches (user_id, source, amount_original, remaining, is_locked, expires_at, source_ref)
      values (v_p, 'earned', 5, 5, false, now() + interval '1 day', 'pgsw-test-lech');
      execute format('do %L', replace(replace(k_b, o_admin, quote_literal(v_ea)), o_ly_do, quote_literal('thử bật khi sổ xu lệch')));
      raise exception 'S3: sổ xu lệch phải chặn bật';
    exception when raise_exception then
      get stacked diagnostics v_msg = message_text;
      if v_msg not like 'PG_SWITCH_CHECK%' or position(v_p::text in v_msg) = 0 then
        raise exception 'S3: sai lỗi: %', v_msg;
      end if;
    end;
    assert not exists (select 1 from public.point_batches where source_ref = 'pgsw-test-lech'), 'S3: lô thử phải bị hủy';
    assert (select value from public.app_settings where name = 'paid_enabled') = 'false', 'S3: cờ phải vẫn tắt';

    -- S4. Quản trị bật lần 1: cờ 'true', đúng 1 dòng paid_go_on
    execute format('do %L', replace(replace(k_b, o_admin, quote_literal(v_ea)), o_ly_do, quote_literal('Paid GO thử nghiệm')));
    assert (select value from public.app_settings where name = 'paid_enabled') = 'true', 'S4: cờ phải bật';
    assert (select count(*) from public.audit_log where actor_id = v_a and action = 'paid_go_on') = 1, 'S4: phải có đúng 1 nhật ký bật';
    assert (select reason from public.audit_log where actor_id = v_a and action = 'paid_go_on') = 'Paid GO thử nghiệm',
      'S4: nhật ký phải ghi lý do';

    -- S5. Bật lần 2: không đổi gì, không ghi nhật ký thứ hai
    execute format('do %L', replace(replace(k_b, o_admin, quote_literal(v_ea)), o_ly_do, quote_literal('Paid GO thử nghiệm lần hai')));
    assert (select value from public.app_settings where name = 'paid_enabled') = 'true', 'S5: cờ phải vẫn bật';
    assert (select count(*) from public.audit_log where actor_id = v_a and action = 'paid_go_on') = 1, 'S5: bật hai lần chỉ được 1 nhật ký';

    -- S6. Người thường không tắt được
    begin
      execute format('do %L', replace(replace(k_c, o_admin, quote_literal(v_ep)), o_ly_do, quote_literal('thử tắt khi không phải quản trị')));
      raise exception 'S6: người thường phải bị chặn';
    exception when raise_exception then
      get stacked diagnostics v_msg = message_text;
      if v_msg not like 'PG_SWITCH_NOT_ADMIN%' then raise exception 'S6: sai lỗi: %', v_msg; end if;
    end;
    assert (select value from public.app_settings where name = 'paid_enabled') = 'true', 'S6: cờ phải vẫn bật';

    -- S7. Tắt khẩn cấp: cờ 'false', đúng 1 dòng paid_go_off; tắt lần 2 không ghi thêm
    execute format('do %L', replace(replace(k_c, o_admin, quote_literal(v_ea)), o_ly_do, quote_literal('Tắt khẩn cấp thử nghiệm')));
    assert (select value from public.app_settings where name = 'paid_enabled') = 'false', 'S7: cờ phải tắt';
    assert (select count(*) from public.audit_log where actor_id = v_a and action = 'paid_go_off') = 1, 'S7: phải có đúng 1 nhật ký tắt';
    execute format('do %L', replace(replace(k_c, o_admin, quote_literal(v_ea)), o_ly_do, quote_literal('Tắt khẩn cấp lần hai')));
    assert (select count(*) from public.audit_log where actor_id = v_a and action = 'paid_go_off') = 1, 'S7: tắt hai lần chỉ được 1 nhật ký';

    -- S8. Khối A: người thường không cấp được; người chưa hoàn tất hồ sơ không được cấp; tự cấp bị chặn
    begin
      execute format('do %L', replace(replace(replace(k_a, o_admin, quote_literal(v_ep)), o_nhan, quote_literal(v_ea)), o_ly_do, quote_literal('thử cấp khi không phải quản trị')));
      raise exception 'S8: người thường phải bị chặn';
    exception when raise_exception then
      get stacked diagnostics v_msg = message_text;
      if v_msg not like 'PG_SWITCH_NOT_ADMIN%' then raise exception 'S8: sai lỗi (người thường): %', v_msg; end if;
    end;
    begin
      execute format('do %L', replace(replace(replace(k_a, o_admin, quote_literal(v_ea)), o_nhan, quote_literal(v_eq)), o_ly_do, quote_literal('cấp cho người chưa có hồ sơ')));
      raise exception 'S8: người chưa hoàn tất hồ sơ phải bị chặn';
    exception when raise_exception then
      get stacked diagnostics v_msg = message_text;
      if v_msg not like 'PG_SWITCH_TARGET%' then raise exception 'S8: sai lỗi (chưa hồ sơ): %', v_msg; end if;
    end;
    begin
      execute format('do %L', replace(replace(replace(k_a, o_admin, quote_literal(v_ea)), o_nhan, quote_literal(v_ea)), o_ly_do, quote_literal('tự cấp cho chính mình')));
      raise exception 'S8: tự cấp phải bị chặn';
    exception when raise_exception then
      get stacked diagnostics v_msg = message_text;
      if v_msg not like 'PG_SWITCH_TARGET%' then raise exception 'S8: sai lỗi (tự cấp): %', v_msg; end if;
    end;
    assert not (select is_admin from public.profiles where id = v_q), 'S8: người chưa hồ sơ không được thành quản trị';

    -- S9. Khối A đúng (email viết hoa, thừa dấu cách vẫn nhận): người nhận thành quản trị và thành viên nhóm,
    --     1 nhật ký; chạy lại không ghi thêm. Người vừa được cấp dùng được Khối B ngay.
    execute format('do %L', replace(replace(replace(k_a, o_admin, quote_literal(upper(v_ea))), o_nhan, quote_literal(' ' || v_ep || ' ')), o_ly_do, quote_literal('Người trực thanh toán ca 1')));
    assert (select is_admin and is_team_member from public.profiles where id = v_p), 'S9: phải là quản trị và thành viên nhóm';
    assert (select count(*) from public.audit_log where action = 'admin_grant_admin' and entity_id = v_p and actor_id = v_a) = 1,
      'S9: phải có đúng 1 nhật ký cấp quyền';
    execute format('do %L', replace(replace(replace(k_a, o_admin, quote_literal(v_ea)), o_nhan, quote_literal(v_ep)), o_ly_do, quote_literal('Người trực thanh toán ca 1 lần hai')));
    assert (select count(*) from public.audit_log where action = 'admin_grant_admin' and entity_id = v_p) = 1,
      'S9: cấp hai lần chỉ được 1 nhật ký';
    execute format('do %L', replace(replace(k_b, o_admin, quote_literal(v_ep)), o_ly_do, quote_literal('Quản trị mới bật thử')));
    assert (select value from public.app_settings where name = 'paid_enabled') = 'true', 'S9: quản trị mới phải bật được';
  exception when others then
    -- Ghi thêm nơi lỗi để biết câu nào hỏng (SQL Editor chỉ hiện dòng thông báo)
    get stacked diagnostics v_msg = message_text, v_ctx = pg_exception_context;
    raise exception '% || NƠI LỖI: %', v_msg, left(v_ctx, 400);
  end;

  -- Trả cờ về đúng giá trị lúc bắt đầu
  if v_goc is null then
    delete from public.app_settings where name = 'paid_enabled';
  else
    update public.app_settings set value = v_goc where name = 'paid_enabled';
  end if;
  assert (select value from public.app_settings where name = 'paid_enabled') is not distinct from v_goc,
    'Dọn: cờ paid_enabled phải về giá trị ban đầu';
end;
$test$;

rollback;
