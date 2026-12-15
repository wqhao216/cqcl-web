# Runbook Paid GO: trực thanh toán Gói Tăng tốc

Dành cho người trực thanh toán của nhóm. Không cần biết code. Mọi bước làm trên giao diện, trừ các ô ghi [Supabase SQL Editor] là việc của Hạo.

Nơi làm mỗi bước:

- **[Fillback /admin]**: trang https://fillback.io.vn/admin, đăng nhập bằng tài khoản quản trị. Phần **Đơn Gói Tăng tốc** có 5 tab: Kiểm tra cung, Chờ xác nhận tiền, Đang giao, Cần hoàn tiền, Đã xong.
- **[App ngân hàng]**: app của tài khoản nhận tiền. Chủ tài khoản là thành viên nhóm phụ trách thanh toán. Tên chủ tài khoản và ngân hàng hiện ở trang Chính sách hoàn tiền, mục 7.
- **[Google Sheet]**: file "Fillback - Sổ thanh toán".
- **[Supabase SQL Editor]**: chỉ Hạo làm.

Mốc chính (theo Chính sách thanh toán và hoàn tiền đã công bố):

- Xác nhận chuyển khoản trong **2 giờ**. Chỉ tính giờ trong khung **08:00 đến 22:00** mỗi ngày.
- Mã QR có hiệu lực 25 phút (`app_config.boost_qr_minutes`, Batch QR1).
- Đơn được giao lượt tối đa 7 ngày.
- Hoàn tiền trong 7 ngày kể từ ngày quyết toán, vào đúng tài khoản người mua đã chuyển.

---

## 1. Trước ca

Làm lúc 08:00 mỗi ngày và mỗi khi đổi người trực.

1. **[Fillback /admin]** Đăng nhập. Phải thấy phần **Đơn Gói Tăng tốc**. Không thấy trang Quản trị: tài khoản chưa là quản trị, báo Hạo chạy Khối A trong `docs/sql/paid-go-switch.sql`.
2. **[Fillback /admin]** Đọc số "· N cần xử lý" cạnh tiêu đề. Xem lần lượt tab **Kiểm tra cung**, **Chờ xác nhận tiền** và **Cần hoàn tiền**. Đơn tồn từ tối hôm trước thì làm trước.
3. Mở trang https://fillback.io.vn/legal/refund, xem mục 7 "Đơn vị bán và tài khoản nhận tiền".
   - Tên chủ tài khoản và ngân hàng ở đó phải đúng tài khoản trong [App ngân hàng].
   - Sai tên, hoặc không có câu "Tiền chuyển vào tài khoản cá nhân của…": báo Hạo ngay, chưa nhận đơn nào.
4. **[App ngân hàng]** Đăng nhập được. Thông báo biến động số dư đang bật.
5. **[Google Sheet]** Mở "Fillback - Sổ thanh toán". Ghi một dòng "Bắt đầu ca" với giờ và tên người trực.
6. **[Supabase SQL Editor]** (Hạo, mỗi sáng) Chạy `docs/sql/paid-go-checks.sql`.
   - PG01 đến PG07 và PG09 phải là `true`. Dòng nào `false` thì xử lý theo đầu file đó.
   - PG03, PG04 hoặc PG05 sai thì xem mục 10.

Quy tắc chung: **không xử lý đơn của chính mình**. /admin hiện "Đơn của chính bạn, nhờ quản trị khác xử lý." ở những đơn đó: chuyển cho quản trị khác.

## 2. Kiểm tra cung (tab "Kiểm tra cung")

Đơn chỉ vào tab này khi form có câu sàng lọc. Lúc tạo đơn, hệ thống chưa trừ được người sẽ trượt câu sàng lọc, nên cần một người xem.

1. **[Fillback /admin]** Mở tab **Kiểm tra cung**. Mỗi đơn có:
   - "Cung lúc tạo đơn: X người phù hợp / cần Y". X là cận trên.
   - Tiêu chí và câu sàng lọc của form, kèm câu trả lời được tính là đạt.
   - Link "xem form".
2. Ước xem trong X người có bao nhiêu người trả lời đạt câu sàng lọc.
   - Chắc chắn vẫn còn ít nhất Y người: **Đạt**.
   - Không chắc: **Không đạt**. Người mua chưa chuyển tiền nên không mất gì.
3. Gõ "Ghi chú căn cứ", từ 5 ký tự. Ví dụ: "X=80, câu sàng lọc hẹp (chỉ người đi làm thêm), ước 30 người đạt, cần 60".
4. Bấm **Đạt** hoặc **Không đạt**, rồi OK ở hộp hỏi lại.
   - Đạt: hệ thống cấp mã QR 25 phút cho người mua. Đơn chuyển sang tab **Chờ xác nhận tiền**.
   - Báo lỗi "Hệ thống đang giao đủ 5 gói": để nguyên đơn, thử lại sau khi có đơn khác xong. Quá 24 giờ vẫn kẹt thì báo Hạo.
   - Báo lỗi "form không còn mở hoặc đã qua hạn chót": bấm **Không đạt**, ghi chú "Form đã đóng".
5. **[Google Sheet]** Không cần ghi: chưa có tiền.

## 3. Xác nhận tiền (tab "Chờ xác nhận tiền")

Hạn: 2 giờ kể từ lúc tiền vào tài khoản, chỉ tính trong khung 08:00 đến 22:00.

- Tiền vào lúc 21:30: hạn là 09:30 sáng hôm sau.
- Tiền vào lúc 23:00: hạn là 10:00 sáng hôm sau.

Các bước:

1. **[App ngân hàng]** Có thông báo tiền vào. Mở giao dịch đó, ghi lại 4 thứ: **số tiền**, **nội dung chuyển khoản**, **mã giao dịch** (app có thể gọi là "mã tham chiếu" hoặc "số bút toán") và **giờ chuyển**. Chụp màn hình giao dịch.
2. **[Fillback /admin]** Mở tab **Chờ xác nhận tiền**, tìm đơn có mã `FB` + 6 ký tự trùng với nội dung chuyển khoản. Bấm Ctrl+F rồi gõ mã để tìm.
   - Đơn ghi "Người mua báo đã chuyển lúc…" đứng đầu danh sách.
   - Đơn ghi "người mua chưa bấm Tôi đã chuyển khoản" vẫn xác nhận được nếu tiền đã về đúng.
3. So **đủ 3 điều**:
   - Số tiền nhận **đúng bằng** số in đậm cạnh mã đơn. Thiếu hay thừa 1đ cũng là sai.
   - Nội dung chuyển khoản **có đúng mã** `FB…` của đơn.
   - Giờ chuyển **trước** giờ "QR hết hạn" ghi ở đơn.
4. Đủ cả 3:
   - Dán mã giao dịch vào ô "Mã giao dịch trên sao kê (bắt buộc)".
   - Bấm **Xác nhận đã nhận tiền**. Hộp hỏi lại ghi số tiền và mã: đọc kỹ rồi bấm OK.
   - Phải thấy dòng "Đã mở N lượt cho form." Đơn chuyển sang tab **Đang giao**.
5. Thiếu một trong 3 điều: **không bấm Xác nhận**. Làm theo mục 4 nếu sai số tiền hoặc nội dung, mục 5 nếu tiền tới sau khi QR hết hạn.
6. **[Google Sheet]** Ghi một dòng loại **Nhận** (xem mục 8).

Thông báo lỗi có thể gặp:

| Thông báo | Nghĩa | Làm gì |
|---|---|---|
| "Đơn đã được xác nhận trước đó, không cộng thêm lượt." | Người khác đã bấm rồi | Kiểm Sheet đã có dòng chưa, chưa có thì ghi. |
| "giao dịch này đã dùng cho đơn khác" | Mã giao dịch đã gắn với đơn khác | Dừng. Kiểm lại xem có dán nhầm mã không. Không nhầm thì báo Hạo. |
| "form không còn mở hoặc đã qua hạn chót, ghi sai lệch để hoàn tiền" | Tiền về khi form đã đóng | Làm mục 4 với ghi chú "Form đã đóng khi tiền về", hoàn đủ. |
| "mục tiêu form tối đa 500 lượt" | Form đã quá nhiều lượt | Báo Hạo, chưa bấm gì thêm. |

Tiền vào mà nội dung **không có mã FB nào** và không đoán được của đơn nào:

- Không bấm gì trên /admin.
- Ghi Sheet loại **Không rõ** kèm ảnh chụp.
- Báo Hạo.

## 4. Sai số tiền hoặc sai nội dung

Theo chính sách đã công bố, chuyển sai số tiền hoặc sai nội dung thì **đơn không được kích hoạt**. Fillback liên hệ người mua trong 2 giờ và hoàn khoản đã nhận. Trên /admin chỉ có một cách xử lý là hoàn **đủ** số đã nhận. Người mua muốn mua tiếp thì tạo đơn mới.

1. Gửi email cho người mua (email ghi ở dòng "Người mua …" của đơn) **trong 2 giờ** từ hộp thư fillback.team@gmail.com. Nội dung mẫu:
   > Fillback đã nhận [số tiền] cho đơn [mã FB…], khác với số tiền [hoặc: nội dung] của đơn. Đơn không được kích hoạt. Fillback sẽ hoàn đủ [số tiền] vào tài khoản bạn đã chuyển trong 7 ngày. Bạn có thể tạo đơn mới trong ứng dụng.
2. **[Fillback /admin]** Ở đơn đó (tab **Chờ xác nhận tiền**), bấm **Sai số tiền hoặc nội dung**.
   - "Số tiền thực nhận trên sao kê (đ)": gõ đúng số tiền đã vào tài khoản, chỉ chữ số.
   - "Ghi chú (bắt buộc, từ 5 ký tự)": ví dụ "Chuyển 40.000đ, thiếu 5.000đ, nội dung đúng FBxxxxxx".
   - Bấm **Ghi sai lệch**, đọc hộp hỏi lại rồi bấm OK. Đơn chuyển sang tab **Cần hoàn tiền**.
   - Lỡ bấm vào chế độ này: bấm **Quay lại**.
3. **[Google Sheet]** Ghi dòng loại **Sai lệch**.
4. Hoàn tiền theo mục 6. Nên hoàn ngay, chậm nhất 7 ngày.

## 5. Tiền tới sau khi QR hết hạn

Chính sách đã công bố: QR hết hạn sau 25 phút. Người mua đã chuyển sau lúc đó thì được hoàn, đơn không kích hoạt.

Batch QR1: người mua tự hủy được đơn chưa báo chuyển khoản; quản trị cũng hủy được ở tab **Kiểm tra cung** và **Chờ xác nhận tiền** (nút "Hủy đơn", ghi lý do). Đơn đã hủy nằm ở tab **Đã xong**, dòng "Đã hủy …". Người mua hủy rồi vẫn lỡ chuyển khoản: xử lý như đơn đã hết hạn ở tab **Đã xong** bên dưới (báo Hạo).

So **giờ chuyển** trên [App ngân hàng] với giờ "QR hết hạn" ghi ở đơn:

- **Chuyển trước giờ hết hạn**: tiền hợp lệ.
  - Đơn còn ở tab **Chờ xác nhận tiền** (còn nút): làm như mục 3.
  - Đơn đã ở tab **Đã xong** với dòng "QR hết hạn…, chưa có chuyển khoản được ghi nhận" (không còn nút): **báo Hạo**. Ghi Sheet loại **Không rõ** kèm mã đơn.
- **Chuyển sau giờ hết hạn**: hoàn đủ.
  - Đơn còn nút (vài phút đầu sau khi hết hạn, hệ thống chưa kịp chuyển trạng thái): làm như mục 4, ghi chú "Chuyển sau khi QR hết hạn".
  - Đơn đã ở tab **Đã xong** (không còn nút): **báo Hạo**. /admin chưa có nút cho đơn đã hết hạn thanh toán. Ghi Sheet loại **Không rõ**, kèm mã đơn và ảnh chụp.

Người mua email đến fillback.team@gmail.com kèm mã chuyển khoản: trả lời trong 2 giờ (khung 08:00 đến 22:00) rằng Fillback đã nhận và sẽ hoàn trong 7 ngày.

## 6. Hoàn tiền (tab "Cần hoàn tiền"), luôn có người thứ hai kiểm

Đơn vào tab này trong 2 trường hợp:

- Đơn đã quyết toán mà còn lượt chưa giao. Số hoàn = (lượt mua − lượt được chấp nhận) × giá mỗi lượt. Hệ thống tự tính.
- Đơn đã ghi sai lệch ở mục 4 hoặc 5. Số hoàn = số đã nhận.

1. **[Fillback /admin]** Tab **Cần hoàn tiền**. Mỗi đơn ghi "Hoàn **X** cho email…, vào tài khoản đã chuyển". X là số phải hoàn. Không tự tính lại.
2. **[Google Sheet]** Tìm dòng **Nhận** hoặc **Sai lệch** của đơn đó để biết giao dịch gốc. **[App ngân hàng]** Mở lại giao dịch gốc, lấy **tên và số tài khoản người đã chuyển**.
3. **[Google Sheet]** Ghi dòng loại **Hoàn**, trạng thái "chờ kiểm": số tiền X, mã đơn, tên và tài khoản người nhận hoàn (lấy từ giao dịch gốc), kèm ảnh chụp giao dịch gốc.
4. **Người thứ hai** (thành viên nhóm khác người chuyển, nên là quản trị khác) kiểm trên Sheet và /admin:
   - X trùng số trên /admin.
   - Tài khoản nhận hoàn trùng tài khoản đã chuyển cho đơn đó trong ảnh giao dịch gốc.
   - Kiểm xong thì ghi tên vào cột "Người kiểm".
   - **Chưa có người kiểm thì chưa chuyển.**
5. **[App ngân hàng]** Chuyển đúng X vào đúng tài khoản đó. Nội dung: `Fillback hoan FBxxxxxx`. Chụp màn hình giao dịch hoàn, ghi lại mã giao dịch.
6. **[Fillback /admin]** Dán mã giao dịch vào ô "Mã giao dịch hoàn tiền (bắt buộc)", bấm **Đã hoàn tiền**, rồi OK.
   - Phải thấy "Đã ghi hoàn tiền."
   - Thấy "Đơn đã được đánh dấu hoàn trước đó.": có thể đã có người khác hoàn. Dừng, kiểm Sheet và [App ngân hàng] xem có bị hoàn 2 lần không, rồi báo Hạo.
7. **[Google Sheet]** Đổi dòng **Hoàn** sang "đã chuyển", ghi mã giao dịch hoàn.
8. Email người mua: "Fillback đã hoàn [X] cho đơn [mã FB…], mã giao dịch [mã]."

Người mua xin hoàn vào **tài khoản khác** tài khoản đã chuyển: không làm, báo Hạo.

## 7. Không bao giờ

- Không bấm **Xác nhận đã nhận tiền** khi chưa thấy tiền trong [App ngân hàng]. Ảnh chụp người mua gửi **không** tính.
- Không xử lý đơn của chính mình, hay đơn mua cho form của chính mình. Nhờ quản trị khác.
- Không nhận tiền qua kênh khác: tiền mặt, ví điện tử, tài khoản khác, chuyển "hộ". Không gửi số tài khoản qua tin nhắn. Fillback chỉ nhận tiền qua mã QR trong ứng dụng.
- Không bán xu, không đổi xu ra tiền, không hoàn bằng xu.
- Không hứa số lượt, hay ngày giao ngoài chính sách. Fillback không cam kết giao đủ lượt; lượt không giao được thì hoàn theo đơn giá.
- Không chuyển hoàn khi chưa có người thứ hai kiểm. Không hoàn vào tài khoản khác tài khoản đã chuyển.
- Không sửa dữ liệu bằng SQL tay. Không tự chạy Khối B (bật) trong `paid-go-switch.sql`.
- Không xóa hay sửa đè dòng cũ trong Sheet. Ghi sai thì thêm dòng "Sửa" ghi rõ sửa dòng nào.
- Không đưa ảnh sao kê, số tài khoản hay email người mua vào nhóm chat đông người hay ra ngoài nhóm.

## 8. Sổ ghi tay: Google Sheet "Fillback - Sổ thanh toán"

Một tab **Sổ**, mỗi giao dịch một dòng, chỉ thêm dòng. Cột:

| Cột | Ghi gì |
|---|---|
| Thời điểm | Giờ VN lúc làm, dạng `dd/mm hh:mm` |
| Loại | Nhận · Sai lệch · Hoàn · Không rõ · Sửa · Bắt đầu ca · Đối chiếu |
| Mã đơn | `FBxxxxxx` (để trống nếu Không rõ) |
| Email người mua | Lấy từ /admin |
| Số tiền (đ) | Nhận: số tiền vào. Hoàn: số tiền ra |
| Mã giao dịch ngân hàng | Mã giao dịch của khoản vào, hoặc của khoản hoàn |
| Tài khoản đối ứng | Tên và 4 số cuối tài khoản người chuyển, hoặc người nhận hoàn |
| Trạng thái trên /admin sau khi bấm | Ví dụ "Đang giao", "Cần hoàn tiền", "Đã xong" |
| Người làm | Tên |
| Người kiểm | Bắt buộc với dòng Hoàn |
| Ảnh | Link ảnh chụp trong thư mục Drive của nhóm |
| Ghi chú | Lý do, tình huống |

Một tab **Đối chiếu ngày**, mỗi ngày một dòng (xem mục 9).

## 9. Đối chiếu 22:00

Mỗi tối lúc 22:00, người trực làm. Lệch thì báo Hạo trong tối đó.

1. **[App ngân hàng]** Lọc giao dịch trong ngày, cộng:
   - Tổng tiền **vào** có nội dung `FB…`.
   - Tổng tiền **ra** có nội dung `Fillback hoan`.
2. **[Google Sheet]** Cộng các dòng trong ngày:
   - Tổng **Nhận** + **Sai lệch**.
   - Tổng **Hoàn** đã chuyển.
3. Hai tổng vào phải bằng nhau. Hai tổng ra phải bằng nhau.
4. **[Fillback /admin]** Kiểm:
   - Tab **Chờ xác nhận tiền** không còn đơn "Người mua báo đã chuyển lúc…" quá 2 giờ mà tiền đã về.
   - Mỗi dòng Nhận trong Sheet có đơn ở **Đang giao** (hoặc Đã xong).
   - Mỗi dòng Hoàn trong Sheet có đơn ở **Đã xong** với "chứng từ hoàn …".
5. **[Google Sheet]** Tab **Đối chiếu ngày**: ghi ngày, tổng vào, tổng ra, số đơn đang chờ, có lệch không, tên người đối chiếu.
6. Dòng **Không rõ** chưa xử lý: nhắc Hạo.

**[Supabase SQL Editor]** (Hạo, khi cần đối chiếu với database) Chạy câu chỉ đọc dưới đây. Nó liệt kê các đơn được xác nhận, ghi sai lệch hoặc hoàn trong ngày (giờ VN):

```sql
begin; set transaction read only;
select o.transfer_code, o.status, o.amount_vnd, o.received_vnd, o.bank_ref,
       to_char(o.confirmed_at at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI') as luc_xac_nhan,
       o.refund_vnd, o.refund_ref,
       to_char(o.refunded_at at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI') as luc_hoan
from public.boost_orders o
where (o.confirmed_at at time zone 'Asia/Ho_Chi_Minh')::date = (now() at time zone 'Asia/Ho_Chi_Minh')::date
   or (o.refunded_at  at time zone 'Asia/Ho_Chi_Minh')::date = (now() at time zone 'Asia/Ho_Chi_Minh')::date
order by coalesce(o.confirmed_at, o.refunded_at);
rollback;
```

## 10. Khi nào tắt khẩn cấp

Báo Hạo tắt ngay khi gặp một trong các trường hợp:

- Tên chủ tài khoản trên trang Chính sách hoàn tiền mục 7, hoặc trên mã QR, **không đúng** tài khoản nhận tiền.
- [App ngân hàng] không đăng nhập được, tài khoản bị khóa hay bị giới hạn, hoặc nghi lộ tài khoản.
- Không ai trực được để xác nhận tiền trong 2 giờ, ví dụ cả nhóm thi hoặc mất mạng.
- Có người mạo danh Fillback nhắn tin đòi chuyển khoản.
- Nhiều khoản tiền vào không xác định được đơn, hoặc tổng đối chiếu lệch mà chưa rõ lý do.
- `paid-go-checks.sql` báo PG03, PG04 hoặc PG05 `false`.
- Hạo thấy cron không chạy (PG06 `false`). Khi cron không chạy, QR không hết hạn và đơn không được quyết toán.

Cách tắt, Hạo làm:

1. **[Supabase SQL Editor]** Chạy **Khối C** trong `docs/sql/paid-go-switch.sql`, điền email quản trị và lý do.
2. **[Vercel]** Đặt `NEXT_PUBLIC_PAID_ENABLED=false`, rồi Redeploy.

Tắt chỉ chặn **đơn mới**. Đơn đã có vẫn chạy và vẫn xử lý trên /admin như bình thường: người trực tiếp tục xác nhận tiền, ghi sai lệch và hoàn tiền theo các mục trên. Đơn đang ở **Kiểm tra cung** lúc tắt thì hỏi Hạo trước khi bấm Đạt.

Bật lại chỉ khi nhóm đã xử lý xong nguyên nhân: Hạo chạy lại `paid-go-checks.sql` rồi Khối B.

## 11. Mốc cuối

- **23:59 ngày 25/12/2026**: hạn chót muộn nhất của mọi form (Batch PX1 nới từ 15/12). Sau mốc này không còn form mở để mua gói, các đơn đang giao đều đóng giao.
  - Nhóm chốt ngày Hạo chạy Khối C và đặt `NEXT_PUBLIC_PAID_ENABLED=false`. Hạo chốt ngày 15/12: vẫn thu tiền sau 15/12, nên Khối C chỉ chạy sau mốc 25/12.
- Lượt cuối cùng có thể báo gửi lúc 23:59 ngày 25/12. Lượt đó còn đi qua các mốc 72 giờ, 120 giờ và khiếu nại, nên đơn cuối cùng được **quyết toán khoảng ngày 04/01/2027**.
  - Người trực vẫn xem tab **Cần hoàn tiền** mỗi ngày tới khi hết đơn.
- **Hoàn tiền chậm nhất ngày 11/01/2027**, theo chính sách đã công bố. Sau ngày này, tab **Cần hoàn tiền** phải là 0.
- Kết thúc:
  - Mọi đơn ở **Đã xong**.
  - Tab **Đối chiếu ngày** đủ từng ngày.
  - Sheet và thư mục ảnh được khóa chỉnh sửa và lưu lại.
  - Hạo xuất `audit_log` các hành động `boost_*`, `paid_go_*`, `admin_grant_admin` để lưu hồ sơ.
