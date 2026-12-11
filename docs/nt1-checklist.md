# Checklist thử Batch NT1 trên máy thật

Làm sau khi đã: thêm 3 biến VAPID trên Vercel và Redeploy, merge code, chạy migration `20261212110000_nt1_push_digest.sql` và file test (ra "Success. No rows returned").
Mỗi dòng đánh dấu `[x]` khi đạt. Lỗi thì chụp màn hình, ghi máy, phiên bản hệ điều hành, trình duyệt.

## 0. Kiểm tra nhanh trên máy tính

- [ ] Mở `https://fillback.io.vn/manifest.webmanifest`: thấy chữ `"name":"Fillback"` và 3 biểu tượng.
- [ ] Mở `https://fillback.io.vn/sw.js`: thấy mã JavaScript (không phải trang đăng nhập hay trang lỗi).
- [ ] Chrome máy tính, F12 → tab Application → Manifest: không có lỗi đỏ, thấy biểu tượng Fillback.
- [ ] [Supabase SQL Editor] `select jobname, schedule, active from cron.job order by jobname;` có `fillback-digest` (`0 * * * *`) và `fillback-push` (`*/2 * * * *`), cột active là `true`.

## 1. Android, Chrome

- [ ] Vào `/surveys`: thấy thẻ "Ghim Fillback ra màn hình chính để không lỡ lượt điền". Bấm "Để sau" thì thẻ ẩn (3 ngày).
- [ ] Vào Cài đặt → "Cài app và bật thông báo" → trang `/cai-app` hiện nút "Cài Fillback vào màn hình chính" (hoặc hướng dẫn bấm ⋮ nếu Chrome chưa cho cài).
- [ ] Cài xong: biểu tượng Fillback (nền xanh đậm) hiện trên màn hình chính, mở ra không có thanh địa chỉ.
- [ ] Mở từ biểu tượng → vào `/cai-app`: thấy "Fillback đã ở màn hình chính".
- [ ] Bấm "Bật thông báo" → thấy màn giải thích (8:00 và 20:00, form đủ lượt báo ngay) → bấm "Cho phép thông báo" → Chrome hỏi quyền → Cho phép.
- [ ] Trong khoảng 2 phút nhận thông báo "Thông báo đã bật". Bấm vào thì mở Fillback.
- [ ] Cài đặt hiện "Đang bật trên thiết bị này", nút "Gửi thử" gửi được tin. Bấm "Gửi thử" lần thứ 4 trong 1 giờ thì báo "Bạn đã gửi thử 3 lần trong 1 giờ...".
- [ ] Bấm "Tắt" → nút đổi lại "Bật thông báo".
- [ ] Chặn quyền thông báo trong cài đặt Chrome → vào lại Cài đặt Fillback: thấy hướng dẫn mở lại quyền, không có nút hỏi quyền.

## 2. iPhone, Safari (iOS 16.4 trở lên)

- [ ] Vào `/cai-app` bằng Safari: thấy 3 bước (Chia sẻ → "Thêm vào MH chính" → mở từ biểu tượng mới).
- [ ] Làm theo 3 bước: biểu tượng Fillback hiện trên màn hình chính.
- [ ] Mở từ biểu tượng: phải đăng nhập Google lại một lần (iPhone tách phiên của app ghim với Safari). Đăng nhập được.
- [ ] Vào `/cai-app`: thấy "Fillback đã ở màn hình chính" và nút "Bật thông báo". Bật → iPhone hỏi quyền → Cho phép.
- [ ] Nhận thông báo "Thông báo đã bật" (khóa màn hình cũng thấy). Bấm vào thì mở Fillback.
- [ ] Trong Safari thường (không phải app ghim), Cài đặt Fillback hiện "cần ghim Fillback ra màn hình chính...", không có nút bật.

## 3. iPhone, trình duyệt khác (Chrome, Cốc Cốc trên iPhone)

- [ ] `/cai-app` hiện "Mở trang này bằng Safari" và nút "Sao chép link". Sao chép rồi dán sang Safari được.

## 4. Mở link trong Zalo, Messenger

- [ ] Gửi link một form (`/s/...`) qua Zalo, bấm mở trong Zalo: đầu trang có khối vàng "Mở bằng Chrome/Safari".
- [ ] Android: bấm "Mở bằng Chrome" → Chrome mở đúng trang đó.
- [ ] iPhone: làm theo hướng dẫn ⋯ → "Mở bằng trình duyệt" được.
- [ ] Trang `/login` mở trong Zalo cũng có khối này. Nút "Sao chép link" chạy.

## 5. Thẻ mời bật thông báo (chỉ 2 chỗ)

- [ ] Gửi duyệt một form thành công: dưới màn "Đã gửi duyệt" có thẻ mời bật thông báo. "Để sau" ẩn 7 ngày.
- [ ] Nộp một lượt điền thành công: dưới màn kết quả có thẻ mời. Đã bật thông báo rồi thì thẻ không hiện.
- [ ] iPhone chưa ghim: nút của thẻ là "Ghim Fillback để nhận thông báo" và dẫn tới `/cai-app`.

## 6. Banner điền lại

- [ ] Tài khoản có người từng điền form cho mình và người đó có form mình điền được: đầu trang `/surveys`, `/poster/surveys`, `/turns`... có banner nền cam nhạt, biểu tượng quà.
- [ ] Chỉ 1 form: "Điền lại ngay" mở thẳng form đó. Nhiều form: tới `/co-qua-co-lai`.
- [ ] "Để sau" ẩn banner tới 08:00 hoặc 20:00 kế tiếp. Banner không hiện ở `/co-qua-co-lai` và `/cai-app`.
- [ ] Màn hình 360px (điện thoại nhỏ): chữ không tràn, 2 nút nằm gọn.
- [ ] Không còn dải "người từng điền form cho bạn đang cần lượt" cũ ở `/surveys`, `/poster/surveys`, trang chi tiết form.

## 7. Tin gộp và tin form đủ lượt

- [ ] Sau 08:00 hoặc 20:00 (đã bật thông báo, form có lượt mới từ mốc trước): nhận "Form của bạn có N lượt điền mới". Bấm vào mở `/poster/surveys` (hoặc `/co-qua-co-lai`).
- [ ] Trong app, chuông thông báo cũng có tin gộp đó. Bấm từ thông báo đẩy thì tin trong app thành đã đọc.
- [ ] Một form đóng vì đủ lượt: nhận ngay "Form đủ lượt rồi!" (22:00 đến 07:00 thì chờ tới 07:00).
- [ ] Trang quản trị có thẻ "App và thông báo đẩy" với số người đã ghim, số người bật thông báo, số tin đã gửi.

## 8. Đổi tài khoản trên cùng máy

- [ ] Đăng xuất trên máy đã bật thông báo, đăng nhập tài khoản khác: máy không nhận tin của tài khoản cũ nữa.
