-- =====================================================================================================
-- Fillback · Batch TT2 · Chạy thử bản tóm tắt mới (có phần đối soát) trước khi bật
-- =====================================================================================================
-- CHẠY Ở ĐÂU: Supabase Dashboard → dự án production → SQL Editor → New query → dán TOÀN BỘ file → Run.
-- CẦN CÓ: đã chạy migration 20261213100000_tt2_digest_reconcile.sql.
-- AN TOÀN: chỉ ĐỌC ("begin; set transaction read only; ... rollback;"). Không tạo thông báo, không gửi tin đẩy,
--   không ghi nhật ký. Kết quả không có email hay mã người dùng (tin mẫu có tên form và link form).
--
-- KẾT QUẢ: 1 ô JSON (bấm vào ô để xem đủ):
--   slot_vn                  mốc gửi được tính thử (mặc định: mốc 08:00 hoặc 20:00 kế tiếp)
--   switch_now               công tắc hiện tại ('off' = mốc tới vẫn gửi bản cũ)
--   v1_recipients            số người nhận nếu gửi bản cũ
--   v2_recipients            số người nhận nếu gửi bản mới
--   v2_only_new_recipients   số người CHỈ nhận ở bản mới (có lượt chờ đối soát lâu, không có lượt mới)
--   v2_with_reconcile        số tin bản mới có phần đối soát
--   v2_with_paused_form      số tin có form đang tạm dừng ("Đối soát để form chạy lại")
--   v2_real_users            số người nhận bản mới là người dùng thật (bỏ tài khoản nhóm và test)
--   samples_v2               tối đa 3 tin mẫu bản mới (title, body, link)
-- Muốn tính thử cho một mốc cụ thể: thay dòng select bằng, ví dụ,
--   select public.fn__digest_preview(timestamptz '2026-12-12 08:00:00+07') as chay_thu;

begin;
set transaction read only;

select public.fn__digest_preview() as chay_thu;

rollback;

-- =====================================================================================================
-- SAU KHI DUYỆT (không nằm trong phần chạy thử ở trên; bôi đen đúng 1 dòng rồi Run):
--   Bật bản mới (mốc gửi kế tiếp dùng bản mới):
--     update public.app_settings set value = 'on' where name = 'digest_reconcile_v2';
--   Tắt, quay về bản cũ:
--     update public.app_settings set value = 'off' where name = 'digest_reconcile_v2';
--   Xem công tắc:
--     select value from public.app_settings where name = 'digest_reconcile_v2';
-- =====================================================================================================
