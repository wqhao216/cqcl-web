-- Kiểm thử Batch TT3 (phần 1): thẻ chào Gói Tăng tốc ở mốc D, E1, E2, sự kiện mới, 2 luật mua mới sau công tắc.
-- Chạy SAU migration 20261213120000_tt3_offer_moments.sql, ở tab khác của SQL Editor. Đạt: "Success. No rows returned".
-- Không đạt: SQL Editor báo lỗi kèm mã K0 đến K12.
-- Tự bọc begin/rollback: tài khoản, form, lượt, đơn, sự kiện, giao dịch và cấu hình đổi trong test không được lưu lại.
-- Email test dùng miền example.test. Test tự đặt công tắc và các số cấu hình trong giao dịch (kể cả paid_enabled = 'true'),
-- rollback xong mọi giá trị về như trước.
-- Đếm người phù hợp (kiểm tra cung) có tính cả người dùng thật có lượt gần đây: test chỉ dựa vào chiều "đủ" ở form D
-- (thêm người thật chỉ làm số người phù hợp lớn hơn) và chiều "thiếu" ở form E1 (tiêu chí trường không ai có).
begin;

create function pg_temp.tt3_as(p_user uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    case when p_user is null then '{}' else json_build_object('sub', p_user, 'role', 'authenticated')::text end, true);
end;
$$;

create function pg_temp.tt3_user(p_tag text) returns uuid language plpgsql as $$
declare
  u uuid := gen_random_uuid();
begin
  insert into auth.users (id, email, aud, role)
  values (u, 'tt3-' || p_tag || '-' || left(u::text, 8) || '@example.test', 'authenticated', 'authenticated');
  update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
  perform pg_temp.tt3_as(u);
  perform public.fn_accept_terms(true, true, true);
  perform public.fn_complete_onboarding();
  return u;
end;
$$;

-- Form đã duyệt: giữ p_fund xu từ ví người đăng vào quỹ rồi đặt trạng thái. p_minutes 4 → 1 xu/lượt, 12 → 3 xu/lượt.
create function pg_temp.tt3_form(p_poster uuid, p_title text, p_minutes integer, p_needed integer, p_fund integer,
                                 p_status text, p_criteria jsonb default '{}'::jsonb) returns uuid language plpgsql as $$
declare
  v_id uuid;
begin
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline,
                              ack_72h_rule, submitted_at, target_criteria)
  values (p_poster, 'pending_review', p_title,
          'https://forms.office.com/r/TT3' || replace(gen_random_uuid()::text, '-', ''),
          p_minutes, p_needed, public.fn__max_deadline(), true, now(), p_criteria)
  returning id into v_id;
  if p_fund > 0 then
    perform public.hold_to_fund(v_id, p_fund, 'survey:' || v_id || ':open');
  end if;
  update public.surveys
     set status = p_status::public.survey_status, approved_minutes = p_minutes, opened_at = now() - interval '1 day',
         share_slug = 'TT3' || substr(v_id::text, 1, 8),
         paused_reason = case when p_status = 'paused' then 'insufficient_fund'::public.pause_reason end,
         close_reason = case when p_status = 'closed' then 'quota_met'::public.close_reason end,
         closed_at = case when p_status = 'closed' then now() - interval '1 hour' end
   where id = v_id;
  return v_id;
end;
$$;

create function pg_temp.tt3_set(p_name text, p_value text) returns void language sql as $$
  insert into public.app_settings (name, value) values (p_name, p_value)
  on conflict (name) do update set value = excluded.value;
$$;

-- Thẻ của người gọi cho một form (null nếu không có)
create function pg_temp.tt3_offer(p_user uuid, p_survey uuid) returns jsonb language plpgsql as $$
declare
  v jsonb;
begin
  perform pg_temp.tt3_as(p_user);
  select x into v from jsonb_array_elements(public.fn_my_boost_offers()) x where x ->> 'survey_id' = p_survey::text;
  return v;
end;
$$;

do $$
declare
  v_admin uuid := pg_temp.tt3_user('admin');
  v_p1    uuid := pg_temp.tt3_user('p1');     -- form D
  v_p2    uuid := pg_temp.tt3_user('p2');     -- form E1, thiếu cung
  v_p3    uuid := pg_temp.tt3_user('p3');     -- form E2, gia hạn được
  v_p4    uuid := pg_temp.tt3_user('p4');     -- form E2, còn lượt chờ quá 48 giờ
  v_p5    uuid := pg_temp.tt3_user('p5');     -- form không ở mốc nào
  v_team  uuid := pg_temp.tt3_user('team');   -- tài khoản nhóm, form D
  v_p6    uuid := pg_temp.tt3_user('p6');     -- form seed
  v_h     uuid;
  v_d     uuid; v_e1 uuid; v_e2 uuid; v_e2b uuid; v_other uuid; v_many uuid; v_hold uuid; v_seed uuid; v_tf uuid;
  v_fill  uuid[] := '{}';
  v_o     jsonb;
  v_r     jsonb;
  v_n     integer;
  v_w     integer;
  v_ord   uuid;
  i       integer;
  u       uuid;
begin
  update public.profiles set is_admin = true, is_team_member = true where id = v_admin;
  update public.profiles set is_team_member = true where id = v_team;
  perform pg_temp.tt3_set('paid_enabled', 'true');
  perform pg_temp.tt3_set('boost_offer_cards', 'off');
  perform pg_temp.tt3_set('boost_offer_low_slots', '2');
  perform pg_temp.tt3_set('boost_offer_min_hours', '2');   -- form test lấy hạn chót muộn nhất; 2 giờ để test chạy được tới 15/12
  perform pg_temp.tt3_set('boost_offer_after_close_hours', '48');
  perform pg_temp.tt3_set('boost_retry_cooldown_hours', '3');
  update public.app_config set value = 1000 where key = 'boost_system_cap';

  -- 20 người điền có lượt bấm Bắt đầu hôm qua (được tính là người phù hợp, đủ cung cho 1 gói Dài = 10 lượt × 2)
  insert into public.surveys (poster_id, status, title, declared_minutes, turns_needed, deadline)
  values (v_admin, 'draft', 'TT3 phụ', 4, 1, public.fn__max_deadline()) returning id into v_h;
  for i in 1 .. 20 loop
    u := pg_temp.tt3_user('f' || i);
    v_fill := v_fill || u;
    insert into public.turns (survey_id, filler_id, code, status, points, started_at, hold_until)
    values (v_h, u, 'T3' || translate(lpad(i::text, 4, '0'), '0123456789', 'ABCDEFGHJK'), 'hold_expired', 1,
            now() - interval '1 day', now() - interval '23 hours');
  end loop;

  -- D: Dài (3 xu/lượt), mục tiêu 10, quỹ 6 xu = 2 suất trống
  v_d := pg_temp.tt3_form(v_p1, 'TT3 D', 12, 10, 6, 'open');
  -- E1: Ngắn, mục tiêu 5, quỹ 0, tạm dừng vì không còn suất trống, không lượt nào giữ suất; tiêu chí trường không ai có
  v_e1 := pg_temp.tt3_form(v_p2, 'TT3 E1', 4, 5, 0, 'paused', '{"schools": ["__tt3_khong_ai__"]}'::jsonb);
  -- E2: đã đóng vì đủ lượt 1 giờ trước
  v_e2 := pg_temp.tt3_form(v_p3, 'TT3 E2', 4, 2, 0, 'closed');
  v_e2b := pg_temp.tt3_form(v_p4, 'TT3 E2 chờ lâu', 4, 2, 0, 'closed');
  update public.surveys set close_reason = 'quota_met', closed_at = now() - interval '1 hour' where id in (v_e2, v_e2b);
  -- Không ở mốc nào: quỹ 10 xu = 10 suất trống (> 2)
  v_many := pg_temp.tt3_form(v_p5, 'TT3 nhiều suất', 4, 10, 10, 'open');
  -- Tạm dừng vì hết suất nhưng còn lượt giữ suất (thẻ SlotHold của TT1, không phải E1)
  v_hold := pg_temp.tt3_form(v_p5, 'TT3 giữ suất', 4, 3, 0, 'paused');
  insert into public.turns (survey_id, filler_id, code, status, points, started_at, hold_until, submitted_at, submit_source)
  values (v_hold, v_fill[1], 'T3HQKD', 'pending_review', 1, now() - interval '2 hours', now() - interval '1 hour',
          now() - interval '90 minutes', 'filler');
  -- Form seed ở mốc D của p6, form D của tài khoản nhóm (tạo bằng tt3_form rồi gắn nhãn)
  v_seed := pg_temp.tt3_form(v_p6, 'TT3 seed', 12, 10, 3, 'open');
  update public.surveys set is_seed = true where id = v_seed;
  v_tf := pg_temp.tt3_form(v_team, 'TT3 form nhóm', 12, 10, 3, 'open');
  update public.surveys set is_test = true where id = v_tf;

  -- K0. Quyền
  assert has_function_privilege('authenticated', 'public.fn_my_boost_offers()', 'execute')
     and not has_function_privilege('anon', 'public.fn_my_boost_offers()', 'execute')
     and not has_function_privilege('authenticated', 'public.fn__boost_offer_for(uuid, uuid)', 'execute')
     and not has_function_privilege('authenticated', 'public.fn__boost_offer_applies(uuid)', 'execute')
     and not has_function_privilege('authenticated', 'public.fn__create_boost_order(uuid, uuid, integer)', 'execute'),
    'K0: quyền hàm TT3 sai';

  -- K1. Công tắc tắt: không có thẻ nào
  perform pg_temp.tt3_as(v_p1);
  if public.fn_my_boost_offers() <> '[]'::jsonb then
    raise exception 'K1: công tắc off phải trả [], đang %', public.fn_my_boost_offers();
  end if;

  perform pg_temp.tt3_set('boost_offer_cards', 'on');

  -- K2. Mốc D: 2 suất trống, cung đạt → mua 1 gói Dài 10 lượt 45.000đ; (b) X = 30 - ví
  v_o := pg_temp.tt3_offer(v_p1, v_d);
  if v_o is null or v_o ->> 'moment' <> 'd' or (v_o ->> 'free_slots')::int <> 2 then
    raise exception 'K2: form D phải có thẻ mốc d, 2 suất trống: %', v_o;
  end if;
  if v_o #>> '{pack,status}' <> 'ok' or (v_o #>> '{pack,turns}')::int <> 10 or (v_o #>> '{pack,price_vnd}')::int <> 45000 then
    raise exception 'K2: form D phải chào 1 gói 10 lượt 45000: %', v_o -> 'pack';
  end if;
  v_w := public.wallet_available(v_p1);
  if (v_o #>> '{self,k}')::int <> 10 or (v_o #>> '{self,need}')::int <> 30
     or (v_o #>> '{self,wallet}')::int <> v_w or (v_o #>> '{self,x}')::int <> greatest(0, 30 - v_w) then
    raise exception 'K2: phần tự kiếm xu sai (ví %): %', v_w, v_o -> 'self';
  end if;
  if (v_o #>> '{extend,ok}')::boolean is not true then
    raise exception 'K2: form đang mở luôn gia hạn được: %', v_o -> 'extend';
  end if;
  -- 3 suất trống (> 2) thì không còn là mốc D
  perform pg_temp.tt3_set('boost_offer_low_slots', '1');
  if pg_temp.tt3_offer(v_p1, v_d) is not null then
    raise exception 'K2: low_slots = 1 mà form còn 2 suất trống thì không phải mốc D';
  end if;
  perform pg_temp.tt3_set('boost_offer_low_slots', '2');
  -- Còn ít hơn min_hours tới hạn chót thì không chào
  perform pg_temp.tt3_set('boost_offer_min_hours', '9999');
  if pg_temp.tt3_offer(v_p1, v_d) is not null then
    raise exception 'K2: còn ít hơn boost_offer_min_hours tới hạn chót thì không chào mốc D';
  end if;
  perform pg_temp.tt3_set('boost_offer_min_hours', '2');

  -- K3. e: đủ 3 lượt được chấp nhận của chính mình thì e là trung bình xu các lượt đó, N = làm tròn lên X / e
  i := 0;
  foreach u in array array[v_many, v_hold, v_seed] loop
    i := i + 1;
    insert into public.turns (survey_id, filler_id, code, status, points, started_at, hold_until, submitted_at,
                              submit_source, decided_by, decided_at)
    values (u, v_p1, 'T3EAA' || chr(64 + i), 'accepted', 2, now() - interval '3 hours', now() - interval '2 hours',
            now() - interval '150 minutes', 'filler', 'poster', now() - interval '1 hour');
  end loop;
  v_o := pg_temp.tt3_offer(v_p1, v_d);
  if v_o #>> '{self,e_source}' <> 'mine' or (v_o #>> '{self,e}')::numeric <> 2
     or (v_o #>> '{self,n}')::int <> ceil(((v_o #>> '{self,x}')::int) / 2.0)::int then
    raise exception 'K3: e phải là 2 (lượt của mình), N = ceil(X/2): %', v_o -> 'self';
  end if;
  delete from public.turns where filler_id = v_p1;

  -- K4. Mốc E1: thiếu cung → nút chờ (supply); không chào ở form còn lượt giữ suất
  v_o := pg_temp.tt3_offer(v_p2, v_e1);
  if v_o is null or v_o ->> 'moment' <> 'e1' or v_o #>> '{pack,status}' <> 'supply'
     or (v_o #>> '{pack,waiting}')::boolean then
    raise exception 'K4: form E1 phải có thẻ e1, trạng thái gói supply, chưa bấm chờ: %', v_o;
  end if;
  if pg_temp.tt3_offer(v_p5, v_hold) is not null then
    raise exception 'K4: form tạm dừng còn lượt giữ suất không phải mốc E1';
  end if;
  if pg_temp.tt3_offer(v_p5, v_many) is not null then
    raise exception 'K4: form còn nhiều suất trống không có thẻ';
  end if;

  -- K5. Mốc E2: chỉ gia hạn bằng xu (không có phần mua gói), X = 0 khi ví đủ
  v_o := pg_temp.tt3_offer(v_p3, v_e2);
  if v_o is null or v_o ->> 'moment' <> 'e2' or v_o -> 'pack' <> 'null'::jsonb or (v_o #>> '{extend,ok}')::boolean is not true then
    raise exception 'K5: form E2 phải có thẻ e2, không chào gói, gia hạn được: %', v_o;
  end if;
  v_w := public.wallet_available(v_p3);
  perform pg_temp.tt3_as(v_admin);
  perform public.fn_admin_adjust(v_p3, 30 - v_w, 'TT3 kiểm thử: đặt ví 30 xu', gen_random_uuid());
  v_o := pg_temp.tt3_offer(v_p3, v_e2);
  if (v_o #>> '{self,x}')::int <> 0 or (v_o #>> '{self,n}')::int <> 0 then
    raise exception 'K5: ví 30 xu thì X = 0, N = 0: %', v_o -> 'self';
  end if;
  -- Đóng quá 48 giờ thì không còn là E2
  update public.surveys set closed_at = now() - interval '49 hours' where id = v_e2;
  if pg_temp.tt3_offer(v_p3, v_e2) is not null then
    raise exception 'K5: form đóng quá 48 giờ không còn là mốc E2';
  end if;
  update public.surveys set closed_at = now() - interval '1 hour' where id = v_e2;
  -- Có yêu cầu gia hạn chờ duyệt thì không có thẻ
  insert into public.survey_extensions (id, survey_id, poster_id, kind, status, add_turns, before_status,
                                        new_turns_needed, points_per_turn, held)
  values (gen_random_uuid(), v_e2, v_p3, 'review', 'pending', 1, 'closed', 3, 1, 0);
  if pg_temp.tt3_offer(v_p3, v_e2) is not null then
    raise exception 'K5: form có yêu cầu gia hạn chờ duyệt không có thẻ E2';
  end if;
  delete from public.survey_extensions where survey_id = v_e2;

  -- K6. E2 bị chặn: luật 1 form (nêu form kia) và lượt chờ quá 48 giờ
  v_other := pg_temp.tt3_form(v_p3, 'TT3 form kia', 4, 5, 5, 'open');
  v_o := pg_temp.tt3_offer(v_p3, v_e2);
  if v_o #>> '{extend,reason}' <> 'one_form' or v_o #>> '{extend,other_id}' <> v_other::text
     or (v_o #>> '{extend,ok}')::boolean then
    raise exception 'K6: có form khác đang mở thì E2 bị chặn one_form, nêu đúng form kia: %', v_o -> 'extend';
  end if;
  insert into public.turns (survey_id, filler_id, code, status, points, started_at, hold_until, submitted_at, submit_source)
  values (v_e2b, v_fill[2], 'T3STAK', 'pending_review', 1, now() - interval '60 hours', now() - interval '59 hours',
          now() - interval '50 hours', 'filler');
  v_o := pg_temp.tt3_offer(v_p4, v_e2b);
  if v_o #>> '{extend,reason}' <> 'stale_pending' or (v_o #>> '{extend,stale}')::int <> 1 then
    raise exception 'K6: còn lượt chờ quá 48 giờ thì E2 bị chặn stale_pending: %', v_o -> 'extend';
  end if;

  -- K7. Loại trừ: form seed không có thẻ; tài khoản nhóm không thấy thẻ khi 'on', thấy (kể cả form test) khi 'team'
  if pg_temp.tt3_offer(v_p6, v_seed) is not null then
    raise exception 'K7: form seed không có thẻ';
  end if;
  if pg_temp.tt3_offer(v_team, v_tf) is not null then
    raise exception 'K7: công tắc on thì tài khoản nhóm không thấy thẻ';
  end if;
  perform pg_temp.tt3_set('boost_offer_cards', 'team');
  if pg_temp.tt3_offer(v_team, v_tf) is null then
    raise exception 'K7: công tắc team thì tài khoản nhóm thấy thẻ ở form test';
  end if;
  if pg_temp.tt3_offer(v_p1, v_d) is not null then
    raise exception 'K7: công tắc team thì người dùng thật không thấy thẻ';
  end if;
  perform pg_temp.tt3_set('boost_offer_cards', 'on');

  -- K8. Sự kiện: offer_card_view d, e1, e2 (chống trùng 1 giờ); offer_view nhận d, e1 nhưng không e2;
  --     offer_supply_wait d, e1 ghi 1 lần; offer_interest, offer_blocked vẫn chỉ a, b, c; form người khác FB003
  perform pg_temp.tt3_as(v_p2);
  v_r := public.fn_track('offer_card_view', v_e1, '{"moment": "e1", "pack": "supply"}'::jsonb);
  if not (v_r ->> 'recorded')::boolean then raise exception 'K8: offer_card_view e1 lần đầu phải ghi'; end if;
  v_r := public.fn_track('offer_card_view', v_e1, '{"moment": "e1", "pack": "supply"}'::jsonb);
  if (v_r ->> 'recorded')::boolean then raise exception 'K8: offer_card_view lặp trong 1 giờ không ghi thêm'; end if;
  v_r := public.fn_track('offer_view', v_e1, '{"moment": "e1"}'::jsonb);
  if not (v_r ->> 'recorded')::boolean then raise exception 'K8: offer_view e1 phải ghi được'; end if;
  begin
    perform public.fn_track('offer_view', v_e1, '{"moment": "e2"}'::jsonb);
    raise exception 'K8: offer_view e2 phải bị chặn (E2 không chào gói)';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_track('offer_card_view', v_e1, '{"moment": "a"}'::jsonb);
    raise exception 'K8: offer_card_view moment a phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_track('offer_interest', v_e1, '{"moment": "d"}'::jsonb);
    raise exception 'K8: offer_interest moment d phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_track('offer_blocked', v_e1, '{"moment": "e1"}'::jsonb);
    raise exception 'K8: offer_blocked moment e1 phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_track('offer_supply_wait', v_e1, '{"moment": "e2"}'::jsonb);
    raise exception 'K8: offer_supply_wait moment e2 phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_track('offer_supply_wait', v_d, '{"moment": "d"}'::jsonb);
    raise exception 'K8: offer_supply_wait cho form người khác phải bị chặn';
  exception when sqlstate 'FB003' then null;
  end;
  v_r := public.fn_track('offer_supply_wait', v_e1, '{"moment": "e1"}'::jsonb);
  if not (v_r ->> 'recorded')::boolean then raise exception 'K8: offer_supply_wait lần đầu phải ghi'; end if;
  v_r := public.fn_track('offer_supply_wait', v_e1, '{"moment": "e1"}'::jsonb);
  if (v_r ->> 'recorded')::boolean then raise exception 'K8: offer_supply_wait bấm lại không ghi thêm'; end if;
  select count(*) into v_n from public.events e where e.user_id = v_p2 and e.name = 'offer_supply_wait';
  if v_n <> 1 then raise exception 'K8: phải có đúng 1 offer_supply_wait, đang %', v_n; end if;
  -- Thẻ biết người này đã bấm chờ
  v_o := pg_temp.tt3_offer(v_p2, v_e1);
  if not (v_o #>> '{pack,waiting}')::boolean then
    raise exception 'K8: đã bấm "Báo tôi khi đủ người điền" thì pack.waiting = true: %', v_o -> 'pack';
  end if;

  -- K9. Chờ 3 giờ sau đơn không đạt cung (công tắc on): đơn đầu supply_failed, đơn sau FB034 có giờ thử lại
  v_r := public.fn__create_boost_order(v_p2, v_e1, 1);
  if v_r ->> 'status' <> 'supply_failed' then
    raise exception 'K9: form E1 thiếu cung thì đơn đầu supply_failed: %', v_r ->> 'status';
  end if;
  begin
    perform public.fn__create_boost_order(v_p2, v_e1, 1);
    raise exception 'K9: trong 3 giờ sau đơn không đạt cung phải chặn FB034';
  exception when sqlstate 'FB034' then
    if sqlerrm !~ 'Thử lại sau \d\d:\d\d' then
      raise exception 'K9: câu báo FB034 phải có giờ HH:MM, đang: %', sqlerrm;
    end if;
  end;
  v_o := pg_temp.tt3_offer(v_p2, v_e1);
  if v_o #>> '{pack,status}' <> 'cooldown' or (v_o #>> '{pack,retry_at}')::timestamptz <= now() + interval '2 hours 59 minutes' then
    raise exception 'K9: thẻ phải ở cooldown, thử lại sau khoảng 3 giờ: %', v_o -> 'pack';
  end if;
  -- Qua 3 giờ thì tạo đơn được lại
  update public.boost_orders set supply_checked_at = now() - interval '3 hours 1 minute', created_at = now() - interval '3 hours 1 minute'
   where survey_id = v_e1;
  v_r := public.fn__create_boost_order(v_p2, v_e1, 1);
  if v_r ->> 'status' <> 'supply_failed' then
    raise exception 'K9: qua 3 giờ phải tạo được đơn mới: %', v_r ->> 'status';
  end if;

  -- K10. Mỗi form 1 đơn đang hoạt động: đơn đang giao thì chặn FB033; thẻ D không chào thêm
  insert into public.boost_orders (survey_id, buyer_id, packs, points_per_turn, turns, unit_price_vnd, amount_vnd, status,
                                   activated_at, delivery_ends_at, bank_ref)
  values (v_d, v_p1, 1, 3, 10, public.fn__turn_price(3), 10 * public.fn__turn_price(3), 'delivering', now(), public.fn__max_deadline(),
          'TT3-' || gen_random_uuid())
  returning id into v_ord;
  begin
    perform public.fn__create_boost_order(v_p1, v_d, 1);
    raise exception 'K10: form có đơn đang giao phải chặn FB033';
  exception when sqlstate 'FB033' then null;
  end;
  -- Đơn đang giao còn suất thì form không ở mốc D (không chào thêm)
  if pg_temp.tt3_offer(v_p1, v_d) is not null then
    raise exception 'K10: form còn suất Tăng tốc đang giao không có thẻ D';
  end if;

  -- K11. Công tắc tắt: 2 luật mới không áp, tạo đơn chạy như B1a
  perform pg_temp.tt3_set('boost_offer_cards', 'off');
  v_r := public.fn__create_boost_order(v_p2, v_e1, 1);   -- vẫn trong 3 giờ sau đơn không đạt cung ở K9
  if v_r ->> 'status' <> 'supply_failed' or (v_r ->> 'existing')::boolean then
    raise exception 'K11: công tắc off thì không chặn chờ 3 giờ: %', v_r;
  end if;
  v_r := public.fn__create_boost_order(v_p1, v_d, 1);    -- vẫn có đơn đang giao
  if (v_r ->> 'existing')::boolean or v_r ->> 'status' not in ('awaiting_payment', 'supply_failed', 'supply_check') then
    raise exception 'K11: công tắc off thì đơn đang giao không chặn đơn mới: %', v_r;
  end if;

  -- K12. Chưa đăng nhập: không có thẻ
  perform pg_temp.tt3_set('boost_offer_cards', 'on');
  perform pg_temp.tt3_as(null);
  if public.fn_my_boost_offers() <> '[]'::jsonb then
    raise exception 'K12: chưa đăng nhập phải trả []';
  end if;
end;
$$;

rollback;
