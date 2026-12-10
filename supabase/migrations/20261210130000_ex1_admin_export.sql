-- Batch EX1 · 10/12/2026 · Nút "Xuất dữ liệu" (CSV) trong trang Quản trị.
-- Một hàm cho người quản trị: public.fn_admin_export(p_kind, p_scope) trả cột và dòng của 1 trong 9 loại dữ liệu,
-- route /api/admin/export đổi sang CSV (hoặc ZIP 9 file). Mục đích: nhóm phân tích pilot mà không phải dán SQL.
--
-- Quy tắc của batch:
--   1. Không email thật: mỗi người là ma_nguoi_dung = 'U' + 8 ký tự đầu của id (giống nhau ở mọi file để nối bảng),
--      kèm email_che = 4 ký tự đầu phần trước @ + '***'. Không xuất form_url, prefill_url, excluded_emails,
--      transfer_code, bank_ref, refund_ref, mã điền turns.code.
--   2. Chữ người dùng tự gõ (tiêu đề form, góp ý, khiếu nại, lý do ghi sổ, nhật ký) qua fn__export_clean:
--      che địa chỉ email và số điện thoại.
--   3. Phạm vi 'real' (mặc định) bỏ tài khoản thành viên nhóm, tài khoản test, form test, form seed (giống
--      fn_admin_metrics và câu Q12). Phạm vi 'all' không bỏ gì nhưng luôn có cột cờ để lọc lại trong Sheets.
--      tong_hop luôn theo phạm vi thật (định nghĩa KPI), nhat_ky luôn đầy đủ.
--   4. Không sửa dữ liệu nghiệp vụ. Mỗi lần xuất ghi đúng 1 dòng audit_log (file có dữ liệu cá nhân).
--   5. Không đụng hàm cũ. Ngưỡng KPI là bản sao tab 4 "KPI & ngưỡng" của Sheet, đã chốt 06/12, không sửa.
-- Mã lỗi: NOT_ADMIN (FB015, Batch B2 đổi từ PT015) từ fn__require_admin; loại hoặc phạm vi sai: MISSING_FIELDS (FB004).
-- Chạy lại không lỗi (create or replace). Không có bảng mới.

-- ============================================================================
-- Phần 1. Hàm phụ (chỉ hàm xuất gọi, không cấp cho ai)
-- ============================================================================
create or replace function public.fn__export_uid(p_id uuid)
returns text language sql immutable set search_path = '' as $$
  select case when p_id is null then null else 'U' || left(replace(p_id::text, '-', ''), 8) end;
$$;

create or replace function public.fn__export_short(p_id uuid, p_prefix text)
returns text language sql immutable set search_path = '' as $$
  select case when p_id is null then null else p_prefix || left(replace(p_id::text, '-', ''), 8) end;
$$;

-- Giờ Việt Nam dạng chữ để Google Sheets nhận ra ngày giờ
create or replace function public.fn__export_vn(p_ts timestamptz)
returns text language sql stable set search_path = '' as $$
  select to_char(p_ts at time zone 'Asia/Ho_Chi_Minh', 'YYYY-MM-DD HH24:MI:SS');
$$;

-- Che email và số điện thoại trong chữ người dùng tự gõ. Chuỗi rỗng thành null.
-- Dấu gạch ngang đặt cuối nhóm ký tự [...] để là ký tự thường, không cần gạch chéo.
-- Số điện thoại: bắt đầu bằng 0, 84 hoặc +84 (sau 84 cho phép 1 dấu cách, chấm, gạch), 10 tới 15 chữ số và dấu ngăn.
create or replace function public.fn__export_clean(p_text text)
returns text language sql immutable set search_path = '' as $$
  select nullif(
    regexp_replace(
      regexp_replace(coalesce(p_text, ''), '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', '***@***', 'g'),
      '(\+?84[ .-]?|0)[0-9][0-9 .-]{7,12}[0-9]', '***SĐT***', 'g'),
    '');
$$;

-- Mảng jsonb (danh sách trường, năm, ngành trong target_criteria) thành chữ nối bằng ' | '
create or replace function public.fn__export_list(p jsonb)
returns text language sql immutable set search_path = '' as $$
  select string_agg(x.v, ' | ' order by x.n)
  from jsonb_array_elements_text(case when jsonb_typeof(p) = 'array' then p else '[]'::jsonb end) with ordinality x(v, n);
$$;

-- Tỷ lệ phần trăm, 1 chữ số thập phân. Mẫu số 0 hoặc null thì null.
create or replace function public.fn__export_pct(p_tu numeric, p_mau numeric)
returns numeric language sql immutable set search_path = '' as $$
  select case when p_mau is null or p_mau <= 0 then null else round(100.0 * coalesce(p_tu, 0) / p_mau, 1) end;
$$;

-- Một dòng KPI của tong_hop. Cột: nhom, ma, ten, ngay, gia_tri, don_vi, tu_so, mau_so, chieu, nguong,
-- mau_toi_thieu, ket_luan_tu, dat, ghi_chu.
-- dat: p_dat có sẵn (tham_chieu, nhap_tay) thì dùng luôn; mẫu số 0 thì khong_co_so; chưa đủ mẫu tối thiểu thì
-- chua_du_mau; còn lại so gia_tri với nguong theo chieu.
create or replace function public.fn__export_kpi(
  p_ma text, p_ten text, p_nhom text, p_gia_tri numeric, p_don_vi text, p_tu numeric, p_mau numeric,
  p_chieu text, p_nguong numeric, p_min numeric, p_tu_ngay text, p_dat text, p_ghi_chu text)
returns jsonb language sql immutable set search_path = '' as $$
  select jsonb_build_array(
    'KPI', p_ma, p_ten, null, p_gia_tri, p_don_vi, p_tu, p_mau, p_chieu, p_nguong, p_min, p_tu_ngay,
    coalesce(p_dat,
      case when p_mau is not null and p_mau <= 0 then 'khong_co_so'
           when p_min is not null and p_mau < p_min then 'chua_du_mau'
           when p_gia_tri is null then 'khong_co_so'
           when p_chieu = '>=' then case when p_gia_tri >= p_nguong then 'dat' else 'chua_dat' end
           else case when p_gia_tri <= p_nguong then 'dat' else 'chua_dat' end
      end),
    'Nhóm ' || p_nhom || coalesce('. ' || p_ghi_chu, ''));
$$;

-- ============================================================================
-- Phần 2. Từng loại dữ liệu. Mỗi hàm trả mảng các dòng (mỗi dòng là mảng theo đúng thứ tự cột ở Phần 3),
-- tối đa p_limit dòng. p_all = phạm vi 'all'.
-- Phạm vi thật: hồ sơ không is_team_member, không is_test; form không is_test, không is_seed và người đăng thật;
-- lượt: form thật và người điền thật.
-- ============================================================================

-- 1) tong_hop: số liệu tổng, luôn theo phạm vi thật. Các CTE moc … v chép NGUYÊN VĂN câu Q12 ở tab
-- "7. Cách lấy số" của Sheet "Fillback - Pilot Validation"; chỉ thêm phần select cuối để lấy thêm số đếm.
create or replace function public.fn__export_tong_hop()
returns jsonb language plpgsql stable set search_path = '' as $$
declare
  v_base  jsonb;
  v_nduy  bigint;
  v_diag  jsonb;
  v_daily jsonb;
  v_rec   jsonb;
  v_rows  jsonb := '[]'::jsonb;
  -- Ghi chú KPI. Nguồn: tab 4 "KPI & ngưỡng" của Sheet, đã chốt 06/12, không sửa.
  c       jsonb;
begin
  with
  moc as (select timestamptz '2026-12-12 23:59:59+07' as chot,
                 timestamptz '2026-12-06 00:00:00+07' as h5_tu, timestamptz '2026-12-09 00:00:00+07' as h5_den),
  ru as (select p.* from public.profiles p where not p.is_team_member and not p.is_test),
  sv as (select s.* from public.surveys s where not s.is_test and not s.is_seed and s.poster_id in (select id from ru)),
  tt as (select t.*, s.fill_mode, s.opened_at from public.turns t join sv s on s.id = t.survey_id
         where t.filler_id in (select id from ru)),
  h5 as (
    select t.filler_id, min(t.started_at) as dau
    from tt t group by t.filler_id
    having min(t.started_at) >= (select h5_tu from moc) and min(t.started_at) < (select h5_den from moc)),
  h5_ok as (
    select h.filler_id from h5 h join tt t on t.filler_id = h.filler_id
    where t.status = 'accepted' and t.decided_at <= h.dau + interval '7 days'
    group by h.filler_id having count(*) >= 3),
  h9 as (
    select s.id,
           (select count(*) from tt t where t.survey_id = s.id and t.status = 'accepted'
              and t.decided_at <= s.opened_at + interval '72 hours') as dat_72h
    from sv s
    where s.opened_at is not null and s.opened_at <= (select chot from moc) and s.turns_needed >= 10
      and s.opened_at <= now() - interval '72 hours'),
  ghi_nhan as (select * from tt where submitted_at is not null and submitted_at <= (select chot from moc)),
  v1 as (
    select count(*) as mau,
           count(*) filter (where matched_at <= submitted_at + interval '72 hours'
                               or (decided_by = 'poster' and decided_at <= submitted_at + interval '72 hours')) as dat
    from ghi_nhan where fill_mode = 'link' and submitted_at <= now() - interval '72 hours'),
  duyet as (
    select extract(epoch from s.reviewed_at - s.submitted_at) / 60 as phut, s.opened_at
    from public.surveys s
    where s.reviewed_at is not null and s.submitted_at is not null and not s.is_test
      and s.poster_id in (select id from ru)),
  ev as (
    select e.* from public.events e
    left join public.surveys s on s.id = e.survey_id
    where e.user_id in (select id from ru) and coalesce(not s.is_test and not s.is_seed, true)),
  od as (
    select o.* from public.boost_orders o
    where o.buyer_id in (select id from ru) and o.survey_id in (select id from sv)),
  chan as (
    select distinct e.user_id from ev e where e.name = 'offer_blocked'
    except
    select distinct o.buyer_id from od o where o.status not in ('supply_check', 'supply_failed')),
  so_xu as (
    select u.user_id,
           coalesce((select sum(t.amount) from public.point_transactions t where t.user_id = u.user_id), 0)
         - coalesce((select sum(b.remaining) from public.point_batches b where b.user_id = u.user_id), 0) as lech
    from (select user_id from public.wallets union select user_id from public.point_batches
          union select user_id from public.point_transactions) u),
  v as (
    select
      to_char(now() at time zone 'Asia/Ho_Chi_Minh', 'YYYY-MM-DD')                                        as c01_ngay,
      (select count(*) from ru)                                                                             as c02_dang_ky,
      (select count(*) from ru where onboarded_at is not null)                                              as c03_ho_so,
      (select count(*) from (select filler_id as u from tt union select poster_id from sv where submitted_at is not null) a)
                                                                                                            as c04_nguoi_hoat_dong,
      (select count(distinct filler_id) from tt)                                                            as c05_nguoi_dien,
      (select count(distinct filler_id) from tt where status = 'accepted')                                  as c06_nguoi_dien_chap_nhan,
      (select count(distinct poster_id) from sv where submitted_at is not null)                             as c07_nguoi_dang,
      (select count(*) from sv where opened_at is not null)                                                 as c08_form_mo,
      (select count(*) from sv s where (select count(*) from tt t where t.survey_id = s.id and t.status = 'accepted') >= 10)
                                                                                                            as c09_form_dat_10,
      (select count(*) from tt)                                                                             as c10_luot_bat_dau,
      (select count(*) from tt where status = 'accepted')                                                   as c11_luot_chap_nhan,
      (select count(*) from h5_ok)                                                                          as c12_h5_dat,
      (select count(*) from h5)                                                                             as c13_h5_nhom,
      (select count(*) from ru u where exists (select 1 from tt t where t.filler_id = u.id and t.status = 'accepted')
         and exists (select 1 from sv s where s.poster_id = u.id and s.opened_at is not null))              as c14_h6,
      (select count(*) filter (where dat_72h >= 10) from h9)                                                as c15_h9_dat,
      (select count(*) from h9)                                                                             as c16_h9_mau,
      (select count(*) filter (where status = 'accepted') from ghi_nhan)                                    as c17_h10_chap_nhan,
      (select count(*) from ghi_nhan)                                                                       as c18_h10_ghi_nhan,
      (select dat from v1)                                                                                  as c19_v1_dat,
      (select mau from v1)                                                                                  as c20_v1_mau,
      (select count(*) from public.disputes d where d.turn_id in (select id from ghi_nhan))                 as c21_v3_tranh_chap,
      (select count(*) from ghi_nhan where status in ('accepted', 'rejected', 'disputed'))                  as c22_v3_da_xu_ly,
      (select coalesce(round(percentile_cont(0.5) within group (order by phut))::int, 0) from duyet)        as c23_v4_trung_vi_phut,
      (select coalesce(round(max(phut))::int, 0) from duyet)                                                as c24_v4_cham_nhat_phut,
      (select count(*) from duyet where opened_at is not null)                                              as c25_form_duyet_mo,
      (select count(distinct user_id) from ev where name = 'offer_view')                                    as c26_thay_loi_chao,
      (select count(distinct user_id) from ev where name = 'offer_interest')                                as c27_bam_bao_toi,
      (select count(*) from chan)                                                                           as c28_bi_chan_cung,
      (select count(distinct buyer_id) from od where confirmed_at is not null)                              as c29_nguoi_mua,
      (select coalesce(sum(coalesce(received_vnd, amount_vnd)), 0) from od where confirmed_at is not null)  as c30_doanh_thu,
      (select coalesce(sum(turns), 0) from od where confirmed_at is not null)                               as c31_luot_paid_ban,
      (select count(*) from tt where order_id is not null and status = 'accepted')                          as c32_luot_paid_chap_nhan,
      (select coalesce(sum(refund_vnd), 0) from od where refunded_at is not null)                           as c33_da_hoan,
      (select coalesce(sum(refund_vnd), 0) from public.boost_orders o
         where o.refunded_at is null and o.refund_vnd > 0 and o.status in ('refund_due', 'payment_mismatch')) as c34_cho_hoan,
      (select count(*) from public.surveys s where s.is_seed and not s.is_test and s.status = 'open')       as c35_seed_mo,
      (select count(*) from public.turns t join public.surveys s on s.id = t.survey_id
         where s.is_seed and not s.is_test and t.status = 'accepted')                                       as c36_seed_luot,
      (select count(*) from so_xu where lech <> 0)                                                          as c37_lech_so_xu
  )
  -- Phần thêm của EX1 (không đổi định nghĩa nào ở trên): số form đã duyệt (mẫu số V4), chẩn đoán nguồn cung,
  -- số theo ngày từ 06/12 tới hôm nay (giờ Việt Nam).
  select
    to_jsonb(v),
    (select count(*) from duyet),
    jsonb_build_object(
      'gui', (select count(*) from tt where submitted_at is not null),
      'bat_dau', (select count(*) from tt),
      'trung_vi_gio', (select round((percentile_cont(0.5) within group (order by f.gio))::numeric, 1)
                       from (select extract(epoch from min(t.started_at) - min(t.opened_at)) / 3600 as gio
                             from tt t where t.opened_at is not null group by t.survey_id) f)),
    (select coalesce(jsonb_agg(jsonb_build_object(
              'ngay', to_char(d.ngay, 'YYYY-MM-DD'),
              'dang_ky', (select count(*) from ru where (ru.created_at at time zone 'Asia/Ho_Chi_Minh')::date = d.ngay),
              'luot_bat_dau', (select count(*) from tt where (tt.started_at at time zone 'Asia/Ho_Chi_Minh')::date = d.ngay),
              'luot_da_gui', (select count(*) from tt where (tt.submitted_at at time zone 'Asia/Ho_Chi_Minh')::date = d.ngay),
              'luot_chap_nhan', (select count(*) from tt where tt.status = 'accepted'
                                   and (tt.decided_at at time zone 'Asia/Ho_Chi_Minh')::date = d.ngay),
              'form_moi_mo', (select count(*) from sv where (sv.opened_at at time zone 'Asia/Ho_Chi_Minh')::date = d.ngay))
            order by d.ngay), '[]'::jsonb)
     from (select g::date as ngay
           from generate_series(date '2026-12-06', (now() at time zone 'Asia/Ho_Chi_Minh')::date, interval '1 day') g) d)
  into v_base, v_nduy, v_diag, v_daily
  from v;

  c := v_base;

  -- Khối KPI (14 dòng). Chiều, ngưỡng, mẫu tối thiểu, kết luận từ: tab 4 "KPI & ngưỡng", đã chốt 06/12, không sửa.
  v_rows := v_rows || jsonb_build_array(
    public.fn__export_kpi('AC1', 'Người hoạt động', 'Người dùng', (c->>'c04_nguoi_hoat_dong')::numeric, 'người',
      (c->>'c04_nguoi_hoat_dong')::numeric, null, '>=', 50, null, '2026-12-15', null, null),
    public.fn__export_kpi('AC2', 'Form thật đã mở', 'Người dùng', (c->>'c08_form_mo')::numeric, 'form',
      (c->>'c08_form_mo')::numeric, null, '>=', 15, null, '2026-12-15', null, null),
    public.fn__export_kpi('H5', 'Người điền quay lại', 'Giả thuyết',
      public.fn__export_pct((c->>'c12_h5_dat')::numeric, (c->>'c13_h5_nhom')::numeric), '%',
      (c->>'c12_h5_dat')::numeric, (c->>'c13_h5_nhom')::numeric, '>=', 40.0, null, '2026-12-15', null, null),
    public.fn__export_kpi('H6', 'Vừa kiếm vừa tiêu xu', 'Giả thuyết', (c->>'c14_h6')::numeric, 'người',
      (c->>'c14_h6')::numeric, null, '>=', 10, null, '2026-12-06', 'tham_chieu', 'Chỉ để tham chiếu'),
    public.fn__export_kpi('H8', 'Trả phí cho lượt đã xác minh', 'Giả thuyết',
      public.fn__export_pct((c->>'c29_nguoi_mua')::numeric,
                            (c->>'c26_thay_loi_chao')::numeric - (c->>'c28_bi_chan_cung')::numeric), '%',
      (c->>'c29_nguoi_mua')::numeric, (c->>'c26_thay_loi_chao')::numeric - (c->>'c28_bi_chan_cung')::numeric,
      '>=', 8.3, 30, '2026-12-06', null,
      'Mẫu số xấp xỉ = người đã thấy lời chào (c26) trừ người bị chặn vì thiếu cung (c28); Sheet chốt chính thức, đối chiếu tab Nhập số cột AA tới AE'),
    public.fn__export_kpi('H9', 'Thanh khoản form', 'Giả thuyết',
      public.fn__export_pct((c->>'c15_h9_dat')::numeric, (c->>'c16_h9_mau')::numeric), '%',
      (c->>'c15_h9_dat')::numeric, (c->>'c16_h9_mau')::numeric, '>=', 60.0, null, '2026-12-09', null, null),
    public.fn__export_kpi('H10', 'Chất lượng lượt', 'Giả thuyết',
      public.fn__export_pct((c->>'c17_h10_chap_nhan')::numeric, (c->>'c18_h10_ghi_nhan')::numeric), '%',
      (c->>'c17_h10_chap_nhan')::numeric, (c->>'c18_h10_ghi_nhan')::numeric, '>=', 85.0, null, '2026-12-09', null, null),
    public.fn__export_kpi('V1', 'Đối soát đúng hạn', 'Vận hành',
      public.fn__export_pct((c->>'c19_v1_dat')::numeric, (c->>'c20_v1_mau')::numeric), '%',
      (c->>'c19_v1_dat')::numeric, (c->>'c20_v1_mau')::numeric, '>=', 80.0, null, '2026-12-09', null, null),
    public.fn__export_kpi('V2', 'Phút hỗ trợ mỗi lượt', 'Vận hành', null, 'phút', null, null, '<=', 1, null,
      '2026-12-06', 'nhap_tay', 'Không có trong database, nhập tay ở Sheet'),
    public.fn__export_kpi('V3', 'Tỷ lệ tranh chấp', 'Vận hành',
      public.fn__export_pct((c->>'c21_v3_tranh_chap')::numeric, (c->>'c22_v3_da_xu_ly')::numeric), '%',
      (c->>'c21_v3_tranh_chap')::numeric, (c->>'c22_v3_da_xu_ly')::numeric, '<=', 5.0, null, '2026-12-09', null, null),
    public.fn__export_kpi('V4', 'Thời gian duyệt form (giờ)', 'Vận hành',
      case when v_nduy > 0 then round((c->>'c23_v4_trung_vi_phut')::numeric / 60, 1) end, 'giờ',
      (c->>'c23_v4_trung_vi_phut')::numeric, v_nduy, '<=', 12, null, '2026-12-06', null,
      'Trung vị ' || (c->>'c23_v4_trung_vi_phut') || ' phút (tu_so), mau_so là số form đã duyệt; chậm nhất '
        || round((c->>'c24_v4_cham_nhat_phut')::numeric / 60, 1) || ' giờ'),
    public.fn__export_kpi('V5', 'Phút duyệt mỗi form', 'Vận hành', null, 'phút', null, null, '<=', 15, null,
      '2026-12-06', 'nhap_tay', 'Không có trong database, nhập tay ở Sheet'),
    public.fn__export_kpi('PF', 'Giao đủ lượt đã bán', 'Gói Tăng tốc',
      public.fn__export_pct((c->>'c32_luot_paid_chap_nhan')::numeric, (c->>'c31_luot_paid_ban')::numeric), '%',
      (c->>'c32_luot_paid_chap_nhan')::numeric, (c->>'c31_luot_paid_ban')::numeric, '>=', 90.0, null, '2026-12-15', null,
      'Chỉ kết luận khi đơn đã quyết toán'),
    public.fn__export_kpi('XU', 'Tài khoản lệch sổ xu', 'Kiểm soát', (c->>'c37_lech_so_xu')::numeric, 'tài khoản',
      (c->>'c37_lech_so_xu')::numeric, null, '<=', 0, null, '2026-12-06', null, 'Phải bằng 0'));

  -- Khối Số liệu nền (36 dòng): c02 tới c37 của Q12
  v_rows := v_rows || coalesce((
    select jsonb_agg(jsonb_build_array('Số liệu nền', x.ma, x.ten, null, (c ->> x.ma)::numeric,
                                       null, null, null, null, null, null, null, null, null) order by x.n)
    from (values
      (2, 'c02_dang_ky', 'Đăng ký (ngoài nhóm, không test)'),
      (3, 'c03_ho_so', 'Hoàn tất hồ sơ'),
      (4, 'c04_nguoi_hoat_dong', 'Người hoạt động (bắt đầu một lượt hoặc gửi một form đi duyệt)'),
      (5, 'c05_nguoi_dien', 'Người điền có lượt'),
      (6, 'c06_nguoi_dien_chap_nhan', 'Người điền có lượt được chấp nhận'),
      (7, 'c07_nguoi_dang', 'Người đăng đã gửi duyệt'),
      (8, 'c08_form_mo', 'Form thật đã mở (không tính seed)'),
      (9, 'c09_form_dat_10', 'Form có từ 10 lượt được chấp nhận'),
      (10, 'c10_luot_bat_dau', 'Lượt đã bắt đầu'),
      (11, 'c11_luot_chap_nhan', 'Lượt được chấp nhận'),
      (12, 'c12_h5_dat', 'H5: người có từ 3 lượt được chấp nhận trong 7 ngày (tử số)'),
      (13, 'c13_h5_nhom', 'H5: nhóm có lượt đầu tiên 06 tới 08/12 (mẫu số)'),
      (14, 'c14_h6', 'H6: người vừa có lượt được chấp nhận vừa có form đã mở'),
      (15, 'c15_h9_dat', 'H9: form đạt 10 lượt được chấp nhận trong 72 giờ (tử số)'),
      (16, 'c16_h9_mau', 'H9: form đủ điều kiện (mẫu số)'),
      (17, 'c17_h10_chap_nhan', 'H10: lượt được chấp nhận (tử số)'),
      (18, 'c18_h10_ghi_nhan', 'H10: lượt đã ghi nhận (mẫu số)'),
      (19, 'c19_v1_dat', 'V1: lượt đối soát đúng hạn (tử số)'),
      (20, 'c20_v1_mau', 'V1: lượt đủ điều kiện (mẫu số)'),
      (21, 'c21_v3_tranh_chap', 'V3: lượt tranh chấp (tử số)'),
      (22, 'c22_v3_da_xu_ly', 'V3: lượt đã xử lý (mẫu số)'),
      (23, 'c23_v4_trung_vi_phut', 'V4: thời gian duyệt form trung vị (phút)'),
      (24, 'c24_v4_cham_nhat_phut', 'V4: thời gian duyệt form chậm nhất (phút)'),
      (25, 'c25_form_duyet_mo', 'Form đã duyệt và mở (mẫu số V5)'),
      (26, 'c26_thay_loi_chao', 'Người đăng đã thấy lời chào Gói Tăng tốc'),
      (27, 'c27_bam_bao_toi', 'Người bấm "Báo tôi khi mở bán"'),
      (28, 'c28_bi_chan_cung', 'Người bị chặn vì thiếu cung'),
      (29, 'c29_nguoi_mua', 'Người mua có đơn đã xác nhận'),
      (30, 'c30_doanh_thu', 'Doanh thu đã nhận (đ)'),
      (31, 'c31_luot_paid_ban', 'Lượt Paid đã bán'),
      (32, 'c32_luot_paid_chap_nhan', 'Lượt Paid được chấp nhận'),
      (33, 'c33_da_hoan', 'Đã hoàn (đ)'),
      (34, 'c34_cho_hoan', 'Chờ hoàn (đ)'),
      (35, 'c35_seed_mo', 'Form seed đang mở'),
      (36, 'c36_seed_luot', 'Lượt seed được chấp nhận'),
      (37, 'c37_lech_so_xu', 'Tài khoản lệch sổ xu (phải bằng 0)')
    ) x(n, ma, ten)), '[]'::jsonb);

  -- Khối Có qua có lại (Batch CQ1). Database chưa chạy CQ1 hoặc hàm lỗi thì bỏ qua khối này, không hỏng cả file.
  begin
    v_rec := public.fn_admin_reciprocity_stats();
    v_rows := v_rows || coalesce((
      select jsonb_agg(jsonb_build_array('Có qua có lại', x.ma, x.ten, null, (v_rec ->> x.ma)::numeric, x.dv,
                                         null, null, null, null, null, null, null, null) order by x.n)
      from (values
        (1, 'pairs', 'Cặp người đăng và người điền có lượt được tính', 'cặp'),
        (2, 'reciprocal_turns', 'Lượt điền lại (điền cho người từng điền cho mình)', 'lượt'),
        (3, 'reciprocal_accepted', 'Lượt điền lại được chấp nhận', 'lượt'),
        (4, 'reciprocal_share', 'Tỷ lệ lượt điền lại trên lượt được tính', '%'),
        (5, 'submitted_turns', 'Lượt được tính (đã gửi, chờ hoặc được chấp nhận)', 'lượt'),
        (6, 'notify_open_sent', 'Thông báo "người từng giúp bạn có form" đã gửi', 'thông báo'),
        (7, 'notify_open_converted', 'Thông báo dẫn tới lượt bắt đầu trong 7 ngày', 'thông báo')
      ) x(n, ma, ten, dv)), '[]'::jsonb);
  exception when others then
    null;
  end;

  -- Khối Chẩn đoán nguồn cung (chưa phải KPI, không có ngưỡng)
  v_rows := v_rows || jsonb_build_array(
    jsonb_build_array('Chẩn đoán nguồn cung (chưa phải KPI)', 'S1', 'Người có ít nhất 1 lượt được chấp nhận', null,
      (c->>'c06_nguoi_dien_chap_nhan')::numeric, 'người', null, null, null, null, null, null, null, 'Bằng c06'),
    jsonb_build_array('Chẩn đoán nguồn cung (chưa phải KPI)', 'S2', 'Tỷ lệ lượt đã gửi trên lượt đã bắt đầu', null,
      public.fn__export_pct((v_diag->>'gui')::numeric, (v_diag->>'bat_dau')::numeric), '%',
      (v_diag->>'gui')::numeric, (v_diag->>'bat_dau')::numeric, null, null, null, null, null, null),
    jsonb_build_array('Chẩn đoán nguồn cung (chưa phải KPI)', 'S3', 'Số lượt đã bắt đầu trên mỗi người điền', null,
      case when (c->>'c05_nguoi_dien')::numeric > 0
           then round((c->>'c10_luot_bat_dau')::numeric / (c->>'c05_nguoi_dien')::numeric, 1) end, 'lượt/người',
      (c->>'c10_luot_bat_dau')::numeric, (c->>'c05_nguoi_dien')::numeric, null, null, null, null, null, null),
    jsonb_build_array('Chẩn đoán nguồn cung (chưa phải KPI)', 'S4', 'Trung vị giờ từ lúc form mở tới lượt đầu tiên', null,
      (v_diag->>'trung_vi_gio')::numeric, 'giờ', null, null, null, null, null, null, null, null));

  -- Khối Theo ngày: mỗi ngày 5 dòng
  v_rows := v_rows || coalesce((
    select jsonb_agg(jsonb_build_array('Theo ngày', x.ma, x.ten, d.o ->> 'ngay', (d.o ->> x.ma)::numeric, x.dv,
                                       null, null, null, null, null, null, null, null) order by d.n, x.n)
    from jsonb_array_elements(v_daily) with ordinality d(o, n)
    cross join (values
      (1, 'dang_ky', 'Hồ sơ tạo trong ngày', 'người'),
      (2, 'luot_bat_dau', 'Lượt bắt đầu trong ngày', 'lượt'),
      (3, 'luot_da_gui', 'Lượt đã gửi trong ngày', 'lượt'),
      (4, 'luot_chap_nhan', 'Lượt được chấp nhận trong ngày', 'lượt'),
      (5, 'form_moi_mo', 'Form mở trong ngày', 'form')
    ) x(n, ma, ten, dv)), '[]'::jsonb);

  return v_rows;
end;
$$;

-- 2) nguoi_dung: người dùng và xu.
-- Quy ước dấu của sổ xu (đọc từ ledger_post và mọi chỗ gọi nó, không đoán):
--   dương: starter_grant (+10 lúc hoàn tất hồ sơ), earn (+xu của lượt, + xu thưởng), paid_grant (+xu lượt Tăng tốc),
--          purchase (+xu mua), release (+xu trả từ quỹ form về ví);
--   âm:    hold (−xu chuyển vào quỹ form), refund_out (−xu thu lại khi hoàn tiền);
--   hai chiều: admin_adjust (cộng hoặc trừ, theo số người quản trị nhập);
--   0:     starter_unlock (chỉ đánh dấu mở khóa xu khởi đầu);
--   expire: có trong enum nhưng chưa nơi nào ghi (xu hết hạn không ghi sổ), nên xu_het_han hiện luôn bằng 0.
-- xu_kiem_duoc gồm earn và paid_grant (lượt điền form có Gói Tăng tốc ghi xu bằng paid_grant).
create or replace function public.fn__export_nguoi_dung(p_all boolean, p_limit integer)
returns jsonb language sql stable set search_path = '' as $$
  with
  u as (select p.id from public.profiles p where p_all or (not p.is_team_member and not p.is_test)),
  s as (select s.* from public.surveys s
        where p_all or (not s.is_test and not s.is_seed and s.poster_id in (select id from u))),
  t as (select t.* from public.turns t
        where p_all or (t.survey_id in (select id from s) and t.filler_id in (select id from u))),
  fs as (select s.poster_id, count(*) filter (where s.submitted_at is not null) as gui,
                count(*) filter (where s.opened_at is not null) as mo
         from s group by s.poster_id),
  ft as (select t.filler_id, count(*) as bd, count(*) filter (where t.submitted_at is not null) as gui,
                count(*) filter (where t.status = 'accepted') as cn,
                count(*) filter (where t.status in ('rejected', 'disputed')) as tc
         from t group by t.filler_id),
  fd as (select d.filler_id, count(*) as n from public.disputes d where d.turn_id in (select id from t) group by d.filler_id),
  px as (select x.user_id, sum(x.amount) as du,
                sum(x.amount) filter (where x.type in ('earn', 'paid_grant')) as kiem,
                sum(x.amount) filter (where x.type = 'hold') as giu,
                sum(x.amount) filter (where x.type = 'purchase') as mua,
                sum(x.amount) filter (where x.type = 'admin_adjust') as adj,
                sum(x.amount) filter (where x.type = 'expire') as hh
         from public.point_transactions x group by x.user_id),
  pb as (select b.user_id, sum(b.remaining) as con from public.point_batches b group by b.user_id),
  r as (
    select jsonb_build_array(
             public.fn__export_uid(p.id),
             case when p.is_team_member then 'TV' || left(p.id::text, 6) end,
             left(split_part(p.email, '@', 1), 4) || '***',
             p.is_team_member, p.is_test, p.is_admin, p.restricted,
             p.school, p.year_of_study, p.major_group, p.gender, p.age_range, p.employment_status, p.intent::text,
             p.accepts_invites, public.fn__export_vn(p.created_at), public.fn__export_vn(p.onboarded_at),
             coalesce(fs.gui, 0), coalesce(fs.mo, 0),
             coalesce(ft.bd, 0), coalesce(ft.gui, 0), coalesce(ft.cn, 0), coalesce(ft.tc, 0), coalesce(fd.n, 0),
             coalesce(px.du, 0), coalesce(px.kiem, 0), coalesce(px.giu, 0), coalesce(px.mua, 0), coalesce(px.adj, 0),
             coalesce(px.hh, 0), coalesce(px.du, 0) - coalesce(pb.con, 0)) as j,
           row_number() over (order by p.created_at, p.id) as o
    from public.profiles p
    left join fs on fs.poster_id = p.id
    left join ft on ft.filler_id = p.id
    left join fd on fd.filler_id = p.id
    left join px on px.user_id = p.id
    left join pb on pb.user_id = p.id
    where p.id in (select id from u)
    order by p.created_at, p.id
    limit p_limit)
  select coalesce(jsonb_agg(r.j order by r.o), '[]'::jsonb) from r;
$$;

-- 3) form: một dòng một form, kể cả nháp và form đã bỏ. Không xuất form_url, prefill_url.
create or replace function public.fn__export_form(p_all boolean, p_limit integer)
returns jsonb language sql stable set search_path = '' as $$
  with
  u as (select p.id from public.profiles p where p_all or (not p.is_team_member and not p.is_test)),
  s as (select s.* from public.surveys s
        where p_all or (not s.is_test and not s.is_seed and s.poster_id in (select id from u))),
  t as (select t.* from public.turns t
        where p_all or (t.survey_id in (select id from s) and t.filler_id in (select id from u))),
  ts as (select t.survey_id, count(*) as bd, count(*) filter (where t.submitted_at is not null) as gui,
                count(*) filter (where t.status in ('pending_review', 'ops_review')) as cho,
                count(*) filter (where t.status = 'accepted') as cn,
                count(*) filter (where t.status in ('rejected', 'disputed')) as tc,
                count(*) filter (where t.status = 'hold_expired') as hh,
                count(*) filter (where t.order_id is not null) as goi,
                min(t.started_at) as dau
         from t group by t.survey_id),
  td as (select d.survey_id, count(*) as n from public.disputes d where d.turn_id in (select id from t) group by d.survey_id),
  -- Lượt được chấp nhận thứ 10 của mỗi form (theo lúc quyết định)
  t10 as (select x.survey_id, x.decided_at
          from (select t.survey_id, t.decided_at,
                       row_number() over (partition by t.survey_id order by t.decided_at, t.id) as k
                from t where t.status = 'accepted') x
          where x.k = 10),
  r as (
    select jsonb_build_array(
             public.fn__export_short(s.id, 'F'), s.share_slug, public.fn__export_clean(s.title), s.status::text, s.fill_mode,
             public.fn__export_uid(s.poster_id), pp.is_team_member, s.is_test, s.is_seed, s.discarded_at is not null,
             s.declared_minutes, s.approved_minutes, s.points_per_turn, s.turns_needed,
             public.fn__export_vn(s.deadline), public.fn__export_vn(s.submitted_at), public.fn__export_vn(s.reviewed_at),
             public.fn__export_vn(s.opened_at), public.fn__export_vn(s.closed_at),
             s.paused_reason::text, s.close_reason::text,
             public.fn__export_list(s.target_criteria -> 'schools'),
             public.fn__export_list(s.target_criteria -> 'years'),
             public.fn__export_list(s.target_criteria -> 'major_groups'),
             jsonb_array_length(s.screening_questions), s.has_attention_check,
             coalesce(ts.bd, 0), coalesce(ts.gui, 0), coalesce(ts.cho, 0), coalesce(ts.cn, 0), coalesce(ts.tc, 0),
             coalesce(td.n, 0), coalesce(ts.hh, 0), coalesce(ts.goi, 0),
             public.fn__export_pct(ts.cn, ts.gui),
             round(extract(epoch from s.reviewed_at - s.submitted_at) / 60)::integer,
             round((extract(epoch from ts.dau - s.opened_at) / 3600)::numeric, 1),
             round((extract(epoch from t10.decided_at - s.opened_at) / 3600)::numeric, 1),
             -- Đúng điều kiện CTE h9 của Q12: ít nhất 10 lượt, mở trước 12/12 23:59 và đã mở đủ 72 giờ
             case when s.turns_needed >= 10 and s.opened_at is not null
                       and s.opened_at <= timestamptz '2026-12-12 23:59:59+07'
                       and s.opened_at <= now() - interval '72 hours'
                  then (select count(*) from t x where x.survey_id = s.id and x.status = 'accepted'
                          and x.decided_at <= s.opened_at + interval '72 hours') >= 10 end,
             case when s.status = 'open' and coalesce(s.points_per_turn, 0) > 0
                  then greatest(0, floor(public.fund_free_points(s.id)::numeric / s.points_per_turn))::integer
                  else 0 end,
             public.fn__boost_left(s.id)) as j,
           row_number() over (order by s.created_at, s.id) as o
    from s
    join public.profiles pp on pp.id = s.poster_id
    left join ts on ts.survey_id = s.id
    left join td on td.survey_id = s.id
    left join t10 on t10.survey_id = s.id
    order by s.created_at, s.id
    limit p_limit)
  select coalesce(jsonb_agg(r.j order by r.o), '[]'::jsonb) from r;
$$;

-- 4) luot_dien: một dòng một lượt. Không xuất mã điền (turns.code), reject_note.
create or replace function public.fn__export_luot_dien(p_all boolean, p_limit integer)
returns jsonb language sql stable set search_path = '' as $$
  with
  u as (select p.id from public.profiles p where p_all or (not p.is_team_member and not p.is_test)),
  s as (select s.id from public.surveys s
        where p_all or (not s.is_test and not s.is_seed and s.poster_id in (select id from u))),
  r as (
    select jsonb_build_array(
             public.fn__export_short(t.id, 'L'), public.fn__export_short(t.survey_id, 'F'),
             public.fn__export_uid(t.filler_id), pf.is_team_member, public.fn__export_uid(sv.poster_id),
             sv.is_seed, sv.is_test, sv.fill_mode, t.status::text, t.source, public.fn__export_short(t.order_id, 'D'),
             t.points, public.fn__export_vn(t.started_at), public.fn__export_vn(t.submitted_at), t.submit_source,
             t.elapsed_seconds, t.flag_speed, t.flag_over_daily, public.fn__export_vn(t.matched_at),
             t.reject_reason::text, public.fn__export_vn(t.rejected_at), t.decided_by::text,
             public.fn__export_vn(t.decided_at), public.fn__export_vn(t.dispute_until),
             exists (select 1 from public.disputes d where d.turn_id = t.id),
             round(extract(epoch from t.decided_at - t.submitted_at) / 60)::integer) as j,
           row_number() over (order by t.started_at, t.id) as o
    from public.turns t
    join public.surveys sv on sv.id = t.survey_id
    join public.profiles pf on pf.id = t.filler_id
    where p_all or (t.survey_id in (select id from s) and t.filler_id in (select id from u))
    order by t.started_at, t.id
    limit p_limit)
  select coalesce(jsonb_agg(r.j order by r.o), '[]'::jsonb) from r;
$$;

-- 5) so_xu: một dòng một giao dịch. so_du_luy_ke tính trên TOÀN sổ của người đó (trước khi lọc phạm vi, cắt dòng).
-- Không xuất reference_code, batch_breakdown. Lý do của paid_grant có mã chuyển khoản của đơn: thay bằng ma_don.
create or replace function public.fn__export_so_xu(p_all boolean, p_limit integer)
returns jsonb language sql stable set search_path = '' as $$
  with
  u as (select p.id from public.profiles p where p_all or (not p.is_team_member and not p.is_test)),
  l as (select x.*, sum(x.amount) over (partition by x.user_id order by x.id) as luy_ke
        from public.point_transactions x),
  r as (
    select jsonb_build_array(
             l.id, public.fn__export_vn(l.created_at), public.fn__export_uid(l.user_id), p.is_team_member,
             l.type::text, l.amount, l.luy_ke,
             public.fn__export_short(l.survey_id, 'F'), public.fn__export_short(l.turn_id, 'L'),
             public.fn__export_clean(case when o.transfer_code is not null
                                          then replace(l.reason, o.transfer_code, public.fn__export_short(o.id, 'D'))
                                          else l.reason end),
             public.fn__export_uid(l.actor_id)) as j,
           row_number() over (order by l.id) as n
    from l
    left join public.profiles p on p.id = l.user_id
    left join public.boost_orders o on o.id = l.order_id
    where p_all or l.user_id in (select id from u)
    order by l.id
    limit p_limit)
  select coalesce(jsonb_agg(r.j order by r.n), '[]'::jsonb) from r;
$$;

-- 6) khieu_nai: một dòng một khiếu nại, thuộc lượt trong phạm vi.
create or replace function public.fn__export_khieu_nai(p_all boolean, p_limit integer)
returns jsonb language sql stable set search_path = '' as $$
  with
  u as (select p.id from public.profiles p where p_all or (not p.is_team_member and not p.is_test)),
  s as (select s.id from public.surveys s
        where p_all or (not s.is_test and not s.is_seed and s.poster_id in (select id from u))),
  r as (
    select jsonb_build_array(
             d.id, public.fn__export_short(d.turn_id, 'L'), public.fn__export_short(d.survey_id, 'F'),
             public.fn__export_uid(d.filler_id), public.fn__export_uid(sv.poster_id), d.status,
             public.fn__export_vn(d.created_at), public.fn__export_clean(d.message), t.reject_reason::text,
             public.fn__export_uid(d.decided_by), public.fn__export_vn(d.decided_at),
             public.fn__export_clean(d.decision_note),
             round((extract(epoch from d.decided_at - d.created_at) / 3600)::numeric, 1)) as j,
           row_number() over (order by d.created_at, d.id) as o
    from public.disputes d
    join public.turns t on t.id = d.turn_id
    join public.surveys sv on sv.id = d.survey_id
    where p_all or (t.survey_id in (select id from s) and t.filler_id in (select id from u))
    order by d.created_at, d.id
    limit p_limit)
  select coalesce(jsonb_agg(r.j order by r.o), '[]'::jsonb) from r;
$$;

-- 7) don_goi: một dòng một đơn Gói Tăng tốc. Không xuất transfer_code, bank_ref, refund_ref, supply_snapshot,
-- supply_note, mismatch_note.
create or replace function public.fn__export_don_goi(p_all boolean, p_limit integer)
returns jsonb language sql stable set search_path = '' as $$
  with
  u as (select p.id from public.profiles p where p_all or (not p.is_team_member and not p.is_test)),
  s as (select s.id from public.surveys s
        where p_all or (not s.is_test and not s.is_seed and s.poster_id in (select id from u))),
  r as (
    select jsonb_build_array(
             public.fn__export_short(o.id, 'D'), public.fn__export_short(o.survey_id, 'F'), public.fn__export_uid(o.buyer_id),
             o.status, o.packs, o.points_per_turn, o.turns, o.unit_price_vnd, o.amount_vnd, o.received_vnd,
             public.fn__export_vn(o.created_at), public.fn__export_vn(o.supply_checked_at),
             public.fn__export_vn(o.paid_marked_at), public.fn__export_vn(o.confirmed_at),
             public.fn__export_vn(o.activated_at), public.fn__export_vn(o.delivery_ends_at),
             public.fn__export_vn(o.settled_at), o.delivered_turns, pc.n, public.fn__export_pct(pc.n, o.turns),
             o.refund_vnd, public.fn__export_vn(o.refunded_at)) as j,
           row_number() over (order by o.created_at, o.id) as k
    from public.boost_orders o
    cross join lateral (select count(*) as n from public.turns x
                        where x.order_id = o.id and x.status = 'accepted') pc
    where p_all or (o.buyer_id in (select id from u) and o.survey_id in (select id from s))
    order by o.created_at, o.id
    limit p_limit)
  select coalesce(jsonb_agg(r.j order by r.k), '[]'::jsonb) from r;
$$;

-- 8) gop_y: một dòng một góp ý của người dùng trong phạm vi. ma_form lấy qua lượt (bảng feedback không có survey_id).
-- Góp ý do khiếu nại tạo ra (Batch A4) có dạng "Khiếu nại lượt <mã điền>: …": thay mã điền bằng ma_luot.
create or replace function public.fn__export_gop_y(p_all boolean, p_limit integer)
returns jsonb language sql stable set search_path = '' as $$
  with
  u as (select p.id from public.profiles p where p_all or (not p.is_team_member and not p.is_test)),
  r as (
    select jsonb_build_array(
             f.id, public.fn__export_vn(f.created_at), public.fn__export_uid(f.user_id), p.is_team_member, f.kind,
             f.rating, f.score,
             public.fn__export_clean(case when t.code is not null
                                          then replace(f.message, t.code, public.fn__export_short(t.id, 'L'))
                                          else f.message end),
             public.fn__export_short(f.turn_id, 'L'),
             public.fn__export_short(t.survey_id, 'F'), public.fn__export_clean(f.page)) as j,
           row_number() over (order by f.created_at, f.id) as o
    from public.feedback f
    left join public.profiles p on p.id = f.user_id
    left join public.turns t on t.id = f.turn_id
    where p_all or f.user_id in (select id from u)
    order by f.created_at, f.id
    limit p_limit)
  select coalesce(jsonb_agg(r.j order by r.o), '[]'::jsonb) from r;
$$;

-- 9) nhat_ky: toàn bộ audit_log, mới nhất trước. Bỏ các khóa nhạy cảm trong details trước khi che email, SĐT:
-- bank_ref, refund_ref (fn_admin_confirm_order, fn_admin_mark_refunded), form_key (link form, fn_withdraw/ed1, fd1),
-- supply (supply_snapshot, fn_admin_review_supply); thêm email, transfer_code, form_url, prefill_url, code phòng xa.
create or replace function public.fn__export_nhat_ky(p_limit integer)
returns jsonb language sql stable set search_path = '' as $$
  with r as (
    select jsonb_build_array(
             a.id, public.fn__export_vn(a.created_at), public.fn__export_uid(a.actor_id), a.action, a.entity,
             left(a.entity_id::text, 8), public.fn__export_clean(a.reason),
             public.fn__export_clean((a.details - array['email', 'emails', 'bank_ref', 'refund_ref', 'transfer_code',
                                                        'form_url', 'prefill_url', 'form_key', 'supply', 'code'])::text)) as j,
           row_number() over (order by a.id desc) as o
    from public.audit_log a
    order by a.id desc
    limit p_limit)
  select coalesce(jsonb_agg(r.j order by r.o), '[]'::jsonb) from r;
$$;

-- ============================================================================
-- Phần 3. Hàm chính cho người quản trị
-- ============================================================================
create or replace function public.fn_admin_export(p_kind text, p_scope text default 'real')
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
  v_max   constant integer := 20000;
  v_all   boolean;
  v_scope text;
  v_cols  text[];
  v_rows  jsonb;
  v_n     integer;
  v_trunc boolean := false;
begin
  if p_kind is null or p_kind not in ('tong_hop', 'nguoi_dung', 'form', 'luot_dien', 'so_xu', 'khieu_nai',
                                      'don_goi', 'gop_y', 'nhat_ky') then
    raise exception 'MISSING_FIELDS: loại dữ liệu xuất không hợp lệ' using errcode = 'FB004';
  end if;
  if p_scope is null or p_scope not in ('real', 'all') then
    raise exception 'MISSING_FIELDS: phạm vi xuất phải là real hoặc all' using errcode = 'FB004';
  end if;
  v_all := (p_scope = 'all');
  -- tong_hop luôn theo phạm vi thật (định nghĩa KPI), nhat_ky luôn đầy đủ
  v_scope := case p_kind when 'tong_hop' then 'real' when 'nhat_ky' then 'all' else p_scope end;

  v_cols := case p_kind
    when 'tong_hop' then array['nhom', 'ma', 'ten', 'ngay', 'gia_tri', 'don_vi', 'tu_so', 'mau_so', 'chieu', 'nguong',
      'mau_toi_thieu', 'ket_luan_tu', 'dat', 'ghi_chu']
    when 'nguoi_dung' then array['ma_nguoi_dung', 'ma_tv', 'email_che', 'la_nhom', 'la_test', 'la_admin', 'bi_han_che',
      'truong', 'nam_hoc', 'nhom_nganh', 'gioi_tinh', 'do_tuoi', 'viec_lam', 'muc_dich', 'nhan_loi_moi', 'dang_ky_luc',
      'hoan_tat_ho_so_luc', 'so_form_da_gui_duyet', 'so_form_da_mo', 'so_luot_bat_dau', 'so_luot_da_gui',
      'so_luot_chap_nhan', 'so_luot_bi_tu_choi', 'so_luot_khieu_nai', 'so_du_xu', 'xu_kiem_duoc', 'xu_giu_cho_form',
      'xu_mua', 'xu_admin_dieu_chinh', 'xu_het_han', 'lech_so_xu']
    when 'form' then array['ma_form', 'share_slug', 'tieu_de', 'trang_thai', 'cach_dien', 'ma_nguoi_dang', 'la_nhom_dang',
      'la_test', 'la_seed', 'da_bo', 'phut_khai', 'phut_duyet', 'xu_moi_luot', 'muc_tieu_luot', 'han_chot',
      'gui_duyet_luc', 'duyet_luc', 'mo_luc', 'dong_luc', 'ly_do_tam_dung', 'ly_do_dong', 'muc_tieu_truong',
      'muc_tieu_nam', 'muc_tieu_nganh', 'so_cau_sang_loc', 'co_cau_kiem_tra', 'luot_bat_dau', 'luot_da_gui',
      'luot_cho_doi_soat', 'luot_da_duyet', 'luot_bi_tu_choi', 'luot_khieu_nai', 'luot_het_gio_giu', 'luot_goi',
      'ty_le_duyet', 'phut_gui_toi_duyet', 'gio_mo_toi_luot_dau', 'gio_mo_toi_du_10', 'dat_10_trong_72h',
      'suat_free_con', 'suat_goi_con']
    when 'luot_dien' then array['ma_luot', 'ma_form', 'ma_nguoi_dien', 'la_nhom_dien', 'ma_nguoi_dang', 'la_seed_form',
      'la_test_form', 'cach_dien', 'trang_thai', 'nguon', 'ma_don', 'xu', 'bat_dau_luc', 'nop_luc', 'cach_nop',
      'giay_dien', 'co_dien_nhanh', 'vuot_han_muc_ngay', 'khop_ma_luc', 'ly_do_tu_choi', 'tu_choi_luc',
      'quyet_dinh_boi', 'quyet_dinh_luc', 'han_khieu_nai', 'co_khieu_nai', 'phut_nop_toi_quyet_dinh']
    when 'so_xu' then array['id', 'luc', 'ma_nguoi_dung', 'la_nhom', 'loai', 'so_xu', 'so_du_luy_ke', 'ma_form',
      'ma_luot', 'ly_do', 'ma_nguoi_thuc_hien']
    when 'khieu_nai' then array['id', 'ma_luot', 'ma_form', 'ma_nguoi_dien', 'ma_nguoi_dang', 'trang_thai', 'tao_luc',
      'noi_dung', 'ly_do_tu_choi_goc', 'quyet_dinh_boi', 'quyet_dinh_luc', 'ghi_chu_quyet_dinh', 'gio_xu_ly']
    when 'don_goi' then array['ma_don', 'ma_form', 'ma_nguoi_mua', 'trang_thai', 'so_goi', 'xu_moi_luot', 'so_luot',
      'don_gia_vnd', 'so_tien_vnd', 'tien_nhan_vnd', 'tao_luc', 'kiem_cung_luc', 'danh_dau_da_tra_luc', 'xac_nhan_luc',
      'kich_hoat_luc', 'het_giao_luc', 'quyet_toan_luc', 'luot_da_giao', 'luot_paid_chap_nhan', 'ty_le_giao',
      'tien_hoan_vnd', 'hoan_luc']
    when 'gop_y' then array['id', 'luc', 'ma_nguoi_dung', 'la_nhom', 'loai', 'sao', 'diem_nps', 'noi_dung', 'ma_luot',
      'ma_form', 'trang']
    else array['id', 'luc', 'ma_nguoi_thuc_hien', 'hanh_dong', 'doi_tuong', 'ma_doi_tuong', 'ly_do', 'chi_tiet']
  end;

  v_rows := case p_kind
    when 'tong_hop' then public.fn__export_tong_hop()
    when 'nguoi_dung' then public.fn__export_nguoi_dung(v_all, v_max + 1)
    when 'form' then public.fn__export_form(v_all, v_max + 1)
    when 'luot_dien' then public.fn__export_luot_dien(v_all, v_max + 1)
    when 'so_xu' then public.fn__export_so_xu(v_all, v_max + 1)
    when 'khieu_nai' then public.fn__export_khieu_nai(v_all, v_max + 1)
    when 'don_goi' then public.fn__export_don_goi(v_all, v_max + 1)
    when 'gop_y' then public.fn__export_gop_y(v_all, v_max + 1)
    else public.fn__export_nhat_ky(v_max + 1)
  end;

  v_n := jsonb_array_length(v_rows);
  if v_n > v_max then
    v_rows := v_rows - v_max;   -- bỏ dòng thứ 20.001 (chỉ số bắt đầu từ 0)
    v_n := v_max;
    v_trunc := true;
  end if;

  -- File có dữ liệu cá nhân: ghi ai xuất, loại nào, phạm vi, bao nhiêu dòng
  insert into public.audit_log (actor_id, action, entity, entity_id, details)
  values (v_admin, 'admin_export', 'export', null,
          jsonb_build_object('kind', p_kind, 'scope', v_scope, 'rows', v_n, 'truncated', v_trunc));

  return jsonb_build_object(
    'kind', p_kind,
    'scope', v_scope,
    'generated_at', public.fn__export_vn(now()),
    'columns', to_jsonb(v_cols),
    'rows', v_rows,
    'truncated', v_trunc);
end;
$$;

-- ============================================================================
-- Phần 4. Quyền
-- ============================================================================
revoke all on function public.fn__export_uid(uuid) from public, anon, authenticated;
revoke all on function public.fn__export_short(uuid, text) from public, anon, authenticated;
revoke all on function public.fn__export_vn(timestamptz) from public, anon, authenticated;
revoke all on function public.fn__export_clean(text) from public, anon, authenticated;
revoke all on function public.fn__export_list(jsonb) from public, anon, authenticated;
revoke all on function public.fn__export_pct(numeric, numeric) from public, anon, authenticated;
revoke all on function public.fn__export_kpi(text, text, text, numeric, text, numeric, numeric, text, numeric, numeric,
                                             text, text, text) from public, anon, authenticated;
revoke all on function public.fn__export_tong_hop() from public, anon, authenticated;
revoke all on function public.fn__export_nguoi_dung(boolean, integer) from public, anon, authenticated;
revoke all on function public.fn__export_form(boolean, integer) from public, anon, authenticated;
revoke all on function public.fn__export_luot_dien(boolean, integer) from public, anon, authenticated;
revoke all on function public.fn__export_so_xu(boolean, integer) from public, anon, authenticated;
revoke all on function public.fn__export_khieu_nai(boolean, integer) from public, anon, authenticated;
revoke all on function public.fn__export_don_goi(boolean, integer) from public, anon, authenticated;
revoke all on function public.fn__export_gop_y(boolean, integer) from public, anon, authenticated;
revoke all on function public.fn__export_nhat_ky(integer) from public, anon, authenticated;
-- Hàm chính tự chặn người không phải quản trị (fn__require_admin ở dòng đầu)
revoke all on function public.fn_admin_export(text, text) from public, anon, authenticated;
grant execute on function public.fn_admin_export(text, text) to authenticated;
