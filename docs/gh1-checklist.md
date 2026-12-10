# Batch GH1 · Danh sách thử tay (Gia hạn form)

Làm sau khi đã chạy migration `20261211090000_gh1_extend_survey.sql` và file test `supabase/manual-tests/gh1_extend_test.sql` ra "Success. No rows returned". Thử trên bản preview Vercel của nhánh `feature/gh1-gia-han` (hoặc `npm run dev` trên máy), trước 15/12/2026 (qua mốc 23:59 ngày 15/12 thì nút Gia hạn ẩn hết).

## Tài khoản cần

| Tên gọi | Cần có | Ghi chú |
|---|---|---|
| P: người đăng | Đã onboarding, **ít nhất 30 xu**, có 1 form **Đã đóng** (Google Form, đã có ít nhất 1 lượt được duyệt) và không có form Chờ duyệt / Đang mở / Tạm dừng | Tài khoản test, gắn nhãn để loại khỏi số liệu |
| U: người đã điền | Đã gửi câu trả lời cho form đã đóng của P (lượt chờ duyệt hoặc đã duyệt) | |
| V: người chỉ giữ chỗ | Đã bấm Bắt đầu điền form của P rồi bỏ, quá 60 phút (lượt thành hết giờ giữ chỗ) | Có thể làm trước 1 tiếng |
| W: người chưa điền | Hợp tiêu chí form của P, chưa từng bấm Bắt đầu | |
| Q: người đăng khác | Đã onboarding, đủ xu | Dùng cho "cùng Google Form, người đăng khác" |
| Admin | `is_admin` | Xem thông báo "Form vừa gia hạn" |

Mẹo: muốn có form Đã đóng nhanh thì P đăng form 1 đến 2 lượt, admin duyệt, U điền, P duyệt lượt; form tự đóng vì đủ lượt.

## Việc 1: nhận ra cùng Google Form (link ngắn, link dài)

- [ ] P vào Đăng form, dán link **forms.gle** của form đã đóng, bấm Kiểm tra: hiện thẻ màu cam "Bạn đã đăng form này ngày …" (xem Việc 2). Làm lại với link dài `docs.google.com/forms/d/e/…/viewform` của cùng form: cũng hiện thẻ đó.
- [ ] Q đăng cùng Google Form (link dài hay forms.gle đều được), admin duyệt. U vào Khám phá: **không** thấy form của Q. U mở link chia sẻ của Q, bấm Bắt đầu: báo "Bạn đã điền form này ở một đợt trước nên không điền lại được."
- [ ] W thấy form của Q và bắt đầu điền được. Xong thì Q đóng form của mình để không vướng các bước sau.

## Việc 2: hướng sang Gia hạn thay vì tạo form mới

- [ ] P ở trang Đăng form với link của form đã đóng: thẻ cam dưới bước 1 ghi "Bạn đã đăng form này ngày {ngày mở}. Gia hạn form cũ thay vì tạo form mới: người đã điền không phải điền lại, link chia sẻ giữ nguyên." kèm nút chính "Gia hạn form cũ".
- [ ] Bấm "Lưu nháp": lưu được. Bấm "Gửi duyệt": bị chặn, dòng đỏ có "Gia hạn form cũ thay vì gửi form mới", dưới có nút "Gia hạn form cũ".
- [ ] Bấm nút "Gia hạn form cũ": tới trang `/poster/surveys/{id form cũ}/extend`. Bỏ form nháp vừa tạo (Form của tôi › Bỏ form này) cho các bước sau.

## Việc 3: người chỉ giữ chỗ rồi hết giờ thấy lại form

- [ ] Khi form của P đang mở (sau Việc 5), V vào Khám phá: **thấy** form của P và bấm Bắt đầu được.
- [ ] U (đã gửi câu trả lời) **không** thấy form trong Khám phá.
- [ ] Admin mở trang Quản trị › danh sách form: form của P không bị ghi là đã có người nhận chỉ vì lượt hết giờ giữ chỗ.

## Việc 5: giao diện Gia hạn

Form của tôi và trang form
- [ ] P vào Form của tôi: thẻ form Đã đóng có nút chính "Gia hạn form", dòng gợi ý "Form đã đóng. Cần thêm câu trả lời? Bấm Gia hạn form, người đã điền sẽ không phải điền lại."
- [ ] Mở trang form đã đóng: có câu "Cần thêm câu trả lời? Gia hạn form này: người đã điền không thấy lại form, link chia sẻ giữ nguyên." và nút "Gia hạn form". Không còn nút "+ Đăng form mới".

Trang Gia hạn (form đã đóng)
- [ ] Thẻ tóm tắt: "{x} lượt đã duyệt · {y} lượt đang chờ · {z} xu mỗi lượt", dòng "Link chia sẻ và cách điền giữ nguyên."
- [ ] Ô số lượt mặc định 10, dòng "Mục tiêu mới: … lượt. Cần giữ trước … xu. Bạn đang có … xu." đổi ngay khi sửa số.
- [ ] Nhập số lượt lớn hơn số xu cho phép: dải cam "Bạn còn thiếu k xu. Với W xu, bạn thêm được tối đa m lượt." và nút "Đổi thành m lượt". Bấm nút: ô số lượt thành m, dải cam biến mất.
- [ ] Hạn chót mặc định là 23:59 15/12/2026 (hạn cũ đã qua), dòng "Muộn nhất 23:59 ngày 15/12/2026".
- [ ] Phần "Form còn nhận câu trả lời?": Google Form đang nhận thì hiện "Form đang nhận câu trả lời." Tắt nhận câu trả lời trong Google Forms rồi tải lại trang: hiện câu "Form đang tắt nhận câu trả lời." kèm cách mở lại và nút "Kiểm tra lại"; bật lại rồi bấm "Kiểm tra lại": trở về "Form đang nhận câu trả lời."
- [ ] Bấm "Gia hạn và mở lại": hộp thoại "Kiểm tra lại trước khi gia hạn" có Thêm, Mục tiêu mới, Giữ trước, Hạn chót, Mô tả. Bấm "Gia hạn và mở lại" **một lần**: nút thành "Đang gia hạn...", rồi về trang form, trạng thái **Đang mở**, mục tiêu đúng số trong hộp thoại, link chia sẻ y như trước.
- [ ] Ví của P giảm đúng (số lượt thêm × xu mỗi lượt). Admin nhận thông báo "Form vừa gia hạn".
- [ ] Mở trang điện thoại 375px (F12 › chế độ thiết bị): không có gì tràn ngang, nút bấm được.

Trang Thêm lượt (form đang mở)
- [ ] Form của tôi: form Đang mở có nút phụ "Thêm lượt"; trang form có nút "Thêm lượt" cạnh "Đóng form".
- [ ] Trang Thêm lượt: hạn chót mặc định là hạn hiện tại. Chọn hạn sớm hơn: bấm Thêm lượt bị chặn "Hạn chót mới không được sớm hơn hạn cũ".
- [ ] Thêm 2 lượt: mục tiêu tăng 2, form vẫn Đang mở, quỹ tăng đúng.

Chỗ chặn khi mở lại form đã đóng
- [ ] P có form khác đang chờ duyệt hoặc đang mở rồi vào trang Gia hạn form đã đóng: thẻ cam "Bạn đang có form … Mỗi tài khoản 1 form một lúc" và nút "Xem form đó"; nút "Gia hạn và mở lại" bị khóa.
- [ ] P có form nháp cùng link: thẻ "Bạn có form nháp cùng link. Bỏ form nháp đó rồi gia hạn form này." và nút "Bỏ form này"; bỏ xong thì quay về trang Gia hạn, thẻ biến mất.
- [ ] (Khó dựng, có thể bỏ qua) Form đã đóng còn lượt chờ quá 48 giờ chưa đối soát: thẻ "Form còn … lượt chờ quá 48 giờ chưa đối soát…" kèm nút "Đối soát trước". File test SQL đã thử trường hợp này (FB030).

Form chờ duyệt
- [ ] Trang form Chờ duyệt ghi "Form đã được duyệt thì thêm lượt và lùi hạn chót bằng nút Thêm lượt."
