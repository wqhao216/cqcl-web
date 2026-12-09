-- Kiểm thử Batch FM1: fn_track nhận thêm sự kiện 'fill_mode_choice'.
-- Chạy sau khi đã chạy migration fm1_fill_mode_track. Đạt: "Success. No rows returned".
-- Không đạt: SQL Editor báo lỗi kèm mã M1 đến M5.
-- Tự bọc begin/rollback: tài khoản, form, sự kiện test không được lưu lại.
begin;

do $$
declare
  v_p   uuid := gen_random_uuid();   -- người đăng
  v_q   uuid := gen_random_uuid();   -- người đăng khác
  v_s   uuid;
  v_sq  uuid;
  v_r   jsonb;
  v_n   integer;
  u     uuid;
begin
  -- M0. Migration fm1_fill_mode_track đã chạy chưa (fn_track trong database phải biết 'fill_mode_choice')
  if not exists (select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
                 where n.nspname = 'public' and p.proname = 'fn_track' and p.prosrc like '%fill_mode_choice%') then
    raise exception 'M0: database chưa có bản fn_track mới. Chạy file supabase/migrations/20261210100000_fm1_fill_mode_track.sql trước (dán TOÀN BỘ file vào một tab mới, không bôi đen dòng nào, rồi bấm Run), sau đó mới chạy file test này.';
  end if;
  if not exists (select 1 from pg_catalog.pg_constraint c
                 where c.conrelid = 'public.events'::regclass and c.conname = 'events_name_check'
                   and pg_catalog.pg_get_constraintdef(c.oid) like '%fill_mode_choice%') then
    raise exception 'M0: bảng events chưa cho tên fill_mode_choice. Chạy lại TOÀN BỘ file supabase/migrations/20261210100000_fm1_fill_mode_track.sql (bản mới), rồi chạy file test này.';
  end if;

  foreach u in array array[v_p, v_q] loop
    insert into auth.users (id, email, aud, role) values (u, 'fm1-' || u::text || '@fb.local', 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform public.fn__act_as(u);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  insert into public.surveys (poster_id, title) values (v_p, 'FM1 S') returning id into v_s;
  insert into public.surveys (poster_id, title) values (v_q, 'FM1 SQ') returning id into v_sq;

  -- M1. Người đăng ghi được fill_mode_choice cho form của mình (gọi 2 lần thì 2 dòng)
  perform public.fn__act_as(v_p);
  v_r := public.fn_track('fill_mode_choice', v_s,
    '{"recommended": "link", "chosen": "relay", "strength": "strong", "images": 6, "option_images": 2, "videos": 0,
      "code_question": "missing", "prefilled": false}'::jsonb);
  assert (v_r ->> 'recorded')::boolean, format('M1: phải ghi được sự kiện: %s', v_r);
  perform public.fn_track('fill_mode_choice', v_s, '{"recommended": "link", "chosen": "link"}'::jsonb);
  select count(*) into v_n from public.events e where e.name = 'fill_mode_choice' and e.user_id = v_p and e.survey_id = v_s;
  assert v_n = 2, format('M1: phải có 2 dòng fill_mode_choice, đang có %s', v_n);
  assert exists (select 1 from public.events e where e.name = 'fill_mode_choice' and e.survey_id = v_s
                 and e.props ->> 'chosen' = 'relay' and (e.props ->> 'option_images')::integer = 2),
    'M1: props phải được lưu nguyên';

  -- M2. Ghi cho form người khác hoặc không có form: FB003
  begin
    perform public.fn_track('fill_mode_choice', v_sq, '{"chosen": "link"}'::jsonb);
    raise exception 'M2: ghi cho form người khác phải bị chặn';
  exception when sqlstate 'FB003' then null;
  end;
  begin
    perform public.fn_track('fill_mode_choice', null, '{"chosen": "link"}'::jsonb);
    raise exception 'M2: thiếu form phải bị chặn';
  exception when sqlstate 'FB003' then null;
  end;

  -- M3. Thiếu chosen hoặc chosen sai: FB004
  begin
    perform public.fn_track('fill_mode_choice', v_s, '{"recommended": "link"}'::jsonb);
    raise exception 'M3: thiếu chosen phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_track('fill_mode_choice', v_s, '{"chosen": "robot"}'::jsonb);
    raise exception 'M3: chosen sai phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;

  -- M4. Tên sự kiện lạ vẫn bị từ chối
  begin
    perform public.fn_track('fill_mode_pick', v_s, '{"chosen": "link"}'::jsonb);
    raise exception 'M4: tên lạ phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;

  -- M5. Các tên cũ vẫn chạy như trước
  v_r := public.fn_track('visit', null, '{"path": "/surveys"}'::jsonb);
  assert (v_r ->> 'recorded')::boolean, 'M5: visit phải ghi được';
  v_r := public.fn_track('offer_view', v_s, '{"moment": "a"}'::jsonb);
  assert (v_r ->> 'recorded')::boolean, 'M5: offer_view lần đầu phải ghi được';
  v_r := public.fn_track('offer_view', v_s, '{"moment": "a"}'::jsonb);
  assert not (v_r ->> 'recorded')::boolean, 'M5: offer_view lặp trong 1 giờ không ghi thêm';
  v_r := public.fn_track('offer_interest', v_s, '{"moment": "a"}'::jsonb);
  assert (v_r ->> 'recorded')::boolean and (v_r ->> 'interested')::boolean, 'M5: offer_interest phải ghi được';
  begin
    perform public.fn_track('offer_view', v_sq, '{"moment": "a"}'::jsonb);
    raise exception 'M5: offer_view cho form người khác phải bị chặn';
  exception when sqlstate 'FB003' then null;
  end;

  -- Quyền giữ nguyên
  assert has_function_privilege('authenticated', 'public.fn_track(text, uuid, jsonb)', 'execute')
     and not has_function_privilege('anon', 'public.fn_track(text, uuid, jsonb)', 'execute'),
    'Quyền fn_track phải giữ nguyên';
end;
$$;

rollback;
