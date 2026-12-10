-- Test Batch EX1: fn_admin_export. Chạy trong transaction, tự rollback.
-- Cần ít nhất 1 tài khoản is_admin và 1 tài khoản không phải quản trị.
begin;
do $$
declare
  v_admin uuid;
  v_user  uuid;
  v_out   jsonb;
  v_kind  text;
begin
  select id into v_admin from public.profiles where is_admin limit 1;
  select id into v_user  from public.profiles where not is_admin limit 1;
  if v_admin is null or v_user is null then
    raise exception 'Cần 1 tài khoản quản trị và 1 tài khoản thường để test';
  end if;

  -- 1. Người thường gọi: bị chặn NOT_ADMIN
  perform set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
  begin
    perform public.fn_admin_export('users');
    raise exception 'FAIL: người thường xuất được dữ liệu';
  exception when sqlstate 'FB015' then null;
  end;
  assert not has_function_privilege('anon', 'public.fn_admin_export(text)', 'execute'), 'FAIL: anon gọi được fn_admin_export';

  -- 2. Quản trị gọi đủ 4 loại: luôn ra mảng jsonb
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated')::text, true);
  foreach v_kind in array array['users', 'surveys', 'turns', 'transactions', 'disputes', 'orders', 'feedback', 'audit'] loop
    v_out := public.fn_admin_export(v_kind);
    if jsonb_typeof(v_out) <> 'array' then
      raise exception 'FAIL: % không trả mảng', v_kind;
    end if;
  end loop;

  -- 3. Số dòng users = số profiles, xu_available khớp wallet_available
  v_out := public.fn_admin_export('users');
  if jsonb_array_length(v_out) <> (select count(*) from public.profiles) then
    raise exception 'FAIL: số dòng users không khớp profiles';
  end if;
  if exists (
    select 1 from jsonb_array_elements(v_out) e
    join public.profiles p on p.email = e->>'email'
    where (e->>'xu_available')::int <> public.wallet_available(p.id)
  ) then
    raise exception 'FAIL: xu_available lệch wallet_available';
  end if;

  -- 4. Loại sai: báo BAD_KIND
  begin
    perform public.fn_admin_export('abc');
    raise exception 'FAIL: loại sai vẫn chạy';
  exception when sqlstate '22023' then null;
  end;
end;
$$;
rollback;
