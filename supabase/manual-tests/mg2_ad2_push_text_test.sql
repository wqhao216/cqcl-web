-- Kiểm thử Batch MG2: tin quản trị "Lượt cần vận hành quyết" đọc số giờ từ app_config.ops_hours.
-- Chạy SAU migration 20261213170000_mg2_ad2_push_text.sql, ở tab khác của SQL Editor. Đạt: "Success. No rows returned".
-- Không đạt: SQL Editor báo lỗi kèm mã M0 đến M4.
-- Tự bọc begin/rollback: tài khoản, form, lượt, thông báo test và mọi thay đổi app_config, app_settings đều không được lưu.
-- KHÔNG gửi tin đẩy thật: push_dispatch_url đặt '' nên không gọi mạng.
-- Cần chạy trước mốc max_deadline (25/12) để form test mở được.
begin;

create function pg_temp.mg2_as(p_user uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
end;
$$;

-- Người dùng đã xong onboarding (email miền example.test, không phải email thật)
create function pg_temp.mg2_user(p_tag text) returns uuid language plpgsql as $$
declare
  u uuid := gen_random_uuid();
begin
  insert into auth.users (id, email, aud, role)
  values (u, 'mg2-' || p_tag || '-' || left(u::text, 8) || '@example.test', 'authenticated', 'authenticated');
  update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
  perform pg_temp.mg2_as(u);
  perform public.fn_accept_terms(true, true, true);
  perform public.fn_complete_onboarding();
  return u;
end;
$$;

-- Form mở (quản trị duyệt), link ngoài Google có đuôi ngẫu nhiên
create function pg_temp.mg2_open(p_poster uuid, p_title text, p_admin uuid) returns uuid language plpgsql as $$
declare
  v_id uuid;
  v_r  jsonb;
begin
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline,
                              ack_72h_rule, submitted_at, target_criteria)
  values (p_poster, 'pending_review', p_title,
          'https://forms.office.com/r/MG2' || replace(gen_random_uuid()::text, '-', ''),
          4, 5, least(now() + interval '2 days', public.fn__max_deadline()), true, now(), '{}'::jsonb)
  returning id into v_id;
  perform pg_temp.mg2_as(p_admin);
  v_r := public.fn_admin_review_survey(v_id, 'approve', 4, null, array[true, true, true, true, true, true]);
  if v_r ->> 'result' <> 'open' then
    raise exception 'M0: không mở được form %: %', p_title, v_r;
  end if;
  return v_id;
end;
$$;

create function pg_temp.mg2_submit(p_uid uuid, p_survey uuid) returns uuid language plpgsql as $$
declare
  v_r jsonb;
begin
  perform pg_temp.mg2_as(p_uid);
  v_r := public.fn_start_turn(p_survey, '{}'::jsonb);
  if v_r ->> 'result' not in ('started', 'resumed') then
    raise exception 'M0: không bắt đầu được lượt: %', v_r;
  end if;
  perform public.fn_report_submitted((v_r ->> 'turn_id')::uuid);
  return (v_r ->> 'turn_id')::uuid;
end;
$$;

do $$
declare
  v_src  text;
  v_adm  uuid;
  v_p    uuid;   -- người đăng form 1
  v_p2   uuid;   -- người đăng form 2 (luật 1 form mỗi người)
  v_f1   uuid;
  v_f2   uuid;
  v_f3   uuid;
  v_s1   uuid;
  v_s2   uuid;
  v_t1   uuid;
  v_t2   uuid;
  v_t3   uuid;
  v_n    public.notifications%rowtype;
  v_cnt  integer;
begin
  -- M0. Thân hàm mới: không còn "120 giờ", đọc ops_hours; trigger vẫn gắn vào turns
  select p.prosrc into v_src from pg_proc p where p.oid = 'public.tg_notify_admin_ops()'::regprocedure;
  assert v_src is not null, 'M0: chưa có hàm tg_notify_admin_ops';
  assert v_src not like '%120 giờ%', 'M0: thân hàm còn ghi cứng 120 giờ, chưa chạy migration MG2';
  assert v_src like '%fn__config(''ops_hours'')%', 'M0: thân hàm phải đọc fn__config(''ops_hours'')';
  assert v_src like '%Nhóm vận hành quyết trong 24 giờ.%', 'M0: câu "Nhóm vận hành quyết trong 24 giờ." phải giữ nguyên';
  assert exists (select 1 from pg_trigger t
                  where t.tgrelid = 'public.turns'::regclass and t.tgname = 'turns_notify_admin_ops'
                    and t.tgfoid = 'public.tg_notify_admin_ops()'::regprocedure and t.tgenabled <> 'D'),
    'M0: trigger turns_notify_admin_ops phải còn và đang bật';

  -- Chuẩn bị: không gọi mạng, đặt ops_hours = 48 như Hạo đã đổi (rollback cuối file)
  update public.app_settings set value = '' where name = 'push_dispatch_url';
  update public.app_config set value = 48 where key = 'ops_hours';
  v_adm := pg_temp.mg2_user('adm');
  update public.profiles set is_admin = true where id = v_adm;
  v_p := pg_temp.mg2_user('p');
  v_p2 := pg_temp.mg2_user('p2');
  v_f1 := pg_temp.mg2_user('f1');
  v_f2 := pg_temp.mg2_user('f2');
  v_f3 := pg_temp.mg2_user('f3');
  v_s1 := pg_temp.mg2_open(v_p, 'MG2 form 1', v_adm);
  v_s2 := pg_temp.mg2_open(v_p2, 'MG2 form 2', v_adm);
  v_t1 := pg_temp.mg2_submit(v_f1, v_s1);
  v_t2 := pg_temp.mg2_submit(v_f2, v_s1);
  v_t3 := pg_temp.mg2_submit(v_f3, v_s2);

  -- M1. ops_hours = 48: đúng câu chữ, 2 lượt cùng form trong 1 giờ vẫn chỉ 1 tin, người đăng (không phải quản trị) không nhận
  update public.turns set status = 'ops_review', ops_reasons = array['unmatched'] where id in (v_t1, v_t2);
  select count(*)::integer into v_cnt from public.notifications
   where user_id = v_adm and kind = 'admin_ops_review' and body like '%"MG2 form 1"%';
  assert v_cnt = 1, format('M1: gom theo form, phải 1 tin, có %s', v_cnt);
  select * into v_n from public.notifications
   where user_id = v_adm and kind = 'admin_ops_review' and body like '%"MG2 form 1"%';
  assert v_n.title = 'Lượt cần vận hành quyết' and v_n.link = '/admin'
     and v_n.body = 'Form "MG2 form 1" có lượt quá 48 giờ chưa có quyết định. Nhóm vận hành quyết trong 24 giờ.',
    format('M1: tin sai: %s', row_to_json(v_n));
  assert not exists (select 1 from public.notifications where user_id in (v_p, v_p2) and kind = 'admin_ops_review'),
    'M1: người đăng không phải quản trị thì không nhận tin quản trị';

  -- M2. Số giờ đọc lúc gửi tin, không ghi cứng: đổi ops_hours = 37 thì tin sau ghi 37. Nhãn [Test] vẫn đứng đầu.
  update public.app_config set value = 37 where key = 'ops_hours';
  update public.surveys set is_test = true where id = v_s2;
  update public.turns set status = 'ops_review', ops_reasons = array['unmatched'] where id = v_t3;
  select * into v_n from public.notifications
   where user_id = v_adm and kind = 'admin_ops_review' and body like '%"MG2 form 2"%';
  assert found and v_n.body = '[Test] Form "MG2 form 2" có lượt quá 37 giờ chưa có quyết định. Nhóm vận hành quyết trong 24 giờ.',
    format('M2: tin sai: %s', v_n.body);

  -- M3. Không tin nào tạo trong test còn chữ "120 giờ"
  assert not exists (select 1 from public.notifications
                      where user_id = v_adm and kind = 'admin_ops_review' and body like '%120 giờ%'),
    'M3: còn tin ghi 120 giờ';

  -- M4. Quyền: client không gọi được hàm trigger
  assert not has_function_privilege('anon', 'public.tg_notify_admin_ops()', 'execute')
     and not has_function_privilege('authenticated', 'public.tg_notify_admin_ops()', 'execute'),
    'M4: anon, authenticated không được có quyền execute';
end;
$$;

rollback;
