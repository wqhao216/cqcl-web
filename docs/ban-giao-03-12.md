# Bàn giao cho Hạo · 03–04/12/2026

*Uyên làm cùng Claude trong ngày 03/12. Toàn bộ code nằm trên nhánh `design/fillback`, tách từ `main` tại commit `9610c92` (Merge PR #16). `main` chưa có commit mới nên **không có xung đột**. Chưa push, chưa mở PR, chưa đụng database dev và Vercel.*

---

## 0. Hạo làm theo thứ tự này

1. **Mở code.**
   - Giải nén `fillback-ban-giao-hao.zip` vào một thư mục mới. Trong zip có cả `.git`, nên lịch sử commit còn nguyên.
   - Chép file `.env.local` của Hạo vào thư mục đó, rồi chạy `npm install` và `npm run dev`.
   - Nếu muốn giữ thư mục repo cũ thì xem cách khác ở mục 7.
2. **Đọc nhanh mục 1 và mục 2** để biết đã làm gì.
3. **Review file migration** `supabase/migrations/20261203100000_growth_features.sql`. Đây là file migration duy nhất, chưa merge, nên vẫn sửa được.
4. **Đẩy nhánh lên và mở PR.**
   ```
   git push -u origin design/fillback
   ```
   Mở PR vào `main`, merge bằng **Create a merge commit**. Uyên không tự merge PR có migration.
5. **Chạy migration** từ `main` (chỉ Hạo chạy):
   ```
   git checkout main && git pull && supabase db push
   ```
6. **Đặt biến môi trường trên Vercel**, xem mục 4.
7. **Thêm 2 secret GitHub** `FILLBACK_URL` và `CRON_SECRET`, để lịch chạy mỗi 5 phút tự duyệt các lượt chờ quá 72 giờ (và đồng bộ robot nếu sau này bật).
8. **Chạy kiểm thử**, xem mục 5.

**Bản mới nhất (04/12, sáng):** kết quả 9 mục review ở **mục 9–10**, bảng tổng hợp các trường hợp form ở **mục 11**, các sửa giao diện cuối ở **mục 12**. Trước khi merge, Hạo chạy `npm run build` và `npm run lint`: bên Claude chỉ kiểm được kiểu (tsc) cho các file đã sửa, chưa chạy build đầy đủ.

---

## 1. Đã làm gì (nhìn từ người dùng)

### Thương hiệu và giao diện
- **Đổi tên thành Fillback**, khẩu hiệu "Có đi, có form." Logo dùng biểu tượng "chữ f quay về" thay cho chữ f trong chữ Fillback.
- **Màu và chữ:** màu bơ kết hợp xanh dịu, một họ chữ Be Vietnam Pro cho toàn app, bộ icon mới, linh vật Formi (4 trạng thái). Quy ước nằm trong `docs/design.md`.
- **Điều hướng:** 4 tab chính (Khám phá, Form của tôi, Lượt điền, Tài khoản) và nút Đăng form. Trên điện thoại là thanh nổi kèm nút tròn Đăng form.
- **Thiết kế lại các trang:** Khám phá, chi tiết form, Lượt điền, Ví (giao dịch có icon, màu, nhóm theo ngày), Tài khoản, Cài đặt, Hồ sơ, Gói, Quản trị, trang 404.
- **Đổi chữ "điểm" thành "xu"** trên toàn app, và dùng văn phong trang trọng (không dùng "nhé", hạn chế dấu chấm than).

### Đăng form: dán link, Fillback tự chọn cách
Người đăng dán link rồi bấm **Kiểm tra**. Fillback chọn 1 trong 3 cách:

| Trường hợp | Cách | Người đăng làm gì |
|---|---|---|
| Google Form công khai | **Điền ngay trên Fillback**: Fillback hiện lại form trong app, gửi câu trả lời về Google Form gốc, Google nhận xong thì lượt được duyệt | Không làm gì thêm |
| Google Form bắt đăng nhập (giới hạn trong trường, giới hạn 1 câu trả lời…) hoặc có câu tải tệp | Báo lý do, gợi ý **tắt cài đặt đó rồi bấm Kiểm tra lại**; nếu không tắt được thì **dán mã** như dòng dưới. (Robot chỉ hiện khi đặt `NEXT_PUBLIC_ROBOT_EMAIL`; pilot không bật.) | Tắt cài đặt, hoặc thêm câu "Mã Fillback" |
| MS Forms, Tally, Typeform… | **Dán mã**: người điền dán mã của mình vào câu "Mã Fillback"; người đăng tải file kết quả rồi dán cột mã vào Fillback | Thêm 1 câu hỏi vào form |

Ngoài ra:
- **Tự điền thông tin form:** tiêu đề, mô tả, số câu và thời lượng (đếm theo loại câu, không dùng AI). Người đăng không phải nhập, chỉ bấm "Chỉnh lại" nếu thấy sai; nhóm vẫn duyệt số phút cuối cùng.
- **Câu bẫy:**
  - Người đăng chọn câu bẫy và đáp án đúng ngay trên danh sách câu hỏi; chỉ nhận câu trắc nghiệm, hộp kiểm, thang điểm hoặc lưới.
  - Fillback tự chấm cả khi điền trong app lẫn khi robot đối soát.
  - Form Ngắn sai 1 câu là bị loại; form Vừa và Dài phải sai từ 2 câu.
  - Lượt bị loại không gửi về form và người đăng không mất xu.
- **Quản lý lượt:**
  - Danh sách lượt cần xem (điền quá nhanh…), có nút Duyệt và Từ chối. Chỉ được chọn lý do đã khai báo khi đăng form.
  - Quá 72 giờ không xem thì lượt tự duyệt.

### Xu và Gói Tăng tốc (nhóm chốt tối 03/12)

| Loại form | Thời lượng | Điền chéo thường | Form có gói | Lượt / gói 45.000đ |
|---|---|---|---|---|
| Ngắn | 3–5 phút | 1 xu | 2 xu ⚡ | 30 |
| Vừa | 6–10 phút | 2 xu | 3 xu ⚡ | 15 |
| Dài | 11–15 phút | 3 xu | 4 xu ⚡ | 10 |

Quy tắc đi kèm:
- **Chỉ bán lượt, không bán xu.** Mỗi form mua tối đa 5 gói.
- **Thanh toán:** chuyển khoản bằng mã VietQR, quản trị viên xác nhận tay. Lượt không giao hết được hoàn tiền: lô xu bị khóa, quản trị viên đánh dấu đã hoàn.
- **Gợi ý mua gói** chỉ hiện ở 3 lúc: không đủ xu khi đăng form, sắp tới hạn mà còn thiếu lượt, form dừng vì hết xu.
- **10 xu khởi đầu dùng được ngay** khi tạo tài khoản, không khóa, hạn 30 ngày.

### Khác
- **Góp ý trong app:** nút góp ý ở trang Tài khoản và Cài đặt; người điền chấm "điền form này có dễ không" sau khi lượt được duyệt.
- **Trang Quản trị** (cho tài khoản `profiles.is_admin = true`): số liệu thật của đợt thử (không tính tài khoản có `is_team_member`), duyệt thanh toán, danh sách cần hoàn tiền, đọc góp ý.

---

## 2. Database: file `20261203100000_growth_features.sql`

### Bảng mới
- `purchase_requests`: đơn mua Gói Tăng tốc.
- `feedback`: góp ý và chấm điểm trong app.
- `app_secrets`: mã bí mật giữa server và database; RLS bật, client không đọc được.
- `plugin_events`: nhật ký robot và các lượt điền trong app.
- `survey_traps`: câu bẫy và đáp án; không cấp quyền cho client.

### Cột và ràng buộc
- Bảng `surveys`:
  - thêm `google_form_id`, `code_question_id`, `form_connected_at`, `form_synced_at`, `form_sync_error` (dùng cho robot);
  - thêm `fill_mode` (`link` | `relay`) và `relay_form_id`;
  - `form_url` nhận mọi link https, không còn chỉ Google;
  - thời lượng giới hạn 3–15 phút; `points_per_turn` tính 1/2/3 theo mức ≤5, ≤10, còn lại.
- Bảng `point_batches`: cho phép khóa lô `purchased` (khi chờ hoàn tiền).

### Hàm
Mọi hàm đều `security definer`, `search_path = ''`.
- **Người đăng:**
  - `fn_set_survey_fill`, `fn_get_survey_traps`: chọn cách điền và câu bẫy.
  - `fn_survey_pending_turns`, `fn_reject_turns`: xem lượt cần duyệt và từ chối.
  - `fn_create_purchase_request`, `fn_mark_purchase_submitted`, `fn_my_purchase_requests`: mua gói.
  - `fn_connect_google_form`: kết nối robot.
- **Server gọi kèm `PLUGIN_SECRET`:**
  - `fn_relay_context`, `fn_relay_trap_failed`: điền trong app và chấm câu bẫy.
  - `fn_plugin_targets`, `fn_plugin_submit` (có tham số `p_graded`), `fn_plugin_mark_synced`: robot.
  - `fn_auto_accept_due`: tự duyệt lượt chờ quá 72 giờ.
- **Quản trị** (cần `is_admin`): `fn_admin_metrics`, `fn_admin_list_purchases`, `fn_admin_confirm_purchase`, `fn_admin_cancel_purchase`, `fn_admin_list_refunds`, `fn_admin_mark_refunded`, `fn_admin_list_feedback`.
- **Định nghĩa lại hàm đã merge** (`create or replace`, quyền giữ nguyên):
  - `fn_submit_survey`: chỉ đòi link điền sẵn với Google Form mở ngoài.
  - `fn_get_survey_by_slug`: trả thêm `fill_mode`.
  - `fn_list_surveys_for_me`: form có gói lên đầu, trả thêm `boosted` và `fill_mode`.
  - `fn_my_surveys`: trả thêm các trường robot và cách điền.

### Trigger
- `boost_bonus`: cộng 1 xu thưởng cho mỗi lượt được duyệt của form có gói; chống cộng trùng theo tham chiếu `bonus:<turn>`.
- `lock_returned_purchase`: khóa phần lượt đã mua nhưng được trả lại, chờ hoàn tiền.
- `starter_unlocked`: 10 xu khởi đầu không bị khóa khi cấp.
- Ngoài ra, migration **mở luôn 10 xu đang khóa của các tài khoản cũ**.

### Thứ tự khóa
Hàm nào khóa nhiều bảng đều theo thứ tự `surveys → wallets → batches → turns`, giống các hàm đã có.

---

## 3. Code mới đáng xem

| File | Việc |
|---|---|
| `lib/gform-public.ts` | Đọc Google Form công khai (dữ liệu `FB_PUBLIC_LOAD_DATA_` trong trang viewform) và gửi hộ tới `/formResponse`. **Google không công bố hai cơ chế này**; khi lỗi, app báo rõ lý do và người đăng chuyển sang dán mã. Đi theo trang trung gian của link `forms.gle` (`fetchFormPage`). |
| `lib/form-schema.ts` | Cấu trúc form dùng chung, hàm chấm câu bẫy `countWrong`, hàm ước tính thời lượng. |
| `lib/google-forms.ts` | Robot: JWT RS256 của tài khoản dịch vụ, gọi Forms API, thêm câu "Mã Fillback", đọc câu trả lời. |
| `app/api/form/inspect` | Kiểm tra link khi đăng form. |
| `app/api/form/relay` | GET: lấy cấu trúc form cho người đã bấm Bắt đầu. POST: kiểm tra câu bắt buộc, chấm câu bẫy, gửi về Google, rồi tự duyệt lượt. |
| `app/api/google-form/connect`, `sync` | Kết nối robot; đồng bộ mỗi 5 phút (lần chạy theo lịch cũng tự duyệt lượt quá 72 giờ). |
| `components/participant/relay-form.tsx` | Màn hình điền form trong app: nhiều phần, chuyển phần theo câu trả lời, lưới, ngày giờ, ảnh. |
| `components/poster/survey-form.tsx`, `trap-picker.tsx`, `pending-turns.tsx` | Đăng form, chọn câu bẫy, duyệt và từ chối lượt. |
| `scripts/check-form.mjs` | Chạy thử đọc và gửi hộ một Google Form từ máy mình (xem mục 6). |

---

## 4. Biến môi trường

Danh sách đầy đủ nằm trong `.env.example`.

| Biến | Ở đâu | Ghi chú |
|---|---|---|
| `PLUGIN_SECRET` | Vercel (server) | Sau khi `db push`, lấy bằng `select value from public.app_secrets where name = 'plugin';`. **Bắt buộc** cho điền trong app, robot và tự duyệt 72 giờ. |
| `CRON_SECRET` | Vercel (server) và GitHub secret | Chuỗi ngẫu nhiên dài. |
| `FILLBACK_URL` | GitHub secret | `https://cqcl-web.vercel.app` |
| `GOOGLE_SA_EMAIL`, `GOOGLE_SA_PRIVATE_KEY` | Vercel (server) | Tài khoản dịch vụ Google; chỉ cần nếu dùng robot. |
| `NEXT_PUBLIC_ROBOT_EMAIL` | Vercel | Email robot hiện cho người đăng (thường giống `GOOGLE_SA_EMAIL`). |
| `NEXT_PUBLIC_BANK_ID`, `_ACCOUNT`, `_HOLDER`, `_NAME` | Vercel | Tài khoản nhận tiền, hiện trên mã QR. Nhóm cần chốt tài khoản của ai. |
| `NEXT_PUBLIC_SUPPORT_EMAIL` | Vercel | Email báo giá cho nhóm, CLB. |

**Tạo robot Google (khoảng 10 phút):**
1. Vào console.cloud.google.com, tạo project, bật **Google Forms API**.
2. Vào IAM → Service accounts → tạo tài khoản → Keys → Add key → JSON.
3. Lấy `client_email` trong file JSON điền vào `GOOGLE_SA_EMAIL` và `NEXT_PUBLIC_ROBOT_EMAIL`; lấy `private_key` điền vào `GOOGLE_SA_PRIVATE_KEY` (giữ nguyên các ký tự `\n`).

Thiếu robot thì app vẫn chạy: điền trong app và dán mã không cần robot.

---

## 5. Kiểm thử

- 8 file trong `supabase/manual-tests/` **đều đạt** trên Postgres 16 sạch, chạy toàn bộ migration của repo:
  - `growth_features_test`: gói, mua, hoàn tiền, robot, góp ý, quản trị.
  - `relay_quality_test`: điền trong app, câu bẫy, từ chối, tự duyệt 72 giờ, nền tảng khác, người mới.
  - 6 file cũ.
- Mỗi file tự bọc trong `begin … rollback`, không để lại dữ liệu. Chạy trên dev chỉ sau `db push`.
- `m2_m6_starter_test` và `wallet_core_test` kiểm thử cơ chế khóa xu cũ, nên tự tắt trigger `starter_unlocked` trong lúc chạy (đã ghi chú trong file).
- Kiểm tra kiểu TypeScript: không có lỗi mới. **Chưa chạy `npm run build` và `npm run lint` bản đầy đủ** vì máy thử không cài được thư viện. Hạo chạy giúp 2 lệnh này trước khi mở PR.

---

## 6. Chưa xong và rủi ro

| Việc | Trạng thái | Ghi chú |
|---|---|---|
| Điền trong app với Google Form thật | **Chưa thử với form thật** | Chạy `node scripts/check-form.mjs "<link form>"`, rồi chạy lại có thêm `--submit` (chỉ dùng form test). Gửi file `form-dump.json` để chỉnh cách đọc chuyển phần, lưới, ảnh cho khớp. |
| Nút khiếu nại cho người điền | Chưa có | App chỉ hiện trạng thái "đang tranh chấp". |
| Thông báo xử lý dữ liệu | Cần sửa | Robot đọc câu trả lời; khi điền trong app, câu trả lời đi qua máy chủ Fillback (không lưu). |
| Điều khoản: mục Thanh toán và hoàn tiền | Chưa có | |
| Google đổi trang form | Rủi ro | Cách điền trong app sẽ báo lỗi; khi đó chuyển form sang robot hoặc dán mã. |

---

## 7. Cách khác nếu muốn giữ thư mục repo cũ

Trong zip có file `fillback-design.bundle` chứa toàn bộ commit của nhánh. Chạy trong repo cũ:
```
git fetch /đường/dẫn/fillback-design.bundle design/fillback:design/fillback
git checkout design/fillback
```

---

## 8. Nhắc lại quy tắc an toàn

- Không commit `.env.local`. Không đặt khóa secret, `PLUGIN_SECRET`, `CRON_SECRET` hay khóa robot với tiền tố `NEXT_PUBLIC_`.
- Khóa dev đã từng bị lộ, nên không dùng lại cho production.
- Chỉ Hạo chạy `db push`, và chỉ chạy từ `main`.
- Không đổi trạng thái form trong Table Editor; dùng `fn_review_survey`.

---

## 9. Sửa theo review của Hạo (04/12)

| # | Hạo yêu cầu | Đã sửa | Kiểm thử |
|---|---|---|---|
| 1 | Tự duyệt 72 giờ không được duyệt lượt chỉ bấm "Tôi đã gửi" | `fn_auto_accept_due` chỉ duyệt lượt có `matched_at`, không `flag_speed`, không `flag_over_daily`. Robot và điền trong app nay ghi `matched_at` khi thấy câu trả lời. | R8: chưa khớp mã → 0; có cờ → 0; đủ điều kiện → 1 |
| 2 | Thưởng bằng xu cơ bản, tối đa bằng số lượt đã mua | `fn__boost_bonus(points)` = points × 1 (Ngắn +1, Vừa +2, Dài +3 → người điền nhận 2/4/6). `fn__boost_left(survey)` = tổng lượt đã mua − số lượt đã thưởng; hết thì dừng thưởng và form hết nhãn ⚡. Đổi hệ số: sửa `fn__boost_bonus` và `BOOST_MULTIPLIER` trong `lib/cqcl.ts`. | G7b |
| 3 | Chỉ tạo đơn khi form chờ duyệt, đang chạy, tạm dừng | `fn_create_purchase_request` chặn mọi trạng thái khác (PT002). Trang Gói chỉ liệt kê form hợp lệ. Thiếu xu khi đăng form: gợi ý "Gửi duyệt với N lượt vừa đủ xu", mua thêm sau khi đã gửi duyệt. | G8 (form nháp → PT002) |
| 4 | Cờ bật/tắt mua gói | Hai lớp: biến `NEXT_PUBLIC_PAID_ENABLED=true` (giao diện; trống thì nút mua hiện "Sắp mở", ẩn gợi ý mua) và bảng `app_settings.paid_enabled` (database chặn tạo đơn, mặc định `false`). Paid GO: bật cả hai. | G7 (cờ tắt → PT002) |
| 5 | Ẩn robot khi chưa đặt `NEXT_PUBLIC_ROBOT_EMAIL` | Ẩn mục kết nối robot ở trang đăng form và trang Quản lý lượt. Google Form bắt đăng nhập hoặc có câu tải tệp: báo "tắt cài đặt đó rồi bấm Kiểm tra lại", và **cho dùng mã lượt** như form ngoài Google (thêm câu "Mã Fillback", dán cột mã từ Sheet). `fn_submit_survey` không còn bắt link điền sẵn với Google Form mở ngoài. Nhờ vậy nếu cách điền trong app hỏng, Google Form vẫn đăng được. | R9 |
| 6 | Khám phá xen kẽ 1 form có gói, 1 form Free | `fn_list_surveys_for_me` đánh số trong từng nhóm rồi xếp xen kẽ. "Có gói" = còn lượt mua chưa thưởng. | Các test đọc danh sách vẫn đạt |
| 8 | Thử robot với form Gmail và form UEH | Code robot có sẵn (kết nối, thêm câu "Mã Fillback", đọc câu trả lời, chấm câu bẫy). Thêm `scripts/check-robot.mjs` để thử trọn vòng trên form thật bằng đúng code robot (`scripts/robot-lib.mjs` sinh từ `lib/google-forms.ts`), xem mục 10. | ✅ **Đạt trên Google thật** (04/12, 07:36–07:38, form Gmail có "Giới hạn 1 lần trả lời"): kết nối, tự thêm câu mã, link điền sẵn tự điền đúng mã, robot tìm thấy mã sau ~1 phút, ghép đúng 3/3 câu (trắc nghiệm + 2 hàng lưới) |
| 9 | Câu trả lời có bị lưu/log không | **Không.** Route `/api/form/relay` không có `console.*`, không ghi database nội dung câu trả lời; chỉ gửi mã lượt và số câu bẫy sai cho database. `plugin_events.detail` chỉ chứa kết quả của `fn_report_submitted`/`fn_accept_turns` (id lượt, trạng thái) hoặc thông báo lỗi SQL. Lỗi mạng khi gửi tới Google được bắt lại, không in nội dung. Bộ nhớ tạm 3 phút chỉ giữ cấu trúc form công khai, không giữ câu trả lời. | Rà code |

Kiểm thử: 8 file đều đạt sau khi sửa.

Việc ngoài code (nhóm tự làm): Hạo đề nghị thêm đoạn **"Giá thử nghiệm"** vào phần Market size của Decision Paper (45.000đ/gói = 30/15/10 lượt là giá thử trong pilot, sẽ điều chỉnh theo dữ liệu mua thực tế).

### Mục 7 · Kết quả thử với Google Form thật (04/12, 06:40–06:49)

Form thử: bản sao khảo sát "Các yếu tố tác động đến ý định tham gia Đổi mới sáng tạo mở" (UEH), 11 phần, 40 câu, có chuyển phần và 2 câu bẫy.

| Hạng mục | Kết quả |
|---|---|
| Đọc form bằng đúng `parseHtml` của app | ✅ 11 phần, 40 câu (29 thang điểm, 8 trắc nghiệm, 2 trả lời ngắn, 1 hộp kiểm), 3 lựa chọn chuyển phần đúng đích, 38 câu làm câu bẫy được, bỏ qua câu "Mã CQCL" cũ |
| Gửi hộ về `/formResponse` | ✅ 3/3 lần, cả 3 dòng có trong Sheet câu trả lời |
| Lỗi tìm ra và đã sửa | Cách nhận biết "Google đã nhận" cũ (`!FB_PUBLIC_LOAD_DATA_`) báo **sai là chưa nhận**, vì trang xác nhận của Google cũng chứa dữ liệu form. Nếu không sửa: người điền thấy lỗi, bấm gửi lại → câu trả lời trùng. Nay dùng `looksAccepted()` (dò link `usp=form_confirm` của trang xác nhận). |
| Ảnh ở các phần sau trang đầu | Trang viewform chỉ có link ảnh của trang đầu. Mục có ảnh ở phần sau hiện ghi chú "Mục này có hình ảnh trong form gốc". |
| `scripts/check-form.mjs` | Dùng `scripts/relay-lib.mjs`, sinh từ `lib/form-schema.ts` + `lib/gform-public.ts`, nên kiểm tra đúng code của app. |

Lượt thử thứ 2 (04/12, ~07:00), 3 link thật:

| Form | Kết quả |
|---|---|
| Form đánh giá khóa học ATD (link `docs.google.com/forms/d/e/…/viewform`) | ✅ 18 câu, có 2 câu lưới (grid_radio), dropdown, hộp kiểm, đoạn văn |
| 2 link `forms.gle/…` (form ODOO tạo bằng Gmail, form UEH giới hạn trong trường) | ❌ trước khi sửa: không đọc được |

**Lỗi thứ 2 tìm ra và đã sửa: mọi link `forms.gle` đều hỏng.** Google nay không chuyển thẳng `forms.gle` tới form nữa mà trả về trang trung gian `proxy.link.app` (DurableDeepLinkUi), trang này chuyển tiếp bằng JavaScript. Server không chạy JavaScript nên dừng ở trang trung gian. Trang có sẵn link chuyển tiếp trong `data-desktop-link` (`forms.gle/<mã>?_imcp=1`).

- `fetchFormPage()` mới trong `lib/gform-public.ts`: tải trang, gặp trang trung gian thì đi theo `data-desktop-link` (tối đa 3 lần); chỉ đi theo khi chưa ở `docs.google.com`, để trang form chưa xuất bản không bị lặp.
- Vẫn kẹt ở trang trung gian → lý do mới `shortlink`: "Fillback chưa mở được link rút gọn forms.gle này. Vui lòng dán link đầy đủ…". Màn hình đăng form đổi câu gợi ý theo lý do (`blockedHint`), và vẫn cho dùng mã lượt.
- Chạy thử bằng chính 2 trang trung gian thật: `_imcp=1` chuyển tới form → đọc được; `_imcp=1` vẫn ra trang trung gian → báo `shortlink` sau 2 lần tải; trang chưa xuất bản → `unreadable` sau 1 lần tải; link chuyển thẳng như cũ → đọc được.
- Đã xác nhận trên mạng thật (07:14): cả 2 link `forms.gle` mở tới đúng trang viewform. Form ODOO/ERP: ✅ 22 câu, 2 phần, có câu lưới.

**Lỗi thứ 3 (nhỏ, đã sửa): form giới hạn trong trường (UEH) báo sai lý do.** Google không chuyển sang `accounts.google.com` mà hiện trang "Đăng nhập vào Tài khoản Google" ngay trên link viewform (không có `FB_PUBLIC_LOAD_DATA_`). Trước: báo "chưa đọc được form". Nay `parseHtml` nhận ra trang này (`LOGIN_WALL`) → lý do `login`, câu báo "giới hạn trong trường/tổ chức…", màn hình đăng form gợi ý tắt giới hạn hoặc dùng mã lượt.

**Tổng kết mục 7:** 5 form thật. Đọc đúng: form ĐMST 40 câu có chuyển phần, form ATD có câu lưới, form ODOO/ERP qua `forms.gle`. Gửi hộ: 3/3 có trong Sheet. Form UEH giới hạn trong trường: báo đúng "bắt đăng nhập" → dùng mã lượt. 3 lỗi tìm ra đều đã sửa.

---

## 10. Robot Google Form (mục 8)

**Robot dùng cho:** Google Form bắt đăng nhập (giới hạn 1 câu trả lời, thu email đã xác minh, giới hạn trong trường). Người điền vẫn điền form gốc (đăng nhập Google như bình thường) qua link điền sẵn có mã; robot đọc câu trả lời mỗi 5 phút, khớp mã, chấm câu bẫy, tự duyệt. Người đăng không phải dán cột mã.

**Kết quả thử thật (04/12, 07:36–07:38)**, tài khoản robot `fillback-robot@thaouyennnn.iam.gserviceaccount.com` (dự án Google Cloud cá nhân của Uyên), form test bằng Gmail bật "Giới hạn ở 1 lần trả lời":

| Bước | Kết quả |
|---|---|
| Đăng nhập bằng khóa robot, gọi Forms API | ✅ |
| Đọc form (robot là cộng tác viên chỉnh sửa) | ✅ 4 câu, ~3 phút |
| Tự thêm câu "Mã Fillback" | ✅ |
| Link điền sẵn `entry = parseInt(questionId, 16)` | ✅ ô mã tự hiện đúng `FBTESTQ47GJ` |
| Robot đọc câu trả lời, tìm mã | ✅ sau ~1 phút |
| Ghép câu trả lời với câu hỏi (để chấm câu bẫy) | ✅ 3/3: trắc nghiệm + 2 hàng lưới |

**Phát hiện khi thử và đã sửa:** form chưa bấm **Xuất bản** (cách xuất bản mới của Google) thì robot vẫn kết nối được nhưng người điền không mở được link. `connectForm` nay đọc `publishSettings.publishState`: chưa xuất bản → báo "Form chưa được xuất bản…"; tắt nhận câu trả lời → báo "Form đang tắt nhận câu trả lời…". Form cũ không có trường này thì coi như mở.

**Chưa thử:** thêm email robot làm cộng tác viên cho form tài khoản UEH (trường có thể chặn chia sẻ ra ngoài). Nếu bị chặn, form UEH vẫn đi đường dán mã.

**Gợi ý cho bản chính thức:** tạo dự án Google Cloud riêng `Fillback` (Hạo làm Owner) và tài khoản robot mới trong đó; tài khoản robot hiện tại nằm trong dự án cá nhân của Uyên, chỉ dùng để thử.

### Tạo tài khoản robot (1 lần, ~10 phút, dùng Gmail cá nhân)
1. Vào console.cloud.google.com bằng Gmail cá nhân (tài khoản UEH có thể bị trường chặn tạo dự án hoặc tạo khóa).
2. Tạo dự án mới tên `Fillback`.
3. Tìm "Google Forms API" → **Bật** (Enable).
4. IAM & Admin → Service Accounts → **Create service account**, tên `fillback-robot`, bỏ qua phần cấp vai trò → Done.
5. Bấm vào tài khoản vừa tạo → tab **Keys** → Add key → Create new key → **JSON** → file khóa tải về.
6. Chuyển file khóa ra NGOÀI repo: `mv ~/Downloads/fillback-*.json ~/fillback-robot.json`.
7. Email robot (dạng `fillback-robot@fillback-xxxx.iam.gserviceaccount.com`) chia sẻ thoải mái; **file khóa thì không** (như `sb_secret`): không gửi qua chat, không chụp màn hình, không commit.
8. Thêm Hạo làm **Owner** của dự án (IAM → Grant access) để Hạo tự tạo khóa riêng cho Vercel, khỏi phải chuyển file khóa.

### Thử
1. Tạo form TEST bằng Gmail: 1 câu trắc nghiệm, 1 câu lưới, 1 câu trả lời ngắn; Cài đặt → bật "Giới hạn ở 1 lần trả lời" (giống form bắt đăng nhập).
2. Chia sẻ → Thêm cộng tác viên → dán email robot → quyền **Người chỉnh sửa**.
3. Chạy: `node scripts/check-robot.mjs ~/fillback-robot.json "<link chỉnh sửa …/edit>"` → mở link điền sẵn script in ra, điền, Gửi → script tự đọc lại (tối đa 10 phút) và ghi `kiem-tra-form/robot-ket-qua.md`.
4. Lặp lại với bản sao form UEH để biết UEH có cho thêm cộng tác viên ngoài trường (email robot) hay không.

### Bật robot trên Vercel (sau khi thử đạt, Hạo quyết định có bật cho pilot không)
- `GOOGLE_SA_EMAIL`, `GOOGLE_SA_PRIVATE_KEY` (server, KHÔNG `NEXT_PUBLIC_`), `NEXT_PUBLIC_ROBOT_EMAIL` (cùng email robot).
- Secret GitHub `FILLBACK_URL`, `CRON_SECRET` cho lịch đồng bộ 5 phút (`.github/workflows/fillback-sync.yml`).
- Để trống `NEXT_PUBLIC_ROBOT_EMAIL` thì robot ẩn hẳn, form bắt đăng nhập đi đường dán mã như hiện tại.


---

## 11. Tổng hợp các trường hợp form (04/12)

### Cách điền theo nền tảng và cài đặt form

| Form | Cách điền | Đối soát | Câu bẫy |
|---|---|---|---|
| Google Form công khai (kể cả link `forms.gle`, có chuyển phần, lưới, thu email do người điền nhập) | Điền ngay trên Fillback | Tự động ngay khi Google nhận | Tự chấm |
| Google Form bắt đăng nhập: giới hạn 1 lần trả lời, thu email đã xác minh, giới hạn trong trường, có câu tải tệp | Robot (nếu bật) → điền form gốc qua link điền sẵn mã | Tự động, mỗi 5 phút | Tự chấm |
| Như trên, robot không bật hoặc không thêm được robot | Mã lượt: điền form gốc, dán mã vào câu "Mã Fillback" | Người đăng dán cột mã | Người đăng tự xem |
| Google Form chưa xuất bản / tắt nhận câu trả lời | Chặn, báo người đăng mở lại | | |
| MS Forms, Tally, Typeform, SurveyMonkey, Qualtrics, Jotform… | Mã lượt | Người đăng dán cột mã | Người đăng tự xem |
| Kiểm tra link lỗi (Google chập chờn) hoặc người đăng không muốn điền trong app | Nút **"Đăng bằng mã lượt"** / **"Dùng mã lượt"** (mới) | Người đăng dán cột mã | Người đăng tự xem |

### Gắn cờ và xử lý lượt

| Tình huống | Hệ thống làm gì |
|---|---|
| Bấm Bắt đầu rồi không gửi | Giữ chỗ 60 phút → hết giờ (`hold_expired`), trả xu giữ chỗ về quỹ form. Nếu sau đó mã vẫn có trong cột dán → ghi nhận bổ sung khi quỹ còn đủ |
| Bấm "Tôi đã gửi" nhưng không gửi thật | Không khớp mã → không bao giờ tự duyệt (mục 9.1); người đăng từ chối lý do "Không tìm thấy mã" |
| Điền quá nhanh | Cờ `speed` khi thời gian < 1/3 số phút đã duyệt (điền trong app và robot tính theo giờ gửi thật) → không tự duyệt, người đăng xem |
| Quá 20 lượt/ngày | Cờ `over_daily` → không tự duyệt, người đăng xem |
| Sai câu bẫy | Điền trong app: chặn, không gửi về Google, từ chối tự động (`auto_check`). Robot: từ chối tự động. Mã lượt: người đăng từ chối lý do "Sai câu kiểm tra" |
| Không đúng đối tượng | Người đăng từ chối lý do "Không đúng tiêu chí" (nếu bật khi đăng) |
| Khớp mã, không cờ | Điền trong app và robot: tự duyệt. Mã lượt: người đăng bấm duyệt sau khi dán; quá 72 giờ tự duyệt |
| Người đăng bỏ mặc lượt chờ quá 48 giờ | Form tự tạm dừng (`unreconciled_48h`) đến khi đối soát |

### Chưa có (để sau pilot)

- Người điền **khiếu nại** khi bị từ chối: database có trạng thái `disputed`, `ops_review` nhưng chưa có nút; pilot xử lý qua email hỗ trợ.
- Lượt có cờ mà người đăng không xem: không tự duyệt, chỉ có tạm dừng 48 giờ thúc người đăng; chưa có hàng chờ cho nhóm vận hành.
- Đối soát tự động cho nền tảng ngoài Google (webhook Tally, Typeform, API MS Forms).

---

## 12. Sửa giao diện sau khi Uyên xem lại (04/12, 07:40–08:05)

| Thay đổi | File |
|---|---|
| Câu hỏi sàng lọc **không bắt buộc** (0–2 câu). Mặc định không có câu nào; câu để trống bị bỏ qua. `fn_submit_survey` đổi điều kiện thành "tối đa 2 câu". Thêm test R12 (0 câu gửi được, 3 câu bị chặn). | `survey-form.tsx`, migration, `relay_quality_test.sql` |
| Nút **"Xem thử như người điền"** ở bước 1 khi form điền được trong app: hiện form đúng như người điền thấy, bấm "Gửi thử" không gửi gì về Google; kết quả báo người điền sẽ thấy gì, có chấm câu bẫy nếu đã chọn. Route mới `GET /api/form/preview?url=` (cần đăng nhập, chỉ đọc, không cần database). | `relay-form.tsx` (thêm `previewUrl`), `survey-form.tsx`, `app/api/form/preview/route.ts` |
| Nút **"Đăng bằng mã lượt, không cần kiểm tra"** khi bước Kiểm tra link lỗi, và **"Dùng mã lượt"** khi người đăng không muốn điền trong app. Trước đây kiểm tra lỗi là kẹt, không đăng được. | `survey-form.tsx` |
| Lỗi "Could not find the function … schema cache" (database chưa chạy migration) hiện câu tiếng Việt dễ hiểu. | `lib/cqcl.ts` (`friendlyError`) |
| **Bảng giá gọn lại:** mỗi thẻ chỉ tên, giá, một dòng mô tả, 3 lợi ích, nút. Gói Tăng tốc hiện bảng 3 dòng số lượt (30/15/10). Bỏ giá mỗi lượt và xu người điền khỏi thẻ; "gấp đôi xu" và "tối đa 5 gói" chuyển xuống câu hỏi thường gặp. **Bỏ thẻ "Nhóm, CLB, giảng viên · Báo giá"**: không có trong Solution (Solution ghi "dịch vụ tuyển mẫu trọn gói: để sau") và hứa các tính năng chưa có; thay bằng một dòng "Cần số lượng lớn? Liên hệ nhóm Fillback". | `app/(app)/pricing/page.tsx` |

Kiểm thử: 8 file đều đạt (thêm R12). Kiểu (tsc) không lỗi ở các file đã sửa.

**Còn chờ nhóm chốt:** tên trên menu "Gói Tăng tốc" hay "Gói Tăng tốc" (hiện menu và tiêu đề trang ghi "Gói Tăng tốc", trong trang ghi "Gói Tăng tốc").

