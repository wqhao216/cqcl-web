-- Kiểm thử Batch EX1 "Xuất dữ liệu". Chạy sau khi đã chạy migration 20261210130000_ex1_admin_export.sql.
-- Đạt: "Success. No rows returned". Không đạt: SQL Editor báo lỗi kèm mã T0 đến T9.
-- Tự bọc begin/rollback: tài khoản, form, lượt, góp ý, nhật ký test không được lưu lại.
-- Test chạy trên database có dữ liệu pilot thật, nên chỉ so với số đếm độc lập hoặc với dữ liệu test tự tạo,
-- không giả định database trống. Email test đều ở miền example.test.
begin;

-- Mở form: tạo ở Chờ duyệt rồi để quản trị duyệt (giữ xu vào quỹ, mở form). Trả id form.
create or replace function pg_temp.ex1_open(p_poster uuid, p_title text, p_turns integer, p_admin uuid)
returns uuid language plpgsql as $$
declare
  v_id uuid;
  v_r  jsonb;
begin
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline,
                              ack_72h_rule, submitted_at)
  values (p_poster, 'pending_review', p_title,
          'https://forms.office.com/r/EX1' || replace(gen_random_uuid()::text, '-', ''),
          4, p_turns, least(now() + interval '2 days', public.fn__max_deadline()), true, now())
  returning id into v_id;
  perform public.fn__act_as(p_admin);
  v_r := public.fn_admin_review_survey(v_id, 'approve', 4, null, array[true, true, true, true, true, true]);
  if v_r ->> 'result' <> 'open' then
    raise exception 'T0: không mở được form %: %', p_title, v_r;
  end if;
  return v_id;
end;
$$;

-- Bắt đầu một lượt, trả id lượt
create or replace function pg_temp.ex1_start(p_uid uuid, p_survey uuid) returns uuid language plpgsql as $$
declare
  v_r jsonb;
begin
  perform public.fn__act_as(p_uid);
  v_r := public.fn_start_turn(p_survey, '{}'::jsonb);
  if v_r ->> 'result' not in ('started', 'resumed') then
    raise exception 'T0: không bắt đầu được lượt: %', v_r;
  end if;
  return (v_r ->> 'turn_id')::uuid;
end;
$$;

-- Bắt đầu rồi báo đã gửi (filling → pending_review), trả id lượt
create or replace function pg_temp.ex1_submit(p_uid uuid, p_survey uuid) returns uuid language plpgsql as $$
declare
  v_t uuid := pg_temp.ex1_start(p_uid, p_survey);
begin
  perform public.fn__act_as(p_uid);
  perform public.fn_report_submitted(v_t);
  return v_t;
end;
$$;

-- Đổi kết quả fn_admin_export thành các object {tên cột: giá trị} để dễ kiểm
create or replace function pg_temp.ex1_objs(p jsonb) returns setof jsonb language sql as $$
  select (select jsonb_object_agg(c.name, r -> (c.n - 1)::integer)
          from jsonb_array_elements_text(p -> 'columns') with ordinality c(name, n))
  from jsonb_array_elements(p -> 'rows') r;
$$;

do $$
declare
  v_adm uuid := gen_random_uuid();   -- quản trị (cũng là thành viên nhóm)
  v_r1  uuid := gen_random_uuid();   -- người thật, đăng form thật
  v_r2  uuid := gen_random_uuid();   -- người thật, đăng form test, điền form thật
  v_r3  uuid := gen_random_uuid();   -- người thật, đăng form seed
  v_tm  uuid := gen_random_uuid();   -- thành viên nhóm
  v_tt  uuid := gen_random_uuid();   -- tài khoản test
  v_sr  uuid; v_st uuid; v_ss uuid;  -- form thật, form test, form seed
  v_t2  uuid;                        -- lượt của r2 trên form thật (bị từ chối rồi khiếu nại)
  v_kinds text[] := array['tong_hop', 'nguoi_dung', 'form', 'luot_dien', 'so_xu', 'khieu_nai', 'don_goi', 'gop_y', 'nhat_ky'];
  v_k   text;
  v_sc  text;
  v_x   jsonb;
  v_res jsonb := '{}'::jsonb;
  v_before jsonb;
  v_after  jsonb;
  v_a0  bigint;
  v_n   bigint;
  v_txt text;
  v_bad text[] ;
  u     uuid;
  i     integer := 0;
begin
  -- ==========================================================================
  -- T0. Migration đã chạy chưa
  -- ==========================================================================
  if to_regprocedure('public.fn_admin_export(text, text)') is null then
    raise exception 'T0: database chưa có fn_admin_export. Chạy TOÀN BỘ file supabase/migrations/20261210130000_ex1_admin_export.sql trước (tab mới, không bôi đen), rồi chạy file test này.';
  end if;

  -- Chuẩn bị tài khoản
  foreach u in array array[v_adm, v_r1, v_r2, v_r3, v_tm, v_tt] loop
    i := i + 1;
    insert into auth.users (id, email, aud, role)
    values (u, 'ex1-user-' || i || '@example.test', 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform public.fn__act_as(u);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  update public.profiles set is_admin = true, is_team_member = true where id = v_adm;
  update public.profiles set is_team_member = true where id = v_tm;
  update public.profiles set is_test = true where id = v_tt;

  -- Form thật (tiêu đề có email để kiểm che), form test (tiêu đề [TEST] tự gắn is_test), form seed
  v_sr := pg_temp.ex1_open(v_r1, 'EX1 form thật, hỏi qua abc@example.test', 3, v_adm);
  v_st := pg_temp.ex1_open(v_r2, '[TEST] EX1 form test', 2, v_adm);
  v_ss := pg_temp.ex1_open(v_r3, 'EX1 form seed', 2, v_adm);
  update public.surveys set is_seed = true where id = v_ss;
  assert (select is_test from public.surveys where id = v_st), 'T0: form [TEST] phải is_test';

  -- Lượt: người thật, thành viên nhóm, tài khoản test trên form thật; người thật trên form test và form seed
  v_t2 := pg_temp.ex1_submit(v_r2, v_sr);
  perform pg_temp.ex1_submit(v_tm, v_sr);
  perform pg_temp.ex1_start(v_tt, v_sr);
  perform pg_temp.ex1_submit(v_r1, v_st);
  perform pg_temp.ex1_submit(v_r1, v_ss);

  -- Người đăng từ chối lượt của r2, r2 khiếu nại (nội dung có email và SĐT; khiếu nại cũng tạo 1 dòng góp ý)
  perform public.fn__act_as(v_r1);
  perform public.fn_reject_turns(array[v_t2], 'code_not_found', null);
  perform public.fn__act_as(v_r2);
  v_x := public.fn_submit_appeal(v_t2, 'Em đã điền đủ, liên hệ abc@example.test hoặc 0912345678');
  assert v_x ->> 'result' = 'opened', format('T0: khiếu nại phải opened: %s', v_x);

  -- Góp ý của người thật (có email, SĐT) và của thành viên nhóm
  insert into public.feedback (user_id, kind, message, page)
  values (v_r1, 'general', 'Góp ý: gửi abc@example.test, gọi 0912345678', '/surveys'),
         (v_tm, 'general', 'Góp ý của thành viên nhóm', '/surveys');

  -- Quản trị cộng xu cho r1, lý do có email
  perform public.fn__act_as(v_adm);
  perform public.fn_admin_adjust(v_r1, 2, 'Bù lỗi kỹ thuật, báo qua abc@example.test', gen_random_uuid());

  -- Đơn Gói Tăng tốc: của người thật trên form thật, và trên form seed
  insert into public.boost_orders (survey_id, buyer_id, packs, points_per_turn, turns, unit_price_vnd, amount_vnd, status)
  values (v_sr, v_r1, 1, 1, 30, 1500, 45000, 'supply_check'),
         (v_ss, v_r3, 1, 1, 30, 1500, 45000, 'supply_check');

  -- ==========================================================================
  -- T1. Người không phải quản trị: FB015 (NOT_ADMIN, Batch B2 đổi từ PT015). Quyền: chỉ authenticated gọi được hàm chính.
  -- ==========================================================================
  perform public.fn__act_as(v_r1);
  begin
    perform public.fn_admin_export('form');
    raise exception 'T1: người không phải quản trị phải bị chặn';
  exception when sqlstate 'FB015' then null;
  end;
  assert has_function_privilege('authenticated', 'public.fn_admin_export(text, text)', 'execute')
     and not has_function_privilege('anon', 'public.fn_admin_export(text, text)', 'execute'),
    'T1: fn_admin_export chỉ cấp cho authenticated';
  assert not has_function_privilege('authenticated', 'public.fn__export_form(boolean, integer)', 'execute')
     and not has_function_privilege('authenticated', 'public.fn__export_clean(text)', 'execute'),
    'T1: hàm phụ không được cấp cho client';

  -- ==========================================================================
  -- T2. Loại hoặc phạm vi sai: FB004
  -- ==========================================================================
  perform public.fn__act_as(v_adm);
  begin
    perform public.fn_admin_export('khong_co');
    raise exception 'T2: loại lạ phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;
  begin
    perform public.fn_admin_export('form', 'xyz');
    raise exception 'T2: phạm vi lạ phải bị chặn';
  exception when sqlstate 'FB004' then null;
  end;

  -- ==========================================================================
  -- Gọi đủ 9 loại × 2 phạm vi. T8: mỗi lần thêm đúng 1 dòng audit_log admin_export đúng loại.
  -- T9: số dòng bảng nghiệp vụ không đổi.
  -- ==========================================================================
  v_before := jsonb_build_array((select count(*) from public.profiles), (select count(*) from public.surveys),
                                (select count(*) from public.turns), (select count(*) from public.point_transactions));
  foreach v_sc in array array['real', 'all'] loop
    foreach v_k in array v_kinds loop
      v_a0 := (select count(*) from public.audit_log where action = 'admin_export');
      v_x := public.fn_admin_export(v_k, v_sc);
      v_res := v_res || jsonb_build_object(v_k || ':' || v_sc, v_x);
      assert (select count(*) from public.audit_log where action = 'admin_export') = v_a0 + 1,
        format('T8: %s/%s phải ghi đúng 1 dòng audit_log', v_k, v_sc);
      assert (select a.details ->> 'kind' = v_k and a.actor_id = v_adm and a.entity = 'export'
              from public.audit_log a where a.action = 'admin_export' order by a.id desc limit 1),
        format('T8: dòng audit_log của %s/%s sai', v_k, v_sc);
      assert v_x ->> 'kind' = v_k and not (v_x ->> 'truncated')::boolean
         and v_x ->> 'generated_at' ~ '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$',
        format('T4: phần đầu kết quả %s/%s sai: kind=%s truncated=%s generated_at=%s',
               v_k, v_sc, v_x ->> 'kind', v_x ->> 'truncated', v_x ->> 'generated_at');

      -- T4. Mỗi dòng đủ số cột; không có cột nhạy cảm; không có địa chỉ email nào
      assert not exists (select 1 from jsonb_array_elements(v_x -> 'rows') r
                         where jsonb_array_length(r) <> jsonb_array_length(v_x -> 'columns')),
        format('T4: %s/%s có dòng lệch số cột', v_k, v_sc);
      assert not ((v_x -> 'columns') ?| array['email', 'form_url', 'prefill_url', 'bank_ref', 'transfer_code', 'refund_ref', 'code']),
        format('T4: %s/%s có cột nhạy cảm', v_k, v_sc);
      assert (v_x -> 'rows')::text !~ '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}',
        format('T4: %s/%s còn địa chỉ email', v_k, v_sc);
      -- Không lộ mã điền (turns.code) của các lượt test, kể cả trong góp ý do khiếu nại tạo ra
      assert not exists (select 1 from public.turns t
                         where t.filler_id in (v_r1, v_r2, v_tm, v_tt)
                           and position(t.code in (v_x -> 'rows')::text) > 0),
        format('T4: %s/%s còn mã điền của lượt', v_k, v_sc);
      assert (v_x -> 'rows')::text not like '%abc@%' and (v_x -> 'rows')::text not like '%0912345678%',
        format('T4: %s/%s còn email hoặc SĐT của dữ liệu test', v_k, v_sc);
    end loop;
  end loop;
  v_after := jsonb_build_array((select count(*) from public.profiles), (select count(*) from public.surveys),
                               (select count(*) from public.turns), (select count(*) from public.point_transactions));
  assert v_before = v_after, format('T9: hàm xuất làm đổi dữ liệu nghiệp vụ: %s → %s', v_before, v_after);
  assert (v_res -> 'tong_hop:all' ->> 'scope') = 'real' and (v_res -> 'nhat_ky:real' ->> 'scope') = 'all'
     and (v_res -> 'form:all' ->> 'scope') = 'all',
    'T4: tong_hop luôn phạm vi real, nhat_ky luôn all';

  -- ==========================================================================
  -- T3. Phạm vi real không có thành viên nhóm, tài khoản test, form test, form seed; phạm vi all có đủ, cờ đúng
  -- ==========================================================================
  foreach v_k in array array['nguoi_dung', 'form', 'luot_dien', 'so_xu', 'khieu_nai', 'don_goi', 'gop_y'] loop
    v_txt := (v_res -> (v_k || ':real') -> 'rows')::text;
    assert position('"' || public.fn__export_uid(v_tm) || '"' in v_txt) = 0
       and position('"' || public.fn__export_uid(v_tt) || '"' in v_txt) = 0,
      format('T3: %s/real còn dòng của thành viên nhóm hoặc tài khoản test', v_k);
  end loop;
  -- Sổ xu, góp ý lọc theo người; các loại còn lại lọc cả theo form
  foreach v_k in array array['form', 'luot_dien', 'khieu_nai', 'don_goi'] loop
    v_txt := (v_res -> (v_k || ':real') -> 'rows')::text;
    assert position('"' || public.fn__export_short(v_st, 'F') || '"' in v_txt) = 0
       and position('"' || public.fn__export_short(v_ss, 'F') || '"' in v_txt) = 0,
      format('T3: %s/real còn form test hoặc form seed', v_k);
  end loop;
  assert exists (select 1 from pg_temp.ex1_objs(v_res -> 'form:real') o
                 where o ->> 'ma_form' = public.fn__export_short(v_sr, 'F')),
    'T3: form/real phải có form thật';
  assert exists (select 1 from pg_temp.ex1_objs(v_res -> 'luot_dien:real') o
                 where o ->> 'ma_luot' = public.fn__export_short(v_t2, 'L')),
    'T3: luot_dien/real phải có lượt thật';

  assert (select (o ->> 'la_nhom')::boolean and o ->> 'ma_tv' = 'TV' || left(v_tm::text, 6)
          from pg_temp.ex1_objs(v_res -> 'nguoi_dung:all') o where o ->> 'ma_nguoi_dung' = public.fn__export_uid(v_tm)),
    'T3: nguoi_dung/all phải có thành viên nhóm, la_nhom TRUE, ma_tv đúng';
  assert (select (o ->> 'la_test')::boolean and not (o ->> 'la_nhom')::boolean and o ->> 'ma_tv' is null
          from pg_temp.ex1_objs(v_res -> 'nguoi_dung:all') o where o ->> 'ma_nguoi_dung' = public.fn__export_uid(v_tt)),
    'T3: nguoi_dung/all phải có tài khoản test, la_test TRUE';
  assert (select o ->> 'email_che' = 'ex1-***' from pg_temp.ex1_objs(v_res -> 'nguoi_dung:all') o
          where o ->> 'ma_nguoi_dung' = public.fn__export_uid(v_r1)),
    'T3: email_che phải là 4 ký tự đầu cộng ***';
  assert (select (o ->> 'la_test')::boolean and not (o ->> 'la_seed')::boolean
          from pg_temp.ex1_objs(v_res -> 'form:all') o where o ->> 'ma_form' = public.fn__export_short(v_st, 'F')),
    'T3: form/all phải có form test, la_test TRUE';
  assert (select (o ->> 'la_seed')::boolean and not (o ->> 'la_test')::boolean
          from pg_temp.ex1_objs(v_res -> 'form:all') o where o ->> 'ma_form' = public.fn__export_short(v_ss, 'F')),
    'T3: form/all phải có form seed, la_seed TRUE';
  assert (select not (o ->> 'la_test')::boolean and not (o ->> 'la_seed')::boolean and o ->> 'tieu_de' like '%***@***%'
          from pg_temp.ex1_objs(v_res -> 'form:all') o where o ->> 'ma_form' = public.fn__export_short(v_sr, 'F')),
    'T3: form thật cờ phải FALSE, email trong tiêu đề phải bị che';
  assert exists (select 1 from pg_temp.ex1_objs(v_res -> 'luot_dien:all') o
                 where o ->> 'ma_form' = public.fn__export_short(v_ss, 'F') and (o ->> 'la_seed_form')::boolean),
    'T3: luot_dien/all phải có lượt trên form seed, la_seed_form TRUE';
  assert exists (select 1 from pg_temp.ex1_objs(v_res -> 'luot_dien:all') o
                 where o ->> 'ma_nguoi_dien' = public.fn__export_uid(v_tm) and (o ->> 'la_nhom_dien')::boolean),
    'T3: luot_dien/all phải có lượt của thành viên nhóm, la_nhom_dien TRUE';
  assert exists (select 1 from pg_temp.ex1_objs(v_res -> 'don_goi:all') o
                 where o ->> 'ma_form' = public.fn__export_short(v_ss, 'F')),
    'T3: don_goi/all phải có đơn trên form seed';
  assert exists (select 1 from pg_temp.ex1_objs(v_res -> 'don_goi:real') o
                 where o ->> 'ma_form' = public.fn__export_short(v_sr, 'F') and (o ->> 'so_luot')::integer = 30),
    'T3: don_goi/real phải có đơn trên form thật';
  assert exists (select 1 from pg_temp.ex1_objs(v_res -> 'gop_y:all') o
                 where o ->> 'ma_nguoi_dung' = public.fn__export_uid(v_tm) and (o ->> 'la_nhom')::boolean),
    'T3: gop_y/all phải có góp ý của thành viên nhóm';

  -- ==========================================================================
  -- T5. Email và SĐT trong chữ người dùng gõ được che
  -- ==========================================================================
  assert exists (select 1 from pg_temp.ex1_objs(v_res -> 'gop_y:real') o
                 where o ->> 'ma_nguoi_dung' = public.fn__export_uid(v_r1)
                   and o ->> 'noi_dung' like '%***@***%' and o ->> 'noi_dung' like '%***SĐT***%'),
    'T5: nội dung góp ý phải che email và SĐT';
  assert exists (select 1 from pg_temp.ex1_objs(v_res -> 'so_xu:real') o
                 where o ->> 'ma_nguoi_dung' = public.fn__export_uid(v_r1) and o ->> 'loai' = 'admin_adjust'
                   and o ->> 'ly_do' like '%***@***%' and o ->> 'ma_nguoi_thuc_hien' = public.fn__export_uid(v_adm)),
    'T5: lý do sổ xu phải che email';
  assert exists (select 1 from pg_temp.ex1_objs(v_res -> 'khieu_nai:real') o
                 where o ->> 'ma_luot' = public.fn__export_short(v_t2, 'L') and o ->> 'trang_thai' = 'open'
                   and o ->> 'noi_dung' like '%***@***%' and o ->> 'noi_dung' like '%***SĐT***%'
                   and o ->> 'ly_do_tu_choi_goc' = 'code_not_found'),
    'T5: nội dung khiếu nại phải che email và SĐT';
  assert public.fn__export_clean('a.b-c@sub.example.test, +84 912 345 678, 090-123-4567') = '***@***, ***SĐT***, ***SĐT***',
    format('T5: fn__export_clean sai: %s', public.fn__export_clean('a.b-c@sub.example.test, +84 912 345 678, 090-123-4567'));

  -- ==========================================================================
  -- T6. tong_hop
  -- ==========================================================================
  v_x := v_res -> 'tong_hop:real';
  assert (select count(*) from pg_temp.ex1_objs(v_x) o where o ->> 'nhom' = 'KPI') = 14, 'T6: phải có 14 dòng KPI';
  assert (select count(*) from pg_temp.ex1_objs(v_x) o where o ->> 'nhom' = 'Số liệu nền') = 36, 'T6: phải có 36 số liệu nền';
  assert (select array_agg(o ->> 'ma') from pg_temp.ex1_objs(v_x) o where o ->> 'nhom' = 'KPI')
       = array['AC1', 'AC2', 'H5', 'H6', 'H8', 'H9', 'H10', 'V1', 'V2', 'V3', 'V4', 'V5', 'PF', 'XU'],
    'T6: thứ tự KPI sai';
  -- AC1 bằng số đếm độc lập: người ngoài nhóm, không test, đã bắt đầu lượt trên form thật hoặc đã gửi form thật đi duyệt
  v_n := (select count(*) from (
            select t.filler_id from public.turns t
            join public.surveys s on s.id = t.survey_id
            join public.profiles pf on pf.id = t.filler_id
            join public.profiles pp on pp.id = s.poster_id
            where not pf.is_team_member and not pf.is_test and not pp.is_team_member and not pp.is_test
              and not s.is_test and not s.is_seed
            union
            select s.poster_id from public.surveys s
            join public.profiles pp on pp.id = s.poster_id
            where s.submitted_at is not null and not s.is_test and not s.is_seed
              and not pp.is_team_member and not pp.is_test) a);
  assert (select (o ->> 'gia_tri')::bigint from pg_temp.ex1_objs(v_x) o where o ->> 'ma' = 'AC1') = v_n,
    format('T6: AC1 phải bằng %s', v_n);
  assert (select (o ->> 'gia_tri')::bigint from pg_temp.ex1_objs(v_x) o where o ->> 'ma' = 'c04_nguoi_hoat_dong') = v_n,
    'T6: c04 phải bằng AC1';
  -- XU bằng số tài khoản lệch sổ xu, đếm độc lập (dữ liệu đúng thì là 0)
  v_n := (select count(*) from (
            select u.user_id
            from (select user_id from public.wallets union select user_id from public.point_batches
                  union select user_id from public.point_transactions) u
            where coalesce((select sum(t.amount) from public.point_transactions t where t.user_id = u.user_id), 0)
                <> coalesce((select sum(b.remaining) from public.point_batches b where b.user_id = u.user_id), 0)) a);
  assert (select (o ->> 'gia_tri')::bigint from pg_temp.ex1_objs(v_x) o where o ->> 'ma' = 'XU') = v_n,
    format('T6: XU phải bằng %s', v_n);
  assert (select o ->> 'dat' = case when v_n = 0 then 'dat' else 'chua_dat' end
          from pg_temp.ex1_objs(v_x) o where o ->> 'ma' = 'XU'), 'T6: dat của XU sai';
  -- V2, V5 nhập tay; H6 tham chiếu
  assert (select bool_and(o ->> 'dat' = 'nhap_tay' and o -> 'gia_tri' = 'null'::jsonb)
          from pg_temp.ex1_objs(v_x) o where o ->> 'ma' in ('V2', 'V5')), 'T6: V2, V5 phải nhap_tay, gia_tri trống';
  assert (select o ->> 'dat' = 'tham_chieu' from pg_temp.ex1_objs(v_x) o where o ->> 'ma' = 'H6'), 'T6: H6 phải tham_chieu';
  -- Quy tắc dat cho mọi KPI còn lại (H5 mẫu số 0 thì khong_co_so, …)
  select array_agg(o ->> 'ma') into v_bad
  from pg_temp.ex1_objs(v_x) o
  where o ->> 'nhom' = 'KPI' and o ->> 'ma' not in ('H6', 'V2', 'V5')
    and o ->> 'dat' is distinct from (
      case when o ->> 'mau_so' is not null and (o ->> 'mau_so')::numeric <= 0 then 'khong_co_so'
           when o ->> 'mau_toi_thieu' is not null and (o ->> 'mau_so')::numeric < (o ->> 'mau_toi_thieu')::numeric then 'chua_du_mau'
           when o ->> 'gia_tri' is null then 'khong_co_so'
           when o ->> 'chieu' = '>=' then case when (o ->> 'gia_tri')::numeric >= (o ->> 'nguong')::numeric then 'dat' else 'chua_dat' end
           else case when (o ->> 'gia_tri')::numeric <= (o ->> 'nguong')::numeric then 'dat' else 'chua_dat' end
      end);
  assert v_bad is null, format('T6: dat sai ở %s', v_bad);
  assert (select (o ->> 'mau_so')::numeric > 0 or o ->> 'dat' = 'khong_co_so'
          from pg_temp.ex1_objs(v_x) o where o ->> 'ma' = 'H5'), 'T6: H5 mẫu số 0 phải khong_co_so';
  assert (select o ->> 'gia_tri' is null or (o ->> 'gia_tri')::numeric
                 = round(100.0 * (o ->> 'tu_so')::numeric / (o ->> 'mau_so')::numeric, 1)
          from pg_temp.ex1_objs(v_x) o where o ->> 'ma' = 'H10'), 'T6: H10 phải là tử số / mẫu số (%)';
  -- Khối Theo ngày: từ 06/12 tới hôm nay, mỗi ngày 5 dòng
  assert (select count(*) from pg_temp.ex1_objs(v_x) o where o ->> 'nhom' = 'Theo ngày')
       = 5 * ((now() at time zone 'Asia/Ho_Chi_Minh')::date - date '2026-12-06' + 1),
    'T6: khối Theo ngày phải có 5 dòng mỗi ngày từ 06/12';
  assert (select count(*) from pg_temp.ex1_objs(v_x) o where o ->> 'nhom' like 'Chẩn đoán%') = 4, 'T6: phải có S1 tới S4';
  assert (select count(*) from pg_temp.ex1_objs(v_x) o where o ->> 'nhom' = 'Có qua có lại') = 7,
    'T6: phải có 7 dòng Có qua có lại';

  -- ==========================================================================
  -- T7. nguoi_dung: số dư bằng tổng sổ, không lệch sổ (dữ liệu test)
  -- ==========================================================================
  assert (select (o ->> 'so_du_xu')::bigint from pg_temp.ex1_objs(v_res -> 'nguoi_dung:real') o
          where o ->> 'ma_nguoi_dung' = public.fn__export_uid(v_r1))
       = (select sum(amount) from public.point_transactions where user_id = v_r1),
    'T7: so_du_xu của r1 phải bằng tổng sổ';
  assert (select (o ->> 'xu_admin_dieu_chinh')::integer = 2 and (o ->> 'xu_giu_cho_form')::integer < 0
                 and (o ->> 'so_form_da_mo')::integer = 1 and (o ->> 'so_luot_bat_dau')::integer = 0
          from pg_temp.ex1_objs(v_res -> 'nguoi_dung:real') o where o ->> 'ma_nguoi_dung' = public.fn__export_uid(v_r1)),
    'T7: cột xu, form, lượt của r1 sai (lượt trên form test, seed không tính ở phạm vi real)';
  assert (select bool_and((o ->> 'lech_so_xu')::integer = 0) from pg_temp.ex1_objs(v_res -> 'nguoi_dung:all') o
          where o ->> 'ma_nguoi_dung' in (public.fn__export_uid(v_adm), public.fn__export_uid(v_r1), public.fn__export_uid(v_r2),
                                         public.fn__export_uid(v_r3), public.fn__export_uid(v_tm), public.fn__export_uid(v_tt))),
    'T7: tài khoản test không được lệch sổ xu';
  -- Sổ xu: số dư lũy kế dòng cuối của r1 bằng số dư
  assert (select (o ->> 'so_du_luy_ke')::bigint from pg_temp.ex1_objs(v_res -> 'so_xu:all') o
          where o ->> 'ma_nguoi_dung' = public.fn__export_uid(v_r1) order by (o ->> 'id')::bigint desc limit 1)
       = (select sum(amount) from public.point_transactions where user_id = v_r1),
    'T7: so_du_luy_ke dòng cuối phải bằng số dư';
end;
$$;

rollback;
