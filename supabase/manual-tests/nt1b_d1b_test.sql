-- Kiểm thử Batch NT1b + D1b: fn__push_check_secret không còn mã PT0xx mà vẫn chặn như cũ; chữ mới của tin "sắp đủ lượt".
-- Chạy SAU migration 20261213140000_nt1b_d1b_cleanup.sql, ở tab khác của SQL Editor. Đạt: "Success. No rows returned".
-- Không đạt: SQL Editor báo lỗi kèm mã S1 đến S3, W1 đến W3.
-- Tự bọc begin/rollback: tài khoản, form test không được lưu lại. Test đọc mã bí mật 'plugin' để thử "mã đúng" nhưng
-- không in ra ở đâu. Email test dùng miền example.test.
-- Nên chạy lại thêm: b2_error_codes_test.sql (E1 phải đạt), nt1_push_digest_test.sql, d1_filler_invites_test.sql.
begin;

do $$
declare
  v_secret text;
  v_state  text;
  v_msg    text;
  v_u      uuid := gen_random_uuid();
  v_my     uuid;
  v_s      uuid;
  v_r      jsonb;
  v_long   text := 'Khảo sát thói quen sử dụng mạng xã hội của sinh viên năm nhất tại TP.HCM';
begin
  -- S1. Không còn mã PT0xx trong fn__push_check_secret
  if (select p.prosrc from pg_catalog.pg_proc p where p.oid = 'public.fn__push_check_secret(text)'::regprocedure) ~ '\mPT0[0-9]{2}\M' then
    raise exception 'S1: fn__push_check_secret còn mã PT0xx';
  end if;
  assert not has_function_privilege('authenticated', 'public.fn__push_check_secret(text)', 'execute')
     and not has_function_privilege('anon', 'public.fn__push_check_secret(text)', 'execute'),
    'S1: fn__push_check_secret phải là hàm nội bộ';

  -- S2. Mã sai, mã rỗng: FB003 với đúng câu cũ; route gửi push (fn_push_claim) cũng bị chặn
  begin
    perform public.fn__push_check_secret('sai-ma-' || gen_random_uuid()::text);
    raise exception 'S2: mã sai phải bị chặn';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate, v_msg = message_text;
    if v_state <> 'FB003' or v_msg <> 'NOT_OWNER: sai mã bí mật' then
      raise exception 'S2: mã sai phải báo FB003 "NOT_OWNER: sai mã bí mật", đang % "%"', v_state, v_msg;
    end if;
  end;
  begin
    perform public.fn__push_check_secret(null);
    raise exception 'S2: mã rỗng phải bị chặn';
  exception when sqlstate 'FB003' then null;
  end;
  begin
    perform public.fn_push_claim('sai-ma-' || gen_random_uuid()::text, 1);
    raise exception 'S2: fn_push_claim với mã sai phải bị chặn';
  exception when sqlstate 'FB003' then null;
  end;

  -- S3. Mã đúng: qua
  select value into v_secret from public.app_secrets where name = 'plugin';
  assert v_secret is not null, 'S3: thiếu app_secrets.plugin';
  perform public.fn__push_check_secret(v_secret);

  -- W1. Rút tên: ngắn giữ nguyên; dài cắt ở ranh giới từ, thêm "…"; một từ quá dài thì cắt cứng; gộp khoảng trắng
  assert public.fn__short_text('Form ngắn', 40) = 'Form ngắn', 'W1: chuỗi ngắn phải giữ nguyên';
  assert public.fn__short_text('  Form   có   khoảng  trắng ', 40) = 'Form có khoảng trắng', 'W1: phải gộp khoảng trắng';
  assert public.fn__short_text(v_long, 40) = 'Khảo sát thói quen sử dụng mạng xã hội…',
    format('W1: cắt ở ranh giới từ sai: %s', public.fn__short_text(v_long, 40));
  assert char_length(public.fn__short_text(v_long, 40)) <= 41, 'W1: dài tối đa 40 ký tự cộng dấu …';
  assert public.fn__short_text(repeat('a', 60), 40) = repeat('a', 40) || '…', 'W1: từ quá dài phải cắt cứng';
  assert public.fn__short_text('Một hai ba bốn năm sáu bảy tám chín mười', 40) = 'Một hai ba bốn năm sáu bảy tám chín mười',
    'W1: đúng 40 ký tự thì giữ nguyên';
  assert public.fn__short_text(null, 40) is null and public.fn__short_text('   ', 40) is null, 'W1: rỗng trả null';

  -- W2. Chữ tin "sắp đủ lượt": 2 câu, tên form đã rút
  insert into auth.users (id, email, aud, role)
  values (v_u, 'nt1b-' || left(v_u::text, 8) || '@example.test', 'authenticated', 'authenticated');
  insert into public.surveys (poster_id, status, title, declared_minutes, turns_needed, deadline)
  values (v_u, 'draft', 'Form của tôi', 4, 1, public.fn__max_deadline()) returning id into v_my;
  insert into public.surveys (poster_id, status, title, declared_minutes, turns_needed, deadline)
  values (v_u, 'draft', v_long, 7, 5, public.fn__max_deadline()) returning id into v_s;
  v_r := public.fn__recip_near_text(v_s, v_my, 2);
  if v_r ->> 'title' <> 'Form của người từng giúp bạn sắp đủ lượt'
     or v_r ->> 'body' <> format('Một người đã điền form "Form của tôi" của bạn. Form "Khảo sát thói quen sử dụng mạng xã hội…" '
                                 || 'của họ chỉ còn thiếu 2 lượt là đủ (7 phút, +%s xu). Điền giúp họ về đích nhé.',
                                 (select points_per_turn from public.surveys where id = v_s)) then
    raise exception 'W2: chữ tin "sắp đủ lượt" sai: %', v_r;
  end if;

  -- W3. Form không có tiêu đề
  update public.surveys set title = '' where id = v_my;
  v_r := public.fn__recip_near_text(v_s, v_my, 1);
  if v_r ->> 'body' not like 'Một người đã điền form "Form không có tiêu đề" của bạn.%' then
    raise exception 'W3: form không có tiêu đề phải ghi "Form không có tiêu đề": %', v_r ->> 'body';
  end if;
end;
$$;

rollback;
