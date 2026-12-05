-- Kiểm thử Batch B2: mã lỗi đổi từ PT0xx sang FB0xx.
-- Chạy sau khi đã db push migration b2_error_codes. Đạt: "Success. No rows returned". Không đạt: báo lỗi kèm mã E1 đến E6.
-- Tự bọc begin/rollback, không tạo hay sửa dữ liệu nào.
-- Kiểm thử đầy đủ từng mã: chạy lại các file test cũ (đã đổi sang FB0xx ở cùng batch).
begin;

do $$
declare
  v_state text;
  v_msg   text;
  v_bad   text;
begin
  -- E1. Không còn hàm nào trong public (trừ hàm của extension) chứa mã PT0xx
  select string_agg(p.oid::regprocedure::text, ', ') into v_bad
  from pg_catalog.pg_proc p
  join pg_catalog.pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.prokind = 'f' and p.prosrc ~ '\mPT0[0-9]{2}\M'
    and not exists (select 1 from pg_catalog.pg_depend d
                    where d.classid = 'pg_catalog.pg_proc'::regclass and d.objid = p.oid and d.deptype = 'e');
  assert v_bad is null, format('E1: còn hàm dùng mã PT0xx: %s', v_bad);

  -- E2. Hàm RPC báo đúng mã FB và giữ câu "MÃ_CHỮ: ..." (chưa đăng nhập gọi fn_start_turn)
  perform set_config('request.jwt.claims', '{}', true);
  begin
    perform public.fn_start_turn(gen_random_uuid(), '{}'::jsonb);
    raise exception 'E2: chưa đăng nhập phải báo lỗi';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate, v_msg = message_text;
  end;
  assert v_state = 'FB003', format('E2: phải FB003, đang là %s (%s)', v_state, v_msg);
  assert v_msg like 'NOT_OWNER:%', format('E2: câu báo lỗi phải giữ tiền tố NOT_OWNER: %s', v_msg);

  -- E3. Hàm quản trị gọi fn__require_admin báo FB015 (fn_admin_adjust khi không phải quản trị)
  begin
    perform public.fn_admin_adjust(gen_random_uuid(), 1, 'kiểm thử B2', gen_random_uuid());
    raise exception 'E3: không phải quản trị phải báo lỗi';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate, v_msg = message_text;
  end;
  assert v_state = 'FB015' and v_msg like 'NOT_ADMIN:%', format('E3: phải FB015 NOT_ADMIN, đang là %s (%s)', v_state, v_msg);

  -- E4. Khối bắt lỗi bên trong fn_review_survey đổi theo (bắt FB001 khi giữ trước, FB019 khi mở bài)
  assert (select prosrc from pg_catalog.pg_proc where oid = 'public.fn_review_survey(uuid, text, integer, text)'::regprocedure)
         ~ 'sqlstate ''FB001''', 'E4: fn_review_survey phải bắt FB001';
  assert (select prosrc from pg_catalog.pg_proc where oid = 'public.fn_review_survey(uuid, text, integer, text)'::regprocedure)
         ~ 'sqlstate ''FB019''', 'E4: fn_review_survey phải bắt FB019';

  -- E5. Trigger sổ xu và trigger mở bài báo mã FB
  assert (select prosrc from pg_catalog.pg_proc where oid = 'public.tg_append_only()'::regprocedure) ~ '''FB020''',
    'E5: tg_append_only phải báo FB020';
  assert (select prosrc from pg_catalog.pg_proc where oid = 'public.tg_surveys_guard_open()'::regprocedure) ~ '''FB019''',
    'E5: tg_surveys_guard_open phải báo FB019';

  -- E6. Tạo lại hàm không làm đổi quyền và thuộc tính
  assert has_function_privilege('authenticated', 'public.fn_start_turn(uuid, jsonb)', 'execute'),
    'E6: authenticated phải còn quyền gọi fn_start_turn';
  assert not has_function_privilege('anon', 'public.fn_start_turn(uuid, jsonb)', 'execute'),
    'E6: anon không được gọi fn_start_turn';
  assert has_function_privilege('authenticated', 'public.fn_admin_adjust(uuid, integer, text, uuid)', 'execute')
     and not has_function_privilege('anon', 'public.fn_admin_adjust(uuid, integer, text, uuid)', 'execute'),
    'E6: quyền fn_admin_adjust bị đổi';
  assert (select prosecdef and proconfig @> array['search_path=""']
          from pg_catalog.pg_proc where oid = 'public.fn_start_turn(uuid, jsonb)'::regprocedure),
    'E6: fn_start_turn phải giữ security definer và search_path rỗng';
end;
$$;

rollback;
