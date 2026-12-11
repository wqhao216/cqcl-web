-- Kiểm thử Batch TT2 và TT2b: bản tóm tắt 08:00 và 20:00 có phần đối soát (v2), công tắc tắt thì y như bản cũ (v1).
-- TT2b (11/12): câu mốc thời gian đổi thành "Dán mã ... Chưa dán thì từ <mốc 120 giờ> ..." (form gốc) hoặc
-- "Xem và chấp nhận hoặc từ chối lượt. Chưa quyết thì từ <mốc 120 giờ> ..." (form điền trên Fillback).
-- Chạy SAU migration 20261213110000_tt2b_digest_wording.sql, ở tab khác của SQL Editor. Đạt: "Success. No rows returned".
-- Không đạt: SQL Editor báo lỗi kèm mã R0 đến R11.
-- Tự bọc begin/rollback: tài khoản, form, lượt, thông báo, cấu hình test không được lưu lại. Email test miền example.test.
-- KHÔNG gửi tin đẩy thật: push_dispatch_url đặt '' trong giao dịch nên fn__push_kick không gọi mạng.
-- Chạy trước mốc max_deadline (15/12) ít nhất 2 ngày thì form test mở được.
begin;

create function pg_temp.tt2_as(p_user uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
end;
$$;

create function pg_temp.tt2_user(p_tag text) returns uuid language plpgsql as $$
declare
  u uuid := gen_random_uuid();
begin
  insert into auth.users (id, email, aud, role)
  values (u, 'tt2-' || p_tag || '-' || left(u::text, 8) || '@example.test', 'authenticated', 'authenticated');
  update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
  perform pg_temp.tt2_as(u);
  perform public.fn_accept_terms(true, true, true);
  perform public.fn_complete_onboarding();
  return u;
end;
$$;

create function pg_temp.tt2_open(p_poster uuid, p_title text, p_admin uuid) returns uuid language plpgsql as $$
declare
  v_id uuid;
  v_r  jsonb;
begin
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline,
                              ack_72h_rule, submitted_at, target_criteria)
  values (p_poster, 'pending_review', p_title,
          'https://forms.office.com/r/TT2' || replace(gen_random_uuid()::text, '-', ''),
          4, 5, least(now() + interval '2 days', public.fn__max_deadline()), true, now(), '{}'::jsonb)
  returning id into v_id;
  perform pg_temp.tt2_as(p_admin);
  v_r := public.fn_admin_review_survey(v_id, 'approve', 4, null, array[true, true, true, true, true, true]);
  if v_r ->> 'result' <> 'open' then
    raise exception 'R0: không mở được form %: %', p_title, v_r;
  end if;
  return v_id;
end;
$$;

-- Người điền nộp 1 lượt, rồi lùi giờ nộp về p_at (giả lập lượt đã chờ lâu)
create function pg_temp.tt2_submit(p_uid uuid, p_survey uuid, p_at timestamptz) returns uuid language plpgsql as $$
declare
  v_r  jsonb;
  v_id uuid;
begin
  perform pg_temp.tt2_as(p_uid);
  v_r := public.fn_start_turn(p_survey, '{}'::jsonb);
  if v_r ->> 'result' not in ('started', 'resumed') then
    raise exception 'R0: không bắt đầu được lượt: %', v_r;
  end if;
  v_id := (v_r ->> 'turn_id')::uuid;
  perform public.fn_report_submitted(v_id);
  update public.turns set submitted_at = p_at where id = v_id;
  return v_id;
end;
$$;

do $$
declare
  v_adm   uuid := pg_temp.tt2_user('adm');
  v_f1    uuid := pg_temp.tt2_user('f1');
  v_f2    uuid := pg_temp.tt2_user('f2');
  v_p1    uuid := pg_temp.tt2_user('p1');   -- 2 lượt chờ lâu (30 và 20 giờ), không có lượt mới
  v_p2    uuid := pg_temp.tt2_user('p2');   -- 1 lượt mới (3 giờ trước mốc)
  v_p3    uuid := pg_temp.tt2_user('p3');   -- form tạm dừng vì chưa đối soát, lượt chờ 50 giờ
  v_p4    uuid := pg_temp.tt2_user('p4');   -- 3 form có lượt chờ (2 form đã đóng)
  v_p5    uuid := pg_temp.tt2_user('p5');   -- lượt chờ 80 giờ (đã qua mốc tự chấp nhận)
  v_p6    uuid := pg_temp.tt2_user('p6');   -- form test: không tính
  v_p7    uuid := pg_temp.tt2_user('p7');   -- TT2b: form điền trên Fillback, lượt bị gắn cờ chờ 30 giờ
  v_g     uuid;
  v_local timestamp := now() at time zone 'Asia/Ho_Chi_Minh';
  v_slot  timestamptz;
  v_from  text;
  v_a     uuid;
  v_c     uuid;
  v_s     uuid;
  v_ids   uuid[] := '{}';
  v_m     jsonb;
  v_r     jsonb;
  v_n     public.notifications%rowtype;
  v_cnt   integer;
  v_ops   text;
begin
  -- R0. Chuẩn bị: không gọi mạng, giờ gửi 8 và 20, công tắc tắt, ngưỡng 6 giờ, kể tối đa 2 form
  assert to_regprocedure('public.fn__digest_compose(uuid, timestamptz, timestamptz, text, boolean)') is not null,
    'R0: chưa chạy migration TT2';
  assert exists (select 1 from public.app_settings where name = 'digest_reconcile_v2'), 'R0: thiếu công tắc digest_reconcile_v2';
  -- Test tự tắt công tắc trong giao dịch (R10 bật lại), nên chạy được cả khi Hạo đã bật bản v2
  update public.app_settings set value = 'off' where name = 'digest_reconcile_v2';
  update public.app_settings set value = '' where name = 'push_dispatch_url';
  update public.app_settings set value = '8,20' where name = 'digest_hours_vn';
  update public.app_settings set value = '6' where name = 'digest_reconcile_min_hours';
  update public.app_settings set value = '2' where name = 'digest_reconcile_max_forms';
  update public.profiles set is_admin = true where id = v_adm;

  -- Mốc gửi kế tiếp (08:00 hoặc 20:00 giờ VN), lượt "mới" nằm trong (mốc trước, mốc này] = 12 giờ trước mốc
  select min(c) at time zone 'Asia/Ho_Chi_Minh' into v_slot
    from unnest(array[date_trunc('day', v_local) + interval '8 hours', date_trunc('day', v_local) + interval '20 hours',
                      date_trunc('day', v_local) + interval '32 hours']) c
   where c > v_local;
  v_from := case when extract(hour from v_slot at time zone 'Asia/Ho_Chi_Minh') = 8 then 'Từ 20:00 hôm qua' else 'Từ 8:00 hôm nay' end;

  v_a := pg_temp.tt2_open(v_p1, 'TT2 form A', v_adm);
  perform pg_temp.tt2_submit(v_f1, v_a, v_slot - interval '30 hours');
  perform pg_temp.tt2_submit(v_f2, v_a, v_slot - interval '20 hours');

  v_s := pg_temp.tt2_open(v_p2, 'TT2 form B', v_adm);
  perform pg_temp.tt2_submit(v_f1, v_s, v_slot - interval '3 hours');

  v_c := pg_temp.tt2_open(v_p3, 'TT2 form C có tiêu đề rất dài để kiểm tra cắt bớt chữ', v_adm);
  perform pg_temp.tt2_submit(v_f1, v_c, v_slot - interval '50 hours');
  update public.surveys set status = 'paused', paused_reason = 'unreconciled_48h' where id = v_c;

  -- P4: 3 form lần lượt (luật 1 form: đóng form trước rồi mới mở form sau), mỗi form 1 lượt chờ
  for i in 1..3 loop
    v_s := pg_temp.tt2_open(v_p4, 'TT2 form D' || i, v_adm);
    v_ids := v_ids || v_s;
    perform pg_temp.tt2_submit(v_f1, v_s, v_slot - make_interval(hours => 35 - 5 * i));   -- D1 30h, D2 25h, D3 20h
    if i < 3 then
      perform pg_temp.tt2_as(v_p4);
      perform public.fn_close_survey(v_s, 'owner_closed');
    end if;
  end loop;

  v_s := pg_temp.tt2_open(v_p5, 'TT2 form E', v_adm);
  perform pg_temp.tt2_submit(v_f1, v_s, v_slot - interval '80 hours');

  v_s := pg_temp.tt2_open(v_p6, 'TT2 form test', v_adm);
  perform pg_temp.tt2_submit(v_f1, v_s, v_slot - interval '30 hours');
  update public.surveys set is_test = true where id = v_s;

  -- TT2b: form điền trên Fillback (relay). relay_form_id giả (từ 20 ký tự), chỉ để qua ràng buộc của cột.
  v_g := pg_temp.tt2_open(v_p7, 'TT2 form G', v_adm);
  perform pg_temp.tt2_submit(v_f1, v_g, v_slot - interval '30 hours');
  update public.surveys set fill_mode = 'relay', relay_form_id = 'tt2b_relay_test_form_id_0001' where id = v_g;

  -- R1. Bản v1 (công tắc tắt) qua fn__digest_compose: y như NT1
  v_m := public.fn__digest_compose(v_p1, v_slot, v_slot - interval '12 hours', v_from, false);
  assert not (v_m ->> 'send')::boolean, format('R1: v1 không gửi cho người chỉ có lượt chờ cũ: %s', v_m);
  v_m := public.fn__digest_compose(v_p2, v_slot, v_slot - interval '12 hours', v_from, false);
  assert (v_m ->> 'send')::boolean
     and v_m ->> 'title' = 'Form của bạn có 1 lượt điền mới'
     and v_m ->> 'body' = v_from || ': 1 lượt mới ở 1 form. 1 lượt đang chờ bạn đối soát.'
     and v_m ->> 'link' = '/poster/surveys', format('R1: v1 của P2 sai: %s', v_m);

  -- R2. fn__run_digest khi công tắc tắt: chỉ P2 nhận (trong số người test), chữ v1, digest_log ghi v1
  v_r := public.fn__run_digest(v_slot + interval '2 minutes');
  assert v_r ->> 'variant' = 'v1' and not (v_r ->> 'skipped')::boolean, format('R2: phải chạy bản v1: %s', v_r);
  select * into v_n from public.notifications where user_id = v_p2 and kind = 'digest';
  assert found and v_n.body = v_from || ': 1 lượt mới ở 1 form. 1 lượt đang chờ bạn đối soát.', format('R2: tin v1 của P2 sai: %s', v_n.body);
  assert (select variant from public.digest_log where user_id = v_p2) = 'v1', 'R2: digest_log phải ghi v1';
  assert not exists (select 1 from public.notifications where kind = 'digest' and user_id in (v_p1, v_p3, v_p4, v_p5, v_p6)),
    'R2: công tắc tắt thì người chỉ có lượt chờ cũ không nhận tin';

  -- R3. v2, một form, không có lượt mới: tiêu đề, tên form, số lượt, lâu nhất, việc cần làm, mốc 120 giờ, link trang đối soát
  v_m := public.fn__digest_compose(v_p1, v_slot, v_slot - interval '12 hours', v_from, true);
  v_ops := to_char((v_slot - interval '30 hours' + interval '120 hours') at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM');
  assert (v_m ->> 'send')::boolean, format('R3: v2 phải gửi cho người có lượt chờ quá 6 giờ: %s', v_m);
  assert v_m ->> 'title' = '2 lượt đang chờ bạn đối soát', format('R3: tiêu đề sai: %s', v_m ->> 'title');
  assert v_m ->> 'body' = format('Form "TT2 form A": 2 lượt chờ đối soát, lâu nhất 30 giờ. Dán mã từ bảng phản hồi để lượt được chấp nhận. Chưa dán thì từ %s lượt chuyển sang nhóm vận hành.', v_ops),
    format('R3: nội dung sai: %s', v_m ->> 'body');
  assert v_m ->> 'link' = '/poster/surveys/' || v_a || '/reconcile', format('R3: link sai: %s', v_m ->> 'link');

  -- R4. v2 có lượt mới: giữ câu lượt mới của v1, thay câu "N lượt đang chờ" bằng phần đối soát từng form
  v_m := public.fn__digest_compose(v_p2, v_slot, v_slot - interval '12 hours', v_from, true);
  assert v_m ->> 'title' = 'Form của bạn có 1 lượt điền mới'
     and v_m ->> 'body' like v_from || ': 1 lượt mới ở 1 form. Form "TT2 form B": 1 lượt chờ đối soát, lâu nhất 3 giờ. Dán mã từ bảng phản hồi %'
     and v_m ->> 'body' not like '%1 lượt đang chờ bạn đối soát.%', format('R4: v2 của P2 sai: %s', v_m);

  -- R5. Form tạm dừng vì chưa đối soát: tiêu đề và câu "đối soát để form chạy lại"; tên dài bị cắt còn 40 ký tự
  v_m := public.fn__digest_compose(v_p3, v_slot, v_slot - interval '12 hours', v_from, true);
  assert v_m ->> 'title' = 'Đối soát để form chạy lại', format('R5: tiêu đề sai: %s', v_m ->> 'title');
  assert v_m ->> 'body' like '%Form đang tạm dừng, đối soát để form chạy lại.' and v_m ->> 'body' like '%…":%'
     and v_m ->> 'body' like '%lâu nhất 50 giờ.%', format('R5: nội dung sai: %s', v_m ->> 'body');

  -- R6. Nhiều form: kể 2 form chờ lâu nhất, gộp phần còn lại; link về danh sách form
  v_m := public.fn__digest_compose(v_p4, v_slot, v_slot - interval '12 hours', v_from, true);
  assert v_m ->> 'title' = '3 lượt đang chờ bạn đối soát'
     and v_m ->> 'body' like 'Form "TT2 form D1": 1 lượt chờ đối soát, lâu nhất 30 giờ.% Form "TT2 form D2": 1 lượt chờ đối soát, lâu nhất 25 giờ.% Còn 1 form khác có lượt chờ.'
     and v_m ->> 'body' not like '%D3%'
     and v_m ->> 'link' = '/poster/surveys', format('R6: v2 nhiều form sai: %s', v_m);

  -- R7. Lượt chờ 80 giờ (đã qua 72 giờ): vẫn nói việc cần làm và mốc chuyển nhóm vận hành (lượt lâu nhất + 120 giờ)
  v_m := public.fn__digest_compose(v_p5, v_slot, v_slot - interval '12 hours', v_from, true);
  v_ops := to_char((v_slot - interval '80 hours' + interval '120 hours') at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM');
  assert v_m ->> 'body' like format('%%Dán mã từ bảng phản hồi để lượt được chấp nhận. Chưa dán thì từ %s lượt chuyển sang nhóm vận hành.', v_ops)
     and v_m ->> 'body' not like '%tự chấp nhận%', format('R7: sai: %s', v_m ->> 'body');

  -- R8. Form test không tính; ngưỡng giờ đọc từ cấu hình (đặt 40 giờ thì lượt 30 giờ của P1 chưa tới ngưỡng)
  v_m := public.fn__digest_compose(v_p6, v_slot, v_slot - interval '12 hours', v_from, true);
  assert not (v_m ->> 'send')::boolean, format('R8: form test không được tính: %s', v_m);
  update public.app_settings set value = '40' where name = 'digest_reconcile_min_hours';
  v_m := public.fn__digest_compose(v_p1, v_slot, v_slot - interval '12 hours', v_from, true);
  assert not (v_m ->> 'send')::boolean, format('R8: ngưỡng 40 giờ thì P1 (30 giờ) chưa nhận: %s', v_m);
  update public.app_settings set value = '6' where name = 'digest_reconcile_min_hours';

  -- R9. Chạy thử: chỉ đọc, không email, không mã người dùng, tối đa 3 mẫu, đếm được người test
  select count(*) into v_cnt from public.notifications;
  v_r := public.fn__digest_preview(v_slot + interval '12 hours');
  assert (select count(*) from public.notifications) = v_cnt, 'R9: chạy thử không được tạo thông báo';
  assert v_r ? 'v1_recipients' and v_r ? 'v2_recipients' and v_r ? 'samples_v2', format('R9: thiếu khóa: %s', v_r);
  assert (v_r ->> 'v2_only_new_recipients')::integer >= 4, format('R9: P1, P3, P4, P5 chỉ nhận ở v2: %s', v_r);
  assert (v_r ->> 'v2_with_paused_form')::integer >= 1, format('R9: P3 có form tạm dừng: %s', v_r);
  assert jsonb_array_length(v_r -> 'samples_v2') between 1 and 3, format('R9: 1 đến 3 tin mẫu: %s', v_r);
  assert v_r::text !~ '@' and v_r::text !~* v_p1::text, 'R9: chạy thử không được lộ email hay mã người dùng';

  -- R10. Bật công tắc: fn__run_digest gửi v2, ghi variant v2, chạy lại cùng mốc không tạo trùng; không đổi giờ gửi, push_kinds
  update public.app_settings set value = 'on' where name = 'digest_reconcile_v2';
  v_r := public.fn__run_digest(v_slot + interval '12 hours' + interval '1 minute');
  assert v_r ->> 'variant' = 'v2', format('R10: bật công tắc thì chạy v2: %s', v_r);
  select * into v_n from public.notifications where user_id = v_p1 and kind = 'digest';
  assert found and v_n.title = '2 lượt đang chờ bạn đối soát' and v_n.link = '/poster/surveys/' || v_a || '/reconcile',
    format('R10: tin v2 của P1 sai: %s', v_n.title);
  assert (select variant from public.digest_log where user_id = v_p1) = 'v2', 'R10: digest_log phải ghi v2';
  perform public.fn__run_digest(v_slot + interval '12 hours' + interval '30 minutes');
  assert (select count(*) from public.notifications where user_id = v_p1 and kind = 'digest') = 1, 'R10: chạy lại không tạo trùng';
  v_r := public.fn__run_digest(v_slot + interval '14 hours');
  assert (v_r ->> 'skipped')::boolean, 'R10: ngoài 08:00 và 20:00 vẫn bỏ qua';
  assert (select value from public.app_settings where name = 'push_kinds') !~ 'reconcile',
    'R10: TT2 không thêm loại tin đẩy';
  assert not exists (select 1 from public.notifications n where n.kind = 'digest' and n.user_id = v_p1
                       and (n.title ~* 'điểm' or n.body ~* 'điểm' or n.body ~* 'CQCL')), 'R10: không dùng chữ "điểm" hay "CQCL"';

  -- R11 (TT2b). Form điền trên Fillback: không bảo dán mã, nói "chấp nhận hoặc từ chối"; không tin nào còn câu "tự chấp nhận"
  update public.app_settings set value = '6' where name = 'digest_reconcile_min_hours';
  v_m := public.fn__digest_compose(v_p7, v_slot, v_slot - interval '12 hours', v_from, true);
  v_ops := to_char((v_slot - interval '30 hours' + interval '120 hours') at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM');
  assert v_m ->> 'body' = format('Form "TT2 form G": 1 lượt chờ đối soát, lâu nhất 30 giờ. Xem và chấp nhận hoặc từ chối lượt. Chưa quyết thì từ %s lượt chuyển sang nhóm vận hành.', v_ops)
     and v_m ->> 'link' = '/poster/surveys/' || v_g || '/reconcile', format('R11: form điền trên Fillback sai: %s', v_m);
  assert not exists (
    select 1 from unnest(array[v_p1, v_p2, v_p3, v_p4, v_p5, v_p7]) u
     where public.fn__digest_compose(u, v_slot, v_slot - interval '12 hours', v_from, true) ->> 'body' ~ 'tự chấp nhận'),
    'R11: không tin nào còn câu "tự chấp nhận"';
end;
$$;

rollback;
