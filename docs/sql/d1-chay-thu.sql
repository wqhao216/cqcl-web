-- =====================================================================================================
-- Fillback · Batch D1 · Chạy thử tin "sắp đủ lượt" và tin mời người điền (nhóm B, C) trước khi bật
-- =====================================================================================================
-- CHẠY Ở ĐÂU: Supabase Dashboard → dự án production → SQL Editor → New query → dán TOÀN BỘ file → Run.
-- CẦN CÓ: đã chạy migration 20261213130000_d1_filler_invites.sql.
-- AN TOÀN: chỉ ĐỌC ("begin; set transaction read only; ... rollback;"). Không tạo thông báo, không ghi nhật ký.
--   Kết quả không có email hay mã người dùng (tin mẫu có tên form).
--
-- KẾT QUẢ: 1 ô JSON (bấm vào ô để xem đủ):
--   switches                   2 công tắc hiện tại (recip_near_full, filler_invites)
--   invite_at_vn               giờ gửi tin mời được tính thử (mặc định: 19:05 kế tiếp)
--   invites.B_lan_1, B_lan_2   số người nhóm B sẽ nhận tin mời lần 1, lần 2
--   invites.C_lan_1, C_lan_2   số người nhóm C sẽ nhận tin mời lần 1, lần 2
--   invites.bo_qua_vi_khong_co_form     người thuộc nhóm B hoặc C nhưng không có form nào điền được ngay (N = 0)
--   invites.bo_qua_vi_co_form_tam_dung  người đã đăng form, chưa điền, nhưng có form đang tạm dừng
--   invites.bo_qua_khac        max (đã đủ 2 lần), wait (chưa đủ 48 giờ), had_turn (lần 1 đã có lượt), today (đã có tin hôm nay)
--   invite_samples             3 tin mời mẫu (nhóm, lần, title, body)
--   near_full.so_tin           số tin "người từng giúp bạn sắp đủ lượt" sẽ tạo NGAY nếu bật lúc này
--   near_full.samples          3 tin mẫu
-- Muốn tính thử tin mời cho một mốc cụ thể: thay dòng select bằng, ví dụ,
--   select public.fn__filler_invites_preview(timestamptz '2026-12-13 19:05:00+07') as chay_thu;

begin;
set transaction read only;

select public.fn__filler_invites_preview() as chay_thu;

rollback;

-- =====================================================================================================
-- SAU KHI DUYỆT (không nằm trong phần chạy thử ở trên; bôi đen đúng 1 dòng rồi Run):
-- =====================================================================================================
-- Bật tin "sắp đủ lượt" (tạo trong vòng 15 phút, ngoài giờ yên lặng 22:00–07:00):
--   update public.app_settings set value = 'on' where name = 'recip_near_full';
-- Bật tin mời nhóm B, C (gửi lúc 19:00–19:59 mỗi ngày):
--   update public.app_settings set value = 'on' where name = 'filler_invites';
-- Đổi giờ gửi tin mời, ví dụ 12 giờ trưa:
--   update public.app_settings set value = '12' where name = 'filler_invite_hour_vn';
-- Tắt:
--   update public.app_settings set value = 'off' where name in ('recip_near_full', 'filler_invites');
-- Xem các lần chạy đã gửi tin:
--   select created_at, details from public.audit_log where action = 'filler_invites_run' order by created_at desc limit 20;
