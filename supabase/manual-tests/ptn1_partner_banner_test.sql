-- Kiểm thử Batch PTN1: fn_track ghi 3 sự kiện banner đối tác (partner_banner_view, partner_banner_click,
-- partner_banner_dismiss) qua bản fn_track(p_name, p_partner_slug, p_survey_id).
-- Chạy sau khi đã chạy migration 20261213180000_ptn1_partner_banner.sql. Đạt: "Success. No rows returned".
-- Không đạt: SQL Editor báo lỗi kèm mã M0 đến M8.
-- Tự bọc begin/rollback: tài khoản, form, sự kiện test không được lưu lại.
begin;

do $$
declare
  v_p    uuid := gen_random_uuid();   -- người xem banner
  v_q    uuid := gen_random_uuid();   -- người đăng form (để thử p_survey_id của người khác)
  v_sq   uuid;
  v_r    jsonb;
  v_n    integer;
  v_tx   integer;
  v_bad  text;
  u      uuid;
begin
  -- M0. Migration PTN1 đã chạy chưa
  if to_regprocedure('public.fn_track(text, text, uuid)') is null then
    raise exception 'M0: database chưa có fn_track(p_name, p_partner_slug, p_survey_id). Chạy file supabase/migrations/20261213180000_ptn1_partner_banner.sql trước (dán TOÀN BỘ file vào một tab mới, không bôi đen dòng nào, rồi bấm Run), sau đó mới chạy file test này.';
  end if;
  if not exists (select 1 from pg_catalog.pg_constraint c
                 where c.conrelid = 'public.events'::regclass and c.conname = 'events_name_check'
                   and pg_catalog.pg_get_constraintdef(c.oid) like '%partner_banner_dismiss%'
                   and pg_catalog.pg_get_constraintdef(c.oid) like '%offer_supply_wait%') then
    raise exception 'M0: bảng events chưa cho tên partner_banner_* (hoặc mất tên TT3). Chạy lại TOÀN BỘ file migration PTN1.';
  end if;

  foreach u in array array[v_p, v_q] loop
    insert into auth.users (id, email, aud, role) values (u, 'ptn1-' || u::text || '@fb.local', 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform public.fn__act_as(u);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  insert into public.surveys (poster_id, title) values (v_q, 'PTN1 SQ') returning id into v_sq;
  select count(*) into v_tx from public.point_transactions;

  -- M1. Ghi được cả 3 loại sự kiện, không gắn form, mã đối tác lưu ở props.partner_slug
  perform public.fn__act_as(v_p);
  v_r := public.fn_track('partner_banner_view', 'between-us');
  assert (v_r ->> 'recorded')::boolean, format('M1: view phải ghi được: %s', v_r);
  v_r := public.fn_track('partner_banner_click', 'between-us');
  assert (v_r ->> 'recorded')::boolean, format('M1: click phải ghi được: %s', v_r);
  v_r := public.fn_track('partner_banner_dismiss', 'between-us', null::uuid);
  assert (v_r ->> 'recorded')::boolean, format('M1: dismiss phải ghi được: %s', v_r);
  select count(*) into v_n from public.events e
   where e.user_id = v_p and e.survey_id is null and e.props = '{"partner_slug": "between-us"}'::jsonb
     and e.name in ('partner_banner_view', 'partner_banner_click', 'partner_banner_dismiss');
  assert v_n = 3, format('M1: phải có 3 dòng sự kiện đối tác, đang có %s', v_n);
  -- Xem lại lần nữa vẫn ghi (đếm số lần hiện, không gộp)
  v_r := public.fn_track('partner_banner_view', 'between-us');
  assert (v_r ->> 'recorded')::boolean, 'M1: view lần 2 vẫn ghi';

  -- M2. Mã đối tác sai định dạng hoặc thiếu: FB004
  foreach v_bad in array array['Between-Us', 'between_us', 'between us', 'between.us', '', repeat('a', 41), 'đối-tác'] loop
    begin
      perform public.fn_track('partner_banner_view', v_bad);
      raise exception 'M2: mã đối tác "%" phải bị chặn', v_bad;
    exception when sqlstate 'FB004' then null;
    end;
  end loop;
  begin
    perform public.fn_track('partner_banner_click', null::text);
    raise exception 'M2: thiếu mã đối tác phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  v_r := public.fn_track('partner_banner_view', repeat('a', 40));
  assert (v_r ->> 'recorded')::boolean, 'M2: mã 40 ký tự hợp lệ phải ghi được';

  -- M3. Tên sự kiện lạ: FB004 (cả bản mới lẫn bản 3 tham số cũ)
  begin
    perform public.fn_track('partner_banner_hover', 'between-us');
    raise exception 'M3: tên lạ phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_track('visit', 'between-us');
    raise exception 'M3: bản đối tác chỉ nhận partner_banner_*';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_track('partner_banner_view', null::uuid, '{"partner_slug": "between-us"}'::jsonb);
    raise exception 'M3: bản 3 tham số không nhận partner_banner_*';
  exception when sqlstate 'FB004' then null;
  end;

  -- M4. Chưa đăng nhập: FB003
  perform public.fn__act_as(null);
  begin
    perform public.fn_track('partner_banner_view', 'between-us');
    raise exception 'M4: chưa đăng nhập phải bị chặn';
  exception when sqlstate 'FB003' then null;
  end;
  perform public.fn__act_as(v_p);

  -- M5. p_survey_id không bắt buộc; có thì form phải tồn tại, form của ai cũng được
  v_r := public.fn_track('partner_banner_click', 'between-us', v_sq);
  assert (v_r ->> 'recorded')::boolean, 'M5: gắn form của người khác vẫn ghi được';
  assert exists (select 1 from public.events e where e.user_id = v_p and e.name = 'partner_banner_click' and e.survey_id = v_sq),
    'M5: phải lưu survey_id';
  begin
    perform public.fn_track('partner_banner_click', 'between-us', gen_random_uuid());
    raise exception 'M5: form không tồn tại phải bị chặn';
  exception when sqlstate 'FB003' then null;
  end;

  -- M6. Tối đa 60 sự kiện đối tác mỗi người mỗi giờ; quá thì recorded = false, không lỗi
  select count(*) into v_n from public.events e
   where e.user_id = v_p and e.name like 'partner\_banner\_%';
  for i in 1 .. 60 - v_n loop
    v_r := public.fn_track('partner_banner_view', 'between-us');
    assert (v_r ->> 'recorded')::boolean, format('M6: sự kiện thứ %s phải ghi được', v_n + i);
  end loop;
  v_r := public.fn_track('partner_banner_dismiss', 'between-us');
  assert not (v_r ->> 'recorded')::boolean, 'M6: sự kiện thứ 61 trong 1 giờ không ghi';
  select count(*) into v_n from public.events e where e.user_id = v_p and e.name like 'partner\_banner\_%';
  assert v_n = 60, format('M6: phải đúng 60 dòng, đang có %s', v_n);
  -- Người khác không bị ảnh hưởng
  perform public.fn__act_as(v_q);
  v_r := public.fn_track('partner_banner_view', 'between-us');
  assert (v_r ->> 'recorded')::boolean, 'M6: người khác vẫn ghi được';

  -- M7. Các nhánh cũ của bản 3 tham số vẫn chạy như trước
  v_r := public.fn_track('visit', null::uuid, '{"path": "/surveys"}'::jsonb);
  assert (v_r ->> 'recorded')::boolean, 'M7: visit phải ghi được';
  v_r := public.fn_track('explore_filter', null::uuid, '{"sort": "goi_y"}'::jsonb);
  assert (v_r ->> 'recorded')::boolean, 'M7: explore_filter phải ghi được';
  v_r := public.fn_track('fill_mode_choice', v_sq, '{"chosen": "link"}'::jsonb);
  assert (v_r ->> 'recorded')::boolean, 'M7: fill_mode_choice phải ghi được';

  -- M8. Không đụng sổ xu; quyền đúng
  assert (select count(*) from public.point_transactions) = v_tx, 'M8: không được ghi point_transactions';
  assert has_function_privilege('authenticated', 'public.fn_track(text, text, uuid)', 'execute')
     and not has_function_privilege('anon', 'public.fn_track(text, text, uuid)', 'execute'),
    'M8: bản đối tác chỉ cho authenticated';
  assert has_function_privilege('authenticated', 'public.fn_track(text, uuid, jsonb)', 'execute')
     and not has_function_privilege('anon', 'public.fn_track(text, uuid, jsonb)', 'execute'),
    'M8: quyền bản 3 tham số phải giữ nguyên';
end;
$$;

rollback;
