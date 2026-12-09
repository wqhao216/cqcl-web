-- Kiểm thử Batch CQ1 "Có qua có lại". Chạy sau khi đã chạy migration cq1_reciprocity.
-- Đạt: "Success. No rows returned". Không đạt: SQL Editor báo lỗi kèm mã R1 đến R10.
-- Tự bọc begin/rollback: tài khoản, form, lượt, thông báo test không được lưu lại.
-- Link form có đuôi ngẫu nhiên nên không trùng form thật (luật trùng link của Batch FD1).
-- Hàm phụ tạo trong pg_temp, mất theo phiên.
begin;

-- Đổi người đang đăng nhập (giống public.fn__act_as)
create or replace function pg_temp.cq1_as(p_uid uuid) returns void language plpgsql as $$
begin
  perform public.fn__act_as(p_uid);
end;
$$;

-- Tạo form ở Chờ duyệt rồi để quản trị duyệt (giữ xu vào quỹ, mở form). Trả id form.
create or replace function pg_temp.cq1_open(p_poster uuid, p_title text, p_turns integer, p_criteria jsonb, p_admin uuid)
returns uuid language plpgsql as $$
declare
  v_id uuid;
  v_r  jsonb;
begin
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline,
                              ack_72h_rule, submitted_at, target_criteria)
  values (p_poster, 'pending_review', p_title,
          'https://forms.office.com/r/CQ1' || replace(gen_random_uuid()::text, '-', ''),
          4, p_turns, least(now() + interval '2 days', public.fn__max_deadline()), true, now(), p_criteria)
  returning id into v_id;
  perform public.fn__act_as(p_admin);
  v_r := public.fn_admin_review_survey(v_id, 'approve', 4, null, array[true, true, true, true, true, true]);
  if v_r ->> 'result' <> 'open' then
    raise exception 'chuẩn bị: không mở được form %: %', p_title, v_r;
  end if;
  return v_id;
end;
$$;

-- Người dùng bắt đầu một lượt, trả id lượt (chưa nộp)
create or replace function pg_temp.cq1_start(p_uid uuid, p_survey uuid) returns uuid language plpgsql as $$
declare
  v_r jsonb;
begin
  perform public.fn__act_as(p_uid);
  v_r := public.fn_start_turn(p_survey, '{}'::jsonb);
  if v_r ->> 'result' not in ('started', 'resumed') then
    raise exception 'chuẩn bị: không bắt đầu được lượt: %', v_r;
  end if;
  return (v_r ->> 'turn_id')::uuid;
end;
$$;

-- Người dùng bắt đầu rồi nộp một lượt (filling → pending_review), trả id lượt
create or replace function pg_temp.cq1_submit(p_uid uuid, p_survey uuid) returns uuid language plpgsql as $$
declare
  v_t uuid := pg_temp.cq1_start(p_uid, p_survey);
begin
  perform public.fn__act_as(p_uid);
  perform public.fn_report_submitted(v_t);
  return v_t;
end;
$$;

-- Số dòng sổ xu và tổng xu còn trong các lô
create or replace function pg_temp.cq1_ledger() returns jsonb language sql as $$
  select jsonb_build_array((select count(*) from public.point_transactions),
                           (select coalesce(sum(remaining), 0) from public.point_batches));
$$;

do $$
declare
  v_adm uuid := gen_random_uuid();
  v_p   uuid := gen_random_uuid();   -- người đăng chính
  v_f1  uuid := gen_random_uuid();   -- helper, có form hợp với P
  v_f2  uuid := gen_random_uuid();   -- helper, form sai tiêu chí của P
  v_f3  uuid := gen_random_uuid();   -- helper, P đã có lượt trên form của họ
  v_f4  uuid := gen_random_uuid();   -- form hết quỹ (không phải helper)
  v_f5  uuid := gen_random_uuid();   -- helper, form mở sau khi đã điền cho P (R6)
  v_fx  uuid := gen_random_uuid();   -- giữ suất cuối của form F4
  v_fy  uuid := gen_random_uuid();   -- chỉ bắt đầu trên form của P (filling)
  v_fh  uuid := gen_random_uuid();   -- hết giờ giữ chỗ (hold_expired)
  v_fj  uuid := gen_random_uuid();   -- bị từ chối (rejected)
  v_fr  uuid := gen_random_uuid();   -- nộp lượt rồi bị hạn chế (restricted)
  v_p2  uuid := gen_random_uuid();   -- người đăng thứ hai (R5)
  v_g1  uuid := gen_random_uuid();
  v_g2  uuid := gen_random_uuid();
  v_g3  uuid := gen_random_uuid();
  v_g4  uuid := gen_random_uuid();
  v_sp  uuid; v_s1 uuid; v_s2 uuid; v_s3 uuid; v_s4 uuid; v_s5 uuid; v_sp2 uuid;
  v_t   uuid; v_t1 uuid; v_tp1 uuid; v_tp3 uuid;
  v_r   jsonb; v_s0 jsonb; v_s1st jsonb; v_led jsonb;
  v_ids uuid[]; v_list uuid[];
  v_txt text;
  u     uuid;
begin
  foreach u in array array[v_adm, v_p, v_f1, v_f2, v_f3, v_f4, v_f5, v_fx, v_fy, v_fh, v_fj, v_fr,
                           v_p2, v_g1, v_g2, v_g3, v_g4] loop
    insert into auth.users (id, email, aud, role) values (u, 'cq1-' || u::text || '@fb.local', 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform pg_temp.cq1_as(u);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  update public.profiles set is_admin = true where id = v_adm;

  -- Form của P (8 lượt) và form của các helper
  v_sp := pg_temp.cq1_open(v_p, 'CQ1 form của P', 8, '{}'::jsonb, v_adm);
  v_s1 := pg_temp.cq1_open(v_f1, 'CQ1 form F1', 2, '{}'::jsonb, v_adm);
  v_s2 := pg_temp.cq1_open(v_f2, 'CQ1 form F2', 2, '{"schools": ["UFM"]}'::jsonb, v_adm);
  v_s3 := pg_temp.cq1_open(v_f3, 'CQ1 form F3', 2, '{}'::jsonb, v_adm);
  v_s4 := pg_temp.cq1_open(v_f4, 'CQ1 form F4', 1, '{}'::jsonb, v_adm);
  v_tp3 := pg_temp.cq1_start(v_p, v_s3);      -- P đã có lượt (đang điền) trên form F3
  perform pg_temp.cq1_start(v_fx, v_s4);      -- form F4 hết quỹ

  -- ==========================================================================
  -- R1. fn__eligible_for cho cùng kết quả với fn_list_surveys_for_me (Khám phá)
  -- ==========================================================================
  perform pg_temp.cq1_as(v_p);
  select coalesce(array_agg((x ->> 'id')::uuid order by (x ->> 'id')), '{}') into v_list
  from jsonb_array_elements(public.fn_list_surveys_for_me()) x;
  select coalesce(array_agg(s.id order by s.id::text), '{}') into v_ids
  from public.surveys s where s.status = 'open' and public.fn__eligible_for(v_p, s.id);
  select coalesce(array_agg(x order by x::text), '{}') into v_list from unnest(v_list) x;
  assert v_ids = v_list, format('R1: fn__eligible_for (%s) khác fn_list_surveys_for_me (%s)', v_ids, v_list);
  assert v_s1 = any (v_ids), 'R1: form hợp (F1) phải điền được';
  assert not (v_s2 = any (v_ids)), 'R1: form sai tiêu chí (F2) không được điền';
  assert not (v_s3 = any (v_ids)), 'R1: form đã có lượt (F3) không được điền';
  assert not (v_s4 = any (v_ids)), 'R1: form hết quỹ (F4) không được điền';
  assert not public.fn__eligible_for(v_p, v_sp), 'R1: form của chính mình không được điền';

  -- ==========================================================================
  -- R4. Thông báo (A) khi helper nộp lượt
  -- ==========================================================================
  v_t1 := pg_temp.cq1_submit(v_f1, v_sp);    -- F1 có form F1 hợp với P
  perform pg_temp.cq1_submit(v_f2, v_sp);    -- form F2 sai tiêu chí của P
  perform pg_temp.cq1_submit(v_f3, v_sp);    -- P đã có lượt trên form F3
  assert (select count(*) from public.notifications where user_id = v_p and kind = 'reciprocity_open') = 1,
    'R4: P phải nhận đúng 1 thông báo reciprocity_open';
  select body into v_txt from public.notifications where dedupe_key = 'recip:' || v_p || ':' || v_s1;
  assert v_txt is not null, 'R4: thông báo phải về form F1';
  assert v_txt like '%"CQ1 form của P"%' and v_txt like '%"CQ1 form F1"%' and v_txt like '%(4 phút, +1 xu)%',
    format('R4: nội dung thông báo chưa đúng: %s', v_txt);
  assert (select link from public.notifications where dedupe_key = 'recip:' || v_p || ':' || v_s1) = '/co-qua-co-lai',
    'R4: link phải là /co-qua-co-lai';
  assert not exists (select 1 from public.notifications where dedupe_key = 'recip:' || v_p || ':' || v_s2),
    'R4: P không hợp tiêu chí form F2 thì không nhận';
  assert not exists (select 1 from public.notifications where dedupe_key = 'recip:' || v_p || ':' || v_s3),
    'R4: P đã có lượt trên form F3 thì không nhận';
  -- Chạy lại sự kiện nộp: không tạo thêm
  v_led := pg_temp.cq1_ledger();
  update public.turns set status = 'filling' where id = v_t1;
  update public.turns set status = 'pending_review' where id = v_t1;
  assert (select count(*) from public.notifications where user_id = v_p and kind = 'reciprocity_open') = 1,
    'R4: chạy lại sự kiện nộp không được tạo thêm thông báo';
  assert pg_temp.cq1_ledger() = v_led, 'R8: chạy lại sự kiện thông báo không được đổi sổ xu';

  -- ==========================================================================
  -- R2, R10. Lượt được tính; người bị hạn chế không là helper
  -- ==========================================================================
  perform pg_temp.cq1_start(v_fy, v_sp);                                   -- filling
  v_t := pg_temp.cq1_start(v_fh, v_sp);
  update public.turns set status = 'hold_expired' where id = v_t;           -- hold_expired
  v_t := pg_temp.cq1_submit(v_fj, v_sp);
  update public.turns set status = 'rejected', reject_reason = 'code_not_found', rejected_at = now()
   where id = v_t;                                                           -- rejected
  update public.turns set status = 'accepted', decided_by = 'poster', decided_at = now()
   where survey_id = v_sp and filler_id = v_f2;                              -- accepted
  perform pg_temp.cq1_submit(v_fr, v_sp);
  update public.profiles set restricted = true where id = v_fr;             -- restricted

  perform pg_temp.cq1_as(v_p);
  v_led := pg_temp.cq1_ledger();
  v_r := public.fn_reciprocity_for_me();
  assert (v_r ->> 'helpers_total')::integer = 3,
    format('R2/R10: helpers_total phải là 3 (F1 chờ duyệt, F2 được chấp nhận, F3 chờ duyệt): %s', v_r);
  assert (v_r ->> 'returned_count')::integer = 0, format('R2: P chưa nộp lượt nào cho helper: %s', v_r);
  assert jsonb_array_length(v_r -> 'available') = 1 and v_r -> 'available' -> 0 ->> 'survey_id' = v_s1::text,
    format('R2: available chỉ có form F1: %s', v_r -> 'available');
  assert (v_r -> 'available' -> 0 ->> 'helped_turns')::integer = 1, 'R2: F1 đã điền 1 lượt cho P';
  assert jsonb_array_length(v_r -> 'returned') = 1 and v_r -> 'returned' -> 0 ->> 'survey_id' = v_s3::text
     and v_r -> 'returned' -> 0 ->> 'my_turn_status' = 'filling',
    format('R2: returned chỉ có form F3 (đang điền): %s', v_r -> 'returned');
  assert (v_r ->> 'unavailable_count')::integer = 1, format('R2: chỉ F2 không có form điền được: %s', v_r);

  -- ==========================================================================
  -- R3. Riêng tư: không có khóa hồ sơ, không có email của helper
  -- ==========================================================================
  v_txt := v_r::text;
  assert v_txt not like '%"helper_id"%' and v_txt not like '%"email"%' and v_txt not like '%"school"%'
     and v_txt not like '%"year_of_study"%' and v_txt not like '%"major_group"%' and v_txt not like '%"gender"%'
     and v_txt not like '%"filler_id"%' and v_txt not like '%"poster_id"%',
    format('R3: JSON có khóa hồ sơ: %s', v_txt);
  foreach u in array array[v_f1, v_f2, v_f3, v_fr] loop
    assert v_txt not like '%cq1-' || u::text || '%', format('R3: JSON chứa email hoặc id của helper %s', u);
  end loop;

  -- ==========================================================================
  -- R6. Thông báo (A) khi form của helper được duyệt và mở; mở lại từ tạm dừng không gửi thêm
  -- ==========================================================================
  perform pg_temp.cq1_submit(v_f5, v_sp);     -- F5 điền cho P khi chưa có form
  assert not exists (select 1 from public.notifications n where n.user_id = v_p and n.kind = 'reciprocity_open'
                     and n.dedupe_key <> 'recip:' || v_p || ':' || v_s1), 'R6: F5 chưa có form thì chưa báo';
  v_s5 := pg_temp.cq1_open(v_f5, 'CQ1 form F5', 2, '{}'::jsonb, v_adm);
  assert exists (select 1 from public.notifications where dedupe_key = 'recip:' || v_p || ':' || v_s5
                 and user_id = v_p and kind = 'reciprocity_open'),
    'R6: form F5 vừa mở thì P (F5 từng điền cho) phải nhận thông báo';
  delete from public.notifications where dedupe_key = 'recip:' || v_p || ':' || v_s5;
  update public.surveys set status = 'paused', paused_reason = 'insufficient_fund' where id = v_s5;
  update public.surveys set status = 'open', paused_reason = null where id = v_s5;
  assert not exists (select 1 from public.notifications where dedupe_key = 'recip:' || v_p || ':' || v_s5),
    'R6: mở lại từ tạm dừng không được gửi thông báo';

  -- ==========================================================================
  -- R5. Tối đa 3 thông báo reciprocity_open trong 24 giờ dù có 4 form đủ điều kiện
  -- ==========================================================================
  v_sp2 := pg_temp.cq1_open(v_p2, 'CQ1 form của P2', 4, '{}'::jsonb, v_adm);
  foreach u in array array[v_g1, v_g2, v_g3, v_g4] loop
    perform pg_temp.cq1_open(u, 'CQ1 form G ' || left(u::text, 4), 2, '{}'::jsonb, v_adm);
  end loop;
  foreach u in array array[v_g1, v_g2, v_g3, v_g4] loop
    perform pg_temp.cq1_submit(u, v_sp2);
  end loop;
  assert (select count(*) from public.notifications where user_id = v_p2 and kind = 'reciprocity_open') = 3,
    format('R5: P2 phải nhận đúng 3 thông báo, đang có %s',
           (select count(*) from public.notifications where user_id = v_p2 and kind = 'reciprocity_open'));
  perform pg_temp.cq1_as(v_p2);
  assert jsonb_array_length(public.fn_reciprocity_for_me() -> 'available') = 4,
    'R5: trang vẫn hiện đủ 4 form, giới hạn chỉ áp cho thông báo';

  -- ==========================================================================
  -- R7. Thông báo (B) chỉ khi lượt điền lại được chấp nhận
  -- ==========================================================================
  -- F1 nộp lượt cho P 1 giờ trước; P bắt đầu điền form F1 bây giờ, nên đây là lượt điền lại
  update public.turns set submitted_at = now() - interval '1 hour' where id = v_t1;
  v_tp1 := pg_temp.cq1_submit(v_p, v_s1);
  assert not exists (select 1 from public.notifications where dedupe_key = 'recipback:' || v_tp1),
    'R7: chưa được chấp nhận thì không gửi (B)';
  update public.turns set status = 'accepted', decided_by = 'poster', decided_at = now() where id = v_tp1;
  assert (select count(*) from public.notifications where dedupe_key = 'recipback:' || v_tp1
          and user_id = v_f1 and kind = 'reciprocity_back' and link = '/poster/surveys/' || v_s1) = 1,
    'R7: lượt điền lại được chấp nhận thì F1 phải nhận đúng 1 thông báo (B)';
  select body into v_txt from public.notifications where dedupe_key = 'recipback:' || v_tp1;
  assert v_txt not like '%' || (select code from public.turns where id = v_tp1) || '%',
    format('R7: thông báo (B) không được ghi mã lượt: %s', v_txt);
  -- Lượt của P trên form F3 bắt đầu TRƯỚC lúc F3 nộp lượt cho P: không phải lượt điền lại
  update public.turns set started_at = now() - interval '2 hours' where id = v_tp3;
  perform pg_temp.cq1_as(v_p);
  perform public.fn_report_submitted(v_tp3);
  update public.turns set status = 'accepted', decided_by = 'poster', decided_at = now() where id = v_tp3;
  assert not exists (select 1 from public.notifications where dedupe_key = 'recipback:' || v_tp3),
    'R7: lượt bắt đầu trước khi helper nộp lượt cho P không được gửi (B)';
  perform pg_temp.cq1_as(v_p);
  v_r := public.fn_reciprocity_for_me();
  assert (v_r ->> 'returned_count')::integer = 2, format('R7: P đã điền lại cho F1 và F3: %s', v_r);

  -- ==========================================================================
  -- R8. Không đụng xu: các hàm đọc và hàm thông báo của CQ1 không đổi sổ xu; không hàm nào của CQ1 nhắc tới sổ xu
  -- ==========================================================================
  v_led := pg_temp.cq1_ledger();
  perform pg_temp.cq1_as(v_p);
  perform public.fn_reciprocity_for_me();
  perform pg_temp.cq1_as(v_p2);
  perform public.fn_reciprocity_for_me();
  perform public.fn__notify_reciprocity_open(v_p, v_s1, v_sp);
  perform public.fn__notify_reciprocity_open(v_p2, v_s5, v_sp2);
  perform pg_temp.cq1_as(v_adm);
  perform public.fn_admin_reciprocity_stats();
  assert pg_temp.cq1_ledger() = v_led, 'R8: hàm CQ1 không được đổi point_transactions hay point_batches';
  assert not exists (
    select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname in ('fn__eligible_for', 'fn__helper_turns', 'fn__helped_posters', 'fn__notify_reciprocity_open',
                        'fn_reciprocity_for_me', 'tg_reciprocity_on_turn', 'tg_reciprocity_on_survey_open',
                        'fn_admin_reciprocity_stats')
      and p.prosrc ~* '(ledger_post|point_transactions|point_batches|hold_to_fund|release_from_fund)'),
    'R8: hàm CQ1 không được gọi sổ xu';

  -- ==========================================================================
  -- R9. Số liệu quản trị loại tài khoản test, thành viên nhóm, form test, form seed; người thường bị chặn
  -- ==========================================================================
  perform pg_temp.cq1_as(v_p);
  begin
    perform public.fn_admin_reciprocity_stats();
    raise exception 'R9: người không phải quản trị phải bị chặn';
  exception when sqlstate 'FB015' then null;
  end;
  perform pg_temp.cq1_as(v_adm);
  v_s0 := public.fn_admin_reciprocity_stats();
  assert jsonb_array_length(v_s0 -> 'by_day') = 10, 'R9: by_day phải có 10 ngày 06/12 đến 15/12';
  -- P2 là tài khoản test: mất 4 cặp (P2, G1..G4), 4 lượt và 3 thông báo
  update public.profiles set is_test = true where id = v_p2;
  v_s1st := public.fn_admin_reciprocity_stats();
  assert (v_s1st ->> 'pairs')::integer = (v_s0 ->> 'pairs')::integer - 4
     and (v_s1st ->> 'submitted_turns')::integer = (v_s0 ->> 'submitted_turns')::integer - 4
     and (v_s1st ->> 'notify_open_sent')::integer = (v_s0 ->> 'notify_open_sent')::integer - 3,
    format('R9: is_test chưa bị loại. Trước %s · Sau %s', v_s0, v_s1st);
  update public.profiles set is_test = false where id = v_p2;
  -- G1 là thành viên nhóm: mất 1 cặp, 1 lượt
  update public.profiles set is_team_member = true where id = v_g1;
  v_s1st := public.fn_admin_reciprocity_stats();
  assert (v_s1st ->> 'pairs')::integer = (v_s0 ->> 'pairs')::integer - 1
     and (v_s1st ->> 'submitted_turns')::integer = (v_s0 ->> 'submitted_turns')::integer - 1,
    format('R9: is_team_member chưa bị loại. Trước %s · Sau %s', v_s0, v_s1st);
  update public.profiles set is_team_member = false where id = v_g1;
  -- Form của P2 là form seed: mất 4 cặp, 4 lượt
  update public.surveys set is_seed = true where id = v_sp2;
  v_s1st := public.fn_admin_reciprocity_stats();
  assert (v_s1st ->> 'pairs')::integer = (v_s0 ->> 'pairs')::integer - 4
     and (v_s1st ->> 'submitted_turns')::integer = (v_s0 ->> 'submitted_turns')::integer - 4,
    format('R9: is_seed chưa bị loại. Trước %s · Sau %s', v_s0, v_s1st);
  update public.surveys set is_seed = false where id = v_sp2;
  -- Form F1 là form test: mất lượt điền lại của P trên form F1 (được chấp nhận)
  update public.surveys set is_test = true where id = v_s1;
  v_s1st := public.fn_admin_reciprocity_stats();
  assert (v_s1st ->> 'reciprocal_turns')::integer = (v_s0 ->> 'reciprocal_turns')::integer - 1
     and (v_s1st ->> 'reciprocal_accepted')::integer = (v_s0 ->> 'reciprocal_accepted')::integer - 1,
    format('R9: form is_test chưa bị loại khỏi lượt điền lại. Trước %s · Sau %s', v_s0, v_s1st);
  update public.surveys set is_test = false where id = v_s1;

  -- Quyền: hàm nội bộ không gọi thẳng được từ client
  assert not has_function_privilege('authenticated', 'public.fn__eligible_for(uuid, uuid)', 'execute')
     and not has_function_privilege('authenticated', 'public.fn__helper_turns(uuid)', 'execute')
     and not has_function_privilege('authenticated', 'public.fn__notify_reciprocity_open(uuid, uuid, uuid)', 'execute')
     and has_function_privilege('authenticated', 'public.fn_reciprocity_for_me()', 'execute')
     and not has_function_privilege('anon', 'public.fn_reciprocity_for_me()', 'execute')
     and has_function_privilege('authenticated', 'public.fn_admin_reciprocity_stats()', 'execute'),
    'Quyền hàm CQ1 chưa đúng';
end;
$$;

rollback;
