-- Kiểm thử Batch EX2 "Chỉ số gia hạn form và đăng lại form" trong dữ liệu xuất quản trị.
-- Chạy sau khi đã chạy migration 20261213160000_ex2_extension_repost_metrics.sql.
-- Đạt: "Success. No rows returned". Không đạt: SQL Editor báo lỗi kèm mã X0 đến X10.
-- Tự bọc begin/rollback: tài khoản, form, lượt, dòng gia hạn, nhật ký test không được lưu lại.
-- Test chạy trên database có dữ liệu pilot thật: số trong tong_hop so bằng CHÊNH LỆCH trước và sau khi tạo dữ liệu test,
-- không giả định database trống. Email test đều ở miền example.test.
begin;

-- Mở form: tạo ở Chờ duyệt rồi để quản trị duyệt (giữ xu vào quỹ, mở form). Trả id form.
create or replace function pg_temp.ex2_open(p_poster uuid, p_title text, p_url text, p_turns integer, p_admin uuid)
returns uuid language plpgsql as $$
declare
  v_id uuid;
  v_r  jsonb;
begin
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline,
                              ack_72h_rule, submitted_at)
  values (p_poster, 'pending_review', p_title, p_url, 4, p_turns, least(now() + interval '2 days', public.fn__max_deadline()),
          true, now())
  returning id into v_id;
  perform public.fn__act_as(p_admin);
  v_r := public.fn_admin_review_survey(v_id, 'approve', 4, null, array[true, true, true, true, true, true]);
  if v_r ->> 'result' <> 'open' then
    raise exception 'X0: không mở được form %: %', p_title, v_r;
  end if;
  return v_id;
end;
$$;

-- Form chưa mở, chèn thẳng (Nháp, Trả về, Chờ duyệt). Trả id form.
create or replace function pg_temp.ex2_form(p_poster uuid, p_title text, p_url text, p_status public.survey_status,
                                            p_submitted timestamptz)
returns uuid language sql as $$
  insert into public.surveys (poster_id, status, title, form_url, declared_minutes, turns_needed, deadline,
                              ack_72h_rule, submitted_at)
  values (p_poster, p_status, p_title, p_url, 4, 2, least(now() + interval '2 days', public.fn__max_deadline()),
          true, p_submitted)
  returning id;
$$;

-- Bắt đầu rồi báo đã gửi (filling → pending_review), trả id lượt
create or replace function pg_temp.ex2_submit(p_uid uuid, p_survey uuid) returns uuid language plpgsql as $$
declare
  v_r jsonb;
  v_t uuid;
begin
  perform public.fn__act_as(p_uid);
  v_r := public.fn_start_turn(p_survey, '{}'::jsonb);
  if v_r ->> 'result' not in ('started', 'resumed') then
    raise exception 'X0: không bắt đầu được lượt: %', v_r;
  end if;
  v_t := (v_r ->> 'turn_id')::uuid;
  perform public.fn_report_submitted(v_t);
  return v_t;
end;
$$;

-- Một dòng survey_extensions (hàm xuất chỉ đọc bảng này, nên chèn thẳng đủ để kiểm cách đếm)
create or replace function pg_temp.ex2_ext(p_survey uuid, p_kind text, p_status text, p_add integer,
                                           p_before public.survey_status, p_created timestamptz, p_reviewed timestamptz)
returns void language sql as $$
  insert into public.survey_extensions (id, survey_id, poster_id, kind, status, add_turns, before_status,
                                        new_turns_needed, points_per_turn, held, created_at, reviewed_at)
  select gen_random_uuid(), s.id, s.poster_id, p_kind, p_status, p_add, p_before, s.turns_needed + p_add, 1,
         case when p_status in ('applied', 'approved') then p_add else 0 end, p_created, p_reviewed
  from public.surveys s where s.id = p_survey;
$$;

-- Đổi kết quả fn_admin_export thành các object {tên cột: giá trị} để dễ kiểm
create or replace function pg_temp.ex2_objs(p jsonb) returns setof jsonb language sql as $$
  select (select jsonb_object_agg(c.name, r -> (c.n - 1)::integer)
          from jsonb_array_elements_text(p -> 'columns') with ordinality c(name, n))
  from jsonb_array_elements(p -> 'rows') r;
$$;

-- Một dòng của file theo mã (ma_form hoặc ma_nguoi_dung)
create or replace function pg_temp.ex2_row(p jsonb, p_col text, p_val text) returns jsonb language sql as $$
  select o from pg_temp.ex2_objs(p) o where o ->> p_col = p_val;
$$;

-- tử số, mẫu số của 8 dòng EXT và tổng 2 số đếm theo ngày
create or replace function pg_temp.ex2_snap(p jsonb) returns jsonb language sql as $$
  select jsonb_build_object(
    'kpi', (select jsonb_object_agg(o ->> 'ma', jsonb_build_object('tu', o -> 'tu_so', 'mau', o -> 'mau_so'))
            from pg_temp.ex2_objs(p) o where o ->> 'nhom' = 'Gia hạn và đăng lại'),
    'gh', (select coalesce(sum((o ->> 'gia_tri')::numeric), 0) from pg_temp.ex2_objs(p) o
           where o ->> 'nhom' = 'Theo ngày (gia hạn)' and o ->> 'ma' = 'gia_han_trong_ngay'),
    'rut', (select coalesce(sum((o ->> 'gia_tri')::numeric), 0) from pg_temp.ex2_objs(p) o
            where o ->> 'nhom' = 'Theo ngày (gia hạn)' and o ->> 'ma' = 'rut_form_trong_ngay'));
$$;

do $$
declare
  v_adm  uuid := gen_random_uuid();   -- quản trị (cũng là thành viên nhóm)
  v_r1   uuid := gen_random_uuid();   -- người thật: form A (gia hạn 2 lần), form B cùng link đã bỏ, form test cùng link
  v_r2   uuid := gen_random_uuid();   -- người thật: điền form A, form W rút về Nháp, chưa từng gia hạn
  v_r3   uuid := gen_random_uuid();   -- người thật: form D (yêu cầu kèm sửa được duyệt), form C cùng link với A, form seed
  v_r4   uuid := gen_random_uuid();   -- người thật: chỉ điền form A
  v_tm   uuid := gen_random_uuid();   -- thành viên nhóm: form có gia hạn
  v_url  text := 'https://forms.office.com/r/EX2' || replace(gen_random_uuid()::text, '-', '');
  v_a    uuid; v_b uuid; v_c uuid; v_d uuid; v_w uuid; v_t uuid; v_s uuid; v_m uuid;
  v_ta   uuid; v_tb uuid;              -- lượt của r2, r4 trên form A
  v_d_rv timestamptz := now() - interval '1 hour';   -- lúc duyệt yêu cầu kèm sửa của D
  v_x0   jsonb; v_x1 jsonb;            -- tong_hop trước và sau
  v_k0   jsonb; v_k1 jsonb;
  v_fr   jsonb; v_fa jsonb; v_ur jsonb; v_ua jsonb;   -- form, nguoi_dung theo phạm vi real, all
  v_o    jsonb;
  v_z    jsonb;
  v_old  jsonb; v_new jsonb;
  v_cols text[];
  v_n    integer;
  u      uuid;
  i      integer := 0;
begin
  -- ==========================================================================
  -- X0. Migration đã chạy chưa
  -- ==========================================================================
  if to_regprocedure('public.fn__export_gia_han_kpi(jsonb)') is null then
    raise exception 'X0: database chưa có hàm của EX2. Chạy TOÀN BỘ file supabase/migrations/20261213160000_ex2_extension_repost_metrics.sql trước (tab mới, không bôi đen), rồi chạy file test này.';
  end if;

  foreach u in array array[v_adm, v_r1, v_r2, v_r3, v_r4, v_tm] loop
    i := i + 1;
    insert into auth.users (id, email, aud, role)
    values (u, 'ex2-user-' || i || '@example.test', 'authenticated', 'authenticated');
    update public.profiles set school = 'UEH', year_of_study = 3, major_group = 'CNTT' where id = u;
    perform public.fn__act_as(u);
    perform public.fn_accept_terms(true, true, true);
    perform public.fn_complete_onboarding();
  end loop;
  update public.profiles set is_admin = true, is_team_member = true where id = v_adm;
  update public.profiles set is_team_member = true where id = v_tm;

  -- Số liệu tổng TRƯỚC khi có dữ liệu test
  perform public.fn__act_as(v_adm);
  v_x0 := public.fn_admin_export('tong_hop');
  v_k0 := pg_temp.ex2_snap(v_x0);

  -- ==========================================================================
  -- Dữ liệu test
  -- ==========================================================================
  -- A (r1): mở, gia hạn khi đang mở (3 giờ trước, +2 lượt) và khi đã đóng (2 giờ trước, +3 lượt),
  -- 1 yêu cầu kèm sửa đang chờ (+4 lượt, chưa có hiệu lực)
  v_a := pg_temp.ex2_open(v_r1, 'EX2 form A', v_url, 3, v_adm);
  perform pg_temp.ex2_ext(v_a, 'quick', 'applied', 2, 'open', now() - interval '3 hours', null);
  perform pg_temp.ex2_ext(v_a, 'quick', 'applied', 3, 'closed', now() - interval '2 hours', null);
  perform pg_temp.ex2_ext(v_a, 'review', 'pending', 4, 'closed', now() - interval '30 minutes', null);
  -- 2 lượt được chấp nhận trên A: lượt của r4 quyết định TRƯỚC lần gia hạn đầu, lượt của r2 quyết định sau (now())
  v_ta := pg_temp.ex2_submit(v_r2, v_a);
  v_tb := pg_temp.ex2_submit(v_r4, v_a);
  perform public.fn__act_as(v_r1);
  perform public.fn_accept_turns(array[v_ta, v_tb]);
  update public.turns set decided_at = now() - interval '4 hours' where id = v_tb;
  assert (select count(*) from public.turns where id in (v_ta, v_tb) and status = 'accepted') = 2,
    'X0: 2 lượt trên form A phải được chấp nhận';

  -- B (r1): cùng link với A, đã bỏ. T (r1): form test cùng link với A, có 1 lần gia hạn
  v_b := pg_temp.ex2_form(v_r1, 'EX2 form B', v_url, 'draft', null);
  update public.surveys set discarded_at = now() where id = v_b;
  v_t := pg_temp.ex2_form(v_r1, '[TEST] EX2 form test', v_url, 'draft', null);
  assert (select is_test from public.surveys where id = v_t), 'X0: form [TEST] phải is_test';
  perform pg_temp.ex2_ext(v_t, 'quick', 'applied', 1, 'closed', now() - interval '1 hour', null);

  -- D (r3): mở; yêu cầu kèm sửa gửi 5 giờ trước, duyệt 1 giờ trước (+6 lượt); 1 yêu cầu khác bị trả về
  v_d := pg_temp.ex2_open(v_r3, 'EX2 form D', 'https://forms.office.com/r/EX2D' || replace(gen_random_uuid()::text, '-', ''),
                          2, v_adm);
  perform pg_temp.ex2_ext(v_d, 'review', 'approved', 6, 'closed', now() - interval '5 hours', v_d_rv);
  perform pg_temp.ex2_ext(v_d, 'review', 'returned', 1, 'closed', now() - interval '6 hours', now() - interval '5 hours 30 minutes');
  -- C (r3): CÙNG link với A nhưng của người khác, đã gửi duyệt rồi bị trả về
  v_c := pg_temp.ex2_form(v_r3, 'EX2 form C', v_url, 'pending_review', now() - interval '1 day');
  update public.surveys set status = 'returned', review_note = 'EX2 trả về', reviewed_at = now() where id = v_c;
  -- S (r3): form seed có gia hạn
  v_s := pg_temp.ex2_form(v_r3, 'EX2 form seed', 'https://forms.office.com/r/EX2S' || replace(gen_random_uuid()::text, '-', ''),
                          'draft', null);
  update public.surveys set is_seed = true where id = v_s;
  perform pg_temp.ex2_ext(v_s, 'quick', 'applied', 1, 'open', now() - interval '1 hour', null);
  -- M (thành viên nhóm): form có gia hạn
  v_m := pg_temp.ex2_form(v_tm, 'EX2 form nhóm', 'https://forms.office.com/r/EX2M' || replace(gen_random_uuid()::text, '-', ''),
                          'draft', null);
  perform pg_temp.ex2_ext(v_m, 'quick', 'applied', 1, 'closed', now() - interval '1 hour', null);
  -- W (r2): gửi duyệt rồi người đăng rút về Nháp (đường thật, fn_withdraw_survey ghi audit_log survey_withdraw)
  v_w := pg_temp.ex2_form(v_r2, 'EX2 form W', 'https://forms.office.com/r/EX2W' || replace(gen_random_uuid()::text, '-', ''),
                          'pending_review', now());
  perform public.fn__act_as(v_r2);
  perform public.fn_withdraw_survey(v_w);
  assert (select status from public.surveys where id = v_w) = 'draft', 'X0: form W phải về Nháp';

  -- Xuất sau khi có dữ liệu test
  perform public.fn__act_as(v_adm);
  v_x1 := public.fn_admin_export('tong_hop');
  v_k1 := pg_temp.ex2_snap(v_x1);
  v_fr := public.fn_admin_export('form', 'real');
  v_fa := public.fn_admin_export('form', 'all');
  v_ur := public.fn_admin_export('nguoi_dung', 'real');
  v_ua := public.fn_admin_export('nguoi_dung', 'all');

  -- ==========================================================================
  -- X1. Cột: 41 cột form và 31 cột người dùng của EX1 giữ nguyên thứ tự, cột EX2 ở cuối đúng thứ tự
  -- ==========================================================================
  select array_agg(c order by n) into v_cols from jsonb_array_elements_text(v_fr -> 'columns') with ordinality x(c, n);
  assert v_cols = array['ma_form', 'share_slug', 'tieu_de', 'trang_thai', 'cach_dien', 'ma_nguoi_dang', 'la_nhom_dang',
      'la_test', 'la_seed', 'da_bo', 'phut_khai', 'phut_duyet', 'xu_moi_luot', 'muc_tieu_luot', 'han_chot',
      'gui_duyet_luc', 'duyet_luc', 'mo_luc', 'dong_luc', 'ly_do_tam_dung', 'ly_do_dong', 'muc_tieu_truong',
      'muc_tieu_nam', 'muc_tieu_nganh', 'so_cau_sang_loc', 'co_cau_kiem_tra', 'luot_bat_dau', 'luot_da_gui',
      'luot_cho_doi_soat', 'luot_da_duyet', 'luot_bi_tu_choi', 'luot_khieu_nai', 'luot_het_gio_giu', 'luot_goi',
      'ty_le_duyet', 'phut_gui_toi_duyet', 'gio_mo_toi_luot_dau', 'gio_mo_toi_du_10', 'dat_10_trong_72h',
      'suat_free_con', 'suat_goi_con',
      'so_lan_gia_han', 'so_lan_gia_han_dong', 'luot_them_gia_han', 'gia_han_dau_luc', 'so_yeu_cau_gia_han_sua',
      'luot_duyet_sau_gia_han', 'so_lan_rut_ve_nhap', 'so_form_cung_ma'],
    format('X1: cột file form sai: %s', v_cols);
  select array_agg(c order by n) into v_cols from jsonb_array_elements_text(v_ur -> 'columns') with ordinality x(c, n);
  assert v_cols = array['ma_nguoi_dung', 'ma_tv', 'email_che', 'la_nhom', 'la_test', 'la_admin', 'bi_han_che',
      'truong', 'nam_hoc', 'nhom_nganh', 'gioi_tinh', 'do_tuoi', 'viec_lam', 'muc_dich', 'nhan_loi_moi', 'dang_ky_luc',
      'hoan_tat_ho_so_luc', 'so_form_da_gui_duyet', 'so_form_da_mo', 'so_luot_bat_dau', 'so_luot_da_gui',
      'so_luot_chap_nhan', 'so_luot_bi_tu_choi', 'so_luot_khieu_nai', 'so_du_xu', 'xu_kiem_duoc', 'xu_giu_cho_form',
      'xu_mua', 'xu_admin_dieu_chinh', 'xu_het_han', 'lech_so_xu',
      'so_form_da_gia_han', 'so_lan_gia_han', 'so_lan_dang_lai_cung_ma'],
    format('X1: cột file nguoi_dung sai: %s', v_cols);
  assert not exists (select 1 from jsonb_array_elements(v_fa -> 'rows') r where jsonb_array_length(r) <> 49)
     and not exists (select 1 from jsonb_array_elements(v_ua -> 'rows') r where jsonb_array_length(r) <> 34),
    'X1: có dòng lệch số cột';

  -- ==========================================================================
  -- X2. Form A: 2 lần gia hạn (1 khi mở, 1 khi đã đóng), tổng lượt thêm, lúc gia hạn đầu, lượt sau gia hạn
  -- X3. Yêu cầu kèm sửa đang chờ: không tính vào so_lan_gia_han, có trong so_yeu_cau_gia_han_sua
  -- ==========================================================================
  v_o := pg_temp.ex2_row(v_fr, 'ma_form', public.fn__export_short(v_a, 'F'));
  assert v_o is not null, 'X2: form/real phải có form A';
  assert (v_o ->> 'so_lan_gia_han')::int = 2 and (v_o ->> 'so_lan_gia_han_dong')::int = 1
     and (v_o ->> 'luot_them_gia_han')::int = 5,
    format('X2: form A phải 2 lần gia hạn, 1 lần khi đã đóng, 5 lượt thêm: %s', v_o);
  assert v_o ->> 'gia_han_dau_luc' = public.fn__export_vn(now() - interval '3 hours'),
    format('X2: gia_han_dau_luc của A phải là lần gia hạn đầu: %s', v_o ->> 'gia_han_dau_luc');
  assert (v_o ->> 'luot_duyet_sau_gia_han')::int = 1,
    format('X2: A chỉ có 1 lượt được chấp nhận sau lần gia hạn đầu: %s', v_o ->> 'luot_duyet_sau_gia_han');
  assert (v_o ->> 'so_yeu_cau_gia_han_sua')::int = 1,
    format('X3: yêu cầu kèm sửa đang chờ phải có trong so_yeu_cau_gia_han_sua: %s', v_o);
  assert (v_o ->> 'so_lan_rut_ve_nhap')::int = 0, 'X2: A chưa rút về Nháp lần nào';

  -- D: yêu cầu kèm sửa được duyệt có hiệu lực lúc duyệt; yêu cầu bị trả về chỉ đếm ở so_yeu_cau_gia_han_sua
  v_o := pg_temp.ex2_row(v_fr, 'ma_form', public.fn__export_short(v_d, 'F'));
  assert (v_o ->> 'so_lan_gia_han')::int = 1 and (v_o ->> 'so_lan_gia_han_dong')::int = 1
     and (v_o ->> 'luot_them_gia_han')::int = 6 and (v_o ->> 'so_yeu_cau_gia_han_sua')::int = 2
     and v_o ->> 'gia_han_dau_luc' = public.fn__export_vn(v_d_rv)
     and (v_o ->> 'luot_duyet_sau_gia_han')::int = 0,
    format('X3: form D sai (1 lần có hiệu lực lúc duyệt, 6 lượt thêm, 2 yêu cầu kèm sửa): %s', v_o);

  -- ==========================================================================
  -- X4. Đăng lại: A và B (cùng người, cùng link, B đã bỏ) mỗi form so_form_cung_ma = 2; r1 đăng lại 1 lần.
  --     C cùng link nhưng của r3: không phải đăng lại (so_form_cung_ma = 1, r3 đăng lại 0 lần)
  -- ==========================================================================
  assert (pg_temp.ex2_row(v_fr, 'ma_form', public.fn__export_short(v_a, 'F')) ->> 'so_form_cung_ma')::int = 2
     and (pg_temp.ex2_row(v_fr, 'ma_form', public.fn__export_short(v_b, 'F')) ->> 'so_form_cung_ma')::int = 2,
    'X4: A và B cùng người cùng link phải so_form_cung_ma = 2';
  assert (pg_temp.ex2_row(v_fr, 'ma_form', public.fn__export_short(v_b, 'F')) ->> 'da_bo')::boolean,
    'X4: B phải là form đã bỏ';
  assert (pg_temp.ex2_row(v_fr, 'ma_form', public.fn__export_short(v_c, 'F')) ->> 'so_form_cung_ma')::int = 1,
    'X4: C cùng link nhưng khác người đăng phải so_form_cung_ma = 1';
  v_o := pg_temp.ex2_row(v_ur, 'ma_nguoi_dung', public.fn__export_uid(v_r1));
  assert (v_o ->> 'so_lan_dang_lai_cung_ma')::int = 1 and (v_o ->> 'so_form_da_gia_han')::int = 1
     and (v_o ->> 'so_lan_gia_han')::int = 2,
    format('X4: r1 (real) phải đăng lại 1 lần, 1 form đã gia hạn, 2 lần gia hạn: %s', v_o);
  v_o := pg_temp.ex2_row(v_ur, 'ma_nguoi_dung', public.fn__export_uid(v_r3));
  assert (v_o ->> 'so_lan_dang_lai_cung_ma')::int = 0 and (v_o ->> 'so_form_da_gia_han')::int = 1
     and (v_o ->> 'so_lan_gia_han')::int = 1,
    format('X4: r3 (real) không đăng lại, 1 form đã gia hạn, 1 lần: %s', v_o);

  -- ==========================================================================
  -- X5. Phạm vi: form test, seed, của nhóm không có ở real, có ở all; số gia hạn và đăng lại theo phạm vi
  -- ==========================================================================
  assert pg_temp.ex2_row(v_fr, 'ma_form', public.fn__export_short(v_t, 'F')) is null
     and pg_temp.ex2_row(v_fr, 'ma_form', public.fn__export_short(v_s, 'F')) is null
     and pg_temp.ex2_row(v_fr, 'ma_form', public.fn__export_short(v_m, 'F')) is null
     and pg_temp.ex2_row(v_ur, 'ma_nguoi_dung', public.fn__export_uid(v_tm)) is null,
    'X5: form/real và nguoi_dung/real không được có form test, seed, nhóm, người nhóm';
  assert (pg_temp.ex2_row(v_fa, 'ma_form', public.fn__export_short(v_t, 'F')) ->> 'so_lan_gia_han')::int = 1
     and (pg_temp.ex2_row(v_fa, 'ma_form', public.fn__export_short(v_s, 'F')) ->> 'so_lan_gia_han')::int = 1
     and (pg_temp.ex2_row(v_fa, 'ma_form', public.fn__export_short(v_m, 'F')) ->> 'so_lan_gia_han')::int = 1,
    'X5: form/all phải có form test, seed, nhóm kèm số gia hạn';
  assert (pg_temp.ex2_row(v_fa, 'ma_form', public.fn__export_short(v_a, 'F')) ->> 'so_form_cung_ma')::int = 3,
    'X5: form/all tính cả form test cùng link: A phải so_form_cung_ma = 3';
  v_o := pg_temp.ex2_row(v_ua, 'ma_nguoi_dung', public.fn__export_uid(v_r1));
  assert (v_o ->> 'so_form_da_gia_han')::int = 2 and (v_o ->> 'so_lan_gia_han')::int = 3
     and (v_o ->> 'so_lan_dang_lai_cung_ma')::int = 2,
    format('X5: r1 (all) phải 2 form đã gia hạn, 3 lần, đăng lại 2 lần: %s', v_o);
  v_o := pg_temp.ex2_row(v_ua, 'ma_nguoi_dung', public.fn__export_uid(v_tm));
  assert (v_o ->> 'so_form_da_gia_han')::int = 1 and (v_o ->> 'so_lan_gia_han')::int = 1,
    format('X5: thành viên nhóm (all) phải có 1 lần gia hạn: %s', v_o);

  -- ==========================================================================
  -- X6. Chưa từng gia hạn: cột đếm là 0 (không trống); cột thời điểm và lượt sau gia hạn trống. Rút về Nháp: 1
  -- ==========================================================================
  foreach u in array array[v_r2, v_r4] loop
    v_o := pg_temp.ex2_row(v_ur, 'ma_nguoi_dung', public.fn__export_uid(u));
    assert v_o -> 'so_form_da_gia_han' = '0'::jsonb and v_o -> 'so_lan_gia_han' = '0'::jsonb
       and v_o -> 'so_lan_dang_lai_cung_ma' = '0'::jsonb,
      format('X6: người chưa gia hạn phải có 0 (không trống): %s', v_o);
  end loop;
  v_o := pg_temp.ex2_row(v_fr, 'ma_form', public.fn__export_short(v_w, 'F'));
  assert v_o -> 'so_lan_gia_han' = '0'::jsonb and v_o -> 'so_lan_gia_han_dong' = '0'::jsonb
     and v_o -> 'luot_them_gia_han' = '0'::jsonb and v_o -> 'so_yeu_cau_gia_han_sua' = '0'::jsonb
     and v_o -> 'gia_han_dau_luc' = 'null'::jsonb and v_o -> 'luot_duyet_sau_gia_han' = 'null'::jsonb
     and v_o -> 'so_lan_rut_ve_nhap' = '1'::jsonb and v_o -> 'so_form_cung_ma' = '1'::jsonb,
    format('X6: form W sai (0 lần gia hạn, thời điểm trống, rút về Nháp 1 lần): %s', v_o);

  -- ==========================================================================
  -- X7. tong_hop: các khối của EX1 y nguyên; khối mới ngay sau "Số liệu nền"; theo ngày mới ở cuối
  -- ==========================================================================
  v_old := public.fn__export_tong_hop();
  select coalesce(jsonb_agg(r.v order by r.n), '[]'::jsonb) into v_new
  from jsonb_array_elements(v_x1 -> 'rows') with ordinality r(v, n)
  where r.v ->> 0 not in ('Gia hạn và đăng lại', 'Theo ngày (gia hạn)');
  assert v_new = v_old, 'X7: bỏ 2 khối mới đi thì tong_hop phải y hệt bản EX1';
  assert (select array_agg(o ->> 'ma' order by n) from pg_temp.ex2_objs(v_x1) with ordinality x(o, n)
          where o ->> 'nhom' = 'Gia hạn và đăng lại')
       = array['EXT1', 'EXT2', 'EXT3', 'EXT4', 'EXT5', 'EXT6', 'EXT7', 'EXT8'],
    'X7: khối Gia hạn và đăng lại phải có EXT1 tới EXT8 theo thứ tự';
  select count(*) into v_n from pg_temp.ex2_objs(v_x1) o where o ->> 'nhom' in ('KPI', 'Số liệu nền');
  assert (select o ->> 'ma' from pg_temp.ex2_objs(v_x1) with ordinality x(o, n) where n = v_n + 1) = 'EXT1'
     and (select o ->> 'nhom' from pg_temp.ex2_objs(v_x1) with ordinality x(o, n) where n = v_n) = 'Số liệu nền',
    'X7: khối mới phải nằm ngay sau khối Số liệu nền';
  assert (select o ->> 'nhom' from pg_temp.ex2_objs(v_x1) with ordinality x(o, n) order by n desc limit 1)
       = 'Theo ngày (gia hạn)', 'X7: số đếm theo ngày mới phải ở cuối file';
  assert (select count(*) from pg_temp.ex2_objs(v_x1) o where o ->> 'nhom' = 'Theo ngày (gia hạn)')
       = 2 * ((now() at time zone 'Asia/Ho_Chi_Minh')::date - date '2026-12-06' + 1),
    'X7: khối Theo ngày (gia hạn) phải có 2 dòng mỗi ngày từ 06/12';
  assert (select count(*) from pg_temp.ex2_objs(v_x1) o where o ->> 'nhom' = 'KPI') = 14
     and (select count(*) from pg_temp.ex2_objs(v_x1) o where o ->> 'nhom' = 'Theo ngày')
       = 5 * ((now() at time zone 'Asia/Ho_Chi_Minh')::date - date '2026-12-06' + 1),
    'X7: khối KPI (14 dòng) và Theo ngày (5 dòng mỗi ngày) của EX1 không đổi';
  -- Không ngưỡng; dat là tham_chieu hoặc khong_co_so; ghi chú nhắc mốc GH1
  assert (select bool_and(o -> 'chieu' = 'null'::jsonb and o -> 'nguong' = 'null'::jsonb
                          and o -> 'mau_toi_thieu' = 'null'::jsonb
                          and o ->> 'dat' in ('tham_chieu', 'khong_co_so')
                          and o ->> 'ghi_chu' like '%Gia hạn có từ 11/12/2026 (GH1)%'
                          and o ->> 'ghi_chu' like '%chưa có ngưỡng%')
          from pg_temp.ex2_objs(v_x1) o where o ->> 'nhom' = 'Gia hạn và đăng lại'),
    'X7: dòng EXT phải không ngưỡng, dat tham_chieu hoặc khong_co_so, ghi chú có mốc GH1';
  assert (select bool_and(o ->> 'ghi_chu' like '%Gia hạn có từ 11/12/2026 (GH1)%')
          from pg_temp.ex2_objs(v_x1) o where o ->> 'nhom' = 'Theo ngày (gia hạn)' and o ->> 'ma' = 'gia_han_trong_ngay'),
    'X7: dòng gia_han_trong_ngay phải ghi mốc GH1';
  -- Tỷ lệ = tử số / mẫu số (%)
  assert (select bool_and(o -> 'gia_tri' = 'null'::jsonb
                          or (o ->> 'gia_tri')::numeric = round(100.0 * (o ->> 'tu_so')::numeric / (o ->> 'mau_so')::numeric, 1))
          from pg_temp.ex2_objs(v_x1) o where o ->> 'nhom' = 'Gia hạn và đăng lại' and o ->> 'don_vi' = '%'),
    'X7: tỷ lệ EXT phải bằng tử số / mẫu số (%)';

  -- ==========================================================================
  -- X8. Số trong tong_hop tăng đúng phần dữ liệu test thật (form test, seed, nhóm không làm tăng)
  -- ==========================================================================
  assert (v_k1 -> 'kpi' -> 'EXT1' ->> 'tu')::int - (v_k0 -> 'kpi' -> 'EXT1' ->> 'tu')::int = 2
     and (v_k1 -> 'kpi' -> 'EXT1' ->> 'mau')::int - (v_k0 -> 'kpi' -> 'EXT1' ->> 'mau')::int = 2,
    format('X8: EXT1 phải +2/+2: %s → %s', v_k0 -> 'kpi' -> 'EXT1', v_k1 -> 'kpi' -> 'EXT1');
  assert (v_k1 -> 'kpi' -> 'EXT2' ->> 'tu')::int - (v_k0 -> 'kpi' -> 'EXT2' ->> 'tu')::int = 3,
    format('X8: EXT2 phải +3 (A 2 lần, D 1 lần; pending, returned, test, seed, nhóm không tính): %s → %s',
           v_k0 -> 'kpi' -> 'EXT2', v_k1 -> 'kpi' -> 'EXT2');
  assert (v_k1 -> 'kpi' -> 'EXT3' ->> 'tu')::int - (v_k0 -> 'kpi' -> 'EXT3' ->> 'tu')::int = 2
     and (v_k1 -> 'kpi' -> 'EXT3' ->> 'mau')::int - (v_k0 -> 'kpi' -> 'EXT3' ->> 'mau')::int = 3,
    format('X8: EXT3 phải +2/+3: %s → %s', v_k0 -> 'kpi' -> 'EXT3', v_k1 -> 'kpi' -> 'EXT3');
  assert (v_k1 -> 'kpi' -> 'EXT4' ->> 'tu')::int - (v_k0 -> 'kpi' -> 'EXT4' ->> 'tu')::int = 1
     and (v_k1 -> 'kpi' -> 'EXT4' ->> 'mau')::int - (v_k0 -> 'kpi' -> 'EXT4' ->> 'mau')::int = 2,
    format('X8: EXT4 phải +1/+2: %s → %s', v_k0 -> 'kpi' -> 'EXT4', v_k1 -> 'kpi' -> 'EXT4');
  assert (v_k1 -> 'kpi' -> 'EXT5' ->> 'tu')::int - (v_k0 -> 'kpi' -> 'EXT5' ->> 'tu')::int = 3,
    format('X8: EXT5 phải +3 (A chờ, D duyệt, D trả về): %s → %s', v_k0 -> 'kpi' -> 'EXT5', v_k1 -> 'kpi' -> 'EXT5');
  assert (v_k1 -> 'kpi' -> 'EXT6' ->> 'tu')::int - (v_k0 -> 'kpi' -> 'EXT6' ->> 'tu')::int = 2
     and (v_k1 -> 'kpi' -> 'EXT6' ->> 'mau')::int - (v_k0 -> 'kpi' -> 'EXT6' ->> 'mau')::int = 2,
    format('X8: EXT6 phải +2/+2: %s → %s', v_k0 -> 'kpi' -> 'EXT6', v_k1 -> 'kpi' -> 'EXT6');
  -- Mẫu số EXT7, EXT8: r1 (A) và r3 (D, C); r2 đã rút W nên không còn form gửi duyệt
  assert (v_k1 -> 'kpi' -> 'EXT7' ->> 'tu')::int - (v_k0 -> 'kpi' -> 'EXT7' ->> 'tu')::int = 1
     and (v_k1 -> 'kpi' -> 'EXT7' ->> 'mau')::int - (v_k0 -> 'kpi' -> 'EXT7' ->> 'mau')::int = 2,
    format('X8: EXT7 phải +1/+2 (chỉ r1 đăng lại; C của r3 cùng link với A không tính): %s → %s',
           v_k0 -> 'kpi' -> 'EXT7', v_k1 -> 'kpi' -> 'EXT7');
  assert (v_k1 -> 'kpi' -> 'EXT8' ->> 'tu')::int - (v_k0 -> 'kpi' -> 'EXT8' ->> 'tu')::int = 1
     and (v_k1 -> 'kpi' -> 'EXT8' ->> 'mau')::int - (v_k0 -> 'kpi' -> 'EXT8' ->> 'mau')::int = 2,
    format('X8: EXT8 phải +1/+2 (r3 có D và C đã gửi duyệt): %s → %s', v_k0 -> 'kpi' -> 'EXT8', v_k1 -> 'kpi' -> 'EXT8');
  assert (v_k1 ->> 'gh')::int - (v_k0 ->> 'gh')::int = 3 and (v_k1 ->> 'rut')::int - (v_k0 ->> 'rut')::int = 1,
    format('X8: theo ngày phải thêm 3 lần gia hạn và 1 lần rút: %s → %s', v_k0, v_k1);

  -- ==========================================================================
  -- X9. Mẫu số 0: khong_co_so, gia_tri trống, không lỗi chia cho 0. Có mẫu số: tham_chieu
  -- ==========================================================================
  v_z := public.fn__export_gia_han_kpi('{}'::jsonb);
  assert jsonb_array_length(v_z) = 8, 'X9: phải luôn có 8 dòng';
  assert (select bool_and(r ->> 12 = 'khong_co_so' and r -> 4 = 'null'::jsonb and (r ->> 7)::numeric = 0)
          from jsonb_array_elements(v_z) r where r ->> 1 not in ('EXT2', 'EXT5')),
    format('X9: tỷ lệ có mẫu số 0 phải khong_co_so, gia_tri trống: %s', v_z);
  assert (select bool_and(r ->> 12 = 'tham_chieu' and (r ->> 4)::numeric = 0)
          from jsonb_array_elements(v_z) r where r ->> 1 in ('EXT2', 'EXT5')),
    format('X9: số đếm bằng 0 phải là 0 kèm tham_chieu: %s', v_z);
  v_z := public.fn__export_gia_han_kpi('{"form_mo": 4, "form_gh": 1, "lan_gh": 2, "lan_gh_dong": 1, "form_them_luot": 1,
    "yc": 3, "yc_duyet": 1, "yc_tra": 1, "yc_tu_choi": 0, "yc_cho": 1, "yc_rut": 0, "nguoi_gh": 1, "nguoi_co_form_mo": 3,
    "nguoi_dang_lai": 1, "nguoi_gui": 4, "nguoi_2_form": 2}'::jsonb);
  assert (select bool_and(r ->> 12 = 'tham_chieu') from jsonb_array_elements(v_z) r), 'X9: có mẫu số thì dat = tham_chieu';
  assert (select (r ->> 4)::numeric = 25.0 from jsonb_array_elements(v_z) r where r ->> 1 = 'EXT1')
     and (select (r ->> 4)::numeric = 33.3 from jsonb_array_elements(v_z) r where r ->> 1 = 'EXT6')
     and (select r ->> 13 like 'Nhóm Gia hạn và đăng lại. Được duyệt 1, trả về 1, từ chối 0, đang chờ 1, đã rút 0.%'
          from jsonb_array_elements(v_z) r where r ->> 1 = 'EXT5'),
    format('X9: giá trị hoặc ghi chú EXT1, EXT6, EXT5 sai: %s', v_z);

  -- ==========================================================================
  -- X10. Quyền: hàm phụ mới không cấp cho client; hàm chính chỉ authenticated
  -- ==========================================================================
  assert not has_function_privilege('authenticated', 'public.fn__export_gia_han()', 'execute')
     and not has_function_privilege('authenticated', 'public.fn__export_gia_han_dem()', 'execute')
     and not has_function_privilege('authenticated', 'public.fn__export_gia_han_kpi(jsonb)', 'execute')
     and not has_function_privilege('authenticated', 'public.fn__export_tong_hop_ex2()', 'execute')
     and not has_function_privilege('authenticated', 'public.fn__export_form(boolean, integer)', 'execute')
     and not has_function_privilege('anon', 'public.fn__export_nguoi_dung(boolean, integer)', 'execute'),
    'X10: hàm phụ của EX2 không được cấp cho client';
  assert has_function_privilege('authenticated', 'public.fn_admin_export(text, text)', 'execute')
     and not has_function_privilege('anon', 'public.fn_admin_export(text, text)', 'execute'),
    'X10: fn_admin_export chỉ cấp cho authenticated';
  perform public.fn__act_as(v_r1);
  begin
    perform public.fn_admin_export('form');
    raise exception 'X10: người không phải quản trị phải bị chặn';
  exception when sqlstate 'FB015' then null;
  end;
end;
$$;

rollback;
