# Góp ý cho "Fillback · Tối ưu hành trình người dùng" (Decision Paper 1.0)

*Người góp ý: Claude, đối chiếu từng mục với code trên nhánh `design/fillback` ngày 03/12 tối (gói bàn giao gửi kèm).*

---

## Kết luận nhanh

Khung tài liệu tốt: tách hai nhóm người dùng, có quyết định, giả định, rủi ro và cổng go/no-go rõ ràng. Tinh thần "không giảm kiểm soát chỉ để giảm click" là đúng.

Vấn đề chính: **tài liệu viết dựa trên đặc tả ngày 26/11, trong khi code hôm nay đã đi xa hơn.** Nhiều việc tài liệu xếp vào P1/P2 hoặc "chỉ làm khi có bằng chứng" thì nay đã có. Ngược lại, vài bước P0 mô tả luồng cũ không còn đúng. Nên sửa phần AS-IS và danh sách P0 trước khi nhóm duyệt, nếu không sẽ lên kế hoạch làm lại thứ đã có.

---

## 1. Những chỗ cần cập nhật theo code hiện tại

| Mục trong tài liệu | Tài liệu đang ghi | Code hiện tại | Đề xuất sửa |
|---|---|---|---|
| R4, R5, R-D4, R-C6 | Người điền mở Google Forms ở tab ngoài, quay lại bấm "Tôi đã gửi". Chỉ bỏ nút này sau pilot, khi có bằng chứng sự kiện gửi đáng tin cậy. | Với Google Form công khai, người điền **làm form ngay trong Fillback**. Fillback tự gửi câu trả lời về form gốc, Google xác nhận nhận được rồi lượt mới được duyệt. Không còn chuyển tab, không còn nút "Tôi đã gửi". | Tách 2 luồng: **(a) điền trong app**, sự kiện gửi đã chắc chắn vì chính Fillback gửi, nên không cần nút xác nhận; **(b) mở form ngoài** (form bắt đăng nhập, nền tảng khác), giữ nút xác nhận như tài liệu viết. |
| C1, C-D1, C-C1 | Dán link, robot gợi ý tiêu đề và thời lượng "nếu ổn định", nếu không thì nhập tay. | Dán link rồi bấm **Kiểm tra**, Fillback tự nhận ra 1 trong 3 cách: điền trong app, kết nối robot, hoặc dán mã (MS Forms, Tally…). Tiêu đề, mô tả, số câu và thời lượng tự điền, người đăng chỉ bấm "Chỉnh lại" nếu thấy sai. | Ghi đúng 3 cách và tiêu chí tự chọn. Cách đếm thời lượng dựa trên loại câu, không cần AI. |
| C3, C-D3, C-C3 | Người đăng tự cấu hình mã CQCL và tin nhắn xác nhận trong Google Forms theo checklist. | **Không còn bước cấu hình** với cách điền trong app. Cách robot thì robot tự thêm câu "Mã Fillback". Chỉ form ngoài Google mới cần thêm 1 câu hỏi. | Bỏ checklist cấu hình khỏi P0. Chỉ giữ hướng dẫn 1 dòng cho form ngoài Google. |
| C-D6, C-R5 | "Không đọc nội dung phản hồi", chỉ gửi mã. | Robot **có đọc câu trả lời** để tìm mã và chấm câu bẫy. Khi điền trong app, câu trả lời **đi qua máy chủ Fillback** rồi mới tới Google, Fillback không lưu nội dung. | Sửa giả định này cho đúng, và bổ sung vào **Thông báo xử lý dữ liệu**: Fillback đọc câu trả lời chỉ để đối soát và chấm câu bẫy, không lưu lại. Đây là điểm pháp lý quan trọng nhất cần sửa. |
| R-D6, [S5] | Tự động hóa bằng Apps Script trigger, cần chủ form cài đặt. | Không dùng Apps Script. Robot là tài khoản dịch vụ Google: người đăng thêm email robot làm cộng tác viên, robot đọc form 5 phút một lần. | Thay [S5] bằng Google Forms API, bỏ yêu cầu chủ form cài script. |
| C6, C-D4 | Dán mã theo lô, duyệt các lượt hợp lệ, xem riêng các ngoại lệ. | Đã có đủ: lượt bình thường **tự duyệt**; trang Quản lý lượt chỉ hiện các lượt cần xem (điền quá nhanh…) với nút Duyệt và Từ chối; quá 72 giờ thì tự duyệt; vẫn còn ô dán mã cho form ngoài Google. | Đổi trạng thái từ "cần làm" sang "đã có, cần kiểm thử". |
| C-D5, [S2] | Cơ chế thu phí "chưa chốt, dùng có điều kiện". | Nhóm đã chốt: **45.000đ / gói = 30 lượt Ngắn, 15 Vừa, 10 Dài**, tối đa 5 gói một form, người điền được thêm 1 xu mỗi lượt. Chỉ bán lượt, không bán xu. | Cập nhật [S2] thành "đã chốt 03/12". Giới hạn 5 gói một form đã giảm một phần rủi ro C-R4 (bán quá khả năng giao). |
| R6 | "Mở 10 xu khởi đầu nếu đủ điều kiện." | Ai tạo tài khoản cũng được **10 xu dùng ngay**, không khóa. | Sửa câu này. Thêm rủi ro tạo nhiều tài khoản để lấy xu (mức thấp vì xu chỉ dùng để đăng form). |
| Mục 03 | Chưa truy cập được web, AS-IS lấy từ đặc tả. | Có thể chạy thử trên máy (nhánh `design/fillback`). | Khi Hạo đã chạy được, chụp lại màn hình AS-IS thật thay cho luồng theo đặc tả. |

---

## 2. Tài liệu đang thiếu

1. **Câu bẫy (kiểm tra sự tập trung).**
   - Người đăng chọn câu bẫy và đáp án đúng; Fillback tự chấm ở cả cách điền trong app lẫn cách robot.
   - Form Ngắn sai 1 câu là bị loại; form Vừa và Dài phải sai từ 2 câu (theo luật của Prolific).
   - Lượt bị loại không gửi về form và người đăng không mất xu.
   - Đây là chốt chặn chất lượng chính. Nên có quyết định riêng và đưa vào guardrail: tỷ lệ lượt sai câu bẫy.
2. **Luồng cho nền tảng khác Google** (MS Forms, Tally, Typeform): người điền dán mã vào câu "Mã Fillback", người đăng tải file kết quả rồi dán cột mã vào Fillback.
3. **Khiếu nại.** Tài liệu ghi "khiếu nại trong 48 giờ", nhưng hiện app chỉ hiện được trạng thái "Đang tranh chấp", **chưa có nút để người điền khiếu nại**. Cần quyết định: làm trước pilot, hay pilot nhận khiếu nại qua form góp ý trong app.
4. **Rủi ro mới cần thêm vào bảng:**

| Rủi ro | Mức | Phòng ngừa và phát hiện | Ứng phó |
|---|---|---|---|
| Google đổi trang form, khiến cách điền trong app hỏng | Cao | Theo dõi tỷ lệ gửi về form thất bại; app đã báo lỗi rõ khi Google không nhận câu trả lời. | Chuyển form đó sang robot hoặc mở form ngoài, vì cả hai cách này vẫn chạy song song. |
| Người đăng chọn sai đáp án câu bẫy, khiến nhiều lượt bị loại oan | Cao | Nhóm xem câu bẫy khi duyệt form; theo dõi form có tỷ lệ bị loại bất thường. | Tạm dừng form, sửa câu bẫy, xem xét duyệt lại các lượt bị loại. |
| Câu trả lời đi qua máy chủ Fillback | Cao | Không ghi log nội dung câu trả lời; chỉ chuyển tiếp. | Sửa Thông báo xử lý dữ liệu trước pilot. |

5. **KPI cho luồng mới.** Chỉ số "Confirmation drop-off" không còn ý nghĩa với cách điền trong app. Nên thêm 3 chỉ số:
   - tỷ lệ gửi về form thành công;
   - tỷ lệ lượt sai câu bẫy;
   - tỷ lệ form dùng được cách điền trong app (so với robot và dán mã).

---

## 3. Đề xuất sắp lại P0 cho 04–05/12

Nhóm còn rất ít ngày trước pilot. Nên **ưu tiên đưa phần đã code lên chạy thật** thay vì làm lại giao diện:

| Ưu tiên | Việc | Ai |
|---|---|---|
| 1 | Review PR, chạy `db push` file migration `growth_features`, cài các biến môi trường trên Vercel | Hạo |
| 2 | Thử cách điền trong app với 3–5 Google Form thật (nhiều phần, lưới, có ảnh, chuyển phần theo câu trả lời) | Uyên + Hạo |
| 3 | Sửa Thông báo xử lý dữ liệu (robot đọc câu trả lời, câu trả lời đi qua máy chủ) và thêm mục Thanh toán, hoàn tiền vào Điều khoản | Nhóm |
| 4 | Chạy lại 14 tình huống gốc, cộng thêm: điền trong app, câu bẫy, từ chối lượt, tự duyệt sau 72 giờ, mua gói | QA |
| 5 | Quyết định về nút khiếu nại | Product |

Các việc **R-C1 (xem trước khi đăng nhập)** và **C-C2 (chia form đăng bài thành 3 màn hình)** nên để P1:
- Trang chia sẻ `/s/...` và trang Gói đã xem được khi chưa đăng nhập.
- Form đăng bài hiện là 1 trang 4 phần, phần lớn đã tự điền. Chia ra 3 màn hình có thể làm tăng bước (đúng như rủi ro C-R6 tài liệu tự nêu).

---

## 4. Góp ý nhỏ về cách viết

- Đổi "mã CQCL" thành **"mã Fillback"** cho khớp tên mới.
- Đổi "điểm" thành **"xu"** ở mọi chỗ còn sót.
- Mục 02 và mục 12 nên ghi rõ ngày cổng quyết định sẽ dùng phiên bản code nào (ví dụ commit trên nhánh `design/fillback`), để tránh tình trạng "audit theo đặc tả" lặp lại.
- Giữ nguyên các nguyên tắc tốt sẵn có: không cấp xu chỉ vì người dùng bấm nút, phân biệt rõ "đã gửi / khớp mã / được duyệt", và luôn có cách làm thủ công dự phòng.
