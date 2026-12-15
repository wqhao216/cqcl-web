-- Batch PX1 · Sau pilot: mở Fillback cho giảng viên và nhà đầu tư dùng thử tới 23:59 ngày 25/12/2026
-- 1. Nới app_settings.max_deadline từ 23:59:59 15/12 lên 23:59:59 25/12/2026 (giờ VN). Mọi chỗ chặn hạn chót
--    đều đọc mốc qua fn__max_deadline(), nên không sửa hàm nào. Nhớ sửa MAX_DEADLINE trong lib/cqcl.ts cùng lúc.
-- 2. Ghi mốc kết thúc pilot: app_settings.pilot_end = 23:59:59 15/12/2026, chỉ để ghi nhớ và lọc số liệu.
--    Không có hàm hay trigger nào đọc giá trị này, nên không đổi hành vi nào của ứng dụng.
-- Không gắn nhãn test cho tài khoản mới: người chấm dùng như người dùng thật (Hạo chốt 15/12).
-- Hoàn tác:
--   update public.app_settings set value = '2026-12-15 23:59:59+07' where name = 'max_deadline';
-- Chạy lại nhiều lần không lỗi. Lưu ý: chạy lại sẽ đặt max_deadline về 25/12 nếu ai đó đã đổi tay.

insert into public.app_settings (name, value)
values ('max_deadline', '2026-12-25 23:59:59+07')
on conflict (name) do update set value = excluded.value;

insert into public.app_settings (name, value)
values ('pilot_end', '2026-12-15 23:59:59+07')
on conflict (name) do nothing;
