-- =====================================================================================================
-- Fillback · FG16: chỉ số quản trị (fn_admin_metrics) chạy được với phiên quản trị (Batch FG-fix)
-- =====================================================================================================
-- CHẠY Ở ĐÂU: Supabase SQL Editor production → New query → dán TOÀN BỘ file → Run. Chạy sau free-go-checks.sql.
-- AN TOÀN: chỉ ĐỌC, bọc trong "begin; set transaction read only; ... rollback;". Không có khối do, không tạo
--   bảng hay hàm. fn_admin_metrics là hàm stable (chỉ đọc).
-- CÁCH LÀM: câu 1 đặt biến phiên tạm request.jwt.claims bằng id của quản trị tạo sớm nhất, để auth.uid() trong
--   hàm trả về người đó (giống khi quản trị mở /admin). Biến này chỉ sống trong giao dịch, mất khi rollback.
--   Câu 2 chỉ gọi fn_admin_metrics khi có quản trị.
-- KẾT QUẢ: 1 dòng: ma, kiem_tra, dat, chi_tiet.
--   dat = true                 → trang /admin đọc được số liệu.
--   dat = false                → đọc chi_tiet (ví dụ chưa có tài khoản nào is_admin = true: đặt quản trị trước Free GO).
--   SQL Editor báo lỗi đỏ      → coi là FG16 không đạt: trang /admin sẽ lỗi. Chép nguyên văn lỗi, báo Claude Code.
--   Chỉ thấy "Success. No rows returned" → bôi đen câu 2 (từ "with" tới dấu chấm phẩy) cùng câu 1, bấm Run lại.
-- =====================================================================================================

begin;
set transaction read only;

-- Câu 1. Giả lập phiên quản trị (rỗng nếu không có quản trị)
select set_config('request.jwt.claims',
         coalesce((select json_build_object('sub', p.id, 'role', 'authenticated')::text
                   from public.profiles p where p.is_admin order by p.created_at limit 1), ''), true) as claims,
       set_config('request.jwt.claim.sub',
         coalesce((select p.id::text from public.profiles p where p.is_admin order by p.created_at limit 1), ''), true) as sub;

-- Câu 2. Gọi hàm khi có quản trị
with quan_tri as (
  select p.id from public.profiles p where p.is_admin order by p.created_at limit 1
),
ket_qua as (
  select case when exists (select 1 from quan_tri) then public.fn_admin_metrics() end as res
)
select 'FG16' as ma,
       'fn_admin_metrics chạy được với phiên quản trị' as kiem_tra,
       k.res is not null as dat,
       left(case
              when not exists (select 1 from quan_tri)
                then 'loi: không có tài khoản nào is_admin = true, chưa gọi hàm'
              when k.res is null
                then 'loi: hàm trả về null'
              else 'ok: trả về các khóa '
                   || coalesce((select string_agg(x, ', ' order by x) from jsonb_object_keys(k.res) x), '(rỗng)')
            end, 300) as chi_tiet
from ket_qua k;

rollback;
