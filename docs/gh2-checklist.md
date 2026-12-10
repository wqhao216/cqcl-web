# Batch GH2 · Danh sách thử tay (Gia hạn kèm sửa nội dung, cần duyệt lại)

Làm sau khi đã chạy **lần lượt** migration GH1 `20261211090000_gh1_extend_survey.sql` (nếu chưa chạy) và GH2 `20261212090000_gh2_extend_review.sql`, rồi file test `supabase/manual-tests/gh2_extend_review_test.sql` ra "Success. No rows returned". Thử trên bản preview Vercel của nhánh `feature/gh2-gia-han-duyet` (hoặc `npm run dev` trên máy), trước 15/12/2026.

## Tài khoản cần

| Tên gọi | Cần có | Ghi chú |
|---|---|---|
| P: người đăng | Đã onboarding, **ít nhất 40 xu**, có 1 form **Đã đóng** (đã có ít nhất 1 lượt được duyệt, không còn lượt chờ đối soát), không có form Chờ duyệt / Đang mở / Tạm dừng | Tài khoản test, gắn nhãn để loại khỏi số liệu |
| A: người duyệt | `is_admin`, **khác** P | Người quản trị không duyệt yêu cầu của chính mình |

Nếu có thêm 1 tài khoản người điền thì làm được bước sàng lọc ở Việc 4 (không bắt buộc).

Mẹo: muốn có form Đã đóng nhanh thì P đăng form 1 đến 2 lượt, A duyệt, có người điền, P duyệt lượt; form tự đóng vì đủ lượt.

## Việc 1: trang Gia hạn của form đã đóng (P)

- [ ] Form của tôi › form Đã đóng › "Gia hạn form". Dưới phần Mô tả có khối gập "Sửa nội dung form (cần duyệt lại)", đang đóng, ghi "Tiêu đề, thời lượng, người điền, câu sàng lọc, kiểm soát chất lượng. Không sửa thì form mở lại ngay."
- [ ] Mở khối: có ô Link form và Cách điền chỉ để xem, dòng "Không đổi được khi gia hạn."; ô Tiêu đề, 3 mức Ngắn / Vừa / Dài với nút − / +, các nhóm Trường / Năm học / Nhóm ngành, Câu hỏi sàng lọc, Kiểm soát chất lượng (giống bộ Đăng form).
- [ ] Chưa sửa gì: nút chính vẫn là "Gia hạn và mở lại", không có nhãn "Cần duyệt lại".
- [ ] Sửa tiêu đề: đầu khối hiện nhãn "Cần duyệt lại", dưới trang có dải "Cần duyệt lại · Form giữ nguyên trạng thái Đã đóng tới khi nhóm Fillback duyệt, thường trong 12 giờ (08:00–22:00).", nút chính thành "Gửi duyệt gia hạn". Sửa tiêu đề về như cũ: nhãn và dải biến mất, nút trở lại "Gia hạn và mở lại".
- [ ] Đổi thời lượng từ mức Ngắn sang Vừa (ví dụ 8 phút): "Cần giữ trước" tăng gấp đôi (2 xu mỗi lượt), có dòng "Nhóm Fillback chạy thử lại và chốt số phút lúc duyệt…".
- [ ] Form điền trên Fillback (hoặc có câu bẫy): phần Kiểm soát chất lượng chỉ ghi "Câu kiểm tra sự tập trung: Có/Không" và "… không đổi được khi gia hạn."
- [ ] Mở trang Thêm lượt của một form **Đang mở** (nếu có): thẻ tóm tắt có câu "Muốn đổi thời lượng hoặc người điền? Đóng form trước, rồi bấm Gia hạn form." và **không** có khối sửa nội dung.

## Việc 2: gửi duyệt và rút yêu cầu (P)

- [ ] Sửa tiêu đề và thời lượng, thêm 5 lượt, bấm "Gửi duyệt gia hạn": hộp thoại "Kiểm tra lại trước khi gửi duyệt" có các dòng Tiêu đề và Thời lượng dạng "cũ → mới", ghi chú "Xu chỉ được giữ trước khi yêu cầu được duyệt…". Bấm "Gửi duyệt gia hạn" **một lần**: về trang form.
- [ ] Trang form: nhãn trạng thái "Đang chờ duyệt gia hạn", hộp "Thêm 5 lượt, hạn mới …, sửa tiêu đề, thời lượng. Gửi lúc …" và nút "Rút yêu cầu". Không có nút "Gia hạn form". Tiêu đề form **vẫn là tiêu đề cũ**, ví **không đổi**.
- [ ] Form của tôi: thẻ form có nhãn "Đang chờ duyệt gia hạn", dòng "Yêu cầu gia hạn đang chờ nhóm Fillback duyệt. Bạn chưa cần làm gì."
- [ ] P vào Đăng form, gửi duyệt một form khác: bị chặn vì luật 1 form (yêu cầu chờ duyệt tính là 1 form). Bỏ form nháp đó.
- [ ] Mở thẳng `/poster/surveys/{id}/extend`: tự quay về trang form.
- [ ] Bấm "Rút yêu cầu" › "Rút yêu cầu": hộp biến mất, nhãn trở lại "Đã đóng", nút "Gia hạn form" hiện lại.
- [ ] Gửi lại yêu cầu như bước đầu để dùng cho Việc 3.

## Việc 3: duyệt trên trang Quản trị (A)

- [ ] Mục Quản trị ở thanh bên có số chờ tăng 1. Trang Quản trị › tab "Form chờ duyệt": dưới các form chờ duyệt có khối "Yêu cầu gia hạn · 1".
- [ ] Thẻ yêu cầu: nhãn "Gia hạn kèm sửa", mỗi trường sửa nằm trên nền vàng dạng "cũ (gạch) → mới (đậm)", dòng Thêm lượt, Hạn chót mới (kèm hạn cũ), Lượt chưa quyết, Ví người đăng.
- [ ] Ô "Thời lượng chốt" điền sẵn số phút mới của người đăng (không sửa thời lượng thì là số phút đã chốt lần trước). Dòng bên cạnh ghi "… xu mỗi lượt · giữ trước … xu cho 5 lượt thêm".
- [ ] Trả về với lý do ngắn hơn 5 ký tự: nút Trả về bị khóa. Ghi lý do "Tiêu đề chưa rõ, sửa lại giúp" › "Trả về": thẻ báo "Đã trả về cho người đăng."
- [ ] P nhận thông báo "Yêu cầu gia hạn bị trả về". Trang form của P: hộp vàng "Yêu cầu gia hạn bị trả về", lý do, nút "Sửa yêu cầu". Form vẫn Đã đóng, tiêu đề cũ.
- [ ] P bấm "Sửa yêu cầu": trang Gia hạn có hộp "Lý do yêu cầu trước bị trả về", khối sửa nội dung đang mở sẵn với tiêu đề và thời lượng đã sửa lần trước, số lượt thêm là 5. Sửa tiêu đề rồi "Gửi duyệt gia hạn": thành yêu cầu mới (nhãn "Đang chờ duyệt gia hạn").
- [ ] A tick đủ 6 ô, giữ số phút đề xuất, "Duyệt": thẻ báo "Đã duyệt, form đang mở." P nhận thông báo "Gia hạn được duyệt" với câu "“{tiêu đề mới}” đã mở lại với 5 lượt mới". Trang form: Đang mở, tiêu đề mới, link chia sẻ y như trước, ví P giảm đúng 5 × xu mỗi lượt mới.
- [ ] A bấm lại Duyệt trên thẻ cũ (chưa tải lại trang) hoặc mở tab khác bấm: báo "Yêu cầu không còn chờ duyệt…", ví P không bị trừ thêm.

## Việc 4: chỗ chặn và trường hợp khó (có thể bỏ qua nếu khó dựng)

- [ ] Thiếu xu lúc duyệt: P gửi yêu cầu thêm nhiều lượt, rồi tiêu bớt xu (hoặc A chốt số phút cao hơn để xu mỗi lượt tăng). A bấm Duyệt: thẻ báo "Người đăng thiếu … xu nên yêu cầu được trả về.", P nhận lý do "Không đủ xu để giữ trước: cần … xu, đang có … xu.", form vẫn Đã đóng.
- [ ] Còn lượt chờ đối soát: form đã đóng còn lượt chờ, P sửa câu sàng lọc hoặc người điền: khối hiện dải "Form còn … lượt đang điền hoặc chờ đối soát…" với nút "Đối soát trước", bấm "Gửi duyệt gia hạn" bị chặn "Còn … lượt chưa có quyết định…". Sửa tiêu đề, thời lượng thì vẫn gửi được.
- [ ] Đổi câu sàng lọc (cần 1 tài khoản người điền chưa điền form): sau khi duyệt, người đó mở form thì được hỏi câu sàng lọc **mới**.
- [ ] Từ chối: A ghi lý do và "Từ chối": P thấy "Yêu cầu gia hạn không được duyệt" và lý do; nút "Gia hạn form" vẫn còn (gia hạn không sửa nội dung).
- [ ] Mở trang điện thoại 375px (F12 › chế độ thiết bị) ở trang Gia hạn có khối sửa nội dung và thẻ quản trị: không có gì tràn ngang.
