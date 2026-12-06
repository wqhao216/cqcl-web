# Batch UX1 · Danh sách thử tay

Batch chỉ sửa giao diện, không có migration nên không có file test SQL. Thử trên bản preview Vercel của nhánh `feature/ux1-tour` (hoặc `npm run dev` trên máy) trước khi merge.

## Tài khoản cần

| Tên gọi | Cần có | Ghi chú |
|---|---|---|
| A: tài khoản test ít xu | Đã onboarding, **10 xu**, không có form Chờ duyệt / Đang mở / Tạm dừng | Gắn nhãn tài khoản test để loại khỏi số liệu |
| B: tài khoản test 0 xu | Đã onboarding, 0 xu dùng được | Dùng cho trường hợp "chưa đủ xu cho lượt nào" |
| C: tài khoản test mới | Chưa từng mở Khám phá trên trình duyệt đang thử | Hoặc xóa localStorage `fillback.tour.v1.*` |

Mở công cụ nhà phát triển (F12) › Application › Local Storage để xem hoặc xóa khóa `fillback.tour.v1.chung`, `fillback.tour.v1.dang-form`.

## Việc 1: gửi duyệt khi thiếu xu

- [ ] Tài khoản A, vào Đăng form, dán link Google Form, bấm Kiểm tra, chọn mức Ngắn, nhập **20** lượt.
- [ ] Dải bơ dưới ô số lượt ghi: "Mỗi lượt 1 xu · Cần giữ trước 20 xu · Bạn đang có 10 xu".
- [ ] Ngay dưới đó có dải màu cam nhạt (không phải đỏ): "Bạn còn thiếu 10 xu. Với 10 xu, bạn đăng được tối đa 10 lượt." kèm nút "Đổi thành 10 lượt".
- [ ] Bấm "Đổi thành 10 lượt": ô số lượt thành 10, dải cam biến mất, **không** gửi gì. Đổi lại 20 để thử tiếp.
- [ ] Điền đủ thông tin, tích cam kết 72 giờ, bấm Gửi duyệt: thấy thông báo đỏ "Chưa đủ xu để gửi duyệt" và thẻ "Bạn còn thiếu 10 xu (khoảng 10 lượt)" với câu dẫn "Bạn có thể:".
- [ ] Hai thẻ trong đó trông ngang hàng: cả hai viền mảnh, không cái nào có viền đen đậm như đã chọn sẵn. Thẻ "Gửi duyệt với 10 lượt" có dòng cuối "Bấm để gửi duyệt ngay ›".
- [ ] Bấm "Gửi duyệt với 10 lượt" **một lần**: thẻ hiện "Đang gửi duyệt...", hai nút dưới cùng bị khóa; sau đó sang màn hình "Đã gửi duyệt" có dòng "Form được gửi với 10 lượt."
- [ ] Vào Form của tôi: form ở trạng thái **Chờ duyệt**, 10 lượt.
- [ ] Vẫn có thẻ "Gói Tăng tốc sắp mở" + nút "Báo tôi khi mở bán" trong thẻ thiếu xu (Paid chưa bật). Không có mã QR.
- [ ] Tài khoản B: dải cam ghi "Bạn chưa đủ xu cho lượt nào." kèm link "Điền form để kiếm xu" tới Khám phá. Thẻ thiếu xu không có nút "Gửi duyệt với N lượt".
- [ ] Mở trang Sửa form (form Nháp hoặc Trả về): dải xu và dải cam hoạt động như trang Đăng form.

## Việc 2: trang đăng nhập

- [ ] Đăng xuất, mở `/login` trên điện thoại hoặc chế độ thiết bị 375px: thấy nút "Đăng nhập bằng Google" ngay khi mở trang, không phải cuộn.
- [ ] Cuộn xuống thấy thẻ "Fillback hoạt động thế nào" với 3 bước có số 1, 2, 3.

## Việc 3: hướng dẫn sử dụng

- [ ] Tài khoản C vào Khám phá lần đầu: tour chung chạy, bước đầu là "Chào mừng tới Fillback" giữa màn hình, có "1/9" (hoặc ít hơn nếu thiếu phần tử).
- [ ] Bấm Tiếp qua hết các bước: mỗi bước tô sáng đúng phần tử (viên xu, Hợp với bạn, thẻ form đầu, Đăng form, Form của tôi, Lượt điền, chuông). Bấm Xong.
- [ ] Tải lại trang Khám phá: tour **không** chạy nữa.
- [ ] Vào Đăng form lần đầu: tour đăng form chạy 6 bước (Link form, Thời lượng và số lượt, Ai được điền, Kiểm soát chất lượng, ô cam kết 72 giờ, Lưu nháp / Gửi duyệt).
- [ ] Xóa khóa `fillback.tour.v1.chung`, vào lại Khám phá, bấm × ở bước 3: tải lại trang thì tour không hiện lại.
- [ ] Cài đặt có mục "Hướng dẫn sử dụng" với 2 dòng. Bấm "Xem lại hướng dẫn chung": về Khám phá, tour chạy dù đã xem, URL không còn `?tour=chung`. Tải lại trang: tour không chạy.
- [ ] Bấm "Xem lại hướng dẫn đăng form": tour đăng form chạy.
- [ ] Điện thoại 375px: viên xu ở thanh trên, nút Đăng form tròn và chuông được tô sáng đúng (không tô phần tử bị ẩn của thanh bên máy tính). Ô giải thích không tràn ra ngoài màn hình.
- [ ] Máy tính: viên xu là thẻ Ví trên trang Khám phá, Đăng form và chuông ở thanh bên.
- [ ] Tài khoản không có form nào trong "Hợp với bạn": tour bỏ bước "Điền một form" và vẫn chạy tiếp bình thường (tổng số bước giảm 1).
- [ ] Bật giảm chuyển động (Windows: Cài đặt › Trợ năng › Hiệu ứng hình ảnh › tắt Hiệu ứng động): tour chuyển bước không có hiệu ứng.
- [ ] Mở hộp thoại Góp ý rồi vào Khám phá bằng `?tour=chung` khi hộp thoại đang mở: tour không đè lên hộp thoại.

## Việc 4: nhắc lượt đang điền dở

- [ ] Bằng một tài khoản test, mở một form của người khác (form test đã gắn nhãn), bấm Bắt đầu điền, rồi quay về Khám phá mà không báo gửi.
- [ ] Đầu khu "Hợp với bạn" có dải trắng viền mảnh: "Bạn đang điền dở “{tên form}”. Giữ chỗ tới HH:MM." (giờ Việt Nam) kèm nút "Tiếp tục" dẫn về trang form.
- [ ] Báo "Tôi đã gửi form" rồi tải lại Khám phá: dải nhắc biến mất.
- [ ] Hoặc chờ quá 60 phút rồi tải lại: dải nhắc biến mất.

## Kiểm tra chung

- [ ] `npm run lint`, `npx tsc --noEmit`, `npm run build` sạch.
- [ ] Không còn chữ "điểm" (nghĩa xu) hay "CQCL" ở các chỗ vừa thêm.
