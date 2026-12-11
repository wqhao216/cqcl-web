-- =====================================================================================================
-- Fillback · Kiểm tra sức khỏe production trước khi BẬT thu tiền (Batch PG, Paid GO)
-- =====================================================================================================
-- CHẠY Ở ĐÂU: Supabase Dashboard → dự án production → SQL Editor → New query → dán TOÀN BỘ file → Run.
-- KHI NÀO: ngay trước Khối B (bật) trong docs/sql/paid-go-switch.sql, và mỗi sáng trong thời gian bán gói.
-- AN TOÀN: file chỉ ĐỌC. Toàn bộ nằm trong "begin; set transaction read only; ... rollback;".
--   Postgres từ chối mọi lệnh ghi trong giao dịch read only. File không đọc app_secrets, không in bí mật.
--   File không gọi hàm nào có ghi: chỉ đọc bảng và gọi các hàm stable/immutable (fn__pack_price, fn__pack_turns,
--   fn__turn_price, fn__boost_cap_used, fund_free_points).
-- KẾT QUẢ: MỘT bảng, mỗi dòng một kiểm tra: ma (PG01...), kiem_tra, dat (true/false), chi_tiet.
--   File chỉ có MỘT câu select, không có khối do. Nếu SQL Editor chỉ báo "Success. No rows returned":
--   bôi đen từ dòng "with" tới hết câu select cuối (trước "rollback;"), bấm Run lại.
--   Báo lỗi đỏ 'relation "cron.job" does not exist': extension pg_cron chưa bật, coi như PG01 và PG06 không đạt.
--
-- KHI dat = false (KHÔNG bật thu tiền; không sửa dữ liệu bằng SQL tay; chụp bảng kết quả, báo Hạo / Claude Code):
--   PG01 thiếu migration  → [Terminal VS Code] npx supabase db push --remote (từ main), chạy lại file này.
--   PG02 cấu hình gói sai → app_config hoặc hàm giá không khớp Product Document. Không sửa tay: báo lại để
--                            soạn migration. Khả năng cao là một file test chạy dở bị commit.
--   PG03 lệch sổ xu       → KHÔNG bật. Ghi user_id và chênh lệch (phụ lục P04 trong free-go-checks.sql).
--   PG04 số âm            → KHÔNG bật. Báo ngay, kèm dòng chi_tiet.
--   PG05 vượt mục tiêu    → KHÔNG bật. Báo ngay; không tự từ chối lượt đã chấp nhận.
--   PG06 cron không chạy  → KHÔNG bật: QR hết hạn, đóng giao và quyết toán đơn đều do cron. Làm theo
--                            docs/runbook-free-go.md mục 6; trong lúc chờ có thể [GitHub] Run workflow fillback-sync.
--   PG07 dữ liệu mua cũ   → báo nhóm quyết định cách xử lý (giống khối kiểm tra đầu migration b1a).
--   PG09 chưa có quản trị → chạy Khối A trong paid-go-switch.sql cho người trực thanh toán trước.
--   PG08, PG10, PG11      → luôn true, chỉ để đọc thông tin.
-- =====================================================================================================

begin;
set transaction read only;

with
-- ---------------------------------------------------------------- PG01. Migration thu tiền và cron đã chạy
pg01_need(version) as (
  values ('20261207090000'), ('20261207100000'), ('20261207110000')
),
pg01 as (
  select
    not exists (select 1 from pg01_need r
                where r.version not in (select m.version from supabase_migrations.schema_migrations m)) as dat,
    'cần: b1a_paid_turns, b1b_admin_orders_detail, pg_cron_scheduled | thiếu: '
    || coalesce((select string_agg(r.version, ', ' order by r.version) from pg01_need r
                 where r.version not in (select m.version from supabase_migrations.schema_migrations m)), 'không') as chi_tiet
),
-- ---------------------------------------------------------------- PG02. Cấu hình gói đúng Product Document
pg02_cfg as (
  select k.key, k.muc_tieu, c.value
  from (values ('boost_qr_minutes', 25), ('boost_delivery_days', 7), ('boost_supply_factor', 2),
               ('boost_system_cap', 5), ('boost_active_days', 3)) k(key, muc_tieu)
  left join public.app_config c on c.key = k.key
),
pg02_fn(ten, gia_tri, muc_tieu) as (
  values ('fn__pack_price()', public.fn__pack_price(), 45000),
         ('fn__pack_turns(1)', public.fn__pack_turns(1), 30),
         ('fn__pack_turns(2)', public.fn__pack_turns(2), 15),
         ('fn__pack_turns(3)', public.fn__pack_turns(3), 10),
         ('fn__turn_price(1)', public.fn__turn_price(1), 1500),
         ('fn__turn_price(2)', public.fn__turn_price(2), 3000),
         ('fn__turn_price(3)', public.fn__turn_price(3), 4500)
),
pg02 as (
  select
    (select bool_and(value is not distinct from muc_tieu) from pg02_cfg)
      and (select bool_and(gia_tri = muc_tieu) from pg02_fn) as dat,
    concat_ws(' | ',
      (select string_agg(key || '=' || coalesce(value::text, '(thiếu)')
                         || case when value is distinct from muc_tieu then ' (phải là ' || muc_tieu || ')' else '' end,
                         ', ' order by key) from pg02_cfg),
      (select string_agg(ten || '=' || gia_tri || case when gia_tri <> muc_tieu then ' (phải là ' || muc_tieu || ')' else '' end,
                         ', ' order by ten) from pg02_fn)
    ) as chi_tiet
),
-- ---------------------------------------------------------------- PG03. Sổ xu cân (chép logic FG04)
pg03_users as (
  select user_id from public.wallets
  union select user_id from public.point_batches
  union select user_id from public.point_transactions
),
pg03_diff as (
  select u.user_id,
         coalesce((select sum(t.amount) from public.point_transactions t where t.user_id = u.user_id), 0) as tong_giao_dich,
         coalesce((select sum(b.remaining) from public.point_batches b where b.user_id = u.user_id), 0) as tong_lo
  from pg03_users u
),
pg03 as (
  select not exists (select 1 from pg03_diff where tong_giao_dich <> tong_lo) as dat,
         'người có ví: ' || (select count(*) from pg03_users)
         || ' | tổng giao dịch ' || (select coalesce(sum(tong_giao_dich), 0) from pg03_diff)
         || ', tổng lô ' || (select coalesce(sum(tong_lo), 0) from pg03_diff)
         || ' | lệch (user_id: giao dịch - lô): '
         || coalesce((select string_agg(user_id::text || ': ' || (tong_giao_dich - tong_lo), '; ' order by user_id)
                      from pg03_diff where tong_giao_dich <> tong_lo), 'không') as chi_tiet
),
-- ---------------------------------------------------------------- PG04. Không số âm (chép logic FG05, gồm suất Paid của đơn)
pg04_neg as (
  select 'lô ' || b.id::text || ' remaining ' || b.remaining as dong
    from public.point_batches b where b.remaining < 0
  union all
  select 'phân bổ quỹ ' || f.id::text || ' points_remaining ' || f.points_remaining
    from public.fund_allocations f where f.points_remaining < 0
  union all
  select 'quỹ trống form ' || s.id::text || ' = ' || public.fund_free_points(s.id)
    from public.surveys s
    where exists (select 1 from public.fund_allocations f where f.survey_id = s.id)
      and public.fund_free_points(s.id) < 0
  union all
  -- Suất Paid còn lại của đơn: số lượt đã bán trừ số lượt đang giữ suất (cùng điều kiện fn__order_slots_left, không chặn ở 0)
  select 'suất đơn ' || o.id::text || ' = ' || (o.turns - (
           select count(*) from public.turns t
           where t.order_id = o.id
             and (   (t.status = 'filling' and t.hold_until >= now())
                  or t.status in ('pending_review', 'ops_review', 'disputed', 'accepted')
                  or (t.status = 'rejected' and t.dispute_until > now()))))
    from public.boost_orders o
    where o.turns - (
           select count(*) from public.turns t
           where t.order_id = o.id
             and (   (t.status = 'filling' and t.hold_until >= now())
                  or t.status in ('pending_review', 'ops_review', 'disputed', 'accepted')
                  or (t.status = 'rejected' and t.dispute_until > now()))) < 0
),
pg04 as (
  select not exists (select 1 from pg04_neg) as dat,
         'đã xét lô xu, phân bổ quỹ, quỹ trống của form, suất Paid còn lại của đơn | âm: '
         || coalesce((select string_agg(dong, '; ') from pg04_neg), 'không') as chi_tiet
),
-- ---------------------------------------------------------------- PG05. Lượt chấp nhận không vượt mục tiêu (chép logic FG06)
pg05_over as (
  select 'form ' || s.id::text || ' free ' || count(t.id) || '/' || s.turns_needed as dong
  from public.surveys s
  join public.turns t on t.survey_id = s.id and t.status = 'accepted' and t.source = 'free'
  group by s.id, s.turns_needed
  having count(t.id) > coalesce(s.turns_needed, 0)
  union all
  select 'đơn ' || o.id::text || ' ' || count(t.id) || '/' || o.turns
  from public.boost_orders o
  join public.turns t on t.order_id = o.id and t.status = 'accepted'
  group by o.id, o.turns
  having count(t.id) > o.turns
),
pg05 as (
  select not exists (select 1 from pg05_over) as dat,
         'form có lượt chấp nhận: ' || (select count(distinct t.survey_id) from public.turns t where t.status = 'accepted')
         || ' | vượt: ' || coalesce((select string_agg(dong, '; ') from pg05_over), 'không') as chi_tiet
),
-- ---------------------------------------------------------------- PG06. Cron chạy đều
-- Cách đọc giống docs/runbook-free-go.md mục 6 (cron.job, cron.job_run_details) và FG10 (public.job_runs).
pg06_job as (
  select j.jobid, j.active from cron.job j where j.jobname = 'fillback-deadlines'
),
pg06_last as (
  select d.status, d.start_time, d.return_message
  from cron.job_run_details d join pg06_job j on j.jobid = d.jobid
  order by d.start_time desc limit 1
),
pg06_runs as (
  select * from public.job_runs order by started_at desc limit 5
),
pg06 as (
  select
    (select count(*) from pg06_job) = 1
      and coalesce((select bool_and(active) from pg06_job), false)
      and coalesce((select start_time >= now() - interval '10 minutes' and status = 'succeeded' from pg06_last), false)
      and not exists (select 1 from pg06_runs where error is not null) as dat,
    concat_ws(' | ',
      'job fillback-deadlines: ' || case (select count(*) from pg06_job) when 0 then 'không có'
                                    else (select case when active then 'active' else 'TẮT' end from pg06_job limit 1) end,
      'lần chạy cron gần nhất: ' || coalesce((select to_char(start_time at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM') || ' giờ VN, '
                                                     || status from pg06_last), '(chưa có)'),
      'job_runs 5 lần gần nhất có lỗi: ' || (select count(*) from pg06_runs where error is not null),
      'lỗi gần nhất: ' || coalesce((select left(error, 100) from pg06_runs where error is not null order by started_at desc limit 1), 'không')
    ) as chi_tiet
),
-- ---------------------------------------------------------------- PG07. Không còn dữ liệu mua kiểu cũ
-- Cùng điều kiện khối kiểm tra đầu migration b1a (Phần 0).
pg07_counts as (
  select
    (select count(*) from public.purchase_requests where status = 'paid') as don_cu_da_tra,
    (select count(*) from public.point_batches b where b.source = 'purchased' and b.remaining > 0) as lo_purchased,
    (select count(*) from public.fund_allocations f join public.point_batches b on b.id = f.batch_id
      where b.source = 'purchased' and f.points_remaining > 0) as quy_tu_lo_purchased
),
pg07 as (
  select don_cu_da_tra = 0 and lo_purchased = 0 and quy_tu_lo_purchased = 0 as dat,
         'đơn mua kiểu cũ đã trả: ' || don_cu_da_tra || ' | lô purchased còn xu: ' || lo_purchased
         || ' | quỹ form lấy từ lô purchased còn xu: ' || quy_tu_lo_purchased as chi_tiet
  from pg07_counts
),
-- ---------------------------------------------------------------- PG08. Đơn gói hiện có (thông tin)
pg08 as (
  select true as dat,
         'đơn theo trạng thái: ' || coalesce((select string_agg(status || '=' || n, ', ' order by status)
                                               from (select status, count(*) as n from public.boost_orders group by status) x), 'chưa có đơn')
         || ' | gói đang chiếm trần: ' || public.fn__boost_cap_used() || '/'
         || coalesce((select value::text from public.app_config where key = 'boost_system_cap'), '?') as chi_tiet
),
-- ---------------------------------------------------------------- PG09. Có người xác nhận tiền
pg09 as (
  select exists (select 1 from public.profiles where is_admin) as dat,
         'quản trị: ' || (select count(*) from public.profiles where is_admin)
         || coalesce(' (' || (select string_agg(email, ', ' order by email) from public.profiles where is_admin) || ')', '') as chi_tiet
),
-- ---------------------------------------------------------------- PG10. Trạng thái cờ thu tiền (thông tin)
pg10 as (
  select true as dat,
         'app_settings.paid_enabled = ' || coalesce((select value from public.app_settings where name = 'paid_enabled'), '(không có dòng, app coi là false)')
         || ' | trên Vercel: NEXT_PUBLIC_PAID_ENABLED phải khớp (xem docs/env-checklist.md)' as chi_tiet
),
-- ---------------------------------------------------------------- PG11. Nguồn cung hôm nay (thông tin)
-- Dùng đúng điều kiện của public.fn__boost_supply (migration b1a, Phần 4) cho một form KHÔNG đặt tiêu chí:
--   giữ: đã onboard; không phải thành viên nhóm; không phải tài khoản test; có ít nhất 1 lần bấm Bắt đầu
--        trong boost_active_days ngày gần nhất.
--   bỏ (vì gắn với một form cụ thể): khác người đăng form; không nằm trong danh sách email loại trừ của form;
--        khớp tiêu chí trường, năm, nhóm ngành; chưa có lượt ở form đó; không trượt câu sàng lọc của form đó;
--        suất Paid còn trống của form (open_paid_slots).
--   Vì vậy số thật lúc mua thường thấp hơn N: ít nhất trừ chính người đăng nếu người đó cũng hay điền form.
-- Đủ cung khi: N >= boost_supply_factor × (số lượt mua + suất Paid còn trống của form).
pg11_cfg as (
  select coalesce((select value from public.app_config where key = 'boost_active_days'), 3) as days,
         coalesce((select value from public.app_config where key = 'boost_supply_factor'), 2) as factor,
         coalesce((select value from public.app_config where key = 'boost_system_cap'), 5) as cap
),
pg11_n as (
  select count(*)::integer as n
  from public.profiles p, pg11_cfg c
  where p.onboarded_at is not null
    and not p.is_team_member and not p.is_test
    and exists (select 1 from public.turns t2 where t2.filler_id = p.id
                and t2.started_at > now() - make_interval(days => c.days))
),
pg11 as (
  select true as dat,
         'người điền đang hoạt động N=' || n.n || ' (trong ' || c.days || ' ngày)'
         || ' | lượt tối đa cho 1 form không tiêu chí = floor(N/' || c.factor || ') = ' || (n.n / c.factor)
         || ' | gói mua được (tối đa 5/đơn, còn ' || greatest(0, c.cap - public.fn__boost_cap_used()) || ' gói trong trần): Ngắn '
         || least(5, (n.n / c.factor) / public.fn__pack_turns(1))
         || ', Vừa ' || least(5, (n.n / c.factor) / public.fn__pack_turns(2))
         || ', Dài ' || least(5, (n.n / c.factor) / public.fn__pack_turns(3)) as chi_tiet
  from pg11_n n, pg11_cfg c
)
select ma, kiem_tra, dat, left(chi_tiet, 300) as chi_tiet
from (
            select 'PG01' as ma, 'Đã chạy migration b1a, b1b, pg_cron_scheduled' as kiem_tra, dat, chi_tiet from pg01
  union all select 'PG02', 'Cấu hình gói đúng Product Document: QR 25 phút (QR1), giao 7 ngày, cung gấp 2, trần 5 gói, hoạt động 3 ngày, 45.000đ, 30/15/10 lượt', dat, chi_tiet from pg02
  union all select 'PG03', 'Sổ xu cân: tổng giao dịch = tổng xu còn trong các lô, theo từng người', dat, chi_tiet from pg03
  union all select 'PG04', 'Không có số dư âm, quỹ âm hay suất Paid âm', dat, chi_tiet from pg04
  union all select 'PG05', 'Số lượt được chấp nhận không vượt mục tiêu (form Free, đơn Paid)', dat, chi_tiet from pg05
  union all select 'PG06', 'Cron fillback-deadlines active, chạy thành công trong 10 phút qua, job_runs 5 lần gần nhất không lỗi', dat, chi_tiet from pg06
  union all select 'PG07', 'Không còn dữ liệu mua gói kiểu cũ (đơn đã trả, lô purchased còn xu)', dat, chi_tiet from pg07
  union all select 'PG08', 'Đơn gói hiện có và số gói đang chiếm trần (thông tin)', dat, chi_tiet from pg08
  union all select 'PG09', 'Có ít nhất 1 tài khoản quản trị để xác nhận tiền', dat, chi_tiet from pg09
  union all select 'PG10', 'Trạng thái cờ thu tiền trong database (thông tin)', dat, chi_tiet from pg10
  union all select 'PG11', 'Nguồn cung hôm nay cho form không đặt tiêu chí (thông tin)', dat, chi_tiet from pg11
) x
order by ma;

rollback;
