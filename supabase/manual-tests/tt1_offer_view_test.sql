-- Kiểm thử Batch TT1: offer_view ghi được ở trang /pricing (moment 'pricing'), các thời điểm a, b, c giữ như cũ.
-- Chạy SAU migration 20261213090000_tt1_offer_view_pricing.sql, ở tab khác của SQL Editor. Đạt: "Success. No rows returned".
-- Không đạt: SQL Editor báo lỗi kèm mã T1 đến T8.
-- Tự bọc begin/rollback: tài khoản, form, sự kiện test không được lưu lại. Email test dùng miền example.test.
begin;

create function pg_temp.tt1_as(p_user uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    case when p_user is null then '{}' else json_build_object('sub', p_user, 'role', 'authenticated')::text end, true);
end;
$$;

create function pg_temp.tt1_user(p_tag text) returns uuid language plpgsql as $$
declare
  u uuid := gen_random_uuid();
begin
  insert into auth.users (id, email, aud, role)
  values (u, 'tt1-' || p_tag || '-' || left(u::text, 8) || '@example.test', 'authenticated', 'authenticated');
  update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
  perform pg_temp.tt1_as(u);
  perform public.fn_accept_terms(true, true, true);
  perform public.fn_complete_onboarding();
  return u;
end;
$$;

-- Form chờ duyệt của một người (fn_track chỉ cần biết form là của ai)
create function pg_temp.tt1_survey(p_poster uuid, p_title text) returns uuid language plpgsql as $$
declare
  v_id uuid;
begin
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline,
                              ack_72h_rule, submitted_at, target_criteria)
  values (p_poster, 'pending_review', p_title,
          'https://forms.office.com/r/TT1' || replace(gen_random_uuid()::text, '-', ''),
          4, 10, least(now() + interval '2 days', public.fn__max_deadline()), true, now(), '{}'::jsonb)
  returning id into v_id;
  return v_id;
end;
$$;

create function pg_temp.tt1_views(p_user uuid) returns integer language sql as $$
  select count(*)::integer from public.events e where e.name = 'offer_view' and e.user_id = p_user
$$;

do $$
declare
  v_me    uuid := pg_temp.tt1_user('me');
  v_other uuid := pg_temp.tt1_user('other');
  v_mine  uuid := pg_temp.tt1_survey(v_me, 'TT1 form của tôi');
  v_their uuid := pg_temp.tt1_survey(v_other, 'TT1 form người khác');
  v_r     jsonb;
begin
  perform pg_temp.tt1_as(v_me);

  -- T1. /pricing không gắn form: ghi được, lặp trong 1 giờ không ghi thêm
  v_r := public.fn_track('offer_view', null, '{"moment": "pricing"}'::jsonb);
  if not (v_r ->> 'recorded')::boolean then
    raise exception 'T1: offer_view ở /pricing (không form) lần đầu phải ghi được: %', v_r;
  end if;
  v_r := public.fn_track('offer_view', null, '{"moment": "pricing"}'::jsonb);
  if (v_r ->> 'recorded')::boolean then
    raise exception 'T1: offer_view ở /pricing lặp trong 1 giờ không được ghi thêm';
  end if;
  if not exists (select 1 from public.events e where e.name = 'offer_view' and e.user_id = v_me
                 and e.survey_id is null and e.props ->> 'moment' = 'pricing') then
    raise exception 'T1: không thấy dòng offer_view moment pricing, survey_id null';
  end if;
  if pg_temp.tt1_views(v_me) <> 1 then
    raise exception 'T1: phải có đúng 1 offer_view, đang có %', pg_temp.tt1_views(v_me);
  end if;

  -- T2. /pricing gắn form của chính mình: ghi riêng (khác "không form"), lặp không ghi thêm
  v_r := public.fn_track('offer_view', v_mine, '{"moment": "pricing"}'::jsonb);
  if not (v_r ->> 'recorded')::boolean then
    raise exception 'T2: offer_view ở /pricing gắn form của mình phải ghi được';
  end if;
  v_r := public.fn_track('offer_view', v_mine, '{"moment": "pricing"}'::jsonb);
  if (v_r ->> 'recorded')::boolean then
    raise exception 'T2: offer_view ở /pricing gắn form lặp trong 1 giờ không được ghi thêm';
  end if;

  -- T3. /pricing gắn form người khác: FB003, không ghi
  begin
    perform public.fn_track('offer_view', v_their, '{"moment": "pricing"}'::jsonb);
    raise exception 'T3: offer_view /pricing cho form người khác phải bị chặn';
  exception when sqlstate 'FB003' then null;
  end;

  -- T4. moment 'pricing' chỉ dành cho offer_view: offer_interest và offer_blocked vẫn chỉ nhận a, b, c
  begin
    perform public.fn_track('offer_interest', v_mine, '{"moment": "pricing"}'::jsonb);
    raise exception 'T4: offer_interest với moment pricing phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_track('offer_blocked', v_mine, '{"moment": "pricing"}'::jsonb);
    raise exception 'T4: offer_blocked với moment pricing phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;

  -- T5. Kiểm tra cũ giữ nguyên: moment lạ hoặc thiếu → FB004; a, b, c không gắn form → FB003
  begin
    perform public.fn_track('offer_view', v_mine, '{"moment": "x"}'::jsonb);
    raise exception 'T5: offer_view với moment lạ phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_track('offer_view', v_mine, '{}'::jsonb);
    raise exception 'T5: offer_view thiếu moment phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_track('offer_view', null, '{"moment": "c"}'::jsonb);
    raise exception 'T5: offer_view moment c không gắn form phải bị chặn';
  exception when sqlstate 'FB003' then null;
  end;

  -- T6. Thời điểm b, c như cũ: ghi được, lặp trong 1 giờ không ghi thêm; form người khác bị chặn
  v_r := public.fn_track('offer_view', v_mine, '{"moment": "c"}'::jsonb);
  if not (v_r ->> 'recorded')::boolean then
    raise exception 'T6: offer_view moment c lần đầu phải ghi được';
  end if;
  v_r := public.fn_track('offer_view', v_mine, '{"moment": "c"}'::jsonb);
  if (v_r ->> 'recorded')::boolean then
    raise exception 'T6: offer_view moment c lặp trong 1 giờ không được ghi thêm';
  end if;
  v_r := public.fn_track('offer_view', v_mine, '{"moment": "b"}'::jsonb);
  if not (v_r ->> 'recorded')::boolean then
    raise exception 'T6: offer_view moment b (khác c) phải ghi được';
  end if;
  begin
    perform public.fn_track('offer_view', v_their, '{"moment": "b"}'::jsonb);
    raise exception 'T6: offer_view moment b cho form người khác phải bị chặn';
  exception when sqlstate 'FB003' then null;
  end;

  -- T7. Chưa đăng nhập: FB003
  perform pg_temp.tt1_as(null);
  begin
    perform public.fn_track('offer_view', null, '{"moment": "pricing"}'::jsonb);
    raise exception 'T7: chưa đăng nhập phải bị chặn';
  exception when sqlstate 'FB003' then null;
  end;

  -- T8. Thấy lời chào ở nhiều chỗ: 4 dòng sự kiện nhưng vẫn là 1 người (KPI H8 đếm người khác nhau)
  if pg_temp.tt1_views(v_me) <> 4 then
    raise exception 'T8: phải có 4 dòng offer_view (pricing, pricing+form, c, b), đang có %', pg_temp.tt1_views(v_me);
  end if;
  if (select count(distinct e.user_id) from public.events e
       where e.name = 'offer_view' and e.user_id in (v_me, v_other)) <> 1 then
    raise exception 'T8: số người khác nhau đã thấy lời chào phải là 1';
  end if;
end;
$$;

rollback;
