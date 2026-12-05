# Runbook kiểm thử trước Final Demo · Có Qua Có Lại

Bản này viết cho 2 người chạy tay trên production `https://cqcl-web.vercel.app`, không cần biết lập trình.
Mọi chữ trong ngoặc kép là chữ **đúng nguyên văn** trên giao diện; cuối mỗi bước có chú thích nguồn dạng
`đường/dẫn/file.tsx:dòng` để bạn đối chiếu nếu màn hình khác bản này.

- **Phạm vi**: luồng chính (đăng nhập Google → onboarding → tạo bài → duyệt bằng SQL → điền → báo đã gửi → dán mã → chấp nhận → ví cộng điểm).
- **Không nằm trong phạm vi**: xem mục C. Thấy mấy thứ ở mục C thì **đừng ghi là lỗi**.
- **Phân việc**: KT-02 (người điền) Uyên chạy · KT-03 (người đăng) Hạo chạy · mục A hai bạn chạy cùng nhau lúc 21h.

---

## 0. Chuẩn bị (làm 1 lần)

### 0.1 Tài khoản

| Ký hiệu | Vai | Dùng cho |
|---|---|---|
| **A** | Hạo · người đăng chính | mục A, KT-03 |
| **B** | Uyên · người điền chính | mục A, KT-02 #14 |
| **C** | 1 Gmail test **mới, chưa từng đăng nhập** vào CQCL | KT-02 #2 (ví + mở khóa điểm khởi đầu) |
| **D** | 1 Gmail test khác, chỉ có 10 điểm khởi đầu đang khóa | KT-03 #4 (thiếu điểm), và lượt "Ghi nhận bổ sung" ở KT-03 #6 |
| **E** | 1 Gmail test **riêng, sẽ bị xoá** | KT-02 #1 (chưa đủ 18 tuổi) |
| **F** | 1 Gmail test **mới, để dành cho Final Demo sáng 01/12**. **Tối nay tuyệt đối không đăng nhập tài khoản này** | người điền trong Demo, để khán giả thấy 10 điểm khởi đầu được mở khóa (xem mục E) |

> **Phải làm trước, nếu không C, D, E không đăng nhập được.**
> Google OAuth của dự án đang ở chế độ **Testing**. Bạn vào
> **Google Cloud Console › APIs & Services › OAuth consent screen › Test users › + ADD USERS**
> và thêm cả 4 địa chỉ C, D, E, F. Chưa thêm thì Google chặn ngay ở bước chọn tài khoản,
> không phải lỗi của app.

### 0.2 Quy ước

- **Tiêu đề mọi bài test bắt đầu bằng `[TEST]`**, ví dụ `[TEST] Khao sat demo 01-12`. Nhờ vậy câu SQL kiểm tra nào cũng lọc được bằng `title like '[TEST]%'`.
- **Dữ liệu điểm trên production là append-only, không xoá được.** Bảng `point_transactions` có trigger chặn mọi lệnh update và delete (`FB020`), nên mỗi lượt test đều để lại vết thật trong ví thật. Cứ test thoải mái nhưng đừng kỳ vọng dọn sạch sau đó.
  *nguồn: `supabase/migrations/20261127095607_wallet.sql:69`, `supabase/migrations/20261128002659_auth_onboarding_hardening.sql:14`*
- **Mỗi người chỉ được có 1 bài đang "Chờ duyệt", "Đang mở" hoặc "Tạm dừng" cùng lúc.** Gửi duyệt bài thứ hai sẽ bị chặn với câu `đang có 1 bài chờ duyệt, đang mở hoặc tạm dừng`. Vì vậy **cả tối Hạo chỉ dùng đúng 1 bài**, chỉ tạo bài thứ hai sau khi đã đóng bài thứ nhất.
  *nguồn: `supabase/migrations/20261130030000_poster_core.sql:123-129`*
- **Mỗi người chỉ điền được 1 lượt cho 1 bài** (ràng buộc `turns_one_per_person`). Nên mỗi tình huống cần một người điền khác nhau.
  *nguồn: `supabase/migrations/20261127095620_core_schema.sql:141`*
- **Thứ tự bắt buộc**: chạy **KT-03 #4 trước KT-03 #6**. Vì ở #6 lượt của D được chấp nhận, D sẽ có điểm và mở khóa 10 điểm khởi đầu, lúc đó không còn dựng lại được cảnh "thiếu điểm" nữa.

### 0.3 Cách duyệt bài (bắt buộc dùng SQL Editor)

Hàm duyệt bài `fn_review_survey` **chưa được cấp cho người dùng đăng nhập**, nên không có nút nào trên web.
Bạn mở **Supabase › SQL Editor** và chạy tay.

Vì sao chạy được ở SQL Editor: trong SQL Editor `auth.uid()` rỗng, nên hàm bỏ qua hai lớp kiểm tra
"phải là nhóm vận hành" (`FB015`) và "không tự duyệt bài của mình" (`FB016`). Bạn ghi tên người duyệt vào
`p_reason` để sau còn tra được ai đã duyệt.
*nguồn: `supabase/migrations/20261130030000_poster_core.sql:152-154`, `:171-182`, và dòng `:289` (chưa grant cho authenticated)*

**Câu 1 — tìm id bài (chỉ đọc):**

```sql
select id, title, status, declared_minutes, approved_minutes, turns_needed, deadline, created_at
from public.surveys
where title like '[TEST]%'
order by created_at desc
limit 10;
```

**Câu 2 — duyệt và mở bài. Đây là 1 trong 2 câu GHI của runbook (câu còn lại là câu nạp điểm test ở "Điều kiện trước" của mục A):**

```sql
select public.fn_review_survey(
  'DAN_ID_BAI_VAO_DAY'::uuid,   -- lấy từ câu 1
  'approve',                    -- chỉ nhận: approve | return | reject
  4,                            -- thời lượng chốt, phải từ 3 đến 8 phút
  'Duyet tay cho Final Demo - Hao'
);
```

Kết quả đúng: một ô JSON dạng

```json
{"result": "open", "share_slug": "k3mp7xq2", "points_per_turn": 1, "held": 4, "duplicate": false}
```

- `result` phải là `"open"`. `share_slug` là 8 ký tự, chính là link `/s/<share_slug>` để gửi người điền.
- `held` là số điểm vừa bị giữ trước vào quỹ bài (bằng `số lượt cần × điểm mỗi lượt`).
- Nếu nhận `{"result": "returned", "reason": "insufficient_points", ...}` thì **ví của A không đủ điểm**: bài bị trả về, bạn xem mục KT-03 #4 để hiểu, nạp điểm cho A (bằng cách A đi điền 1 bài của người khác và được chấp nhận) rồi gửi duyệt lại.
- `p_decision` viết sai (ví dụ `'duyet'`) sẽ báo `p_decision chỉ nhận approve, return, reject`.
  *nguồn: `supabase/migrations/20261130030000_poster_core.sql:204`*

### 0.4 Health check database (toàn bộ chỉ đọc)

**a) Đủ 8 migration chưa:**

```sql
select version from supabase_migrations.schema_migrations order by version;
```

Kết quả đúng: **đúng 8 dòng**, theo tên file trong `supabase/migrations/`:

| version | file |
|---|---|
| 20261127095607 | `20261127095607_wallet.sql` |
| 20261127095620 | `20261127095620_core_schema.sql` |
| 20261127095632 | `20261127095632_rls_grants.sql` |
| 20261128002659 | `20261128002659_auth_onboarding_hardening.sql` |
| 20261129141806 | `20261129141806_wallet_core_functions.sql` |
| 20261129153737 | `20261129153737_participant_core_rpc.sql` |
| 20261130030000 | `20261130030000_poster_core.sql` |
| 20261130060000 | `20261130060000_participant_read.sql` |

Thiếu dòng nào là production đang chạy thiếu migration đó → **lỗi chặn**, báo ngay.

**b) Quyền gọi hàm (contracts mục 10):**

```sql
select p.proname, pg_get_function_identity_arguments(p.oid) as args,
       has_function_privilege('anon', p.oid, 'execute') as anon,
       has_function_privilege('authenticated', p.oid, 'execute') as auth
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and (has_function_privilege('anon', p.oid, 'execute')
       or has_function_privilege('authenticated', p.oid, 'execute'))
order by 1;
```

Kết quả đúng: **đúng 14 dòng dưới đây, không hơn**. Cột `anon` chỉ được `true` ở **một** hàm duy nhất là
`fn_get_survey_by_slug` (hàm phục vụ trang chia sẻ `/s/[slug]` cho người chưa đăng nhập).

| proname | args | anon | auth |
|---|---|---|---|
| fn_accept_terms | boolean, boolean, boolean | false | true |
| fn_accept_turns | uuid[] | false | true |
| fn_close_survey | uuid, close_reason | false | true |
| fn_complete_onboarding | | false | true |
| fn_get_survey_by_slug | text | **true** | true |
| fn_list_surveys_for_me | | false | true |
| fn_my_surveys | | false | true |
| fn_my_turns | | false | true |
| fn_my_wallet | | false | true |
| fn_reconcile | uuid, text[] | false | true |
| fn_report_submitted | uuid | false | true |
| fn_save_survey_draft | uuid, jsonb | false | true |
| fn_start_turn | uuid, jsonb | false | true |
| fn_submit_survey | uuid | false | true |

Xuất hiện thêm bất kỳ hàm nào khác (nhất là `fn_review_survey`, `hold_to_fund`, `credit_purchase`,
`ledger_post`, `release_from_fund`, `fund_free_points`, `wallet_available`, `fn_refresh_survey_status`,
`fn_gen_turn_code`, hay hàm `tg_...`) là **lỗi chặn**: nghĩa là một hàm nội bộ bị hở ra cho client.
*nguồn các dòng grant: `20261128002659...:272-273`, `20261129153737...:513-516`, `20261130030000...:288, 537-541`, `20261130060000...:54-55`*

**c) Quyền trên bảng và view (contracts mục 10):**

```sql
select c.relname, c.relkind,
       has_table_privilege('anon', c.oid, 'select') as anon_select,
       has_table_privilege('authenticated', c.oid, 'select') as auth_select,
       has_any_column_privilege('authenticated', c.oid, 'insert') as auth_insert_cols,
       has_any_column_privilege('authenticated', c.oid, 'update') as auth_update_cols,
       has_table_privilege('authenticated', c.oid, 'delete') as auth_delete
from pg_class c join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public' and c.relkind in ('r', 'v')
order by 1;
```

Kết quả đúng: **đúng 13 dòng**, giá trị như bảng sau. `anon_select` chỉ `true` ở 2 bảng danh mục;
`auth_delete` phải `false` ở **mọi** dòng.

| relname | relkind | anon_select | auth_select | auth_insert_cols | auth_update_cols | auth_delete |
|---|---|---|---|---|---|---|
| audit_log | r | false | false | false | false | false |
| fund_allocations | r | false | true | false | false | false |
| major_groups | r | **true** | true | false | false | false |
| point_batches | r | false | true | false | false | false |
| point_transactions | r | false | true | false | false | false |
| profiles | r | false | true | false | **true** | false |
| schools | r | **true** | true | false | false | false |
| screening_results | r | false | true | false | false | false |
| surveys | r | false | true | **true** | **true** | false |
| turns | r | false | true | false | false | false |
| v_my_wallet | v | false | true | false | false | false |
| v_poster_turns | v | false | true | false | false | false |
| wallets | r | false | true | false | false | false |

Hai ô `true` ở `profiles.auth_update_cols` và `surveys.auth_insert_cols` / `auth_update_cols` là **đúng**:
người dùng được sửa 9 trường hồ sơ của mình và tạo/sửa bài Nháp của mình. Mọi ô `true` khác là **lỗi chặn**.
*nguồn: `supabase/migrations/20261127095632_rls_grants.sql:1-21, 77-78`, `20261128002659...:82`*

### 0.5 Hai nguồn thông báo lỗi (để bạn khỏi ghi nhầm)

App có 2 cách hiện lỗi, nên **cùng một mã lỗi có thể ra 2 câu khác nhau** tùy trang:

| Trang | Cách hiện | Ví dụ với FB010 |
|---|---|---|
| Onboarding (xác nhận tuổi, hồ sơ) | câu tiếng Việt soạn sẵn theo mã PT | "Bạn đã tham gia bài này." |
| Các trang còn lại (điền, đối soát, tạo bài) | cắt tiền tố mã rồi hiện phần tiếng Việt của câu lỗi từ database | "đã tham gia bài này" (chữ thường, không dấu chấm) |

*nguồn: `lib/errors.ts:5-26` (bản soạn sẵn) và `lib/cqcl.ts:11-21` (hàm `rpc` + `friendlyError`)*

---

## A. Kịch bản demo đầy đủ (chạy 21h, cũng là kịch bản Final Demo)

**Điều kiện trước:**
- Ví của A phải có **ít nhất 4 điểm "Dùng được"** (mở `/wallet` để xem), và phải đủ cho **cả tối nay lẫn Demo sáng mai** (tối nay tiêu khoảng 3 điểm, sáng mai giữ trước thêm 4). 10 điểm khởi đầu bị khóa nên không dùng để đăng bài được.
  Cách chắc nhất: nạp test 100 điểm bằng SQL Editor, đúng như Uyên đã làm cho tài khoản Uyên (`TEST-UYEN-30NOV`). **Đây là câu GHI thứ hai của runbook, chỉ chạy 1 lần**:

  ```sql
  select public.credit_purchase(
    (select id from auth.users where email = 'dia-chi-A@gmail.com'),
    'TEST-HAO-30NOV');
  ```

  Kết quả đúng: `{"duplicate": false, "batch_id": "...", "points": 100}`. Chạy lần 2 với cùng mã chỉ ra `"duplicate": true`, không cộng thêm. Mở lại `/wallet` thấy "Dùng được" tăng 100.
  *nguồn: `supabase/migrations/20261129141806_wallet_core_functions.sql:212-247`*
- A chưa có bài nào ở trạng thái "Chờ duyệt" / "Đang mở" / "Tạm dừng".
- Đã có 1 Google Form thật kèm câu **Mã CQCL** và link điền sẵn chứa chữ `CQCLCODE`.

Thông số dùng cho cả tối: **thời lượng 4 phút → 1 điểm mỗi lượt · số lượt cần 4 → giữ trước 4 điểm**.

| # | Ai làm | Mở trang | Bấm / nhập gì | Kết quả đúng trên màn hình |
|---|---|---|---|---|
| 1 | B (và C ở KT-02 #2) | `/login` | Bấm **"Đăng nhập bằng Google"**, chọn tài khoản | Nhảy sang Google rồi quay về. Tài khoản mới → vào `/onboarding`; tài khoản đã xong hồ sơ → vào `/surveys` *(`components/login-form.tsx:77`; điều hướng: `app/auth/callback/route.ts:40`)* |
| 2 | B | `/onboarding` | Thấy **"Bước 1 trên 2"**, tiêu đề **"Xác nhận trước khi bắt đầu"**. Chọn **"Tôi đã đủ 18 tuổi"**, tick cả 2 ô **"Tôi đồng ý Điều khoản sử dụng."** và **"Tôi đồng ý Thông báo xử lý dữ liệu cá nhân."**, bấm **"Tiếp tục"** | Nút "Tiếp tục" chỉ sáng khi đủ cả 3 lựa chọn. Bấm xong chuyển ngay sang **"Bước 2 trên 2" / "Hồ sơ của bạn"**, không phải tải lại trang *(`components/onboarding/consent-step.tsx:77-78, 88, 126-157, 190-193`)* |
| 3 | B | `/onboarding` | Chọn **"Trường học"**, **"Năm học"**, **"Nhóm ngành"** (3 ô bắt buộc), bấm **"Hoàn tất hồ sơ"** | Vào `/surveys`, thanh bên hiện đủ **"Khảo sát cho bạn" · "Đăng khảo sát" · "Bài của tôi" · "Lượt đã điền" · "Ví" · "Hồ sơ"** *(`components/onboarding/profile-step.tsx:157-231, 333`; menu: `components/app-nav.tsx:9-14`)* |
| 4 | A | `/poster/surveys/new` | Mở **"Hướng dẫn 30 giây: chuẩn bị Google Form"** đọc cho khán giả. Điền **"Link Google Form"**, **"Link điền sẵn (có chữ CQCLCODE)"**, **"Tiêu đề"** (bắt đầu bằng `[TEST]`), **"Mục tiêu ngắn"**. Chọn **"Thời lượng (phút)" = 4 phút**, **"Số lượt cần" = 4**, **"Hạn chót"** sau hôm nay. Mục **"Tiêu chí đối tượng"** để trống hết. Nhập 1 **"Câu sàng lọc"**: `Bạn đang đi làm thêm?`, **"Đáp án đạt:" = Có**. Tick ô 72 giờ. Bấm **"Gửi duyệt"** | Dòng xanh hiện **"Mỗi lượt 1 điểm · cần giữ trước 4 điểm khi bài được mở"**. Sau khi bấm: **"Đã gửi duyệt"** kèm câu "Nhóm vận hành sẽ mở thử link điền sẵn và duyệt bài. Khi bài được mở, 4 điểm được giữ trước trong quỹ bài." *(`components/poster/survey-form.tsx:163, 185-203, 211-230, 253-263, 316-317, 344, 145-147`)* |
| 5 | A | Supabase SQL Editor | Chạy **câu 1** rồi **câu 2** ở mục 0.3 với `p_approved_minutes = 4` | JSON trả `"result": "open"`, `"held": 4`, và `share_slug`. Mở `/poster/surveys` thấy nhãn **"Đang mở"**, dòng **"0/4 lượt được chấp nhận"**, **"Quỹ còn 4 điểm"** *(`app/(app)/poster/surveys/page.tsx:107-109`; nhãn: `lib/cqcl.ts:28`)* |
| 6 | A | `/poster/surveys` | Bấm **"Sao chép link"**, gửi link `/s/<share_slug>` cho B qua chat | Nút đổi thành **"Đã sao chép ✓"** trong 2 giây *(`components/poster/copy-link-button.tsx:104`)* |
| 7 | B | `/s/<share_slug>` | Đọc trang: tiêu đề bài, nhãn **"+1 điểm"**, các dòng **"Thời lượng" / "Đối tượng" / "Hạn chót" / "Có thể bị từ chối khi"** | Nếu B đang đăng xuất thì chỗ này là câu **"Đăng nhập để tham gia và nhận 1 điểm khi được chấp nhận."** + nút **"Tham gia"** dẫn về `/login?next=/s/<slug>` *(`app/s/[slug]/page.tsx:58-96`)* |
| 8 | B | `/s/<share_slug>` | Câu sàng lọc hiện 2 nút **"Có"** / **"Không"**. Bấm **"Có"**, rồi bấm **"Bắt đầu"** | Hiện **"Mã của bạn: XXXXXX"** (6 ký tự), dòng "Mã đã được điền sẵn trong form, bạn đừng xóa nhé. Chỗ của bạn được giữ tới …", và 2 nút **"Mở form"**, **"Tôi đã gửi form"**. **Ghi lại mã này.** *(`components/participant/start-turn-panel.tsx:159, 171, 114-133`)* |
| 9 | B | Google Form (tab mới) | Bấm **"Mở form"**. Kiểm tra câu **Mã CQCL** đã có sẵn 6 ký tự đúng bằng mã ở bước 8. Điền form và bấm **Gửi** trên Google Form | Mã trong form khớp mã trên web. Đây là chỗ demo quan trọng nhất: người điền không phải tự gõ mã |
| 10 | B | `/s/<share_slug>` | **CHỜ cho đủ ngưỡng cờ tốc độ rồi mới bấm "Tôi đã gửi form"** (xem khung bên dưới: bài 4 phút phải chờ **≥ 80 giây** kể từ lúc bấm "Bắt đầu") | Hiện **"Đã ghi nhận! 🎉"** và câu "Người đăng sẽ kiểm tra mã **XXXXXX** trong Sheet và chấp nhận trong 72 giờ. Khi được chấp nhận, bạn nhận 1 điểm.", **không có** dòng "Lưu ý: lượt có cờ …". Mở `/turns` thấy nhãn **"Chờ đối soát"** *(`components/participant/start-turn-panel.tsx:95-104`; nhãn: `lib/cqcl.ts:54`)* |
| 11 | A | `/poster/surveys` | Thấy dòng nhắc **"Có 1 lượt đang chờ bạn đối soát. Mở Google Sheet, copy cột Mã CQCL rồi bấm Đối soát mã. Hạn 72 giờ."** Bấm **"Đối soát mã (1 chờ)"** | Vào trang **"Đối soát"**, dòng phụ ghi `tiêu đề · Đang mở · Được chấp nhận 0/4 · Chờ đối soát 1` *(`app/(app)/poster/surveys/page.tsx:34, 134`; `app/(app)/poster/surveys/[id]/reconcile/page.tsx:35`)* |
| 12 | A | trang Đối soát | Mở Sheet câu trả lời, copy cả cột **Mã CQCL**, dán vào ô dưới chữ **"Dán cột Mã CQCL từ Sheet câu trả lời"**, bấm **"Đối soát"** | Dòng tổng kết **"Khớp 1 · Có cờ 0 · Ghi nhận bổ sung 0 · Chưa thấy mã 0"**, nhóm **"Khớp (1)"** hiện mã của B kèm "1 điểm" và ô tick đã chọn sẵn *(`components/poster/reconcile-panel.tsx:76, 93, 113-114, 136`)* |
| 13 | A | trang Đối soát | Bấm **"Chấp nhận tất cả mã khớp (1)"** | Hiện **"Đã chấp nhận 1 lượt"**. Mở `/poster/surveys` thấy **"1/4 lượt được chấp nhận"**, **"Quỹ còn 3 điểm"** *(`components/poster/reconcile-panel.tsx:100, 123`)* |
| 14 | B | `/wallet` | **Trước bước 8**, B mở `/wallet` ghi lại số "Dùng được" (gọi là *Y*). Sau bước 13 mở lại `/wallet` | B là tài khoản Uyên, **đã có sẵn điểm** (Uyên từng nạp 100 điểm test), nên **không so với số cố định**. Đúng là: **"Dùng được" = Y + 1**; mục **"Lịch sử giao dịch"** có thêm **"Được chấp nhận lượt điền" +1**. **Chỉ khi** đây là lượt đầu tiên của B được chấp nhận thì "Dùng được" = Y + 11 và có thêm dòng **"Mở khóa điểm khởi đầu" 0**. Muốn thấy đúng khoảnh khắc mở khóa 10 điểm thì xem KT-02 #2 (tài khoản C) và Demo sáng mai (tài khoản F) *(`app/(app)/wallet/page.tsx:55-57, 61, 83, 17-18, 25-27`)* |
| 15 | B | `/turns` | Xem lại lượt vừa điền | Nhãn đổi thành **"Được chấp nhận"**, dòng nhắc **"Đã được chấp nhận, +1 điểm vào ví."** *(`app/(app)/turns/page.tsx:44`; nhãn: `lib/cqcl.ts:55`)* |

> ### ⏱ Ngưỡng cờ tốc độ — đọc trước khi bấm "Tôi đã gửi form"
> Database gắn cờ `điền nhanh bất thường` khi **số giây từ lúc bấm "Bắt đầu" đến lúc bấm "Tôi đã gửi form"**
> nhân 3 vẫn **nhỏ hơn** `thời lượng chốt × 60`. Nói gọn: bị gắn cờ nếu bấm sớm hơn `thời lượng × 20` giây.
>
> | Thời lượng chốt | Bị gắn cờ nếu bấm trước | Muốn **không** có cờ thì chờ ít nhất |
> |---|---|---|
> | 4 phút | 80 giây | **80 giây (1 phút 20)** |
> | 6 phút | 120 giây | **120 giây (2 phút)** |
>
> Mốc tính từ lúc bấm **"Bắt đầu"**, không phải lúc mở trang. Lượt có cờ sẽ rơi vào nhóm
> **"Khớp nhưng có cờ"** và **không nằm trong nút "Chấp nhận tất cả mã khớp"** — phải tick tay rồi bấm
> **"Chấp nhận các lượt đã chọn"**. Demo muốn mượt thì ở bước 10 **nhớ chờ đủ 80 giây**.
> *nguồn: `supabase/migrations/20261129153737_participant_core_rpc.sql:201-203`; nhãn cờ: `lib/cqcl.ts:70`; nút: `components/poster/reconcile-panel.tsx:119-131, 139`*

**Câu SQL kiểm tra sau mục A (chỉ đọc):**

```sql
-- Lượt của các bài [TEST]: trạng thái, cờ, số giây, nguồn báo gửi
select t.code, t.status, t.points, t.flag_speed, t.elapsed_seconds, t.submit_source,
       t.submitted_at, t.matched_at, t.decided_by, u.email as nguoi_dien
from public.turns t
join public.surveys s on s.id = t.survey_id
join auth.users u on u.id = t.filler_id
where s.title like '[TEST]%'
order by t.created_at desc;

-- Quỹ bài: tổng còn trong quỹ và phần còn trống (chưa bị lượt nào khóa)
select s.title, s.status, s.close_reason,
       (select coalesce(sum(fa.points_remaining), 0) from public.fund_allocations fa
         where fa.survey_id = s.id) as quy_tong,
       public.fund_free_points(s.id) as quy_con_trong
from public.surveys s
where s.title like '[TEST]%'
order by s.created_at desc;
```

---

## B. Tình huống kiểm thử

Mẫu ghi kết quả: mỗi tình huống có ô **[ ] Đạt / [ ] Lỗi** ở cuối, lỗi thì ghi vào bảng mục D.

### KT-02 · Uyên chạy (người điền)

#### KT-02 #1 · Chưa đủ 18 tuổi thì tài khoản bị xoá

- **Mục tiêu**: chọn "chưa đủ 18 tuổi" là dừng hẳn, không lưu gì.
- **Điều kiện trước**: dùng **tài khoản E** (Gmail riêng, **sẽ bị xoá thật**), đã thêm vào Test users. Không dùng A, B, C, D cho tình huống này.
- **Các bước**:
  1. Mở `/login`, bấm **"Đăng nhập bằng Google"**, chọn E → vào `/onboarding` **"Bước 1 trên 2"**.
  2. Chọn **"Tôi chưa đủ 18 tuổi"**.
  3. Hiện khung cảnh báo: *"Nền tảng chỉ dành cho người từ 18 tuổi. Nếu bạn tiếp tục, tài khoản vừa tạo sẽ bị xoá, bạn được đăng xuất và hồ sơ không được lưu lại."* Bấm **"Xoá tài khoản và thoát"**.
- **Kết quả đúng (giao diện)**: nhảy sang `/auth/under-18`, tiêu đề **"Chưa đủ tuổi tham gia"**, câu *"Nền tảng chỉ dành cho người từ 18 tuổi. Tài khoản vừa tạo đã được xoá và hồ sơ của bạn không được lưu lại."*, nút **"Về trang đăng nhập"**. Bấm nút đó phải ra `/login` ở trạng thái **đã đăng xuất** (không tự vào được `/surveys`).
  *nguồn: `components/onboarding/consent-step.tsx:89, 166-175`; `app/auth/under-18/page.tsx:9-18`*
- **Kết quả đúng (database)**: cả 2 câu dưới trả **0 dòng**.

```sql
select id, email from auth.users where email = 'dia-chi-E@gmail.com';
select id, email from public.profiles where email = 'dia-chi-E@gmail.com';
```

- **Lưu ý**: nếu nút báo lỗi "Có lỗi xảy ra, mời bạn thử lại." hoặc một câu mời nhắn nhóm vận hành, nghĩa là database không tự xoá được tài khoản và biến môi trường `SUPABASE_SECRET_KEY` chưa được đặt trên Vercel. Ghi là **cần sửa**, không phải lỗi logic.
- **[ ] Đạt / [ ] Lỗi** — ghi chú: ............

#### KT-02 #2 · Lượt đầu tiên được chấp nhận thì mở khóa 10 điểm khởi đầu

- **Mục tiêu**: đúng cơ chế M2-02 + M6-03: 10 điểm khởi đầu bị khóa từ lúc xong hồ sơ, chỉ mở khi lượt điền đầu tiên được chấp nhận, và hạn 30 ngày tính từ lúc mở.
- **Điều kiện trước**: **tài khoản C** chưa từng đăng nhập; bài `[TEST]` của A đang mở và còn lượt.
- **Các bước**:
  1. C đăng nhập lần đầu, đi hết onboarding (giống bước 2–3 mục A).
  2. **Trước khi điền**, C mở `/wallet` và chụp màn hình: phải thấy **"Dùng được" = 0**, **"Điểm khởi đầu đang khóa" = 10**, ô này có dòng nhỏ **"Mở khóa khi lượt điền đầu tiên được chấp nhận"**, và trong **"Các lô điểm"** là **"Điểm khởi đầu · đang khóa"** 10 điểm kèm chữ **"chưa có hạn"**. Lịch sử giao dịch có **"Nhận điểm khởi đầu (đang khóa)" +10**.
  3. C mở `/s/<share_slug>`, bấm **"Có"** → **"Bắt đầu"** → **"Mở form"**, điền và gửi form, rồi **bấm "Tôi đã gửi form" ngay** (cố ý để có cờ tốc độ, dùng luôn cho KT-03 #6).
  4. Chờ A chấp nhận lượt ở KT-03 #6.
  5. C mở lại `/wallet`.
- **Kết quả đúng (giao diện)**: **"Dùng được" = 11**, **"Điểm khởi đầu đang khóa" = 0**; lô **"Điểm khởi đầu"** còn 10 điểm, không còn chữ "đang khóa", và có **"hết hạn ‹ngày/giờ khoảng 30 ngày sau›"**; thêm lô **"Điểm kiếm được"** 1 điểm (hạn khoảng 24 tháng). Lịch sử có thêm **"Mở khóa điểm khởi đầu" 0** và **"Được chấp nhận lượt điền" +1**.
  *nguồn: `app/(app)/wallet/page.tsx:55-57, 67-72, 25-27`; logic mở khóa: `supabase/migrations/20261129153737_participant_core_rpc.sql:466-478`*
- **Kết quả đúng (database)**:

```sql
select b.source, b.amount_original, b.remaining, b.is_locked, b.expires_at
from public.point_batches b join auth.users u on u.id = b.user_id
where u.email = 'dia-chi-C@gmail.com'
order by b.created_at;
-- starter: remaining 10, is_locked = false, expires_at ≈ now() + 30 ngày
-- earned : remaining 1,  is_locked = false, expires_at ≈ now() + 24 tháng

select t.type, t.amount, t.reference_code, t.created_at
from public.point_transactions t join auth.users u on u.id = t.user_id
where u.email = 'dia-chi-C@gmail.com'
order by t.created_at;
-- đúng 3 dòng: starter_grant +10, earn +1, starter_unlock 0 (chỉ 1 dòng starter_unlock)
```

- **[ ] Đạt / [ ] Lỗi** — ghi chú: ............

#### KT-02 #3 · Không điền được bài của chính mình và bài đã điền rồi

- **Mục tiêu**: hai lớp chặn đều hoạt động.
- **Điều kiện trước**: B đã có 1 lượt được chấp nhận ở bài `[TEST]` (sau mục A). A có bài đang mở.

**3a. Bài của chính mình** — A tự mở `/s/<share_slug>` của bài mình:

- **Kết quả đúng**: **không có nút "Bắt đầu" nào cả**. Chỗ đó là câu **"Đây là bài của bạn. Gửi link trang này cho bạn bè để nhận thêm lượt điền."**
  *nguồn: `app/s/[slug]/page.tsx:83-84`*
- Lớp chặn ở database (`FB008`, câu `không điền bài của chính mình`) nằm sau lớp này; giao diện đã chặn trước nên bạn **không gặp** câu đó khi bấm trên web. Không có nút ≠ lỗi.
  *nguồn: `supabase/migrations/20261129153737_participant_core_rpc.sql:56`; câu dự phòng trong panel: `components/participant/start-turn-panel.tsx:33`*

**3b. Bài đã điền rồi** — B mở lại `/s/<share_slug>` của bài B vừa được chấp nhận:

- **Kết quả đúng**: bài **đã biến mất khỏi `/surveys`** (danh sách bỏ bài mình đã có lượt). Nhưng mở **link trực tiếp** thì vẫn thấy câu sàng lọc và nút **"Bắt đầu"**; bấm vào thì hiện hộp đỏ với câu **`đã tham gia bài này`**.
  *nguồn: lọc danh sách `supabase/migrations/20261130030000_poster_core.sql:387`; chặn `FB010` ở `20261129153737...:88`; hộp đỏ `components/participant/start-turn-panel.tsx:71`*
- **Database**:

```sql
select count(*) as so_luot
from public.turns t join public.surveys s on s.id = t.survey_id
join auth.users u on u.id = t.filler_id
where s.title like '[TEST]%' and u.email = 'dia-chi-B@gmail.com';
-- phải là 1, không được thành 2
```

- **[ ] Đạt / [ ] Lỗi** — ghi chú: ............

#### KT-02 #14 · Trượt câu sàng lọc

- **Mục tiêu**: trả lời sai câu sàng lọc thì được cảm ơn tử tế, không tạo lượt, và bài không hiện lại nữa.
- **Điều kiện trước**: cần **một bài mà B chưa điền**. Vì mỗi người chỉ điền 1 lượt/bài, hãy chạy tình huống này **sau KT-03 #12** (sau khi bài thứ nhất đã đóng, A được phép tạo bài mới): A tạo bài `[TEST] sang loc` **4 phút · 1 lượt cần · 1 điểm**, có 1 câu sàng lọc `Bạn đang đi làm thêm?` với **"Đáp án đạt:" = Có**, rồi duyệt bằng SQL như mục 0.3.
  *(Nếu bạn có thêm 1 Gmail test nữa thì dùng tài khoản đó trên bài cũ cũng được, khỏi tạo bài mới.)*
- **Các bước**: B mở `/s/<slug bài mới>` → bấm **"Không"** → bấm **"Bắt đầu"**.
- **Kết quả đúng (giao diện)**: màn hình đổi thành **"Cảm ơn bạn!"** + câu *"Bài này đang tìm người có điều kiện khác. Bạn xem thử các bài khác nhé."* + link **"Xem bài phù hợp với bạn"**. Mở `/surveys`: **bài đó không còn trong danh sách**. Mở `/turns`: **không có lượt mới** nào của bài đó.
  *nguồn: `components/participant/start-turn-panel.tsx:76-79`; lọc danh sách: `supabase/migrations/20261130030000_poster_core.sql:388-389`*
- **Kết quả đúng (database)**:

```sql
select r.passed, r.answers, r.created_at
from public.screening_results r join auth.users u on u.id = r.user_id
where u.email = 'dia-chi-B@gmail.com'
order by r.created_at desc limit 3;
-- dòng mới nhất: passed = false

select count(*) as so_luot
from public.turns t join public.surveys s on s.id = t.survey_id
join auth.users u on u.id = t.filler_id
where s.title = '[TEST] sang loc' and u.email = 'dia-chi-B@gmail.com';
-- phải là 0
```

- **Bấm "Bắt đầu" lần nữa** (tải lại trang rồi bấm): phải hiện hộp đỏ **`chưa phù hợp với tiêu chí của bài`** (`FB011`), không được cho vào.
  *nguồn: `supabase/migrations/20261129153737_participant_core_rpc.sql:107`*
- **Bước cuối, BẮT BUỘC**: A mở `/poster/surveys`, ở bài `[TEST] sang loc` bấm **"Đóng bài sớm"** → **"Đóng"**. Bài này không có lượt nào được chấp nhận nên sẽ **còn Đang mở** nếu không đóng tay. Mà mỗi người chỉ được có 1 bài đang mở, nên **sáng mai A sẽ không gửi duyệt được bài Demo**. Kết quả đúng: nhãn **"Đã đóng"**, ví A nhận lại 1 điểm (dòng **"Hoàn điểm thừa từ bài" +1**).
- **[ ] Đạt / [ ] Lỗi** — ghi chú: ............

### KT-03 · Hạo chạy (người đăng)

#### KT-03 #4 · Thiếu điểm khi gửi duyệt

- **Mục tiêu**: không đủ điểm thì không gửi được, bản nháp còn nguyên, và app chỉ đường rõ ràng.
- **Điều kiện trước**: **tài khoản D** vừa xong onboarding, ví chỉ có **10 điểm khởi đầu đang khóa** → **"Dùng được" = 0**. **Chạy tình huống này trước KT-03 #6**, vì ở #6 lượt của D được chấp nhận và D sẽ có điểm thật.
- **Các bước**: D mở `/poster/surveys/new`, điền đủ như bước 4 mục A nhưng chọn **"Thời lượng (phút)" = 6 phút** và **"Số lượt cần" = 10** (cần 2 × 10 = 20 điểm), bấm **"Gửi duyệt"**.
- **Kết quả đúng (giao diện)**: hộp đỏ **"Chưa đủ điểm để gửi duyệt. Bài vẫn được giữ ở Nháp."**, bên dưới là khung **"Cần 20 điểm, bạn đang có 0 điểm, thiếu 20 điểm."** với đúng **2 lựa chọn**:
  - nút xanh **"Điền bài khác để kiếm điểm"** (dẫn sang `/surveys`),
  - nút xám **"Mua Gói Tăng tốc (sắp có)"** — **mờ và bấm không được**, đúng thiết kế.

  Mở `/poster/surveys`: bài hiện nhãn **"Nháp"** kèm dòng nhắc **"Bài còn ở Nháp. Bấm Sửa và gửi duyệt khi đã điền đủ thông tin."**
  *nguồn: `components/poster/survey-form.tsx:131, 326-335`; nhãn và nhắc: `lib/cqcl.ts:24`, `app/(app)/poster/surveys/page.tsx:24`*
- **Kết quả đúng (database)**:

```sql
select s.title, s.status, s.declared_minutes, s.turns_needed, s.submitted_at
from public.surveys s join auth.users u on u.id = s.poster_id
where u.email = 'dia-chi-D@gmail.com'
order by s.created_at desc limit 3;
-- status = 'draft', submitted_at = null

select w.user_id, public.wallet_available(w.user_id) as dung_duoc
from public.wallets w join auth.users u on u.id = w.user_id
where u.email = 'dia-chi-D@gmail.com';
-- dung_duoc = 0
```

- **[ ] Đạt / [ ] Lỗi** — ghi chú: ............

#### KT-03 #5 · Không đặt được thời lượng 9 phút

- **Mục tiêu**: thời lượng bị khóa trong khoảng 3–8 phút ngay trên giao diện.
- **Các bước**: mở `/poster/surveys/new`, bấm vào ô **"Thời lượng (phút)"**.
- **Kết quả đúng**: đó là **danh sách chọn (dropdown)**, **không phải ô nhập số**, và chỉ có đúng **6 lựa chọn: "3 phút", "4 phút", "5 phút", "6 phút", "7 phút", "8 phút"**. Không có 9 phút, cũng không gõ tay được số nào khác. Đây là cách form chặn: không cho nhập chứ không phải báo lỗi sau khi nhập.
  *nguồn: `components/poster/survey-form.tsx:211-218`*
- **Lớp chặn sau cùng ở database**: nếu ai đó lách qua API, cột `declared_minutes` có ràng buộc `between 3 and 8`, và hàm duyệt chỉ nhận `p_approved_minutes` từ 3 đến 8 (`thời lượng chốt phải từ 3 đến 8 phút`).
  *nguồn: `supabase/migrations/20261127095620_core_schema.sql:62`, `20261130030000_poster_core.sql:207`*
- **[ ] Đạt / [ ] Lỗi** — ghi chú: ............

#### KT-03 #6 · Dán bộ mã hỗn hợp vào trang Đối soát

- **Mục tiêu**: mỗi kiểu dòng dán vào rơi vào đúng nhóm. Bộ mã dựng theo tình huống R9 của `supabase/manual-tests/participant_core_test.sql:136-159`.
- **Điều kiện trước**: bài `[TEST]` của A **đang mở**, và đã dựng xong các lượt sau (mỗi tài khoản 1 lượt):

| Tài khoản | Làm gì | Sẽ rơi vào nhóm |
|---|---|---|
| **B** | đã điền và **đã được chấp nhận** ở mục A | "Đã xử lý trước đó" |
| **C** | bấm **"Bắt đầu"**, gửi form, bấm **"Tôi đã gửi form" ngay** (dưới 80 giây) | "Khớp nhưng có cờ" |
| **D** | bấm **"Bắt đầu"**, điền form, **KHÔNG bấm "Tôi đã gửi form"** | "Ghi nhận bổ sung" |

> Muốn có thêm nhóm **"Khớp"** (khớp, không cờ) trong cùng một lần dán thì cần 1 tài khoản thứ tư:
> bấm "Bắt đầu", chờ **≥ 80 giây** rồi mới bấm "Tôi đã gửi form". Không có tài khoản thứ tư cũng được —
> nhóm "Khớp" đã được kiểm ở bước 12 mục A rồi, ghi chú lại là bỏ qua.

- **Các bước**: A mở `/poster/surveys/<id>/reconcile`, dán **đúng** các dòng sau vào ô **"Dán cột Mã CQCL từ Sheet câu trả lời"** (thay `MÃ_x` bằng mã thật, mỗi mã 1 dòng), rồi bấm **"Đối soát"**:

```
MÃ_B
  mã_c          ← chính mã của C, viết chữ thường và có khoảng trắng 2 đầu
MÃ_C
MÃ_D
                ← 1 dòng trống
ZZZZZZ          ← mã không tồn tại
```

- **Kết quả đúng trên giao diện**:

| Nhóm trên màn hình | Phải có | Giải thích |
|---|---|---|
| dòng tổng kết | **"Khớp 0 · Có cờ 1 · Ghi nhận bổ sung 1 · Chưa thấy mã 0"** | đếm theo 4 nhóm chính |
| **"Khớp nhưng có cờ (1)"** | mã của C, kèm thẻ vàng **"điền nhanh bất thường"**, kèm hint *"Xem kỹ câu trả lời trong Sheet trước khi chấp nhận. Không nằm trong nút chấp nhận tất cả."* | chữ thường + khoảng trắng vẫn khớp, nên C chỉ xuất hiện **1 lần** ở đây |
| **"Ghi nhận bổ sung (1)"** | mã của D, hint *"Người điền quên bấm Tôi đã gửi form, mã có trong Sheet nên được ghi nhận lúc bạn dán."* | lượt của D được ghi nhận ngay lúc bạn dán |
| **"Đã xử lý trước đó (1)"** | `MÃ_B · Được chấp nhận` | lượt đã chấp nhận không bị tính lại |
| **"Mã lặp nhiều dòng: xóa dòng thừa trong Sheet (1)"** | `MÃ_C · 2 dòng` | nhắc bạn dọn Sheet, không ảnh hưởng điểm |
| dòng cuối | **"Bỏ qua 1 ô trống hoặc mã không thuộc bài này."** | **đúng là 1, không phải 2** |

> **Vì sao "Bỏ qua 1" chứ không phải 2**: dòng trống bị trình duyệt loại trước khi gửi xuống database
> (hàm tách mã bỏ hết ô rỗng), nên chỉ còn `ZZZZZZ` được tính là bỏ qua. Nếu bạn thấy số 2, không sao,
> nhưng hãy ghi chú lại.
> *nguồn: `components/poster/reconcile-panel.tsx:22-24` (tách mã), `:171-172` (dòng bỏ qua); phía database: `supabase/migrations/20261129153737_participant_core_rpc.sql:273-274`*

- **Bấm tiếp**: tick **chỉ mã của C** rồi bấm **"Chấp nhận các lượt đã chọn (1)"**. **Để nguyên lượt của D, chưa chấp nhận** — lượt này dùng cho KT-03 #12.
  - Kết quả đúng: **"Đã chấp nhận 1 lượt"**; `/poster/surveys` hiện **"2/4 lượt được chấp nhận"**, **"Quỹ còn 2 điểm"**.
  - Lưu ý nút **"Chấp nhận tất cả mã khớp (…)"**: lượt có cờ **không** nằm trong nút này, nên số trong ngoặc sẽ là 1 (chỉ lượt của D, nhóm Ghi nhận bổ sung). Đừng bấm nút đó ở bước này.
- **Dán lại y nguyên bộ mã lần thứ hai** (kiểm tra chống trùng): mã của C chuyển sang nhóm **"Đã xử lý trước đó"**, không có điểm nào được cộng thêm. Nếu bạn bấm chấp nhận lại lượt cũ, hiện dòng **"Bỏ qua 1 lượt: đã xử lý trước đó"**.
  *nguồn: `components/poster/reconcile-panel.tsx:100-105`; nhãn: `lib/cqcl.ts:66`*
- **Kết quả đúng (database)**:

```sql
select t.code, t.status, t.flag_speed, t.submit_source, t.matched_at, t.decided_by, u.email
from public.turns t
join public.surveys s on s.id = t.survey_id
join auth.users u on u.id = t.filler_id
where s.title like '[TEST]%'
order by t.created_at;
-- lượt C: flag_speed = true,  submit_source = 'filler',    status = 'accepted', decided_by = 'poster'
-- lượt D: flag_speed = false, submit_source = 'reconcile', status = 'pending_review'
-- lượt B: status = 'accepted'

-- Không ai bị cộng điểm 2 lần
select u.email, t.type, count(*) as so_dong, sum(t.amount) as tong
from public.point_transactions t join auth.users u on u.id = t.user_id
where t.type in ('earn', 'starter_unlock')
group by u.email, t.type order by u.email;
-- mỗi email tối đa 1 dòng starter_unlock; số dòng earn = số lượt được chấp nhận
```

- **[ ] Đạt / [ ] Lỗi** — ghi chú: ............

#### KT-03 #12 · Đóng bài sớm khi quỹ còn điểm và còn lượt chờ

- **Mục tiêu**: đóng sớm thì điểm trống về ví người đăng, còn lượt đang chờ vẫn xử lý được sau khi đóng.
- **Điều kiện trước** (đúng trạng thái cuối của KT-03 #6): bài `[TEST]` 4 phút · 4 lượt cần · đã giữ trước 4 điểm; **2 lượt đã chấp nhận** (B, C) → quỹ còn 2 điểm; **1 lượt của D đang "Chờ đối soát"** → đang khóa 1 điểm. Vậy **quỹ còn trống = 1 điểm**.
- **Các bước**:
  1. A mở `/wallet`, ghi lại số **"Dùng được"** (gọi là *X*) và **"Đang giữ trong bài đăng"** (phải là 2).
  2. A mở `/poster/surveys`, bấm **"Đóng bài sớm"** → hiện câu **"Đóng bài? Điểm còn trống sẽ về ví."** → bấm **"Đóng"**.
- **Kết quả đúng (giao diện)**:
  - Bài đổi nhãn thành **"Đã đóng"** kèm dòng **"Đã đóng vì bạn đóng sớm"**, và dòng nhắc **"Bài đã đóng nhưng còn 1 lượt chờ đối soát. Bấm Đối soát mã để xử lý nốt."**
  - `/wallet` của A: **"Dùng được" = X + 1**, **"Đang giữ trong bài đăng" = 1** (1 điểm còn lại vẫn khóa cho lượt của D). Lịch sử giao dịch có dòng **"Hoàn điểm thừa từ bài" +1**.
  - Nút **"Đóng bài sớm"** và **"Sao chép link"** biến mất; nút **"Đối soát mã"** vẫn còn.
  *nguồn: `components/poster/close-survey-button.tsx:31-39`; `app/(app)/poster/surveys/page.tsx:40, 99-100, 129-149`; nhãn: `lib/cqcl.ts:30, 41`; ví: `app/(app)/wallet/page.tsx:29, 56`*
  3. A bấm **"Đối soát mã"**, dán lại mã của D, bấm **"Đối soát"** → lượt của D vẫn ở nhóm **"Ghi nhận bổ sung"** hoặc **"Khớp"** → bấm chấp nhận.
- **Kết quả đúng sau bước 3**: **"Đã chấp nhận 1 lượt"**; `/poster/surveys` hiện **"3/4 lượt được chấp nhận"**, **"Quỹ còn 0 điểm"**; ví của D có **"Dùng được" = 11** (1 điểm kiếm được + 10 điểm khởi đầu vừa mở khóa). Đây cũng là bằng chứng cho lời khuyên ở KT-03 #4: đi điền bài là có điểm để đăng bài.
- **Kết quả đúng (database)**:

```sql
select s.title, s.status, s.close_reason, s.closed_at,
       (select coalesce(sum(fa.points_remaining), 0) from public.fund_allocations fa
         where fa.survey_id = s.id) as quy_tong,
       public.fund_free_points(s.id) as quy_con_trong
from public.surveys s where s.title like '[TEST]%' order by s.created_at desc;
-- status = 'closed', close_reason = 'owner_closed'
-- ngay sau khi đóng: quy_tong = 1, quy_con_trong = 0
-- sau khi chấp nhận lượt của D: quy_tong = 0

select t.type, t.amount, t.reference_code, t.created_at
from public.point_transactions t join auth.users u on u.id = t.user_id
where u.email = 'dia-chi-A@gmail.com'
order by t.created_at desc limit 5;
-- phải có 1 dòng 'release' với amount = +1 (reference_code dạng survey:<id>:release:1)
```

- **[ ] Đạt / [ ] Lỗi** — ghi chú: ............

---

## C. Ngoài phạm vi demo — thấy thì **đừng ghi là lỗi**

| Thứ bạn sẽ thấy thiếu | Mã | Vì sao chưa có |
|---|---|---|
| **Không có nút "Từ chối lượt"** ở trang Đối soát. Người đăng chỉ chấp nhận được, chưa từ chối được. | M5-04 | `fn_reject_turn` cố ý làm **sau** Final Demo, đúng như `docs/contracts.md` đã ghi. Trang Lượt đã điền có sẵn chỗ hiện lý do từ chối nhưng chưa dùng tới. |
| Không có chỗ **khiếu nại** khi lượt bị từ chối | M10 | làm sau; cột `turns.dispute_until` đã có sẵn trong database nhưng chưa có giao diện. |
| **Lượt hết giờ giữ chỗ không tự đổi trạng thái.** Lượt quá 60 phút chỉ hiện "Hết giờ giữ chỗ" lúc bạn mở trang xem, chứ không có tiến trình nền nào đổi nó. Tương tự: không có tự chấp nhận sau 72 giờ, không có email nhắc 48 giờ. | M9 | tác vụ chạy mỗi giờ (`fn_run_deadlines`) chưa làm. Hiện tại tính "hết giờ" ngay lúc đọc. |
| Không có **hàng chờ của nhóm quản trị**, không có trang duyệt bài trên web (phải duyệt bằng SQL như mục 0.3) | M12 | chưa làm; vì vậy `fn_review_survey` chưa được cấp cho người dùng đăng nhập. |
| Nút **"Mua Gói Tăng tốc (sắp có)"** mờ, bấm không được | M8 | chưa làm. Đúng thiết kế, không phải nút hỏng. |
| Không có **đăng nhập bằng OTP / email** — chỉ có nút Google | M1-05 | chưa làm. Các trang email/mật khẩu của template còn trong code nhưng không còn link nào trỏ tới. |

Thêm 3 điều không phải lỗi:
- Mở một link `/s/<slug>` **sai hoặc đã đóng** thì thấy trang **"Không tìm thấy bài"** / "Link có thể đã hỏng hoặc bài đã đóng." Đây là đúng.
- Trang nào cũng nháy chữ **"Đang tải..."** một nhịp trước khi hiện nội dung. Đó là cách Next.js dựng trang, không phải lỗi mạng.
- Link `/s/<slug sai>` hiện đúng trang "Không tìm thấy bài" nhưng **mã HTTP là 200 thay vì 404** (do cacheComponents gửi vỏ trang trước). Người dùng không thấy khác biệt; chỉ ảnh hưởng SEO và công cụ theo dõi. Đã ghi nhận, sửa sau Demo (KT-09), mức "để sau".

---

## D. Ghi lỗi

Mỗi lỗi một dòng. **Mức "chặn"** = demo mai không chạy được, phải sửa trước 20h.
**"cần sửa"** = demo vẫn chạy nhưng sai nghiệp vụ. **"để sau"** = cosmetic, ghi lại thôi.

| Mã tình huống | Mô tả ngắn (thấy gì, chờ gì) | Mức | Người nhận | Ảnh chụp |
|---|---|---|---|---|
| | | chặn / cần sửa / để sau | Hạo / Uyên | link hoặc tên file |
| | | | | |
| | | | | |
| | | | | |
| | | | | |

**Cách chụp cho nhanh gọn**: ảnh phải thấy **đường dẫn trên thanh địa chỉ** và **câu thông báo**. Nếu là lỗi điểm, chụp kèm kết quả câu SQL tương ứng.

---

## E. Checklist sáng 01/12, làm trước khi vào Demo

Làm đủ 6 dòng, dòng nào chưa đạt thì xử lý trước giờ Demo.

| # | Kiểm tra | Cách kiểm | Kết quả đúng |
|---|---|---|---|
| 1 | A không còn bài nào đang chiếm chỗ | A mở `/poster/surveys` | Mọi bài `[TEST]` đều **"Đã đóng"**. Không có bài nào **"Chờ duyệt"**, **"Đang mở"** hoặc **"Tạm dừng"**. Còn thì bấm **"Đóng bài sớm"** |
| 2 | Ví A đủ điểm đăng bài Demo | A mở `/wallet` | **"Dùng được" ≥ 4** (bài Demo 4 phút × 4 lượt). Thiếu thì chạy lại câu nạp điểm ở mục A với **mã khác**, ví dụ `TEST-HAO-01DEC` |
| 3 | Tài khoản F còn mới tinh | F **chưa từng** đăng nhập CQCL | Lúc Demo, F đăng nhập sẽ vào `/onboarding` "Bước 1 trên 2". Sau khi được chấp nhận, `/wallet` của F hiện **"Dùng được" = 11**, có dòng **"Mở khóa điểm khởi đầu"** — đây là khoảnh khắc nên chỉ cho khán giả |
| 4 | F đăng nhập được | F đã có trong Test users (mục 0.1) | Google không chặn ở bước chọn tài khoản |
| 5 | Google Form Demo sẵn sàng | Mở Form và link điền sẵn | Có câu **Mã CQCL** (trả lời ngắn, không bắt buộc), link điền sẵn chứa chữ `CQCLCODE`, Sheet câu trả lời đã liên kết |
| 6 | Production đang chạy bản mới nhất | Vercel › Deployments | Bản **Production** trên cùng có trạng thái **Ready** và trỏ đúng commit mới nhất của `main` |

**Nhớ khi Demo**: ở bước 10 mục A, F phải **chờ ít nhất 80 giây** kể từ lúc bấm "Bắt đầu" rồi mới bấm "Tôi đã gửi form", để lượt rơi vào nhóm "Khớp" và nút **"Chấp nhận tất cả mã khớp"** chạy mượt. Thời gian chờ đó dùng để thuyết trình phần cơ chế Mã CQCL.
