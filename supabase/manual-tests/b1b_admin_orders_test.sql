-- Kiểm thử Batch B1b: fn_admin_list_orders trả thêm thông tin form cho hàng chờ đơn trên /admin.
-- Chạy sau khi đã db push migration b1b_admin_orders_detail. Đạt: "Success. No rows returned". Không đạt: báo lỗi kèm mã Q1 đến Q4.
-- Tự bọc begin/rollback: tài khoản, form, đơn test không được lưu lại. Không đổi cờ paid_enabled.
begin;

do $$
declare
  v_dl    timestamptz := least(now() + interval '5 days', public.fn__max_deadline());
  v_a     uuid := gen_random_uuid();   -- quản trị
  v_a2    uuid := gen_random_uuid();   -- quản trị thứ hai, cũng là người mua
  v_p     uuid := gen_random_uuid();   -- người mua thường
  v_s     uuid;
  v_s2    uuid;
  v_o     uuid;
  v_o2    uuid;
  v_r     jsonb;
  v_e     jsonb;
  u       uuid;
begin
  assert coalesce((select value from public.app_settings where name = 'paid_enabled'), 'false') = 'false',
    'Chuẩn bị: cờ thu tiền paid_enabled phải đang tắt';

  foreach u in array array[v_a, v_a2, v_p] loop
    insert into auth.users (id, email, aud, role) values (u, 'b1b-' || u::text || '@fb.local', 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  update public.profiles set is_admin = true, is_team_member = true where id in (v_a, v_a2);
  perform set_config('request.jwt.claims', '', true);

  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule,
                              screening_questions, target_criteria, share_slug)
  values (v_p, 'pending_review', 'B1b có sàng lọc', 'https://forms.office.com/r/B1bS', 4, 5, v_dl, true,
          '[{"id": "q1", "text": "Bạn đang đi làm thêm?", "pass_answer": true}]'::jsonb,
          '{"years": [3, 4]}'::jsonb, null) returning id into v_s;
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline, ack_72h_rule)
  values (v_a2, 'pending_review', 'B1b của quản trị', 'https://forms.office.com/r/B1bA', 4, 5, v_dl, true) returning id into v_s2;
  -- Mở form như hàm duyệt làm: giữ quỹ từ 10 xu khởi đầu rồi mới chuyển sang open
  perform public.hold_to_fund(v_s, 5, 'survey:' || v_s || ':open');
  perform public.hold_to_fund(v_s2, 5, 'survey:' || v_s2 || ':open');
  update public.surveys
     set status = 'open', opened_at = now(), approved_minutes = 4,
         share_slug = case id when v_s then 'B1BTEST1' else 'B1BTEST2' end
   where id in (v_s, v_s2);

  -- Đơn chờ kiểm tra cung (ghi thẳng bằng quyền postgres, không qua RPC nên không cần bật cờ thu tiền)
  insert into public.boost_orders (survey_id, buyer_id, packs, points_per_turn, turns, unit_price_vnd, amount_vnd,
                                   status, supply_snapshot)
  values (v_s, v_p, 1, 1, 30, 1500, 45000, 'supply_check',
          '{"eligible": 80, "required": 60, "upper_bound": true}'::jsonb) returning id into v_o;
  insert into public.boost_orders (survey_id, buyer_id, packs, points_per_turn, turns, unit_price_vnd, amount_vnd,
                                   status, supply_snapshot)
  values (v_s2, v_a2, 1, 1, 30, 1500, 45000, 'supply_failed',
          '{"eligible": 3, "required": 60, "upper_bound": false}'::jsonb) returning id into v_o2;

  -- Q1. Quyền giữ nguyên: chỉ authenticated gọi được, anon không; người thường bị FB015
  assert has_function_privilege('authenticated', 'public.fn_admin_list_orders(integer)', 'execute')
     and not has_function_privilege('anon', 'public.fn_admin_list_orders(integer)', 'execute'),
    'Q1: quyền fn_admin_list_orders phải chỉ cho authenticated';
  perform set_config('request.jwt.claims', json_build_object('sub', v_p, 'role', 'authenticated')::text, true);
  begin
    perform public.fn_admin_list_orders(100);
    raise exception 'Q1: người thường phải bị FB015';
  exception when sqlstate 'FB015' then null;
  end;

  -- Q2. Quản trị thấy đủ 5 khóa mới của form, cùng các khóa cũ của B1a
  perform set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  v_r := public.fn_admin_list_orders(100);
  select e into v_e from jsonb_array_elements(v_r) e where e ->> 'id' = v_o::text;
  assert v_e is not null, 'Q2: phải thấy đơn chờ kiểm tra cung';
  assert v_e -> 'screening_questions' -> 0 ->> 'text' = 'Bạn đang đi làm thêm?'
     and (v_e -> 'screening_questions' -> 0 ->> 'pass_answer')::boolean, format('Q2: thiếu câu sàng lọc: %s', v_e);
  assert v_e -> 'target_criteria' -> 'years' = '[3, 4]'::jsonb, format('Q2: thiếu tiêu chí: %s', v_e);
  assert v_e ->> 'share_slug' = 'B1BTEST1' and v_e ->> 'survey_status' = 'open'
     and (v_e ->> 'deadline')::timestamptz = v_dl, format('Q2: thiếu slug, trạng thái hoặc hạn chót form: %s', v_e);
  assert v_e ->> 'status' = 'supply_check' and v_e ->> 'buyer_email' like 'b1b-%'
     and not (v_e ->> 'is_self')::boolean and (v_e ->> 'amount_vnd')::int = 45000
     and v_e ? 'transfer_code_admin' and v_e ? 'bank_ref', format('Q2: khóa cũ của B1a phải còn: %s', v_e);

  -- Q3. Form không có câu sàng lọc và tiêu chí: trả mảng rỗng và đối tượng rỗng (không null); đơn của chính mình có is_self
  perform set_config('request.jwt.claims', json_build_object('sub', v_a2, 'role', 'authenticated')::text, true);
  select e into v_e from jsonb_array_elements(public.fn_admin_list_orders(100)) e where e ->> 'id' = v_o2::text;
  assert v_e -> 'screening_questions' = '[]'::jsonb and jsonb_typeof(v_e -> 'target_criteria') = 'object'
     and (v_e ->> 'is_self')::boolean, format('Q3: form không sàng lọc trả rỗng, đơn của mình có is_self: %s', v_e);

  -- Q4. Giới hạn số dòng vẫn như cũ (1 đến 500)
  assert jsonb_array_length(public.fn_admin_list_orders(1)) = 1, 'Q4: p_limit = 1 phải trả 1 đơn';
  assert coalesce((select value from public.app_settings where name = 'paid_enabled'), 'false') = 'false',
    'Q4: cờ thu tiền vẫn tắt';
  perform set_config('request.jwt.claims', '', true);
end;
$$;

rollback;
