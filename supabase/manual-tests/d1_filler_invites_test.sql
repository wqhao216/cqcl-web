-- Kiểm thử Batch D1: tin "người từng giúp bạn sắp đủ lượt" và tin mời người điền nhóm B, C.
-- Chạy SAU migration 20261213130000_d1_filler_invites.sql, ở tab khác của SQL Editor. Đạt: "Success. No rows returned".
-- Không đạt: SQL Editor báo lỗi kèm mã N0 đến N5 (có N0b), I1 đến I9.
-- Tự bọc begin/rollback: tài khoản, form, lượt, thông báo, nhật ký và cấu hình đổi trong test không được lưu lại.
-- Email test dùng miền example.test. Test bật 2 công tắc TRONG giao dịch rồi gọi fn__run_filler_invites: hàm này duyệt
-- cả người dùng thật nhưng mọi thông báo tạo ra đều bị rollback; test chỉ kiểm kết quả của tài khoản test.
begin;

create function pg_temp.d1_as(p_user uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    case when p_user is null then '{}' else json_build_object('sub', p_user, 'role', 'authenticated')::text end, true);
end;
$$;

create function pg_temp.d1_user(p_tag text) returns uuid language plpgsql as $$
declare
  u uuid := gen_random_uuid();
begin
  insert into auth.users (id, email, aud, role)
  values (u, 'd1-' || p_tag || '-' || left(u::text, 8) || '@example.test', 'authenticated', 'authenticated');
  update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
  perform pg_temp.d1_as(u);
  perform public.fn_accept_terms(true, true, true);
  perform public.fn_complete_onboarding();
  perform pg_temp.d1_as(null);
  return u;
end;
$$;

-- Form đang mở (giữ p_needed xu từ ví người đăng, 1 xu/lượt) hoặc form ở trạng thái khác không có quỹ
create function pg_temp.d1_form(p_poster uuid, p_title text, p_needed integer, p_status text) returns uuid language plpgsql as $$
declare
  v_id uuid;
begin
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline,
                              ack_72h_rule, submitted_at, target_criteria)
  values (p_poster, 'pending_review', p_title,
          'https://forms.office.com/r/D1' || replace(gen_random_uuid()::text, '-', ''),
          4, p_needed, public.fn__max_deadline(), true, now(), '{}'::jsonb)
  returning id into v_id;
  if p_status = 'open' then
    perform public.hold_to_fund(v_id, p_needed, 'survey:' || v_id || ':open');
  end if;
  if p_status <> 'pending_review' then
    update public.surveys
       set status = p_status::public.survey_status, approved_minutes = 4, opened_at = now() - interval '1 day',
           share_slug = 'D1' || substr(v_id::text, 1, 8),
           paused_reason = case when p_status = 'paused' then 'insufficient_fund'::public.pause_reason end,
           close_reason = case when p_status = 'closed' then 'quota_met'::public.close_reason end,
           closed_at = case when p_status = 'closed' then now() - interval '1 day' end
     where id = v_id;
  end if;
  return v_id;
end;
$$;

-- Lượt đã nộp (p_status 'accepted' hoặc 'pending_review')
create function pg_temp.d1_turn(p_survey uuid, p_filler uuid, p_code text, p_status text) returns void language sql as $$
  insert into public.turns (survey_id, filler_id, code, status, points, started_at, hold_until, submitted_at, submit_source,
                            decided_by, decided_at)
  values (p_survey, p_filler, p_code, p_status::public.turn_status, 1, now() - interval '5 hours', now() - interval '4 hours',
          now() - interval '270 minutes', 'filler',
          case when p_status = 'accepted' then 'poster'::public.decision_source end,
          case when p_status = 'accepted' then now() - interval '3 hours' end);
$$;

create function pg_temp.d1_set(p_name text, p_value text) returns void language sql as $$
  insert into public.app_settings (name, value) values (p_name, p_value)
  on conflict (name) do update set value = excluded.value;
$$;

create function pg_temp.d1_near(p_user uuid) returns integer language sql as $$
  select count(*)::integer from public.notifications n where n.user_id = p_user and n.dedupe_key like 'recipnear:%'
$$;

create function pg_temp.d1_inv(p_user uuid) returns integer language sql as $$
  select count(*)::integer from public.filler_invite_log l where l.user_id = p_user
$$;

do $$
declare
  v_h      integer := extract(hour from (now() at time zone 'Asia/Ho_Chi_Minh'))::integer;
  v_hlp    uuid := pg_temp.d1_user('helper');     -- người từng giúp, có form S (thiếu 3) và S2 (thiếu 4)
  v_p      uuid := pg_temp.d1_user('p');          -- người được giúp
  v_p2     uuid := pg_temp.d1_user('p2');         -- người được giúp, đã đủ 3 thông báo reciprocity_open trong 24 giờ
  v_p4     uuid := pg_temp.d1_user('p4');         -- người được giúp, dùng cho giờ yên lặng
  v_pt     uuid := pg_temp.d1_user('pteam');      -- người được giúp là tài khoản nhóm
  v_x1     uuid := pg_temp.d1_user('x1');         -- người điền (đã từng điền)
  v_x2     uuid := pg_temp.d1_user('x2');
  v_c1     uuid := pg_temp.d1_user('c1');         -- nhóm C
  v_c2     uuid := pg_temp.d1_user('c2');         -- nhóm C, đã có tin mời hôm nay
  v_c3     uuid := pg_temp.d1_user('c3');         -- nhóm C, dùng cho N = 0
  v_b1     uuid := pg_temp.d1_user('b1');         -- nhóm B
  v_bp     uuid := pg_temp.d1_user('bp');         -- đã đăng, có form tạm dừng: không thuộc nhóm nào
  v_tm     uuid := pg_temp.d1_user('team');
  v_ts     uuid := pg_temp.d1_user('test');
  v_s      uuid; v_s2 uuid; v_ps uuid; v_ps2 uuid; v_ps4 uuid; v_pst uuid;
  v_r      jsonb;
  v_txt    text;
  v_n      integer;
  v_n0     integer;
  i        integer;
begin
  update public.profiles set is_team_member = true where id in (v_pt, v_tm);
  update public.profiles set is_test = true where id = v_ts;
  perform pg_temp.d1_set('recip_near_full', 'off');
  perform pg_temp.d1_set('filler_invites', 'off');
  perform pg_temp.d1_set('recip_near_full_missing', '3');
  perform pg_temp.d1_set('filler_invite_hour_vn', v_h::text);
  perform pg_temp.d1_set('filler_invite_retry_hours', '48');
  perform pg_temp.d1_set('filler_invite_max', '2');
  perform pg_temp.d1_set('invite_quiet_hours_vn', '');

  -- Form của người được giúp, helper đã nộp lượt ở mỗi form đó
  v_ps := pg_temp.d1_form(v_p, 'D1 form của P', 5, 'pending_review');
  v_ps2 := pg_temp.d1_form(v_p2, 'D1 form của P2', 5, 'pending_review');
  v_ps4 := pg_temp.d1_form(v_p4, 'D1 form của P4', 5, 'pending_review');
  v_pst := pg_temp.d1_form(v_pt, 'D1 form của nhóm', 5, 'pending_review');
  perform pg_temp.d1_turn(v_ps, v_hlp, 'DZHAAA', 'pending_review');
  perform pg_temp.d1_turn(v_ps2, v_hlp, 'DZHAAB', 'pending_review');
  perform pg_temp.d1_turn(v_ps4, v_hlp, 'DZHAAC', 'pending_review');
  perform pg_temp.d1_turn(v_pst, v_hlp, 'DZHAAD', 'pending_review');
  -- Form của helper: S mục tiêu 5, đã chấp nhận 2 (thiếu 3); S2 mục tiêu 6 cũng nhận 2 (thiếu 4). Ví helper 10 xu.
  v_s := pg_temp.d1_form(v_hlp, 'D1 form S sắp đủ', 5, 'open');
  perform pg_temp.d1_turn(v_s, v_x1, 'DZXAAA', 'accepted');
  perform pg_temp.d1_turn(v_s, v_x2, 'DZXAAB', 'accepted');
  v_s2 := pg_temp.d1_form(v_hlp, 'D1 form S2 còn xa', 5, 'open');
  update public.surveys set turns_needed = 6 where id = v_s2;
  perform pg_temp.d1_turn(v_s2, v_x1, 'DZXAAC', 'accepted');
  perform pg_temp.d1_turn(v_s2, v_x2, 'DZXAAD', 'accepted');
  -- P đã nhận tin "form mới mở" (khóa recip:) của CQ1 cho S (trigger CQ1 cũng tự gửi lúc S, S2 mở): không chặn tin
  -- "sắp đủ" (khóa riêng), nhưng tính vào giới hạn chung 3 tin trong 24 giờ
  perform public.fn__notify(v_p, 'reciprocity_open', 'D1 tin cũ', 'D1', '/co-qua-co-lai', 'recip:' || v_p || ':' || v_s);
  -- P2 đã có 3 thông báo reciprocity_open trong 24 giờ
  for i in 1 .. 3 loop
    perform public.fn__notify(v_p2, 'reciprocity_open', 'D1 tin cũ', 'D1', '/co-qua-co-lai', 'd1test:' || v_p2 || ':' || i);
  end loop;
  -- Nhóm B: đã gửi duyệt 1 form (đã đóng). BP: có form tạm dừng.
  perform pg_temp.d1_form(v_b1, 'D1 form của B1', 5, 'closed');
  perform pg_temp.d1_form(v_bp, 'D1 form của BP', 5, 'closed');
  update public.surveys set status = 'paused', paused_reason = 'unreconciled_48h', close_reason = null, closed_at = null
   where poster_id = v_bp;
  -- C2 đã có tin mời hôm nay
  perform public.fn__notify(v_c2, 'filler_invite', 'D1 tin mời cũ', 'D1', '/surveys', 'd1test:invite:' || v_c2);

  -- N0. Quyền: mọi hàm mới là hàm nội bộ; bảng nhật ký không mở cho client; loại mới không nằm trong push_kinds
  assert not has_function_privilege('authenticated', 'public.fn__run_filler_invites(timestamptz)', 'execute')
     and not has_function_privilege('authenticated', 'public.fn__filler_invites_preview(timestamptz)', 'execute')
     and not has_function_privilege('authenticated', 'public.fn__invite_candidate(uuid, timestamptz)', 'execute')
     and not has_function_privilege('authenticated', 'public.fn__notify_recip_near(uuid, uuid, uuid, integer)', 'execute')
     and not has_function_privilege('anon', 'public.fn__run_filler_invites(timestamptz)', 'execute')
     and not has_table_privilege('authenticated', 'public.filler_invite_log', 'select'),
    'N0: quyền hàm hoặc bảng D1 sai';
  assert coalesce((select value from public.app_settings where name = 'push_kinds'), '') !~ 'filler_invite',
    'N0: filler_invite không được nằm trong push_kinds';

  -- N0b. Ngưỡng "sắp đủ": form S (thiếu 3) có trong danh sách cặp với P, form S2 (thiếu 4) thì không
  if not exists (select 1 from public.fn__recip_near_pairs() x where x.survey_id = v_s and x.poster_id = v_p and x.missing = 3) then
    raise exception 'N0b: form thiếu 3 lượt phải ở mốc "sắp đủ"';
  end if;
  if exists (select 1 from public.fn__recip_near_pairs() x where x.survey_id = v_s2) then
    raise exception 'N0b: form thiếu 4 lượt không ở mốc "sắp đủ"';
  end if;

  -- N1. Công tắc tắt: không tạo tin nào cho tài khoản test
  v_r := public.fn__run_filler_invites(now());
  if pg_temp.d1_near(v_p) + pg_temp.d1_inv(v_c1) + pg_temp.d1_inv(v_b1) <> 0 then
    raise exception 'N1: công tắc tắt mà vẫn tạo tin: %', v_r;
  end if;

  -- N2. Bật "sắp đủ" nhưng đang trong giờ yên lặng: không tạo
  perform pg_temp.d1_set('recip_near_full', 'on');
  perform pg_temp.d1_set('invite_quiet_hours_vn', v_h || '-' || ((v_h + 1) % 24));
  perform public.fn__run_filler_invites(now());
  if pg_temp.d1_near(v_p) + pg_temp.d1_near(v_p4) <> 0 then
    raise exception 'N2: trong giờ yên lặng không được tạo tin "sắp đủ"';
  end if;
  perform pg_temp.d1_set('invite_quiet_hours_vn', '');

  -- N3. Ngoài giờ yên lặng: P và P4 nhận đúng 1 tin cho S (thiếu 3), không có tin cho S2 (thiếu 4);
  --     P2 hết giới hạn chung 3 tin trong 24 giờ; tài khoản nhóm không nhận
  perform public.fn__run_filler_invites(now());
  if not exists (select 1 from public.notifications n where n.user_id = v_p and n.kind = 'reciprocity_open'
                 and n.dedupe_key = 'recipnear:' || v_p || ':' || v_s and n.body like '%chỉ còn thiếu 3 lượt%'
                 and n.link = '/co-qua-co-lai') then
    raise exception 'N3: P phải nhận tin "sắp đủ" cho form S (thiếu 3 lượt)';
  end if;
  if pg_temp.d1_near(v_p4) <> 1 then raise exception 'N3: P4 phải nhận 1 tin "sắp đủ"'; end if;
  if exists (select 1 from public.notifications n where n.dedupe_key like 'recipnear:%:' || v_s2) then
    raise exception 'N3: form còn thiếu 4 lượt không được báo';
  end if;
  if pg_temp.d1_near(v_p2) <> 0 then raise exception 'N3: P2 đã đủ 3 tin trong 24 giờ, không nhận thêm'; end if;
  if pg_temp.d1_near(v_pt) <> 0 then raise exception 'N3: tài khoản nhóm không nhận tin "sắp đủ"'; end if;

  -- N4. Chạy lại: không tạo thêm
  perform public.fn__run_filler_invites(now());
  if pg_temp.d1_near(v_p) <> 1 or pg_temp.d1_near(v_p4) <> 1 then
    raise exception 'N4: chạy lại không được tạo thêm tin "sắp đủ"';
  end if;

  -- N5. Tin "sắp đủ" không được đẩy ra điện thoại (reciprocity_open không nằm trong push_kinds)
  if exists (select 1 from public.push_outbox o join public.notifications n on n.id = o.notification_id
             where n.dedupe_key like 'recipnear:%' and n.user_id in (v_p, v_p4)) then
    raise exception 'N5: tin "sắp đủ" không được vào hàng đợi đẩy';
  end if;

  -- I1. Tin mời: công tắc tắt thì không gửi
  perform pg_temp.d1_set('recip_near_full', 'off');
  perform public.fn__run_filler_invites(now());
  if pg_temp.d1_inv(v_c1) + pg_temp.d1_inv(v_b1) <> 0 then
    raise exception 'I1: công tắc filler_invites tắt mà vẫn gửi';
  end if;

  -- I2. Bật: sai giờ gửi thì không gửi
  perform pg_temp.d1_set('filler_invites', 'on');
  perform pg_temp.d1_set('filler_invite_hour_vn', ((v_h + 1) % 24)::text);
  perform public.fn__run_filler_invites(now());
  if pg_temp.d1_inv(v_c1) <> 0 then raise exception 'I2: ngoài giờ gửi không được gửi tin mời'; end if;
  perform pg_temp.d1_set('filler_invite_hour_vn', v_h::text);

  -- I3. Đúng giờ: C1 nhận tin nhóm C, B1 nhận tin nhóm B, mỗi người 1 lần; các trường hợp bị loại không nhận
  select count(*) into v_n0 from public.audit_log a where a.action = 'filler_invites_run';
  perform public.fn__run_filler_invites(now());
  if not exists (select 1 from public.filler_invite_log l join public.notifications n on n.id = l.notification_id
                 where l.user_id = v_c1 and l.attempt = 1 and l.grp = 'C' and l.n_forms >= 1
                   and n.kind = 'filler_invite' and n.link = '/surveys'
                   and n.title = format('Có %s form hợp với bạn', l.n_forms)
                   and n.body like '%mỗi lượt khoảng%phút, nhận xu để đăng form của riêng bạn.') then
    raise exception 'I3: C1 phải nhận tin mời nhóm C lần 1 đúng nội dung';
  end if;
  if not exists (select 1 from public.filler_invite_log l join public.notifications n on n.id = l.notification_id
                 where l.user_id = v_b1 and l.attempt = 1 and l.grp = 'B'
                   and n.body like 'Điền form khác để có xu cho lần đăng tiếp theo.%') then
    raise exception 'I3: B1 phải nhận tin mời nhóm B lần 1 đúng nội dung';
  end if;
  if pg_temp.d1_inv(v_bp) + pg_temp.d1_inv(v_x1) + pg_temp.d1_inv(v_tm) + pg_temp.d1_inv(v_ts) + pg_temp.d1_inv(v_c2) <> 0 then
    raise exception 'I3: người có form tạm dừng, người đã điền, tài khoản nhóm, tài khoản test, người đã có tin hôm nay không nhận';
  end if;
  if exists (select 1 from public.push_outbox o join public.notifications n on n.id = o.notification_id
             where n.kind = 'filler_invite' and n.user_id in (v_c1, v_b1)) then
    raise exception 'I3: tin mời chỉ trong app, không vào hàng đợi đẩy';
  end if;
  select count(*) into v_n from public.audit_log a where a.action = 'filler_invites_run';
  if v_n <> v_n0 + 1 then raise exception 'I3: lần chạy có gửi tin phải ghi 1 dòng audit_log'; end if;

  -- I4. Chạy lại cùng ngày: không gửi thêm
  perform public.fn__run_filler_invites(now());
  if pg_temp.d1_inv(v_c1) <> 1 or pg_temp.d1_inv(v_b1) <> 1 then
    raise exception 'I4: chạy lại không được gửi thêm';
  end if;

  -- I5. Lần 2: qua 48 giờ mà không có lượt nào thì gửi (C1); có lượt bắt đầu trong 48 giờ thì không (B1)
  update public.filler_invite_log set created_at = created_at - interval '49 hours' where user_id in (v_c1, v_b1);
  update public.notifications set created_at = created_at - interval '49 hours'
   where kind = 'filler_invite' and user_id in (v_c1, v_b1);
  insert into public.turns (survey_id, filler_id, code, status, points, started_at, hold_until)
  values (v_s, v_b1, 'DZBAAA', 'hold_expired', 1, now() - interval '39 hours', now() - interval '38 hours');
  v_r := public.fn__invite_candidate(v_b1, now());
  if v_r ->> 'reason' <> 'had_turn' then raise exception 'I5: B1 có lượt trong 48 giờ sau lần 1: %', v_r; end if;
  perform public.fn__run_filler_invites(now());
  if not exists (select 1 from public.filler_invite_log l where l.user_id = v_c1 and l.attempt = 2 and l.grp = 'C') then
    raise exception 'I5: C1 phải nhận tin mời lần 2';
  end if;
  if pg_temp.d1_inv(v_b1) <> 1 then raise exception 'I5: B1 không nhận lần 2'; end if;

  -- I6. Tối đa 2 lần trong pilot
  update public.filler_invite_log set created_at = created_at - interval '49 hours' where user_id = v_c1;
  update public.notifications set created_at = created_at - interval '49 hours' where kind = 'filler_invite' and user_id = v_c1;
  v_r := public.fn__invite_candidate(v_c1, now());
  if v_r ->> 'reason' <> 'max' then raise exception 'I6: đã 2 lần thì lý do phải là max: %', v_r; end if;
  perform public.fn__run_filler_invites(now());
  if pg_temp.d1_inv(v_c1) <> 2 then raise exception 'I6: không được gửi lần 3'; end if;

  -- I7. Không có form nào điền được (mọi form hết hạn trước lúc gửi) thì không gửi
  v_r := public.fn__invite_candidate(v_c3, public.fn__max_deadline() + interval '1 day');
  if v_r ->> 'reason' <> 'no_forms' or (v_r ->> 'send')::boolean then
    raise exception 'I7: N = 0 thì không gửi: %', v_r;
  end if;
  v_r := public.fn__invite_candidate(v_c2, now());
  if v_r ->> 'reason' <> 'today' then raise exception 'I7: đã có tin mời hôm nay thì lý do today: %', v_r; end if;
  v_r := public.fn__invite_candidate(v_bp, now());
  if v_r ->> 'reason' <> 'not_target' then raise exception 'I7: có form tạm dừng thì không thuộc nhóm B: %', v_r; end if;

  -- I8. Chạy thử: chỉ đọc, không email, có số mỗi nhóm và mẫu
  select count(*) into v_n0 from public.notifications;
  v_r := public.fn__filler_invites_preview();
  select count(*) into v_n from public.notifications;
  if v_n <> v_n0 then raise exception 'I8: chạy thử không được tạo thông báo'; end if;
  v_txt := v_r::text;
  if v_txt like '%@%' or v_txt like '%' || v_c1::text || '%' then
    raise exception 'I8: chạy thử không được trả email hay mã người dùng';
  end if;
  if not (v_r ? 'invites' and v_r -> 'invites' ? 'C_lan_1' and v_r ? 'invite_samples' and v_r ? 'near_full') then
    raise exception 'I8: chạy thử thiếu khóa: %', v_r;
  end if;
  if jsonb_array_length(v_r -> 'invite_samples') > 3 or jsonb_typeof(v_r #> '{invites,bo_qua_khac}') <> 'object' then
    raise exception 'I8: tối đa 3 mẫu tin mời, bo_qua_khac là object: %', v_r;
  end if;
  if (v_r #>> '{invites,C_lan_1}')::int < 1 then
    raise exception 'I8: còn C3 (nhóm C chưa nhận) nên C_lan_1 phải >= 1: %', v_r -> 'invites';
  end if;

  -- I9. Giờ yên lặng qua đêm: hàm tính đúng
  assert public.fn__in_quiet_hours(timestamptz '2026-12-13 23:30:00+07', '22-7')
     and public.fn__in_quiet_hours(timestamptz '2026-12-13 06:59:00+07', '22-7')
     and not public.fn__in_quiet_hours(timestamptz '2026-12-13 07:00:00+07', '22-7')
     and not public.fn__in_quiet_hours(timestamptz '2026-12-13 12:00:00+07', '')
     and public.fn__in_quiet_hours(timestamptz '2026-12-13 12:30:00+07', '12-13'), 'I9: giờ yên lặng tính sai';
end;
$$;

rollback;
