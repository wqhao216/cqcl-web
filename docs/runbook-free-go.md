# Runbook Free GO: chạy T01–T14 trên production

Dành cho Hạo và Uyên, chạy tay trên https://fillback.io.vn theo code trên `main` (sau PR #33, có thêm Batch FG).
File cũ `docs/kt-runbook.md` không còn đúng (còn ghi "điểm", "CQCL", 8 migration, duyệt bằng SQL): không dùng file đó.

Phạm vi: T01 đến T14 của Bảng 17 (Product Document), bỏ T11. T08 chỉ làm mốc 48 giờ và 72 giờ.

## 0. Trước khi bắt đầu

1. [Supabase SQL Editor] chạy `docs/sql/free-go-checks.sql`. Mọi dòng `dat` phải là `true` (FG12, FG13, FG14 có thể `false` nếu đang còn dữ liệu test cũ: xử lý theo mục 5 rồi chạy lại).
2. Chuẩn bị tài khoản Google. Không ai trong số này là tài khoản quản trị, trừ người duyệt:

| Ký hiệu | Vai trò | Ghi chú |
|---|---|---|
| A | Người đăng form chính | Không phải quản trị (quản trị không duyệt được form của chính mình, test a5 H3). |
| B | Người điền 1 | Sẽ điền nhanh để dính cờ, bị từ chối rồi khiếu nại. |
| C | Người điền 2 | Điền đúng thời gian, được chấp nhận. Cũng là người điền thật ở mục 4. |
| D | Người thiếu xu, sau đó là người điền 3 | Dùng cho T04 trước khi D có xu kiếm thêm. |
| E | Tài khoản sẽ bị xóa | Gmail chưa từng đăng nhập Fillback. Chỉ dùng cho T01. |
| QT | Quản trị (Hạo hoặc Uyên) | `profiles.is_admin = true`. Duyệt form, xử lý khiếu nại. |

3. Sau khi A, B, C, D hoàn tất hồ sơ: QT vào `/admin` → khung **Gắn nhãn tài khoản** (`components/account/admin-labels-panel.tsx:88`) → dán 4 email → chọn **Tài khoản test** (`:98`) → bấm **Gắn nhãn 4 email** (`:102`). Việc này loại họ khỏi số liệu.
4. **Mọi form tạo khi test phải có tiêu đề bắt đầu bằng `[TEST]`.** Trigger `tg_surveys_test_title` (migration `20261205100000_a2_labels_adjust.sql:27`) tự gắn `is_test = true` khi tiêu đề bắt đầu bằng `[TEST]`. Quên tiền tố thì QT gắn tay ở khung **Form test** (`admin-labels-panel.tsx:153`).
5. Mở sẵn một tab [Supabase SQL Editor] để chạy các câu SQL chỉ đọc dưới đây. Thay `'email-b@gmail.com'`... bằng email thật của tài khoản test.
6. Mỗi tình huống có ô ghi kết quả. Bằng chứng: ảnh chụp màn hình, đặt tên `Txx-buoc-y.png`, lưu chung một thư mục Drive.

## 1. File SQL test có sẵn: an toàn trên production không, phủ T nào

Tiêu chí an toàn (theo yêu cầu batch): cả file nằm trong `begin ... rollback`, không ghi `point_transactions` vĩnh viễn.
Kết quả kiểm chứng ngày 06/12/2026: Claude Code dựng Postgres cục bộ (PGlite) chạy đủ 20 migration của repo, thêm dữ liệu mẫu, rồi chạy cả 18 file: **18/18 đạt**, và chạy `free-go-checks.sql` trước/sau cho kết quả như nhau (không để lại gì). Đây chưa phải lần chạy trên production.

| File | Bọc begin/rollback | An toàn trên production | Giả định DB trống | Phủ T |
|---|---|---|---|---|
| `a1_survey_rules_test.sql` | Có | Có. Sửa tạm `app_settings.max_deadline` trong giao dịch (A5), rollback trả lại. Chạy được tới trước 23:59 15/12. | Không | T05 (A12: 16 phút bị chặn, 12 phút ra 3 xu), giới hạn 1 form |
| `a2_labels_adjust_test.sql` | Có | Có | Không | (nhãn, điều chỉnh xu; ngoài T) |
| `a3_deadlines_test.sql` | Có | Có, nên chạy lúc vắng: đổi tạm `app_config` sang mốc ngắn trong giao dịch và gọi `fn_run_deadlines` trên cả dữ liệu thật (khóa dòng vài giây, rollback). Cron thật vẫn đọc mốc cũ. | Không | **T08** (D3 tạm dừng 48 giờ, D4 tự chấp nhận 72 giờ đủ 6 điều kiện, D8 chỉ một lần), **T09** (D4: cờ tốc độ, lượt thứ 21 không tự chấp nhận), **T13** (D3 tiếp: dán mã thì mở lại), T02 (D8 chạy lại không cộng trùng) |
| `a4_appeal_test.sql` | Có | Có (gọi `fn_run_deadlines` trên dữ liệu thật trong giao dịch) | Không | **T10** (G1–G8, G5: quá 48 giờ bị chặn), **T12** (G9, G10: đóng form, xu về ví người đăng) |
| `a5_admin_queues_test.sql` | Có | Có. Chỉ kiểm dòng test tự tạo. | Không | T09 (H6 hàng chờ lượt có cờ), 120 giờ (ngoài phạm vi) |
| `a6_events_test.sql` | Có | Có | Không | (sự kiện lời chào; ngoài T) |
| `a7_notifications_test.sql` | Có | Có (gọi `fn_run_deadlines` trên dữ liệu thật trong giao dịch) | Không | **T08** (N5: nhắc 48 giờ, tạm dừng), **T13** (N5: dán mã thì mở lại), T14 (N9: A không đọc thông báo của B) |
| `b1_paid_test.sql` | Có | Có. Không đổi cờ `paid_enabled`. Gọi `fn_run_deadlines`, `fn_run_boost_orders` trên dữ liệu thật trong giao dịch. Đếm người phù hợp có tính người dùng thật. | Không | (Paid; ngoài phạm vi Free GO), T12 (P6) |
| `b1b_admin_orders_test.sql` | Có | Có | Không | (Paid; ngoài T) |
| `b2_error_codes_test.sql` | Có | Có | Không | (mã lỗi FB) |
| `growth_features_test.sql` | Có | Có | Không | T05 (G8: 7→2 xu, 12→3 xu, 16 bị chặn), T02 (G6: báo lại không cộng lần hai) |
| `m2_m6_starter_test.sql` | Có | **Có điều kiện**: chạy `alter table public.point_batches disable trigger` trong giao dịch, khóa toàn bảng `point_batches` cho tới rollback (vài giây). Chạy lúc không có người dùng. | Không | T02 (S1–S6: 10 xu cấp đúng 1 lần, hạn khoảng 30 ngày) |
| `m3_submit_review_test.sql` | Có | Có | Không | **T04** (T3: thiếu xu trả `insufficient_points`, nháp giữ nguyên; T4: giảm lượt thì gửi được) |
| `participant_core_test.sql` | Có | Có | Không | **T03** (R1: form của mình), **T06** (R9: khớp, có cờ, mã lặp, ô trống, mã lạ, ghi nhận bổ sung lượt hết giờ), T02 (R10, R11), T09 (R7) |
| `participant_read_test.sql` | Có | Có | Không | **T14** (Q3: người khác không thấy lượt) |
| `poster_core_test.sql` | Có | Có | Không | T12 (P8–P10: đóng sớm hoàn xu trống, gọi lại không hoàn thêm), T05 (P3: 4 phút = 1 xu) |
| `relay_quality_test.sql` | Có | Có | Không | **T07** (R4: sai câu bẫy tự loại, không cộng xu; R7: lý do chưa khai báo bị chặn), T02 (R11: 10 xu dùng được ngay) |
| `wallet_core_test.sql` | Có | **Có điều kiện**: như `m2_m6` (khóa bảng `point_batches` vài giây) | Không | (sổ xu lõi) |

Ghi chú chung:
- Mọi file tiêu tốn vài số thứ tự (id của `job_runs`, `point_transactions`...) dù rollback. Vô hại, chỉ làm id nhảy cóc.
- Các test có hạn chót lấy `least(now() + 2..7 ngày, 23:59 15/12)`: sau 15/12 nhiều file sẽ báo lỗi vì hết mốc, không phải lỗi code.
- Không tìm thấy ghi chép ngày các file này đã chạy trên production (đã tìm trong `docs/`). Vì vậy runbook yêu cầu chạy lại ở bước T08, T13 và ghi ngày chạy vào ô kết quả.

Cách chạy một file: [Supabase SQL Editor] → New query → dán toàn bộ nội dung file → Run → kỳ vọng **"Success. No rows returned"**. Báo lỗi thì chụp nguyên văn dòng lỗi (có mã như `D4: ...`).

## 2. Thứ tự chạy và thời gian

| Thứ tự | Tình huống | Cách | Người | Ước lượng |
|---|---|---|---|---|
| 1 | Chạy 7 file SQL: a3, a7, a4, m3, participant_core, participant_read, relay_quality | SQL | Hạo | 15 phút |
| 2 | T01 | Tay | Uyên (E) | 5 phút |
| 3 | T04 | Tay + SQL | Uyên (D) | 10 phút |
| 4 | T05 | Tay | Hạo (QT) | 10 phút |
| 5 | T03 | Tay | Uyên (A, C) | 5 phút |
| 6 | T06 + T09 phần tay + T02 phần tay | Tay | A, B, C | 25 phút |
| 7 | T07 phần 1 + T10 | Tay | A, B, QT | 15 phút |
| 8 | T12 | Tay | A, D | 15 phút (+ kiểm lại sau 48 giờ, 5 phút) |
| 9 | T14 | Tay | B (đăng), C, D | 15 phút |
| 10 | Mục 4: điền trong Fillback với Google Form thật (gồm T07 phần 2) | Tay | A, B, C, QT | 30 phút |
| 11 | T08, T13 | SQL (đã chạy ở bước 1) | Hạo | 0 phút thêm |
| 12 | Mục 5: dọn dẹp + chạy lại free-go-checks | Tay + SQL | Hạo | 15 phút |
| | **Tổng** | | | **khoảng 3 giờ** (2 người), cộng 5 phút kiểm lại T12 sau 48 giờ |

## 3. Từng tình huống

Chữ trên nút ghi đúng nguyên văn theo code, kèm `file:dòng`. Mọi câu SQL dưới đây chỉ đọc; mỗi khối tự bọc `begin; set transaction read only; ... rollback;`.

---

### T01. Người chưa đủ 18 tuổi đăng ký

**Kỳ vọng (Bảng 17):** dừng ở bước đồng ý, xóa tài khoản vừa tạo, không có hồ sơ và ví.
**SQL test phủ:** không có (không file nào gọi `fn_accept_terms(false, ...)`). Phải chạy tay.
**Người chạy:** Uyên, tài khoản E (trình duyệt ẩn danh).

Bước:
1. Mở https://fillback.io.vn/login → **Đăng nhập bằng Google** (`components/login-form.tsx:77`) → chọn Gmail E.
2. Màn "Xác nhận trước khi bắt đầu" (`components/onboarding/consent-step.tsx:78`), câu "Bạn đã đủ 18 tuổi chưa?" (`:85`) → chọn **Tôi chưa đủ 18 tuổi** (`:89`).
3. Bấm **Xoá tài khoản và thoát** (`:175`).

Đúng trên giao diện: nút đổi thành "Đang xoá tài khoản…", sau đó bị đăng xuất và chuyển tới trang `/auth/under-18` có tiêu đề "Chưa đủ tuổi tham gia" (`app/auth/under-18/page.tsx:9`, chuyển trang ở `consent-step.tsx:71`). Nếu thay vào đó hiện câu "Chưa cấu hình SUPABASE_SECRET_KEY nên app không xoá được tài khoản..." thì DB không tự xóa được và Vercel thiếu khóa dự phòng (`app/onboarding/actions.ts:28-34`).
Code: `fn_accept_terms(false, ...)` xóa dòng `auth.users` (migration `20261128002659:180-189`); nếu Supabase không cho xóa thì trả `delete_failed` và server dùng `SUPABASE_SECRET_KEY` để xóa (`app/onboarding/actions.ts:27`).

SQL kiểm tra (sau bước 3, trước khi đăng nhập lại):
```sql
begin; set transaction read only;
select (select count(*) from auth.users where lower(email) = lower('email-e@gmail.com')) as so_auth_users,
       (select count(*) from public.profiles where lower(email) = lower('email-e@gmail.com')) as so_ho_so,
       (select count(*) from public.wallets w join auth.users u on u.id = w.user_id
         where lower(u.email) = lower('email-e@gmail.com')) as so_vi;
rollback;
```
Kỳ vọng: `0, 0, 0`. Nếu `so_auth_users = 1` thì việc xóa hỏng: kiểm tra `SUPABASE_SECRET_KEY` trên Vercel (docs/env-checklist.md).

| Đạt / Lỗi | Bằng chứng | Người chạy | Giờ |
|---|---|---|---|
| | | | |

---

### T02. Lượt đầu tiên được chấp nhận; chạy lại cộng đúng một lần; 10 xu khởi đầu

**Kỳ vọng:** cộng xu đúng một lần; 10 xu khởi đầu cấp đúng một lần, dùng được ngay, hạn 30 ngày.
**SQL test phủ:** `participant_core_test.sql` (R10, R11), `a3_deadlines_test.sql` (D8), `growth_features_test.sql` (G6), `m2_m6_starter_test.sql` (S1–S6), `relay_quality_test.sql` (R11). Chạy ở bước 1, kỳ vọng Success.
**Phần tay:** làm chung với T06 (lượt của C là lượt đầu tiên được chấp nhận của C).

Lưu ý lệch nhẹ với Bảng 17: code cấp 10 xu khi người dùng bấm **Hoàn tất hồ sơ** (`components/onboarding/profile-step.tsx:333`, hàm `fn_complete_onboarding`), không phải lúc tạo tài khoản Google. Chi tiết ở `docs/legal-fact-check.md`.

SQL kiểm tra (sau T06 bước 6):
```sql
begin; set transaction read only;
select 'giao dịch' as loai, t.type::text as kieu, t.amount as so_xu, t.reference_code as ma, null::text as het_han
from public.point_transactions t join auth.users u on u.id = t.user_id
where lower(u.email) = lower('email-c@gmail.com')
union all
select 'lô xu', b.source::text, b.remaining, b.source_ref,
       to_char(b.expires_at at time zone 'Asia/Ho_Chi_Minh', 'DD/MM/YYYY HH24:MI')
from public.point_batches b join auth.users u on u.id = b.user_id
where lower(u.email) = lower('email-c@gmail.com');
rollback;
```
Kỳ vọng: đúng 1 dòng `starter_grant` +10 (lô `starter` hạn khoảng 30 ngày sau lúc hoàn tất hồ sơ), đúng 1 dòng `earn` +1 với `reference_code = turn:<id lượt>`; bấm lại **Chấp nhận tất cả mã khớp** hay dán lại mã không sinh thêm dòng.

| Đạt / Lỗi | Bằng chứng | Người chạy | Giờ |
|---|---|---|---|
| | | | |

---

### T03. Bấm Bắt đầu ở form của mình hoặc form đã điền

**Kỳ vọng:** bị chặn, báo rõ lý do, không giữ chỗ.
**SQL test phủ:** `participant_core_test.sql` R1 (form của mình báo FB008), R6 (đang điền thì trả lại lượt cũ).
**Người chạy:** A và C, sau khi form F1 của T06 đã mở và C đã báo gửi (làm xen giữa T06).

Bước:
1. A mở link chia sẻ F1 (`/s/<slug>`, nút **Sao chép link** ở trang Form của tôi, `components/poster/copy-link-button.tsx:27`).
   Đúng: thấy "Đây là form của bạn" (`app/s/[slug]/page.tsx:103`), không có nút **Bắt đầu điền**.
2. C (đã báo gửi ở T06) mở lại `/s/<slug>` → bấm **Bắt đầu điền** (`components/participant/start-turn-panel.tsx:346`).
   Đúng: báo "Bạn đã tham gia bài này." (`lib/errors.ts:16`, FB010), không hiện mã mới.

SQL kiểm tra: C chỉ có đúng 1 lượt ở F1.
```sql
begin; set transaction read only;
select s.title, count(*) as so_luot
from public.turns t join public.surveys s on s.id = t.survey_id join auth.users u on u.id = t.filler_id
where lower(u.email) in (lower('email-a@gmail.com'), lower('email-c@gmail.com')) and s.title like '[TEST] F1%'
group by s.title;
rollback;
```
Kỳ vọng: `so_luot = 1` (chỉ lượt của C; A không có lượt).

| Đạt / Lỗi | Bằng chứng | Người chạy | Giờ |
|---|---|---|---|
| | | | |

---

### T04. Thiếu xu khi gửi duyệt

**Kỳ vọng:** không gửi được; nháp giữ nguyên; hiện lựa chọn giảm lượt Free hoặc điền thêm.
**SQL test phủ:** `m3_submit_review_test.sql` T3, T4.
**Người chạy:** Uyên, tài khoản D (mới hoàn tất hồ sơ, có 10 xu, chưa điền gì).

Bước:
1. D bấm **Đăng form** (`components/app-nav.tsx:52`).
2. Mục 1 **Link form** (`components/poster/survey-form.tsx:312`): dán link một Google Form bất kỳ → **Kiểm tra** (`:331`).
3. Mục 2: tiêu đề `[TEST] T04 thiếu xu`, **Thời lượng ước tính** 5 phút (`:446`), **Số lượt cần** 11 (`:496`), **Hạn chót** trước 15/12 (`:500`). Tick cam kết 72 giờ (`:628`).
4. Bấm **Gửi duyệt** (`:683`).

Đúng trên giao diện: khung "Bạn còn thiếu 1 xu (khoảng 1 lượt)" (`:645`), hai lựa chọn **Điền thêm form** (`:652`) và **Gửi duyệt với 10 lượt** (`:663`), và thẻ "Gói Tăng tốc sắp mở" có nút **Báo tôi khi mở bán** (`components/poster/boost-coming-soon.tsx:78`). Không có mã QR, không có giá.
5. KHÔNG bấm **Gửi duyệt với 10 lượt**. Bấm **Lưu nháp** (`:680`) rồi mở **Form của tôi**: form vẫn ở Nháp.

SQL kiểm tra:
```sql
begin; set transaction read only;
select s.title, s.status, s.turns_needed,
       (select count(*) from public.fund_allocations f where f.survey_id = s.id) as so_phan_bo_quy
from public.surveys s join auth.users u on u.id = s.poster_id
where lower(u.email) = lower('email-d@gmail.com') and s.title like '[TEST] T04%';
rollback;
```
Kỳ vọng: `status = draft`, `turns_needed = 11`, `so_phan_bo_quy = 0` (không giữ xu nào).

| Đạt / Lỗi | Bằng chứng | Người chạy | Giờ |
|---|---|---|---|
| | | | |

---

### T05. Chạy thử ra 2, 5, 6, 10, 11, 15, 16 phút

**Kỳ vọng:** trả về; 1 xu; 2 xu; 2 xu; 3 xu; 3 xu; trả về.
**SQL test phủ:** `a1_survey_rules_test.sql` A12 (16 phút bị FB004; 12 phút ra 3 xu), `growth_features_test.sql` G8 (7 → 2 xu, 12 → 3 xu, 16 bị chặn), `poster_core_test.sql` P3 (4 phút → 1 xu). Mức xu do cột sinh `points_per_turn` trong DB tính (migration `20261127095620_core_schema.sql:68`).
**Phần tay:** QT gõ thử trên thẻ duyệt của F1 (form của A, xem T06 bước 1), không tạo dữ liệu.

Bước:
1. QT vào `/admin` → tab **Form chờ duyệt** (`components/account/admin-queues.tsx:76`) → thẻ của `[TEST] F1 ...`.
2. Ô **Thời lượng chốt sau khi chạy thử (phút)** (`components/account/admin-review-card.tsx:201`): lần lượt gõ 2, 5, 6, 10, 11, 15, 16 và đọc dòng chữ bên cạnh (`:212-214`).

| Gõ | Đúng trên giao diện | Nút **Duyệt** (`:248`) |
|---|---|---|
| 2 | "Chỉ nhận từ 3 đến 15 phút. Dưới 3 hoặc trên 15 phút thì trả về." (chữ đỏ) | Mờ, không bấm được |
| 5 | "Ngắn · 1 xu mỗi lượt · giữ trước ... xu" | Bấm được khi tick đủ 6 bước |
| 6 | "Vừa · 2 xu mỗi lượt ..." | Như trên |
| 10 | "Vừa · 2 xu mỗi lượt ..." | Như trên |
| 11 | "Dài · 3 xu mỗi lượt ..." | Như trên |
| 15 | "Dài · 3 xu mỗi lượt ..." | Như trên |
| 16 | Như dòng 2 | Mờ |

Với 2 và 16, thao tác đúng là ghi lý do (ít nhất 5 ký tự) rồi bấm **Trả về** (`:256`). Không bấm ở bước này: cuối cùng gõ lại 5 để duyệt F1 ở T06.

| Đạt / Lỗi | Bằng chứng | Người chạy | Giờ |
|---|---|---|---|
| | | | |

---

### T06. Dán 6 mã ở trang Đối soát (kèm phần tay của T09 và T02)

**Kỳ vọng:** khớp, khớp có cờ, mã lặp 2 dòng, mã của lượt hết giờ giữ chỗ, mã lạ, ô trống; một lượt chờ không có mã: phân loại đúng; mã lặp tính 1 lượt; lượt hết giờ được ghi nhận bổ sung nếu còn suất; mã lạ và ô trống bị bỏ qua; lượt thiếu mã hiện Chưa thấy mã; nút chấp nhận tất cả không gồm lượt có cờ.
**SQL test phủ:** `participant_core_test.sql` R9 phủ đủ 6 loại, kể cả "ghi nhận bổ sung" lượt hết giờ giữ chỗ (`late_recorded`).
**Phần tay:** làm 5 loại; loại "mã của lượt hết giờ giữ chỗ" phải chờ 60 phút nên để tùy chọn (bước 5b).
**Người chạy:** A (đăng), B, C, D (điền), QT (duyệt).

Bước:
1. A: **Đăng form** → dán link một Google Form có câu **Mã Fillback** (trả lời ngắn, bắt buộc) và tin nhắn xác nhận có link quay lại Fillback → **Kiểm tra**. Ở bước 2 **Cách người điền làm form** (Batch FM1), chọn thẻ **Điền trên form gốc (dùng Mã Fillback)** nếu Fillback đề xuất cách khác, rồi tick hai mục còn lại của **Chuẩn bị form gốc**.
   Tiêu đề `[TEST] F1 doi soat ma`, 5 phút, **4 lượt** (giữ trước 4 xu), không tick câu kiểm tra sự tập trung (`:596`), tick cam kết 72 giờ → **Gửi duyệt**.
2. QT duyệt như T05: tick đủ 6 bước của **Checklist duyệt**, gõ 5 phút → **Duyệt**. Đúng: "Đã duyệt, form đang mở." (`admin-review-card.tsx:91`).
3. B mở link F1 → **Bắt đầu điền** → **Sao chép mã** (`start-turn-panel.tsx:259`) → **Mở form** (`:296`) → dán mã, gửi ngay → quay lại bấm **Tôi đã gửi form** (`:302`) trong vòng dưới 100 giây kể từ lúc bấm Bắt đầu điền.
   Đúng: "Đã ghi nhận lượt của bạn" (`:211`). Đây là lượt **có cờ tốc độ** (điền dưới t/3 = 100 giây). Đây cũng là phần tay của T09: báo gửi bình thường, không bị từ chối.
4. C làm như B nhưng chờ **ít nhất 2 phút** kể từ lúc bấm **Bắt đầu điền** rồi mới bấm **Tôi đã gửi form** (cần tối thiểu 100 giây; chờ 2 phút cho chắc).
5. D bấm **Bắt đầu điền**, KHÔNG gửi form, KHÔNG bấm **Tôi đã gửi form** (lượt đang giữ chỗ, không có mã trong Sheet).
   5b (tùy chọn, thêm 60 phút): chờ quá giờ giữ chỗ của D, sau đó D gửi form có mã thật nhưng không bấm Tôi đã gửi form. Khi đó mã của D là "mã của lượt hết giờ giữ chỗ".
6. A vào **Form của tôi** → **Quản lý lượt** (`app/(app)/poster/surveys/page.tsx:155`) → khung "Dán cột Mã Fillback từ Sheet hoặc file kết quả" (`components/poster/reconcile-panel.tsx:76`), dán 6 dòng:
   ```
   <mã của C>
   <mã của C>
   <mã của B>
   ZZZZZZ

   <mã của D nếu làm 5b, không thì bỏ dòng này>
   ```
   (dòng thứ 5 để trống). Bấm **Đối soát** (`:93`).

Đúng trên giao diện:
- Dòng tóm tắt (`:113-114`): "Khớp 1 · Có cờ 1 · Ghi nhận bổ sung 0 (hoặc 1 nếu làm 5b) · Chưa thấy mã ...".
- Khung "Mã lặp nhiều dòng: xóa dòng thừa trong Sheet" (`:167`) có mã của C, 2 dòng; C vẫn chỉ tính 1 lượt.
- "Bỏ qua 1 ô trống hoặc mã không thuộc bài này." (`:172`) cho `ZZZZZZ`. Dòng trống bị loại ngay trên trình duyệt trước khi gửi (`reconcile-panel.tsx:23`), nên không được đếm; vẫn là "bị bỏ qua" đúng như Bảng 17.
- Lượt chờ không có mã trong danh sách dán hiện ở khung "Chưa thấy mã trong Sheet" (`:152`). Nếu không làm 5b thì không có lượt chờ nào thiếu mã (D chưa báo gửi): để thấy khung này, cho D bấm **Tôi đã gửi form** mà không gửi Google Form, rồi dán lại.
- Nút **Chấp nhận tất cả mã khớp (1)** (`:123`): số trong ngoặc là 1, không tính lượt có cờ của B.
7. Bấm **Chấp nhận tất cả mã khớp (1)**. C vào **Ví xu**: +1 xu (phần tay T02). Bấm **Đối soát** lại với cùng danh sách: không cộng thêm.

SQL kiểm tra:
```sql
begin; set transaction read only;
select t.code, u.email, t.status, t.flag_speed, t.flag_over_daily, t.elapsed_seconds, t.submit_source,
       t.matched_at is not null as da_khop, t.decided_by,
       (select count(*) from public.point_transactions x where x.reference_code = 'turn:' || t.id::text and x.type = 'earn') as so_dong_earn
from public.turns t join public.surveys s on s.id = t.survey_id join auth.users u on u.id = t.filler_id
where s.title like '[TEST] F1%'
order by t.started_at;
rollback;
```
Kỳ vọng: C `accepted`, `decided_by = poster`, `so_dong_earn = 1`; B `pending_review`, `flag_speed = true`, `so_dong_earn = 0`; D `filling` (hoặc `pending_review`/`reconcile` nếu làm 5b).

| Đạt / Lỗi | Bằng chứng | Người chạy | Giờ |
|---|---|---|---|
| | | | |

---

### T07. Từ chối bằng lý do 3 khi form không khai câu kiểm tra; sai câu bẫy khi điền trong Fillback

**Kỳ vọng:** từ chối thủ công bị chặn. Sai câu bẫy đủ ngưỡng thì lượt bị loại tự động, câu trả lời không gửi tới form, người đăng không mất xu.
**SQL test phủ:** `relay_quality_test.sql` R7 (lý do chưa khai báo bị bỏ qua `REASON_NOT_ALLOWED`), R4 (sai câu bẫy tự từ chối, `decided_by = auto_check`, không cộng xu).
**Phần 1 (tay, ngay sau T06):** A ở trang **Quản lý lượt** của F1 → tick lượt của B → **Từ chối (1)** (`components/poster/pending-turns.tsx:128`).
Đúng: danh sách lý do chỉ gồm lý do A đã khai khi đăng form; **không có** "trượt câu kiểm tra chú ý" vì F1 không tick câu kiểm tra (`survey-form.tsx:596`). Bấm **Từ chối (1)** lần nữa để đóng khung, chưa từ chối (T10 dùng tiếp lượt này).
**Phần 2 (tay):** ở mục 4 (Google Form thật, có câu bẫy).

| Đạt / Lỗi | Bằng chứng | Người chạy | Giờ |
|---|---|---|---|
| | | | |

---

### T08. Người đăng không xử lý tới mốc 48 giờ, 72 giờ

**Kỳ vọng:** 48 giờ nhắc và tạm dừng; 72 giờ tự chấp nhận đúng một lần lượt đủ 6 điều kiện.
**Không chạy tay** (phải chờ 2 đến 3 ngày thật). Chứng minh bằng file test an toàn:
- [Supabase SQL Editor] chạy `supabase/manual-tests/a3_deadlines_test.sql`, kỳ vọng Success (D3 tạm dừng, D4 tự chấp nhận đủ 6 điều kiện, D8 chạy lại không cộng trùng).
- Chạy `supabase/manual-tests/a7_notifications_test.sql`, kỳ vọng Success (N5: nhắc người đăng, thông báo tạm dừng đúng 1 lần).
- Ghi ngày giờ chạy vào ô dưới. (Không tìm thấy ghi chép ngày chạy trước đây trên production.)
Cách khác nếu muốn thấy thật: giữ lượt có cờ của B (T06) không xử lý tới 09/12 rồi xem form F1; nhưng như vậy F1 phải mở tới 09/12 và FG13 sẽ báo `false` cho tới lúc đó.

| a3 Đạt / Lỗi | a7 Đạt / Lỗi | Ngày giờ chạy | Người chạy |
|---|---|---|---|
| | | | |

---

### T09. Lượt thứ 21 trong ngày; lượt có cờ tốc độ

**Kỳ vọng:** báo gửi bình thường; không tự chấp nhận; không tự từ chối.
**SQL test phủ:** `a3_deadlines_test.sql` D4 (lượt cờ tốc độ và lượt thứ 21 giữ `pending_review` khi job chạy), `participant_core_test.sql` R7 (báo gửi nhanh vẫn ghi nhận, có cờ), `a5_admin_queues_test.sql` H6.
**Phần tay:** đã làm ở T06 bước 3 (B). Lượt thứ 21 không làm tay (cần 21 form trong 1 ngày).

| Đạt / Lỗi | Bằng chứng | Người chạy | Giờ |
|---|---|---|---|
| | | | |

---

### T10. Từ chối, khiếu nại, rồi được chấp nhận

**Kỳ vọng:** xu ghi một lần khi có quyết định; khiếu nại sau 48 giờ không được nhận.
**SQL test phủ:** `a4_appeal_test.sql` G1–G8 (G5: quá 48 giờ bị chặn, G7: đúng 1 giao dịch earn).
**Người chạy:** A, B, QT. Phần "sau 48 giờ" chỉ chứng minh bằng a4 G5.

Bước:
1. A ở **Quản lý lượt** F1 → tick lượt của B → **Từ chối (1)** → chọn lý do "mã không có trong bảng phản hồi" (hoặc lý do khác đã khai) → **Xác nhận từ chối 1 lượt** (`pending-turns.tsx:155`).
2. B vào **Lượt điền** (trang "Lượt đã điền", `app/(app)/turns/page.tsx:80`) → lượt F1 có nút **Khiếu nại** (`components/participant/appeal-button.tsx:59`) → ghi nội dung → **Gửi khiếu nại** (`:121`). Bấm lại **Khiếu nại** lần hai: bị chặn (FB022, "Lượt này đã khiếu nại, mỗi lượt chỉ khiếu nại 1 lần.").
3. QT vào `/admin` → tab **Khiếu nại** (`admin-queues.tsx:78`) → ghi lý do (ô "Lý do quyết định (người điền sẽ thấy)", `components/account/admin-dispute-actions.tsx:40`) → **Chấp nhận** (`:50`) → xác nhận hộp thoại.
4. B vào **Ví xu**: +1 xu. QT tải lại `/admin`: khiếu nại rời hàng chờ, hiện ở "Khiếu nại đã quyết định" (`app/(app)/admin/page.tsx:183`).

SQL kiểm tra:
```sql
begin; set transaction read only;
select t.code, t.status, t.decided_by, d.status as khieu_nai, d.decided_by is not null as co_nguoi_quyet,
       d.decided_at, d.decision_note,
       (select count(*) from public.point_transactions x where x.reference_code = 'turn:' || t.id::text and x.type = 'earn') as so_dong_earn
from public.turns t join public.surveys s on s.id = t.survey_id join auth.users u on u.id = t.filler_id
left join public.disputes d on d.turn_id = t.id
where s.title like '[TEST] F1%' and lower(u.email) = lower('email-b@gmail.com');
rollback;
```
Kỳ vọng: `t.status = accepted`, `t.decided_by = ops`, `khieu_nai = accepted`, có người quyết định, thời điểm và `decision_note` (bảng `disputes`, migration `20261206090000_a4_appeal.sql:16-29`), `so_dong_earn = 1`.

| Đạt / Lỗi | Bằng chứng | Người chạy | Giờ |
|---|---|---|---|
| | | | |

---

### T12. Đóng form khi quỹ còn xu và còn lượt chờ

**Kỳ vọng:** xu chưa giữ chỗ về ví; lượt chờ vẫn đối soát; từ chối sau khi đóng thì xu về ví người đăng.
**SQL test phủ:** `poster_core_test.sql` P8–P10, `a4_appeal_test.sql` G9, G10.
**Người chạy:** A, D. Lúc này F1 có 4 lượt: C chấp nhận, B chấp nhận (qua khiếu nại), D đang giữ chỗ hoặc chờ, 1 suất trống.

Bước:
1. Nếu D chưa báo gửi: D gửi form có mã rồi bấm **Tôi đã gửi form** (chờ ít nhất 2 phút sau **Bắt đầu điền**; nếu đã quá 60 phút giữ chỗ thì vẫn bấm được nếu còn suất).
2. A ghi số dư **Ví xu** (số "dùng được").
3. A vào **Form của tôi** → F1 → **Đóng bài sớm** (`components/poster/close-survey-button.tsx:31`) → **Đóng** (`:39`).
   Đúng: ví A tăng 1 xu (suất trống). Lượt của D vẫn ở **Quản lý lượt** (form đã đóng vẫn có nút này, `app/(app)/poster/surveys/page.tsx:95`).
4. A ở **Quản lý lượt** → tick lượt D → **Từ chối (1)** → chọn lý do → **Xác nhận từ chối 1 lượt**.
   Đúng ngay lúc này: ví A **chưa** tăng (xu của lượt bị khóa trong 48 giờ khiếu nại). Sau 48 giờ (hoặc khi khiếu nại có quyết định "Giữ từ chối"), xu về ví A.
5. Kiểm lại ví A sau 48 giờ (ngày ...), hoặc dựa vào `a4_appeal_test.sql` G10.

SQL kiểm tra:
```sql
begin; set transaction read only;
select s.title, s.status, s.close_reason, public.fund_free_points(s.id) as quy_trong,
       (select sum(f.points_remaining) from public.fund_allocations f where f.survey_id = s.id) as quy_con,
       (select string_agg(t.code || ':' || t.status, ', ') from public.turns t where t.survey_id = s.id) as cac_luot
from public.surveys s where s.title like '[TEST] F1%';
rollback;
```
Kỳ vọng sau bước 3: `status = closed`, `quy_trong = 0`. Sau bước 5: `quy_con = 0`.

| Đạt / Lỗi | Bằng chứng | Người chạy | Giờ | Kiểm lại sau 48 giờ |
|---|---|---|---|---|
| | | | | |

---

### T13. Dán mã sau khi form bị tạm dừng 48 giờ

**Kỳ vọng:** form mở lại nếu còn suất và không còn nguyên nhân tạm dừng khác.
**Không chạy tay.** Chứng minh bằng `a3_deadlines_test.sql` (D3 tiếp theo: dán mã xong form mở lại) và `a7_notifications_test.sql` (N5), đã chạy ở T08. Ghi chung kết quả với T08.

| Đạt / Lỗi | Ngày giờ chạy | Người chạy |
|---|---|---|
| | | |

---

### T14. Hai người cùng bấm Bắt đầu ở suất cuối; A đọc dữ liệu của B

**Kỳ vọng:** chỉ một người giữ được suất, quỹ không âm; A không đọc được dữ liệu của B.
**SQL test phủ:** phần đọc dữ liệu: `participant_read_test.sql` Q3, `a7_notifications_test.sql` N9, cộng FG03 (RLS) trong `free-go-checks.sql`. Phần tranh suất không test bằng SQL được (cần 2 phiên cùng lúc). Code khóa dòng form `for update` trước khi kiểm suất (`supabase/migrations/20261207090000_b1a_paid_turns.sql:416`, báo FB012 ở `:446`, `:500`).
**Người chạy:** B (đăng), C và D (điền), QT duyệt. Làm sau T12 (A đã hết form đang chạy; B chưa đăng form nào).

Bước:
1. B đăng `[TEST] T14 suat cuoi`, 5 phút, **1 lượt**, đối soát bằng mã → **Gửi duyệt**. QT duyệt 5 phút.
2. C và D mở link trên 2 máy, đếm 3-2-1 rồi cùng bấm **Bắt đầu điền**.
   Đúng: một người thấy mã; người kia thấy "Bài vừa hết lượt, mời bạn chọn bài khác." (`lib/errors.ts:18`, FB012), hoặc khi tải lại trang thấy "Form vừa hết lượt" (`app/s/[slug]/page.tsx:110`).
3. C và D mở **Lượt điền** và **Ví xu** của mình: mỗi người chỉ thấy lượt và giao dịch của chính mình.
4. B bấm **Đóng bài sớm** → **Đóng**. Lượt đang giữ chỗ tự hết giờ sau 60 phút.

SQL kiểm tra:
```sql
begin; set transaction read only;
select s.title, public.fund_free_points(s.id) as quy_trong,
       count(t.id) filter (where t.status = 'filling') as dang_giu_cho, count(t.id) as tong_luot
from public.surveys s left join public.turns t on t.survey_id = s.id
where s.title like '[TEST] T14%'
group by s.id, s.title;
rollback;
```
Kỳ vọng: `tong_luot = 1`, `quy_trong >= 0`.

| Đạt / Lỗi | Bằng chứng | Người chạy | Giờ |
|---|---|---|---|
| | | | |

## 4. Kiểm tra điền ngay trong Fillback với Google Form thật trên bản deploy

Mục tiêu: chứng minh luồng điền trong app chạy thật: câu trả lời tới Google Sheet của người đăng và ví người điền được cộng xu. Gồm cả T07 phần 2 (sai câu bẫy).
**Người chạy:** A (đăng, sở hữu Google Form), QT, B (sai câu bẫy), C (điền đúng). A phải không còn form nào đang chạy (F1 đã đóng ở T12).

Chuẩn bị (A, trên Google Forms):
- Tạo Google Form mới, **Cài đặt → Câu trả lời**: tắt "Thu thập địa chỉ email" và tắt "Giới hạn 1 câu trả lời" (form phải mở được khi không đăng nhập).
- 4 đến 6 câu trắc nghiệm. Một câu là câu bẫy, ví dụ "Ở câu này, hãy chọn Hoàn toàn không đồng ý".
- Tab **Câu trả lời** → **Liên kết với Trang tính** để có Google Sheet.

Bước:
1. A: **Đăng form** → dán link form (dạng `https://docs.google.com/forms/d/.../viewform` hoặc `forms.gle`) → **Kiểm tra** (`survey-form.tsx:331`).
   Đúng: khung "Người điền làm ngay trên Fillback" (`:340`), "Fillback đọc được N câu hỏi". Có thể bấm **Xem thử như người điền** (`:365`) để thử (không gửi về form).
2. Tiêu đề `[TEST] Relay Google Form that`, **3 phút**, **2 lượt**. Mục 4 **Kiểm soát chất lượng**: khung **Câu bẫy (không bắt buộc)** (`components/poster/trap-picker.tsx:41`) chọn câu bẫy và đáp án đúng. Form Ngắn: sai 1 câu bẫy là bị loại (`trap-picker.tsx:48`). Tick cam kết 72 giờ → **Gửi duyệt**.
3. QT `/admin` → **Form chờ duyệt** → **Mở form để chạy thử** (`admin-review-card.tsx:128`) → tick 6 bước (bước 2 với form điền trong Fillback là "Nút Kiểm tra trong Fillback đọc được form", `:49`) → gõ **3** → **Duyệt**.
4. B (T07 phần 2): mở link → **Bắt đầu điền** → điền, **chọn sai câu bẫy** → **Gửi câu trả lời** (`components/participant/relay-form.tsx:216`).
   Đúng: "Lượt này chưa được duyệt" (`start-turn-panel.tsx:157`). A mở Google Sheet: **không có dòng mới**. Ví A không đổi; ví B không đổi.
5. C: mở link → **Bắt đầu điền** → điền đúng, **chờ ít nhất 60 giây kể từ lúc bấm Bắt đầu điền** (nên chờ 90 giây) → **Gửi câu trả lời**.
   Đúng: "Lượt điền đã được duyệt" (`:181`). A mở Google Sheet: có 1 dòng mới. C mở **Ví xu**: +1 xu.

Thời gian tối thiểu trước khi gửi, theo code: cờ tốc độ bật khi `số giây điền × 3 < t × 60` (`supabase/migrations/20261203100000_growth_features.sql:545-546` cho luồng này, `20261207090000_b1a_paid_turns.sql:573` cho báo gửi thường). Vậy phải điền **ít nhất t × 20 giây** tính từ lúc bấm **Bắt đầu điền** tới lúc Google nhận câu trả lời:

| t (phút đã duyệt) | Tối thiểu | Nên chờ |
|---|---|---|
| 3 | 60 giây | 90 giây |
| 5 | 100 giây | 2 phút |
| 10 | 200 giây | 4 phút |
| 15 | 300 giây | 6 phút |

Gửi sớm hơn: lượt vẫn ghi nhận nhưng có cờ, không tự duyệt, màn hình báo "Đã ghi nhận lượt của bạn" và người đăng phải tự xem.

SQL kiểm tra:
```sql
begin; set transaction read only;
select t.code, u.email, t.status, t.submit_source, t.decided_by, t.reject_reason, t.flag_speed, t.elapsed_seconds,
       t.matched_at is not null as da_khop,
       (select string_agg(e.result, ', ' order by e.created_at) from public.plugin_events e
         where e.survey_id = t.survey_id and e.code = t.code) as plugin_events,
       (select count(*) from public.point_transactions x where x.reference_code = 'turn:' || t.id::text and x.type = 'earn') as so_dong_earn
from public.turns t join public.surveys s on s.id = t.survey_id join auth.users u on u.id = t.filler_id
where s.title like '[TEST] Relay%'
order by t.started_at;
rollback;
```
Kỳ vọng:
- Lượt B: `status = rejected`, `decided_by = auto_check`, `reject_reason = attention_check_failed`, `so_dong_earn = 0`, `plugin_events = trap_rejected` (`20261203100000_growth_features.sql:1053-1054`): lượt bị chặn trước khi gửi Google.
- Lượt C: `status = accepted`, `submit_source = reconcile`, `decided_by = poster` (hệ thống thay người đăng duyệt), `flag_speed = false`, `da_khop = true`, `plugin_events = accepted`, `so_dong_earn = 1`.

| Đạt / Lỗi | Bằng chứng (ảnh Sheet, ảnh ví) | Người chạy | Giờ |
|---|---|---|---|
| | | | |

Cuối mục: A bấm **Đóng bài sớm** → **Đóng** cho form `[TEST] Relay...`.

## 5. Sau khi chạy xong

Chỉ dùng giao diện. Không chạy SQL ghi dữ liệu.

1. **Đóng form [TEST] còn mở.** Từng người đăng (A, B, D) vào **Form của tôi**; form nào còn "Đang mở" hoặc "Tạm dừng" bấm **Đóng bài sớm** (`close-survey-button.tsx:31`) → **Đóng** (`:39`). Form ở Nháp (ví dụ `[TEST] T04`) không cần đóng: FG13 không tính Nháp.
   Form đang "Chờ duyệt" không đóng được từ người đăng: QT vào `/admin` → **Form chờ duyệt** → ghi lý do "Form test" → **Trả về** (`admin-review-card.tsx:256`).
2. **Lượt treo theo FG14** (lượt của form test chưa có kết quả cuối):
   - `pending_review`: người đăng vào **Quản lý lượt** → tick → **Duyệt (n)** (`pending-turns.tsx:120`) hoặc **Từ chối (n)** → **Xác nhận từ chối n lượt** (`:155`). Form đã đóng vẫn vào được trang này.
   - `filling`: không cần làm gì, tác vụ định kỳ chuyển sang hết giờ sau 60 phút giữ chỗ.
   - `ops_review` (lượt quá 120 giờ): QT `/admin` → tab **Lượt mốc 120 giờ** (`admin-queues.tsx:77`) → **Chấp nhận** (`:285`) hoặc **Từ chối (không có mã)** (`:293`).
   - `disputed`: QT tab **Khiếu nại** → **Chấp nhận** hoặc **Giữ từ chối** (`admin-dispute-actions.tsx:50`, `:58`).
   - Quản trị không xử lý được lượt hay khiếu nại liên quan tới chính mình (FB016): để người quản trị kia làm.
3. Lượt bị từ chối còn trong 48 giờ khiếu nại không nằm trong FG14 (đã có kết quả) nhưng xu còn khóa trong quỹ cho tới khi hết hạn: không cần làm gì.
4. [Supabase SQL Editor] chạy lại `docs/sql/free-go-checks.sql`. FG13 và FG14 phải `true` (trừ lượt `filling` chưa hết 60 phút: đợi rồi chạy lại). Muốn xem danh sách đầy đủ thì dùng khối phụ lục P13-14 ở cuối file.
5. Ghi tổng kết: số tình huống Đạt / Lỗi, link thư mục ảnh, ai chạy, ngày giờ.

## 6. Kiểm tra tác vụ định kỳ (pg_cron, Batch CRON)

Từ Batch CRON, các mốc thời gian (hết giữ chỗ, 6 giờ, 48 giờ, 72 giờ, 120 giờ, đóng form quá hạn) và đơn Gói Tăng tốc chạy bằng pg_cron trong Supabase: job `fillback-deadlines`, mỗi 5 phút, gọi `public.fn__run_scheduled()`. GitHub Actions `fillback-sync` không còn lịch, chỉ để bấm **Run workflow** khi cần chạy ngay.

Kiểm tra trong [Supabase SQL Editor]: dán cả khối, bấm **Run**. Khối chỉ đọc, bọc trong giao dịch read only.

```sql
begin;
set transaction read only;

-- Câu 1. Job đã lên lịch: phải có đúng 1 dòng fillback-deadlines, schedule */5 * * * *, active = true
select jobid, jobname, schedule, command, active
from cron.job
order by jobid;

-- Câu 2. 5 lần chạy gần nhất (giờ VN): status phải là succeeded, cách nhau khoảng 5 phút
select d.runid, d.status, d.return_message,
       d.start_time at time zone 'Asia/Ho_Chi_Minh' as bat_dau_gio_vn,
       d.end_time   at time zone 'Asia/Ho_Chi_Minh' as ket_thuc_gio_vn
from cron.job_run_details d
join cron.job j on j.jobid = d.jobid
where j.jobname = 'fillback-deadlines'
order by d.start_time desc
limit 5;

rollback;
```

SQL Editor chỉ hiện kết quả của câu cuối có dòng (câu 2). Muốn xem câu 1 thì bôi đen câu 1 rồi bấm **Run**.

Đọc kết quả:
- Câu 1 không có dòng nào: migration `pg_cron_scheduled` chưa chạy, hoặc extension pg_cron chưa bật. Bật pg_cron (Database → Extensions), rồi chạy lại `supabase db push --remote`.
- Câu 2 trống dù job đã có hơn 5 phút: pg_cron chưa chạy. Xem Database → Extensions xem pg_cron còn bật không.
- `status = failed`: đọc `return_message`, chép nguyên văn gửi Claude Code. Lỗi của từng khối (một form, một lượt) không làm job failed; chúng nằm ở cột `error` của bảng `public.job_runs` (lỗi phần đơn gói có tiền tố `boost:`).
- Lần chạy gần nhất cách giờ hiện tại hơn 10 phút: báo nhóm, rồi vào GitHub → Actions → fillback-sync → **Run workflow** để chạy tay trong lúc tìm nguyên nhân.
