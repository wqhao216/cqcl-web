-- Batch EX2 · 12/12/2026 · Chỉ số gia hạn form và đăng lại form trong dữ liệu xuất quản trị.
-- Chạy SAU 20261210130000_ex1_admin_export.sql, 20261211090000_gh1_extend_survey.sql, 20261212090000_gh2_extend_review.sql.
--
-- Chỉ thêm số liệu để đọc: không đổi luồng gia hạn, xu, quỹ, đơn hay trạng thái form. Không bảng mới, không ghi dữ liệu
-- nghiệp vụ. Cột cũ giữ nguyên tên và thứ tự; cột mới chỉ THÊM vào cuối.
--
-- Định nghĩa (Hạo chốt 12/12):
--   * Gia hạn có hiệu lực: dòng survey_extensions có status 'applied' (GH1, gia hạn ngay) hoặc 'approved' (GH2, đã duyệt).
--     Thời điểm có hiệu lực = coalesce(reviewed_at, created_at): gia hạn ngay thì lúc tạo, yêu cầu kèm sửa thì lúc duyệt.
--     Yêu cầu 'review' còn pending, returned, rejected, cancelled chỉ đếm ở so_yeu_cau_gia_han_sua và EXT5.
--   * Đăng lại form: cùng người đăng có từ 2 form trở lên cùng surveys.form_key (kể cả form đã bỏ, đã đóng), đếm trong
--     phạm vi đang xuất. form_key null thì không tính.
--   * Phạm vi thật như EX1: bỏ tài khoản thành viên nhóm, tài khoản test, form test, form seed.
--
-- Mã KPI: tiền tố EXT (EXT1 tới EXT8), không dùng GH1 tới GH8 vì GH1, GH2 đã là tên batch Gia hạn form và Gia hạn kèm sửa
-- (CLAUDE.md, docs, code), và ghi chú mỗi dòng nhắc tới batch GH1.
--
-- Phần 1. fn__export_form: thêm 8 cột cuối (chép nguyên EX1, chỉ thêm CTE ex, rv, wd, fk và 8 giá trị cuối).
-- Phần 2. fn__export_nguoi_dung: thêm 3 cột cuối (chép nguyên EX1, chỉ thêm CTE eg, rp và 3 giá trị cuối).
-- Phần 3. fn__export_gia_han_dem() (số đếm), fn__export_gia_han_kpi(jsonb) (8 dòng KPI, hàm thuần),
--         fn__export_gia_han(): khối KPI "Gia hạn và đăng lại" và 2 số đếm theo ngày.
--         fn__export_tong_hop_ex2(): kết quả fn__export_tong_hop() của EX1 (KHÔNG sửa) chèn khối mới ngay sau
--         "Số liệu nền", số đếm theo ngày mới ở cuối, nhóm "Theo ngày (gia hạn)".
-- Phần 4. fn_admin_export: chép nguyên EX1, chỉ thêm tên cột vào cuối v_cols của nguoi_dung, form và gọi
--         fn__export_tong_hop_ex2 thay cho fn__export_tong_hop.
-- Chạy lại không lỗi (create or replace).


-- ============================================================================
-- Phần 1. form: 8 cột mới ở cuối
-- ============================================================================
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
  -- EX2: gia hạn có hiệu lực của mỗi form
  ex as (select e.survey_id, count(*) as n,
                count(*) filter (where e.before_status = 'closed') as n_dong,
                sum(e.add_turns) as them,
                min(coalesce(e.reviewed_at, e.created_at)) as dau
         from public.survey_extensions e
         where e.status in ('applied', 'approved') and e.survey_id in (select id from s)
         group by e.survey_id),
  -- EX2: yêu cầu gia hạn kèm sửa (mọi trạng thái)
  rv as (select e.survey_id, count(*) as n from public.survey_extensions e
         where e.kind = 'review' and e.survey_id in (select id from s) group by e.survey_id),
  -- EX2: số lần rút về Nháp (Batch ED1 ghi audit_log survey_withdraw)
  wd as (select a.entity_id as survey_id, count(*) as n from public.audit_log a
         where a.action = 'survey_withdraw' and a.entity = 'survey' and a.entity_id in (select id from s)
         group by a.entity_id),
  -- EX2: số form cùng người đăng cùng mã form, trong phạm vi đang xuất
  fk as (select s.poster_id, s.form_key, count(*) as n from s where s.form_key is not null group by s.poster_id, s.form_key),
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
             public.fn__boost_left(s.id),
             -- EX2 (8 cột cuối)
             coalesce(ex.n, 0),
             coalesce(ex.n_dong, 0),
             coalesce(ex.them, 0),
             public.fn__export_vn(ex.dau),
             coalesce(rv.n, 0),
             -- Lượt được chấp nhận sau lần gia hạn đầu tiên, cùng mốc decided_at như t10 và H9 của EX1
             case when ex.dau is not null
                  then (select count(*) from t x where x.survey_id = s.id and x.status = 'accepted'
                          and x.decided_at > ex.dau) end,
             coalesce(wd.n, 0),
             fk.n) as j,
           row_number() over (order by s.created_at, s.id) as o
    from s
    join public.profiles pp on pp.id = s.poster_id
    left join ts on ts.survey_id = s.id
    left join td on td.survey_id = s.id
    left join t10 on t10.survey_id = s.id
    left join ex on ex.survey_id = s.id
    left join rv on rv.survey_id = s.id
    left join wd on wd.survey_id = s.id
    left join fk on fk.poster_id = s.poster_id and fk.form_key = s.form_key
    order by s.created_at, s.id
    limit p_limit)
  select coalesce(jsonb_agg(r.j order by r.o), '[]'::jsonb) from r;
$$;


-- ============================================================================
-- Phần 2. nguoi_dung: 3 cột mới ở cuối
-- ============================================================================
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
  -- EX2: gia hạn có hiệu lực trên form trong phạm vi, theo người đăng
  eg as (select s.poster_id, count(distinct e.survey_id) as f, count(*) as n
         from public.survey_extensions e join s on s.id = e.survey_id
         where e.status in ('applied', 'approved')
         group by s.poster_id),
  -- EX2: số lần đăng lại cùng mã form = tổng (số form cùng mã − 1) của các mã có từ 2 form
  rp as (select k.poster_id, sum(k.n - 1) as d
         from (select s.poster_id, s.form_key, count(*) as n from s where s.form_key is not null
               group by s.poster_id, s.form_key) k
         where k.n >= 2
         group by k.poster_id),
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
             coalesce(px.hh, 0), coalesce(px.du, 0) - coalesce(pb.con, 0),
             -- EX2 (3 cột cuối)
             coalesce(eg.f, 0), coalesce(eg.n, 0), coalesce(rp.d, 0)) as j,
           row_number() over (order by p.created_at, p.id) as o
    from public.profiles p
    left join fs on fs.poster_id = p.id
    left join ft on ft.filler_id = p.id
    left join fd on fd.filler_id = p.id
    left join px on px.user_id = p.id
    left join pb on pb.user_id = p.id
    left join eg on eg.poster_id = p.id
    left join rp on rp.poster_id = p.id
    where p.id in (select id from u)
    order by p.created_at, p.id
    limit p_limit)
  select coalesce(jsonb_agg(r.j order by r.o), '[]'::jsonb) from r;
$$;


-- ============================================================================
-- Phần 3. tong_hop: khối "Gia hạn và đăng lại" và số đếm theo ngày
-- ============================================================================
-- Số đếm của khối "Gia hạn và đăng lại" và số theo ngày. Luôn phạm vi thật, ru/sv/tt giống hệt câu Q12 của EX1.
-- Thời điểm có hiệu lực của một lần gia hạn = coalesce(reviewed_at, created_at).
create or replace function public.fn__export_gia_han_dem()
returns jsonb language sql stable set search_path = '' as $$
  with
  ru as (select p.* from public.profiles p where not p.is_team_member and not p.is_test),
  sv as (select s.* from public.surveys s where not s.is_test and not s.is_seed and s.poster_id in (select id from ru)),
  tt as (select t.* from public.turns t join sv s on s.id = t.survey_id where t.filler_id in (select id from ru)),
  ex as (select e.*, coalesce(e.reviewed_at, e.created_at) as hieu_luc
         from public.survey_extensions e
         where e.status in ('applied', 'approved') and e.survey_id in (select id from sv)),
  f  as (select ex.survey_id, ex.poster_id, min(ex.hieu_luc) as dau from ex group by ex.survey_id, ex.poster_id),
  rq as (select e.* from public.survey_extensions e where e.kind = 'review' and e.survey_id in (select id from sv)),
  k  as (select sv.poster_id, sv.form_key, count(*) as n from sv where sv.form_key is not null
         group by sv.poster_id, sv.form_key),
  gui as (select sv.poster_id, count(*) as n from sv where sv.submitted_at is not null group by sv.poster_id)
  select jsonb_build_object(
    'form_mo',          (select count(*) from sv where opened_at is not null),
    'form_gh',          (select count(*) from f),
    'lan_gh',           (select count(*) from ex),
    'lan_gh_dong',      (select count(*) from ex where before_status = 'closed'),
    'form_them_luot',   (select count(*) from f where exists (select 1 from tt t where t.survey_id = f.survey_id
                                                                and t.status = 'accepted' and t.decided_at > f.dau)),
    'yc',               (select count(*) from rq),
    'yc_duyet',         (select count(*) from rq where status = 'approved'),
    'yc_tra',           (select count(*) from rq where status = 'returned'),
    'yc_tu_choi',       (select count(*) from rq where status = 'rejected'),
    'yc_cho',           (select count(*) from rq where status = 'pending'),
    'yc_rut',           (select count(*) from rq where status = 'cancelled'),
    'nguoi_gh',         (select count(distinct poster_id) from f),
    'nguoi_co_form_mo', (select count(distinct poster_id) from sv where opened_at is not null),
    -- Người đăng lại: có mã form từ 2 form trở lên, và (để tử số nằm trong mẫu số) đã có form thật gửi duyệt
    'nguoi_dang_lai',   (select count(distinct k.poster_id) from k where k.n >= 2
                           and k.poster_id in (select poster_id from gui)),
    'nguoi_gui',        (select count(*) from gui),
    'nguoi_2_form',     (select count(*) from gui where n >= 2),
    'ngay', (select coalesce(jsonb_agg(jsonb_build_object(
                      'ngay', to_char(d.ngay, 'YYYY-MM-DD'),
                      'gia_han_trong_ngay', (select count(*) from ex
                                               where (ex.hieu_luc at time zone 'Asia/Ho_Chi_Minh')::date = d.ngay),
                      'rut_form_trong_ngay', (select count(*) from public.audit_log a
                                                where a.action = 'survey_withdraw' and a.entity = 'survey'
                                                  and a.entity_id in (select id from sv)
                                                  and (a.created_at at time zone 'Asia/Ho_Chi_Minh')::date = d.ngay))
                    order by d.ngay), '[]'::jsonb)
             from (select g::date as ngay
                   from generate_series(date '2026-12-06', (now() at time zone 'Asia/Ho_Chi_Minh')::date,
                                        interval '1 day') g) d));
$$;

-- 8 dòng KPI từ số đếm (hàm thuần, test gọi thẳng được với mẫu số 0).
-- Không ngưỡng: chieu, nguong trống; dat = tham_chieu, riêng mẫu số 0 thì để fn__export_kpi tự ra khong_co_so
-- (p_dat null); gia_tri trống vì fn__export_pct không chia cho 0.
-- fn__export_kpi luôn đặt cột nhom = 'KPI': đổi thành tên khối để không lẫn với 14 KPI có ngưỡng của EX1.
create or replace function public.fn__export_gia_han_kpi(p jsonb)
returns jsonb language sql immutable set search_path = '' as $$
  select jsonb_agg(jsonb_set(x.j, '{0}', to_jsonb(v.nhom)) order by x.n)
  from (select 'Gia hạn và đăng lại'::text as nhom,
               'Gia hạn có từ 11/12/2026 (GH1); số theo dõi, chưa có ngưỡng'::text as note,
               coalesce((p ->> 'form_mo')::numeric, 0) as form_mo,
               coalesce((p ->> 'form_gh')::numeric, 0) as form_gh,
               coalesce((p ->> 'lan_gh')::numeric, 0) as lan_gh,
               coalesce((p ->> 'lan_gh_dong')::numeric, 0) as lan_gh_dong,
               coalesce((p ->> 'form_them_luot')::numeric, 0) as form_them_luot,
               coalesce((p ->> 'yc')::numeric, 0) as yc,
               coalesce((p ->> 'nguoi_gh')::numeric, 0) as nguoi_gh,
               coalesce((p ->> 'nguoi_co_form_mo')::numeric, 0) as nguoi_co_form_mo,
               coalesce((p ->> 'nguoi_dang_lai')::numeric, 0) as nguoi_dang_lai,
               coalesce((p ->> 'nguoi_gui')::numeric, 0) as nguoi_gui,
               coalesce((p ->> 'nguoi_2_form')::numeric, 0) as nguoi_2_form,
               format('Được duyệt %s, trả về %s, từ chối %s, đang chờ %s, đã rút %s. ',
                      coalesce(p ->> 'yc_duyet', '0'), coalesce(p ->> 'yc_tra', '0'), coalesce(p ->> 'yc_tu_choi', '0'),
                      coalesce(p ->> 'yc_cho', '0'), coalesce(p ->> 'yc_rut', '0')) as yc_tach) v
  cross join lateral (values
    (1, public.fn__export_kpi('EXT1', 'Form đã gia hạn', v.nhom,
          public.fn__export_pct(v.form_gh, v.form_mo), '%', v.form_gh, v.form_mo, null, null, null, null,
          case when v.form_mo > 0 then 'tham_chieu' end,
          'Mẫu số = form thật đã mở (c08_form_mo). ' || v.note)),
    (2, public.fn__export_kpi('EXT2', 'Tổng lần gia hạn có hiệu lực', v.nhom,
          v.lan_gh, 'lần', v.lan_gh, null, null, null, null, null, 'tham_chieu',
          'Gia hạn ngay (applied) và yêu cầu kèm sửa đã duyệt (approved). ' || v.note)),
    (3, public.fn__export_kpi('EXT3', 'Gia hạn khi form đã đóng', v.nhom,
          public.fn__export_pct(v.lan_gh_dong, v.lan_gh), '%', v.lan_gh_dong, v.lan_gh, null, null, null, null,
          case when v.lan_gh > 0 then 'tham_chieu' end,
          'Mẫu số = EXT2. ' || v.note)),
    (4, public.fn__export_kpi('EXT4', 'Form có thêm lượt được chấp nhận sau gia hạn', v.nhom,
          public.fn__export_pct(v.form_them_luot, v.form_gh), '%', v.form_them_luot, v.form_gh, null, null, null, null,
          case when v.form_gh > 0 then 'tham_chieu' end,
          'Lượt được chấp nhận (theo lúc quyết định) sau lần gia hạn đầu tiên; mẫu số = tử số EXT1. ' || v.note)),
    (5, public.fn__export_kpi('EXT5', 'Yêu cầu gia hạn kèm sửa đã gửi', v.nhom,
          v.yc, 'yêu cầu', v.yc, null, null, null, null, null, 'tham_chieu', v.yc_tach || v.note)),
    (6, public.fn__export_kpi('EXT6', 'Người đăng gia hạn ít nhất 1 form', v.nhom,
          public.fn__export_pct(v.nguoi_gh, v.nguoi_co_form_mo), '%', v.nguoi_gh, v.nguoi_co_form_mo, null, null, null,
          null, case when v.nguoi_co_form_mo > 0 then 'tham_chieu' end,
          'Mẫu số = người đăng có form thật đã mở. ' || v.note)),
    (7, public.fn__export_kpi('EXT7', 'Người đăng lại form cùng link', v.nhom,
          public.fn__export_pct(v.nguoi_dang_lai, v.nguoi_gui), '%', v.nguoi_dang_lai, v.nguoi_gui, null, null, null,
          null, case when v.nguoi_gui > 0 then 'tham_chieu' end,
          'Có từ 2 form cùng form_key (kể cả form đã bỏ, đã đóng); mẫu số = người đăng có form thật đã gửi duyệt (c07). '
            || v.note)),
    (8, public.fn__export_kpi('EXT8', 'Người đăng từ 2 form thật trở lên', v.nhom,
          public.fn__export_pct(v.nguoi_2_form, v.nguoi_gui), '%', v.nguoi_2_form, v.nguoi_gui, null, null, null,
          null, case when v.nguoi_gui > 0 then 'tham_chieu' end,
          'Từ 2 form thật đã gửi duyệt, cùng link hoặc không; cùng mẫu số EXT7. ' || v.note))
  ) x(n, j);
$$;

-- Trả {kpi: [8 dòng], ngay: [2 dòng mỗi ngày từ 06/12]}
create or replace function public.fn__export_gia_han()
returns jsonb language plpgsql stable set search_path = '' as $$
declare
  c      jsonb := public.fn__export_gia_han_dem();
  v_ngay jsonb;
begin
  -- Mỗi ngày 2 dòng, cùng cách tính ngày giờ Việt Nam như khối Theo ngày của EX1
  select coalesce(jsonb_agg(jsonb_build_array('Theo ngày (gia hạn)', x.ma, x.ten, d.o ->> 'ngay', (d.o ->> x.ma)::numeric,
                                              x.dv, null, null, null, null, null, null, null, x.gc) order by d.n, x.n),
                  '[]'::jsonb)
    into v_ngay
  from jsonb_array_elements(c -> 'ngay') with ordinality d(o, n)
  cross join (values
    (1, 'gia_han_trong_ngay', 'Lần gia hạn có hiệu lực trong ngày', 'lần', 'Gia hạn có từ 11/12/2026 (GH1)'),
    (2, 'rut_form_trong_ngay', 'Lần rút form về Nháp trong ngày', 'lần', 'Rút về Nháp có từ 09/12/2026 (ED1)')
  ) x(n, ma, ten, dv, gc);

  return jsonb_build_object('kpi', coalesce(public.fn__export_gia_han_kpi(c), '[]'::jsonb), 'ngay', v_ngay);
end;
$$;

-- tong_hop của EX2: các khối của EX1 giữ nguyên nội dung và thứ tự; khối "Gia hạn và đăng lại" ngay sau
-- "Số liệu nền"; "Theo ngày (gia hạn)" ở cuối (tên khối riêng để khối "Theo ngày" của EX1 vẫn đúng 5 dòng mỗi ngày).
create or replace function public.fn__export_tong_hop_ex2()
returns jsonb language plpgsql stable set search_path = '' as $$
declare
  v_old jsonb := public.fn__export_tong_hop();
  v_new jsonb := public.fn__export_gia_han();
begin
  return coalesce((select jsonb_agg(r.v order by r.n) from jsonb_array_elements(v_old) with ordinality r(v, n)
                   where r.v ->> 0 in ('KPI', 'Số liệu nền')), '[]'::jsonb)
      || (v_new -> 'kpi')
      || coalesce((select jsonb_agg(r.v order by r.n) from jsonb_array_elements(v_old) with ordinality r(v, n)
                   where r.v ->> 0 not in ('KPI', 'Số liệu nền')), '[]'::jsonb)
      || (v_new -> 'ngay');
end;
$$;


-- ============================================================================
-- Phần 4. Hàm chính: chép nguyên EX1, chỉ thêm cột cuối và gọi fn__export_tong_hop_ex2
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
      'xu_mua', 'xu_admin_dieu_chinh', 'xu_het_han', 'lech_so_xu',
      -- EX2
      'so_form_da_gia_han', 'so_lan_gia_han', 'so_lan_dang_lai_cung_ma']
    when 'form' then array['ma_form', 'share_slug', 'tieu_de', 'trang_thai', 'cach_dien', 'ma_nguoi_dang', 'la_nhom_dang',
      'la_test', 'la_seed', 'da_bo', 'phut_khai', 'phut_duyet', 'xu_moi_luot', 'muc_tieu_luot', 'han_chot',
      'gui_duyet_luc', 'duyet_luc', 'mo_luc', 'dong_luc', 'ly_do_tam_dung', 'ly_do_dong', 'muc_tieu_truong',
      'muc_tieu_nam', 'muc_tieu_nganh', 'so_cau_sang_loc', 'co_cau_kiem_tra', 'luot_bat_dau', 'luot_da_gui',
      'luot_cho_doi_soat', 'luot_da_duyet', 'luot_bi_tu_choi', 'luot_khieu_nai', 'luot_het_gio_giu', 'luot_goi',
      'ty_le_duyet', 'phut_gui_toi_duyet', 'gio_mo_toi_luot_dau', 'gio_mo_toi_du_10', 'dat_10_trong_72h',
      'suat_free_con', 'suat_goi_con',
      -- EX2
      'so_lan_gia_han', 'so_lan_gia_han_dong', 'luot_them_gia_han', 'gia_han_dau_luc', 'so_yeu_cau_gia_han_sua',
      'luot_duyet_sau_gia_han', 'so_lan_rut_ve_nhap', 'so_form_cung_ma']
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
    when 'tong_hop' then public.fn__export_tong_hop_ex2()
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
-- Phần 5. Quyền: hàm phụ không cấp cho ai; hàm chính chỉ authenticated (tự chặn người không phải quản trị)
-- ============================================================================
revoke all on function public.fn__export_form(boolean, integer) from public, anon, authenticated;
revoke all on function public.fn__export_nguoi_dung(boolean, integer) from public, anon, authenticated;
revoke all on function public.fn__export_gia_han_dem() from public, anon, authenticated;
revoke all on function public.fn__export_gia_han_kpi(jsonb) from public, anon, authenticated;
revoke all on function public.fn__export_gia_han() from public, anon, authenticated;
revoke all on function public.fn__export_tong_hop_ex2() from public, anon, authenticated;
revoke all on function public.fn_admin_export(text, text) from public, anon, authenticated;
grant execute on function public.fn_admin_export(text, text) to authenticated;
