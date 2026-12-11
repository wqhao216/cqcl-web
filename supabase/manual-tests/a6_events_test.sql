-- Kiểm thử Batch A6: bảng events, fn_track, số liệu lời chào "Gói Tăng tốc sắp mở".
-- Chạy sau khi đã db push migration a6_coming_soon. Đạt: "Success. No rows returned". Không đạt: báo lỗi kèm mã K1 đến K7.
-- Tự bọc begin/rollback: tài khoản, form, sự kiện test không được lưu lại.
begin;

do $$
declare
  v_a     uuid := gen_random_uuid();   -- quản trị (đọc số liệu)
  v_p     uuid := gen_random_uuid();   -- người đăng thật
  v_q     uuid := gen_random_uuid();   -- người đăng tài khoản test
  v_s     uuid;
  v_s2    uuid;
  v_sq    uuid;
  v_r     jsonb;
  v_m0    jsonb;
  v_m1    jsonb;
  v_n     integer;
  u       uuid;
begin
  foreach u in array array[v_a, v_p, v_q] loop
    insert into auth.users (id, email, aud, role) values (u, 'a6-' || u::text || '@fb.local', 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  update public.profiles set is_admin = true, is_team_member = true where id = v_a;
  update public.profiles set is_test = true where id = v_q;
  insert into public.surveys (poster_id, title) values (v_p, 'A6 S') returning id into v_s;
  insert into public.surveys (poster_id, title) values (v_p, 'A6 S2') returning id into v_s2;
  insert into public.surveys (poster_id, title) values (v_q, 'A6 SQ') returning id into v_sq;

  perform set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  v_m0 := public.fn_admin_metrics();

  -- K1. Client không đọc, không ghi trực tiếp bảng events
  assert not has_table_privilege('authenticated', 'public.events', 'select')
     and not has_table_privilege('authenticated', 'public.events', 'insert')
     and not has_table_privilege('anon', 'public.events', 'select')
     and not has_table_privilege('anon', 'public.events', 'insert'), 'K1: client không được có quyền trên events';
  begin
    set local role authenticated;
    perform 1 from public.events limit 1;
    raise exception 'K1: authenticated đọc được events';
  exception when insufficient_privilege then null;
  end;
  begin
    set local role anon;
    perform 1 from public.events limit 1;
    raise exception 'K1: anon đọc được events';
  exception when insufficient_privilege then null;
  end;
  assert not has_function_privilege('anon', 'public.fn_track(text, uuid, jsonb)', 'execute'), 'K1: anon không gọi fn_track';

  -- K2. Tên sự kiện lạ bị chặn; chưa đăng nhập bị chặn
  perform set_config('request.jwt.claims', json_build_object('sub', v_p, 'role', 'authenticated')::text, true);
  begin
    perform public.fn_track('buy_now', v_s, '{"moment": "a"}'::jsonb);
    raise exception 'K2: tên lạ phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_track(null, v_s, '{}'::jsonb);
    raise exception 'K2: tên rỗng phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  perform set_config('request.jwt.claims', '', true);
  begin
    perform public.fn_track('visit', null, '{}'::jsonb);
    raise exception 'K2: chưa đăng nhập phải bị chặn';
  exception when sqlstate 'FB003' then null;
  end;

  -- K3. Lời chào phải đúng form của mình và có thời điểm a, b hoặc c
  perform set_config('request.jwt.claims', json_build_object('sub', v_p, 'role', 'authenticated')::text, true);
  begin
    perform public.fn_track('offer_view', v_sq, '{"moment": "a"}'::jsonb);
    raise exception 'K3: form của người khác phải bị chặn';
  exception when sqlstate 'FB003' then null;
  end;
  begin
    -- Batch TT3: 'd' thành mốc chào hợp lệ (sắp hết suất), nên dùng 'x' làm thời điểm lạ
    perform public.fn_track('offer_view', v_s, '{"moment": "x"}'::jsonb);
    raise exception 'K3: thời điểm lạ phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_track('offer_view', v_s, '{}'::jsonb);
    raise exception 'K3: thiếu thời điểm phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;

  -- K4. offer_view: cùng người, cùng form, cùng thời điểm trong 1 giờ chỉ ghi 1 lần
  v_r := public.fn_track('offer_view', v_s, '{"moment": "a"}'::jsonb);
  assert (v_r ->> 'recorded')::boolean and not (v_r ->> 'interested')::boolean, format('K4: lần đầu phải ghi: %s', v_r);
  v_r := public.fn_track('offer_view', v_s, '{"moment": "a"}'::jsonb);
  assert not (v_r ->> 'recorded')::boolean, 'K4: trong 1 giờ không ghi lại';
  v_r := public.fn_track('offer_view', v_s, '{"moment": "c"}'::jsonb);
  assert (v_r ->> 'recorded')::boolean, 'K4: thời điểm khác thì ghi';
  v_r := public.fn_track('offer_view', v_s2, '{"moment": "a"}'::jsonb);
  assert (v_r ->> 'recorded')::boolean, 'K4: form khác thì ghi';
  update public.events set created_at = now() - interval '61 minutes'
   where name = 'offer_view' and user_id = v_p and survey_id = v_s and props ->> 'moment' = 'a';
  v_r := public.fn_track('offer_view', v_s, '{"moment": "a"}'::jsonb);
  assert (v_r ->> 'recorded')::boolean, 'K4: quá 1 giờ thì ghi lại';
  select count(*) into v_n from public.events where name = 'offer_view' and user_id = v_p and survey_id = v_s;
  assert v_n = 3, format('K4: phải có 3 dòng offer_view cho form S, đang %s', v_n);

  -- K5. offer_interest không ghi trùng: mỗi người mỗi form 1 lần, kể cả bấm ở thời điểm khác
  v_r := public.fn_track('offer_interest', v_s, '{"moment": "a"}'::jsonb);
  assert (v_r ->> 'recorded')::boolean and (v_r ->> 'interested')::boolean, format('K5: lần đầu phải ghi: %s', v_r);
  v_r := public.fn_track('offer_interest', v_s, '{"moment": "a"}'::jsonb);
  assert not (v_r ->> 'recorded')::boolean and (v_r ->> 'interested')::boolean, 'K5: bấm lại không ghi thêm';
  v_r := public.fn_track('offer_interest', v_s, '{"moment": "b"}'::jsonb);
  assert not (v_r ->> 'recorded')::boolean, 'K5: thời điểm khác cùng form cũng không ghi thêm';
  select count(*) into v_n from public.events where name = 'offer_interest' and user_id = v_p and survey_id = v_s;
  assert v_n = 1, format('K5: phải có đúng 1 dòng offer_interest, đang %s', v_n);
  v_r := public.fn_track('offer_view', v_s, '{"moment": "b"}'::jsonb);
  assert (v_r ->> 'interested')::boolean, 'K5: lần chào sau phải biết người này đã bấm';
  assert (select user_id = v_p from public.events where name = 'offer_interest' and survey_id = v_s),
    'K5: user_id phải lấy từ auth.uid()';

  -- K6. Tài khoản test vẫn ghi được nhưng không tính vào số liệu
  perform set_config('request.jwt.claims', json_build_object('sub', v_q, 'role', 'authenticated')::text, true);
  perform public.fn_track('offer_view', v_sq, '{"moment": "c"}'::jsonb);
  perform public.fn_track('offer_interest', v_sq, '{"moment": "c"}'::jsonb);

  -- K7. fn_admin_metrics: người đăng duy nhất đã thấy lời chào và đã bấm (người đăng thật +1, tài khoản test không tính)
  perform set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  v_m1 := public.fn_admin_metrics();
  assert (v_m1 #>> '{offers,viewers}')::int = (v_m0 #>> '{offers,viewers}')::int + 1,
    format('K7: viewers phải tăng 1: trước %s, sau %s', v_m0 -> 'offers', v_m1 -> 'offers');
  assert (v_m1 #>> '{offers,interested}')::int = (v_m0 #>> '{offers,interested}')::int + 1,
    format('K7: interested phải tăng 1: trước %s, sau %s', v_m0 -> 'offers', v_m1 -> 'offers');
  assert (v_m1 #>> '{offers,by_moment,a}')::int = (v_m0 #>> '{offers,by_moment,a}')::int + 1
     and (v_m1 #>> '{offers,by_moment,c}')::int = (v_m0 #>> '{offers,by_moment,c}')::int + 1,
    'K7: by_moment phải đếm theo người cho từng thời điểm, không tính tài khoản test';
  perform set_config('request.jwt.claims', json_build_object('sub', v_p, 'role', 'authenticated')::text, true);
  begin
    perform public.fn_admin_metrics();
    raise exception 'K7: người thường không đọc được số liệu';
  exception when sqlstate 'FB015' then null;
  end;
end;
$$;

rollback;
