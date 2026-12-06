-- =====================================================================================================
-- Fillback · Công tắc Paid GO (Batch PG)
-- =====================================================================================================
-- CHẠY Ở ĐÂU: Supabase Dashboard → dự án production → SQL Editor → New query.
-- CHẠY ĐÚNG MỘT KHỐI MỖI LẦN. File có 3 khối độc lập:
--   Khối A. Cấp quyền quản trị cho người trực thanh toán.
--   Khối B. BẬT thu tiền (app_settings.paid_enabled = 'true').
--   Khối C. TẮT KHẨN CẤP thu tiền (app_settings.paid_enabled = 'false').
-- Cách chạy một khối: dán cả file, sửa các dòng "ĐIỀN" trong khối cần chạy, bôi đen từ dòng "begin;" tới
--   dòng "commit;" của khối đó, bấm Run (SQL Editor chỉ chạy phần đang bôi đen).
--   Lỡ bấm Run cả file: các khối chưa điền sẽ báo lỗi PG_SWITCH_INPUT và dừng ở đó, không đổi gì thêm.
--   Khối đã chạy xong trước chỗ lỗi thì đã lưu: xem bảng kết quả của nó, không chạy lại.
-- AN TOÀN:
--   Mỗi khối là một giao dịch "begin; do $$...$$; select ...; commit;". Sai bất kỳ điều kiện nào thì khối
--   báo lỗi đỏ, Postgres hủy cả giao dịch, không có gì được lưu.
--   Chạy lại một khối đã chạy thì không đổi gì và không ghi thêm nhật ký (audit_log).
--   File không đọc app_secrets, không đổi xu, không đổi đơn, không đổi app_config.
-- THỨ TỰ BẬT (sau khi merge, xem báo cáo Batch PG):
--   1. [Vercel] điền 4 biến NEXT_PUBLIC_BANK_* rồi Redeploy.
--   2. [Supabase SQL Editor] chạy supabase/manual-tests/b1_paid_test.sql và b1b_admin_orders_test.sql: phải ra
--      "Success. No rows returned".
--   3. [Supabase SQL Editor] chạy docs/sql/paid-go-checks.sql: PG01 đến PG07 và PG09 phải là true.
--   4. Khối A (nếu người trực thanh toán chưa là quản trị).
--   5. Khối B.
--   6. [Vercel] NEXT_PUBLIC_PAID_ENABLED=true rồi Redeploy.
-- Cờ trong database (Khối B, C) và biến NEXT_PUBLIC_PAID_ENABLED trên Vercel phải khớp nhau:
--   database tắt mà Vercel bật: trang hiện nút mua nhưng bấm "Tiếp tục" thì báo "Gói Tăng tốc sắp mở".
--   database bật mà Vercel tắt: trang không hiện nút mua, không ai tạo được đơn qua giao diện.
-- Lỗi thường gặp (chữ đầu của thông báo đỏ):
--   PG_SWITCH_INPUT      chưa điền, email sai dạng hoặc lý do dưới 5 ký tự.
--   PG_SWITCH_NOT_ADMIN  email người làm không phải quản trị (is_admin = false) hoặc không tìm thấy.
--   PG_SWITCH_TARGET     người nhận chưa đăng nhập lần nào, chưa hoàn tất hồ sơ, đang bị hạn chế, hoặc trùng email.
--   PG_SWITCH_CHECK      sổ xu lệch, có số âm hoặc vượt mục tiêu: KHÔNG bật. Chụp thông báo, báo Hạo.
-- =====================================================================================================


-- =====================================================================================================
-- KHỐI A. Cấp quyền quản trị cho người trực thanh toán
-- =====================================================================================================
-- Người nhận phải đã đăng nhập Fillback bằng Google và hoàn tất hồ sơ (có dòng trong profiles, onboarded_at có giá trị).
-- Khối đặt is_admin = true, và is_team_member = true nếu chưa có (thành viên nhóm bị loại khỏi số liệu và
--   không được tính vào nguồn cung Gói Tăng tốc). Ghi audit_log hành động 'admin_grant_admin'.
-- Người nhận đã là quản trị và thành viên nhóm thì khối không đổi gì, không ghi nhật ký.
-- Bảng kết quả: danh sách mọi quản trị, kèm lần cấp quyền gần nhất (người cấp, giờ VN, lý do).
begin;
do $$
declare
  -- ĐIỀN 3 dòng dưới, giữ nguyên dấu nháy đơn
  v_email_admin_lam  text := 'DIEN_EMAIL_QUAN_TRI_DANG_LAM';
  v_email_nguoi_nhan text := 'DIEN_EMAIL_NGUOI_NHAN';
  v_ly_do            text := 'DIEN_LY_DO';
  -- hết phần điền
  v_admin  uuid;
  v_n      integer;
  r        public.profiles%rowtype;
begin
  v_email_admin_lam  := lower(trim(v_email_admin_lam));
  v_email_nguoi_nhan := lower(trim(v_email_nguoi_nhan));
  v_ly_do            := trim(v_ly_do);
  if v_email_admin_lam like 'dien_%' or v_email_nguoi_nhan like 'dien_%' or v_ly_do like 'DIEN_%'
     or position('@' in v_email_admin_lam) = 0 or position('@' in v_email_nguoi_nhan) = 0 then
    raise exception 'PG_SWITCH_INPUT: Khối A chưa điền đủ email người làm, email người nhận và lý do';
  end if;
  if char_length(v_ly_do) < 5 then
    raise exception 'PG_SWITCH_INPUT: lý do phải từ 5 ký tự';
  end if;

  select count(*) into v_n from public.profiles p where lower(p.email) = v_email_admin_lam and p.is_admin;
  if v_n <> 1 then
    raise exception 'PG_SWITCH_NOT_ADMIN: % không phải quản trị (tìm thấy % tài khoản quản trị với email này)', v_email_admin_lam, v_n;
  end if;
  select p.id into v_admin from public.profiles p where lower(p.email) = v_email_admin_lam and p.is_admin;

  select count(*) into v_n from public.profiles p where lower(p.email) = v_email_nguoi_nhan;
  if v_n <> 1 then
    raise exception 'PG_SWITCH_TARGET: email % có % tài khoản (phải đúng 1). Người nhận đăng nhập Fillback bằng Google trước.', v_email_nguoi_nhan, v_n;
  end if;
  select * into r from public.profiles p where lower(p.email) = v_email_nguoi_nhan for update;
  if r.onboarded_at is null then
    raise exception 'PG_SWITCH_TARGET: % chưa hoàn tất hồ sơ. Người nhận làm xong bước hồ sơ rồi chạy lại.', v_email_nguoi_nhan;
  end if;
  if r.restricted then
    raise exception 'PG_SWITCH_TARGET: % đang bị hạn chế (profiles.restricted), không cấp quyền quản trị.', v_email_nguoi_nhan;
  end if;
  if r.id = v_admin then
    raise exception 'PG_SWITCH_TARGET: người làm và người nhận là một. Người làm đã là quản trị, không cần chạy.';
  end if;

  if r.is_admin and r.is_team_member then
    raise notice 'Khối A: % đã là quản trị và thành viên nhóm, không đổi gì.', v_email_nguoi_nhan;
    return;
  end if;

  update public.profiles set is_admin = true, is_team_member = true where id = r.id;
  insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
  values (v_admin, 'admin_grant_admin', 'profiles', r.id, v_ly_do,
          jsonb_build_object('email', r.email,
                             'is_admin_before', r.is_admin, 'is_team_member_before', r.is_team_member,
                             'via', 'docs/sql/paid-go-switch.sql khối A'));
end;
$$;
select p.email, p.is_admin, p.is_team_member, p.is_test,
       pa.email as nguoi_cap,
       to_char(a.created_at at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM/YYYY') as luc_cap_gio_vn,
       a.reason as ly_do
from public.profiles p
left join lateral (select l.* from public.audit_log l
                   where l.action = 'admin_grant_admin' and l.entity_id = p.id
                   order by l.id desc limit 1) a on true
left join public.profiles pa on pa.id = a.actor_id
where p.is_admin
order by p.email;
commit;


-- =====================================================================================================
-- KHỐI B. BẬT thu tiền
-- =====================================================================================================
-- Trước khi bật, khối kiểm lại 3 điều như PG03, PG04, PG05 trong paid-go-checks.sql (sổ xu cân, không số âm,
--   không vượt mục tiêu). Sai thì báo lỗi PG_SWITCH_CHECK kèm chi tiết và KHÔNG bật.
-- Cần ít nhất 1 quản trị (người làm phải là quản trị). Khối KHÔNG kiểm được biến trên Vercel: tự xem bước 1.
-- Bật xong: ghi audit_log 'paid_go_on'. Cờ đang 'true' sẵn thì không đổi gì, không ghi nhật ký lần hai.
-- Bảng kết quả: giá trị cờ hiện tại và dòng nhật ký bật/tắt gần nhất.
begin;
do $$
declare
  -- ĐIỀN 2 dòng dưới
  v_email_admin_lam text := 'DIEN_EMAIL_QUAN_TRI_DANG_LAM';
  v_ly_do           text := 'DIEN_LY_DO';
  -- hết phần điền
  v_admin    uuid;
  v_n        integer;
  v_cu       text;
  v_lech     text;
  v_am       text;
  v_vuot     text;
begin
  v_email_admin_lam := lower(trim(v_email_admin_lam));
  v_ly_do           := trim(v_ly_do);
  if v_email_admin_lam like 'dien_%' or v_ly_do like 'DIEN_%' or position('@' in v_email_admin_lam) = 0 then
    raise exception 'PG_SWITCH_INPUT: Khối B chưa điền email người làm và lý do';
  end if;
  if char_length(v_ly_do) < 5 then
    raise exception 'PG_SWITCH_INPUT: lý do phải từ 5 ký tự';
  end if;
  select count(*) into v_n from public.profiles p where lower(p.email) = v_email_admin_lam and p.is_admin;
  if v_n <> 1 then
    raise exception 'PG_SWITCH_NOT_ADMIN: % không phải quản trị (tìm thấy % tài khoản quản trị với email này)', v_email_admin_lam, v_n;
  end if;
  select p.id into v_admin from public.profiles p where lower(p.email) = v_email_admin_lam and p.is_admin;
  if not exists (select 1 from public.profiles where is_admin) then
    raise exception 'PG_SWITCH_NOT_ADMIN: chưa có quản trị nào để xác nhận tiền';
  end if;

  -- Khóa dòng cờ để hai người không bật/tắt cùng lúc
  select s.value into v_cu from public.app_settings s where s.name = 'paid_enabled' for update;
  if v_cu = 'true' then
    raise notice 'Khối B: thu tiền đang bật sẵn, không đổi gì.';
    return;
  end if;

  -- (như PG03) Sổ xu cân theo từng người
  select string_agg(x.user_id::text || ': ' || x.lech, '; ' order by x.user_id) into v_lech
  from (select u.user_id,
               coalesce((select sum(t.amount) from public.point_transactions t where t.user_id = u.user_id), 0)
               - coalesce((select sum(b.remaining) from public.point_batches b where b.user_id = u.user_id), 0) as lech
        from (select user_id from public.wallets
              union select user_id from public.point_batches
              union select user_id from public.point_transactions) u) x
  where x.lech <> 0;
  -- (như PG04) Không số âm: lô xu, phân bổ quỹ, quỹ trống của form, suất Paid còn lại của đơn
  select string_agg(dong, '; ') into v_am
  from (
    select 'lô ' || b.id::text || ' = ' || b.remaining as dong from public.point_batches b where b.remaining < 0
    union all
    select 'phân bổ quỹ ' || f.id::text || ' = ' || f.points_remaining from public.fund_allocations f where f.points_remaining < 0
    union all
    select 'quỹ trống form ' || s.id::text || ' = ' || public.fund_free_points(s.id)
      from public.surveys s
      where exists (select 1 from public.fund_allocations f where f.survey_id = s.id)
        and public.fund_free_points(s.id) < 0
    union all
    select 'suất đơn ' || o.id::text || ' = ' || (o.turns - c.n)
      from public.boost_orders o
      cross join lateral (select count(*) as n from public.turns t
                          where t.order_id = o.id
                            and (   (t.status = 'filling' and t.hold_until >= now())
                                 or t.status in ('pending_review', 'ops_review', 'disputed', 'accepted')
                                 or (t.status = 'rejected' and t.dispute_until > now()))) c
      where o.turns - c.n < 0
  ) neg;
  -- (như PG05) Lượt chấp nhận không vượt mục tiêu
  select string_agg(dong, '; ') into v_vuot
  from (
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
  ) over_;
  if v_lech is not null or v_am is not null or v_vuot is not null then
    raise exception 'PG_SWITCH_CHECK: KHÔNG bật. Lệch sổ xu: % | Số âm: % | Vượt mục tiêu: %',
      coalesce(left(v_lech, 300), 'không'), coalesce(left(v_am, 300), 'không'), coalesce(left(v_vuot, 300), 'không');
  end if;

  insert into public.app_settings (name, value) values ('paid_enabled', 'true')
  on conflict (name) do update set value = excluded.value;
  insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
  values (v_admin, 'paid_go_on', 'app_settings', null, v_ly_do,
          jsonb_build_object('name', 'paid_enabled', 'from', coalesce(v_cu, '(không có dòng)'), 'to', 'true',
                             'via', 'docs/sql/paid-go-switch.sql khối B'));
end;
$$;
select s.value as paid_enabled,
       a.action as nhat_ky_gan_nhat,
       pa.email as nguoi_lam,
       to_char(a.created_at at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM/YYYY') as luc_gio_vn,
       a.reason as ly_do
from public.app_settings s
left join lateral (select l.* from public.audit_log l
                   where l.action in ('paid_go_on', 'paid_go_off')
                   order by l.id desc limit 1) a on true
left join public.profiles pa on pa.id = a.actor_id
where s.name = 'paid_enabled';
commit;


-- =====================================================================================================
-- KHỐI C. TẮT KHẨN CẤP thu tiền
-- =====================================================================================================
-- Tắt cờ chỉ chặn ĐƠN MỚI: fn_create_boost_order báo "Gói Tăng tốc sắp mở".
-- Đơn đã có vẫn chạy tiếp và vẫn xử lý trên /admin như bình thường: người mua vẫn bấm "Tôi đã chuyển khoản",
--   quản trị vẫn xác nhận tiền, ghi sai lệch, đánh dấu đã hoàn; cron vẫn cho QR hết hạn, đóng giao và quyết toán.
-- Tắt xong làm tiếp NGAY: [Vercel] Settings → Environment Variables → NEXT_PUBLIC_PAID_ENABLED = false → Save →
--   Deployments → bản mới nhất → Redeploy. Chưa Redeploy thì trang vẫn hiện nút mua (bấm sẽ báo "sắp mở").
-- Không kiểm sổ xu trước khi tắt: tắt khẩn cấp không được bị chặn.
-- Ghi audit_log 'paid_go_off'. Cờ đang 'false' sẵn thì không đổi gì, không ghi nhật ký lần hai.
begin;
do $$
declare
  -- ĐIỀN 2 dòng dưới
  v_email_admin_lam text := 'DIEN_EMAIL_QUAN_TRI_DANG_LAM';
  v_ly_do           text := 'DIEN_LY_DO';
  -- hết phần điền
  v_admin uuid;
  v_n     integer;
  v_cu    text;
begin
  v_email_admin_lam := lower(trim(v_email_admin_lam));
  v_ly_do           := trim(v_ly_do);
  if v_email_admin_lam like 'dien_%' or v_ly_do like 'DIEN_%' or position('@' in v_email_admin_lam) = 0 then
    raise exception 'PG_SWITCH_INPUT: Khối C chưa điền email người làm và lý do';
  end if;
  if char_length(v_ly_do) < 5 then
    raise exception 'PG_SWITCH_INPUT: lý do phải từ 5 ký tự';
  end if;
  select count(*) into v_n from public.profiles p where lower(p.email) = v_email_admin_lam and p.is_admin;
  if v_n <> 1 then
    raise exception 'PG_SWITCH_NOT_ADMIN: % không phải quản trị (tìm thấy % tài khoản quản trị với email này)', v_email_admin_lam, v_n;
  end if;
  select p.id into v_admin from public.profiles p where lower(p.email) = v_email_admin_lam and p.is_admin;

  select s.value into v_cu from public.app_settings s where s.name = 'paid_enabled' for update;
  if v_cu = 'false' then
    raise notice 'Khối C: thu tiền đang tắt sẵn, không đổi gì.';
    return;
  end if;

  insert into public.app_settings (name, value) values ('paid_enabled', 'false')
  on conflict (name) do update set value = excluded.value;
  insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
  values (v_admin, 'paid_go_off', 'app_settings', null, v_ly_do,
          jsonb_build_object('name', 'paid_enabled', 'from', coalesce(v_cu, '(không có dòng)'), 'to', 'false',
                             'via', 'docs/sql/paid-go-switch.sql khối C'));
end;
$$;
select s.value as paid_enabled,
       a.action as nhat_ky_gan_nhat,
       pa.email as nguoi_lam,
       to_char(a.created_at at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM/YYYY') as luc_gio_vn,
       a.reason as ly_do
from public.app_settings s
left join lateral (select l.* from public.audit_log l
                   where l.action in ('paid_go_on', 'paid_go_off')
                   order by l.id desc limit 1) a on true
left join public.profiles pa on pa.id = a.actor_id
where s.name = 'paid_enabled';
commit;


-- =====================================================================================================
-- GHI CHÚ: GỠ QUYỀN QUẢN TRỊ (làm tay, không có khối riêng)
-- =====================================================================================================
-- Khi người trực thanh toán rời ca hẳn hoặc nghi lộ tài khoản. Người gỡ phải là quản trị KHÁC người bị gỡ.
-- Trước khi gỡ: người đó không còn đơn nào đang xử lý dở trên /admin. Còn ít nhất 1 quản trị sau khi gỡ.
-- Bỏ "-- " ở đầu 6 dòng dưới, thay 3 chỗ ĐIỀN, bôi đen 6 dòng đó rồi Run. Giữ is_team_member = true
-- (người đó vẫn là thành viên nhóm, vẫn bị loại khỏi số liệu).
-- begin;
-- insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
-- select (select id from public.profiles where lower(email) = lower('DIEN_EMAIL_QUAN_TRI_DANG_LAM') and is_admin),
--        'admin_revoke_admin', 'profiles', p.id, 'DIEN_LY_DO', jsonb_build_object('email', p.email)
-- from public.profiles p where lower(p.email) = lower('DIEN_EMAIL_NGUOI_BI_GO') and p.is_admin;
-- update public.profiles set is_admin = false where lower(email) = lower('DIEN_EMAIL_NGUOI_BI_GO'); commit;
