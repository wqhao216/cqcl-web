# Đối chiếu văn bản pháp lý với code (Batch FG, 06/12/2026)

Văn bản: `app/legal/terms/page.tsx` (Điều khoản sử dụng, ĐK) và `app/legal/data-notice/page.tsx` (Thông báo xử lý dữ liệu, TB), đúng nguyên văn nhóm đã chốt. **Không sửa chữ nào** ở các câu lệch: nhóm quyết định sửa văn bản hay sửa code.

Cách đọc cột kết quả:
- **khớp**: code làm đúng như câu.
- **lệch**: code làm khác câu (ghi rõ khác ở đâu). "lệch nhỏ" là khác về chữ hoặc chi tiết, không đổi quyền lợi người dùng.
- **không tìm thấy**: câu mô tả việc mà code không có (thường là quy trình người làm, không cần code), hoặc chưa có công cụ.

Đường dẫn migration viết tắt: `M/` = `supabase/migrations/`.

## 1. Tóm tắt các câu lệch hoặc không tìm thấy

| # | Trang, mục | Câu (rút gọn) | Kết quả | Vì sao |
|---|---|---|---|---|
| 1 | ĐK 3 | 10 xu khởi đầu nhận "khi tạo tài khoản" | lệch nhỏ | Cấp khi bấm **Hoàn tất hồ sơ** (`fn_complete_onboarding`), không phải lúc tạo tài khoản Google. Người bỏ dở ở bước hồ sơ chưa có xu. |
| 2 | ĐK 4 | Giới hạn 1 form ở trạng thái "chờ tài trợ" | lệch nhỏ | Không có trạng thái "chờ tài trợ" trong code (`M/20261127095620_core_schema.sql:1`). Giới hạn tính chờ duyệt, đang mở, tạm dừng. |
| 3 | ĐK 5 | "không xóa hay sửa mã đã điền sẵn" | lệch nhỏ | Robot tắt nên form dùng mã thường **không** điền sẵn mã: người điền phải tự dán mã vào câu "Mã Fillback" (`components/participant/start-turn-panel.tsx:273`). Câu không sai nhưng thiếu trường hợp phổ biến nhất trong pilot. |
| 4 | ĐK 6 | Sai câu kiểm tra "quá ngưỡng" thì bị loại | lệch nhỏ | Code loại khi số câu sai **bằng hoặc hơn** ngưỡng (`app/api/form/relay/route.ts:88`): form Ngắn sai 1 câu là loại, Vừa/Dài sai 2 câu là loại. "Quá ngưỡng" dễ hiểu là phải sai hơn ngưỡng. |
| 5 | ĐK 6 | Form bị tạm dừng nếu người đăng "chưa dán mã lần nào" | lệch nhỏ | Code tạm dừng khi người đăng chưa dán mã **kể từ lúc lượt đó báo gửi** (`M/20261207090000_b1a_paid_turns.sql:920`). Đã từng dán mã trước đó vẫn có thể bị tạm dừng. |
| 6 | ĐK 6 | Nhóm vận hành quyết định lượt 120 giờ "trong 24 giờ" | không tìm thấy | Code chỉ chuyển lượt sang `ops_review`; 24 giờ là cam kết quy trình của người trực. |
| 7 | ĐK 7 | Nhóm vận hành trả lời khiếu nại trong 48 giờ | không tìm thấy | Quy trình người trực. Code không đếm giờ hay nhắc. |
| 8 | ĐK 9 | Nhóm vận hành "gỡ form, hạn chế hoặc khóa tài khoản" | không tìm thấy | Không có màn hoặc hàm quản trị để gỡ form của người khác, đặt `profiles.restricted` hay khóa tài khoản. Chỉ làm được bằng SQL/Supabase Dashboard, khi đó **không** ghi `audit_log`, trái với câu "Mọi quyết định đều ghi người quyết định, thời điểm và lý do". |
| 9 | TB 2 | Từ tài khoản Google chỉ lấy "địa chỉ email" | lệch | Bảng `profiles` chỉ lưu email (`M/20261128002659_auth_onboarding_hardening.sql:149-150`), nhưng Supabase Auth tự lưu tên hiển thị và ảnh đại diện Google trong `auth.users.raw_user_meta_data` và `auth.identities` (hành vi mặc định của Supabase, không nằm trong repo). |
| 10 | TB 2 | Khi mua gói: lưu "thông tin tài khoản chuyển tiền hiện trên sao kê" | lệch nhỏ (chỉ áp dụng sau Paid GO) | `boost_orders` lưu mã chuyển khoản, số tiền, mã giao dịch ngân hàng (`bank_ref`), mã chứng từ hoàn (`refund_ref`) (`M/20261207090000_b1a_paid_turns.sql:83-98`). Không có cột tên/số tài khoản người chuyển: nếu nhóm ghi thông tin này thì ghi ngoài hệ thống. |
| 11 | TB 5, TB 8 | Rút đồng ý, yêu cầu bản sao, xóa tài khoản qua email; xác nhận trong 72 giờ | không tìm thấy | Không có công cụ xuất dữ liệu, ngừng xử lý hay xóa/ẩn danh tài khoản. Trang Cài đặt có link "Xóa tài khoản" mở email với ghi chú "nhóm xử lý trong 7 ngày" (`app/(app)/settings/page.tsx:83`): không mâu thuẫn với "xác nhận trong 72 giờ" nhưng nên thống nhất. Xem mục 3. |
| 12 | TB 6 | Người đăng "chỉ thấy mã lượt, trạng thái và cờ kiểm tra" | lệch nhỏ | Người đăng còn thấy giờ báo gửi, số phút điền, số xu và hạn tự duyệt của từng lượt (`components/poster/pending-turns.tsx:96-104`, `M/20261205200000_a3_deadlines.sql:262-266`). Không thấy email hay hồ sơ (đúng). |
| 13 | TB 6 | Nhà cung cấp chỉ gồm Supabase, Vercel, Google | lệch (chỉ khi bật Paid) | Khi thu tiền bật, trình duyệt tải mã QR từ `img.vietqr.io` kèm số tiền và mã chuyển khoản (`lib/boost.ts:147-150`). Free GO (thu tiền tắt) thì khớp. GitHub Actions chỉ gọi route cron, không mang dữ liệu cá nhân. |
| 14 | TB 7 | Giữ dữ liệu tới 31/03/2027 rồi xóa hoặc ẩn danh | không tìm thấy | Quy trình. Chưa có công cụ xóa/ẩn danh hàng loạt. |
| 15 | TB 7 | Khi xóa tài khoản: xóa hồ sơ và email, giữ lịch sử xu không gắn danh tính | không tìm thấy | Chưa có công cụ. Làm được bằng ẩn danh hóa (mục 3), không xóa hẳn được dòng tài khoản. |

Các câu còn lại: khớp (bảng mục 2).

## 2. Bảng đầy đủ

### Điều khoản sử dụng (`app/legal/terms/page.tsx`)

| Mục | Câu (rút gọn) | file:dòng | Kết quả |
|---|---|---|---|
| 1 | Chạy thử từ 06/12 đến 15/12/2026 | Hạn chót tối đa `app_settings.max_deadline` 23:59:59 15/12/2026 giờ VN: `M/20261204090000_a1_survey_rules.sql:30-58` | khớp |
| 1 | Không cam kết mẫu đại diện thống kê | (không cần code) | khớp |
| 2 | Phải đủ 18 tuổi | `components/onboarding/consent-step.tsx:85-89`; `fn_accept_terms` `M/20261128002659_auth_onboarding_hardening.sql:180-205` | khớp |
| 2 | Mỗi người một tài khoản Google của chính mình | Đăng nhập Google duy nhất: `components/login-form.tsx:77`. Không có kiểm tra trùng người (quy định hành vi) | khớp (quy định, không kiểm bằng code) |
| 2 | Trường, năm học, nhóm ngành dùng để ghép form | Bắt buộc ở `fn_complete_onboarding` `M/20261128002659_auth_onboarding_hardening.sql:232-233`; lọc theo tiêu chí ở `fn_list_surveys_for_me` `M/20261207090000_b1a_paid_turns.sql:955-1000` và `fn_start_turn` (FB018) | khớp |
| 2 | Chọn chưa đủ 18 thì tài khoản vừa tạo bị xóa | `M/20261128002659_auth_onboarding_hardening.sql:180-189`; dự phòng `app/onboarding/actions.ts:27-40`; `consent-step.tsx:44-71` | khớp |
| 3 | Xu không mua bằng tiền, không đổi ra tiền, không chuyển giữa tài khoản | Không có hàm chuyển xu hay rút xu. Gói Tăng tốc bán lượt, không bán xu (`M/20261207090000_b1a_paid_turns.sql:67`, `boost_orders`) | khớp |
| 3 | 10 xu khởi đầu khi tạo tài khoản | Cấp trong `fn_complete_onboarding` `M/20261128002659_auth_onboarding_hardening.sql:246` (lúc hoàn tất hồ sơ) | **lệch nhỏ** (#1) |
| 3 | Dùng được ngay, hạn 30 ngày | `tg_starter_unlocked` mở khóa ngay, hạn 30 ngày: `M/20261203100000_growth_features.sql:1179-1194` | khớp |
| 3 | Xu từ lượt được chấp nhận hạn 24 tháng | `fn_accept_turns` `M/20261207090000_b1a_paid_turns.sql:827`; lượt Paid `:244`; điều chỉnh cộng `M/20261205100000_a2_labels_adjust.sql:219` | khớp |
| 3 | Dùng xu thì trừ xu gần hết hạn trước | `hold_to_fund` sắp lô theo `expires_at`: `M/20261129141806_wallet_core_functions.sql:105`; chỉ mục `point_batches_fefo` `M/20261127095607_wallet.sql:38` | khớp |
| 3 | 1/2/3 xu cho Ngắn 3–5, Vừa 6–10, Dài 11–15 phút | Cột sinh `points_per_turn` `M/20261127095620_core_schema.sql:68`; duyệt chỉ nhận 3–15 phút `components/account/admin-review-card.tsx:70`; test a1 A12, growth G8 | khớp |
| 4 | Mỗi tài khoản 1 form chờ duyệt, chờ tài trợ, đang mở hoặc tạm dừng | `fn__active_survey_count` `M/20261204090000_a1_survey_rules.sql:60`; mã FB005 | **lệch nhỏ** (#2) |
| 4 | Hạn chót không muộn hơn 23:59 15/12/2026 | `fn__check_deadline`, `tg_surveys_deadline_cap` `M/20261204090000_a1_survey_rules.sql:30-58` | khớp |
| 4 | Nhóm vận hành duyệt mọi form, chạy thử, chốt thời lượng và mức xu, trả về hoặc từ chối kèm lý do | `fn_admin_review_survey` `M/20261206100000_a5_admin_queues.sql:146`; thẻ duyệt `components/account/admin-review-card.tsx:184-264` (lý do bắt buộc khi trả về/từ chối, `:74`) | khớp |
| 4 | Form dành cho sinh viên, hợp pháp, không hỏi thông tin nhạy cảm | Checklist duyệt bước 5, 6: `admin-review-card.tsx` (danh sách bước) | khớp (người duyệt kiểm) |
| 4 | Khi duyệt, giữ trước số lượt × mức xu trong quỹ | `fn_review_survey` gọi `hold_to_fund` `M/20261204090000_a1_survey_rules.sql:200` | khớp |
| 4 | Người đăng chịu trách nhiệm nội dung form | (không cần code) | khớp |
| 5 | Một lượt cho mỗi form | Ràng buộc `turns_one_per_person` `M/20261127095620_core_schema.sql:141`; FB010 | khớp |
| 5 | Bấm Bắt đầu giữ chỗ 60 phút | `app_config.hold_minutes = 60` `M/20261205200000_a3_deadlines.sql:23`; `fn_start_turn` `M/20261207090000_b1a_paid_turns.sql:403` | khớp |
| 5 | Không xóa hay sửa mã đã điền sẵn | `start-turn-panel.tsx:272-273` | **lệch nhỏ** (#3) |
| 6 | Chỉ 3 lý do từ chối | Enum `reject_reason` `M/20261127095620_core_schema.sql:7`; chỉ lý do đã khai: `fn_reject_turns` `M/20261203100000_growth_features.sql:1060` (REASON_NOT_ALLOWED) | khớp |
| 6 | Điền trong Fillback: gửi thành công, không cờ, đúng câu kiểm tra thì chấp nhận ngay | Route gửi Google rồi gọi `fn_plugin_submit(p_graded = true)`: `app/api/form/relay/route.ts:96-112`; tự duyệt khi không cờ: `M/20261203100000_growth_features.sql:560-565` (ghi `decided_by = poster`, hệ thống thay người đăng) | khớp |
| 6 | Sai câu kiểm tra quá ngưỡng thì loại tự động | `route.ts:86-92`, `fn_relay_trap_failed` `M/20261203100000_growth_features.sql:1041-1048` (`decided_by = auto_check`) | **lệch nhỏ** (#4) |
| 6 | 48 giờ: nhắc người đăng | `fn_run_deadlines` g2 `M/20261206120000_a7_notifications.sql:487-515` | khớp |
| 6 | 48 giờ: tạm dừng nếu chưa dán mã lần nào | `fn_refresh_survey_status` `M/20261207090000_b1a_paid_turns.sql:920` | **lệch nhỏ** (#5) |
| 6 | 72 giờ: tự chấp nhận lượt đã khớp mã và đủ điều kiện | `M/20261206120000_a7_notifications.sql:334-357` (6 điều kiện) | khớp |
| 6 | 120 giờ: chuyển cho nhóm vận hành | `M/20261206120000_a7_notifications.sql:378-408` (`ops_review`, không cộng xu) | khớp |
| 6 | Nhóm vận hành quyết định trong 24 giờ | (quy trình) | **không tìm thấy** (#6) |
| 6 | Lượt có cờ hoặc thứ 21 không tự chấp nhận, không tự từ chối | Cờ: `M/20261207090000_b1a_paid_turns.sql:573-583`; loại khỏi tự chấp nhận: `M/20261206120000_a7_notifications.sql:353-354`; không có đường tự từ chối theo cờ | khớp |
| 7 | Khiếu nại 1 lần trong 48 giờ từ lúc từ chối | `appeal_hours = 48` `M/20261206090000_a4_appeal.sql:35`, `dispute_until` `:51`; `disputes.turn_id unique` `:18`; FB022, FB017 | khớp |
| 7 | Bằng nút Khiếu nại ở trang Lượt đã điền | `components/participant/appeal-button.tsx:59`; hiện ở `app/(app)/turns/page.tsx:186` khi lượt bị từ chối còn hạn | khớp (nút có thật) |
| 7 | Mục góp ý trong ứng dụng hoặc email | Góp ý: `components/account/feedback-dialog.tsx:116` ("Gửi góp ý"); email là kênh ngoài | khớp |
| 7 | Trả lời trong 48 giờ, quyết định cuối cùng | Quyết định một lần: `fn_ops_resolve_appeal` `M/20261206090000_a4_appeal.sql:153` (khiếu nại đã quyết thì không mở lại); 48 giờ là quy trình | khớp một phần; 48 giờ **không tìm thấy** (#7) |
| 7 | Được chấp nhận thì nhận xu đúng một lần | `fn_ops_resolve_appeal` gọi `fn_accept_turns` (mã chống trùng `turn:<id>`) `M/20261206090000_a4_appeal.sql:196-199`; test a4 G7 | khớp |
| 8 | Gói Tăng tốc chỉ mở bán khi thông báo | `NEXT_PUBLIC_PAID_ENABLED` `lib/cqcl.ts:177` và `app_settings.paid_enabled` (FG09) | khớp |
| 8 | Giá, giao lượt, hoàn tiền ở trang Chính sách thanh toán | `app/legal/refund/page.tsx` | khớp |
| 8 | Form có gói xếp xen kẽ với form thường trong "Hợp với bạn" | `fn_list_surveys_for_me` xếp theo `slot` rồi `boosted` `M/20261207090000_b1a_paid_turns.sql:968-975`; tiêu đề `app/(app)/surveys/page.tsx:74` | khớp |
| 8 | Lượt Tăng tốc được chấp nhận nhận thêm xu thưởng bằng xu cơ bản | `fn__grant_paid_turn` phần base + bonus `M/20261207090000_b1a_paid_turns.sql:237-238`; `fn__boost_bonus` = điểm × 1 `M/20261203100000_growth_features.sql:217-220`; `lib/cqcl.ts:169` | khớp |
| 9 | Hành vi bị cấm | (quy định) | khớp |
| 9 | Nhóm vận hành có thể từ chối lượt | `fn_ops_decide_turn` `M/20261206100000_a5_admin_queues.sql:211`; khiếu nại "Giữ từ chối" | khớp |
| 9 | Gỡ form, hạn chế hoặc khóa tài khoản | `fn_close_survey` chỉ chủ form đóng được `M/20261130030000_poster_core.sql:451`; `profiles.restricted` không có màn đặt | **không tìm thấy** (#8) |
| 9 | Mọi quyết định ghi người, thời điểm, lý do | Hàm quản trị ghi `audit_log` (ví dụ `M/20261206090000_a4_appeal.sql:210-212`); người đăng từ chối ghi `decided_by_user`, `decided_at`, `reject_reason` | khớp cho thao tác qua app; thao tác ở #8 thì không |
| 10 | Có thể gián đoạn; không bảo đảm đủ lượt | (không cần code) | khớp |
| 10 | Sai sót xu sửa bằng giao dịch điều chỉnh có lý do, không xóa lịch sử | `fn_admin_adjust` (lý do ≥ 5 ký tự, `audit_log`) `M/20261205100000_a2_labels_adjust.sql:166`; sổ chỉ ghi thêm `tg_append_only` `M/20261127095607_wallet.sql:62`; ràng buộc lý do `:56-57` | khớp |
| 11 | Đăng bản mới kèm ngày cập nhật | `UPDATED` ở đầu mỗi trang pháp lý | khớp |
| 12 | Email liên hệ; góp ý trong ứng dụng | `feedback-dialog.tsx`; email mặc định `app/(app)/settings/page.tsx:13` | khớp |

### Thông báo xử lý dữ liệu (`app/legal/data-notice/page.tsx`)

| Mục | Câu (rút gọn) | file:dòng | Kết quả |
|---|---|---|---|
| 1 | Nhóm là bên quyết định; liên hệ email | (không cần code) | khớp |
| 2 | Từ Google: địa chỉ email | `handle_new_user` `M/20261128002659_auth_onboarding_hardening.sql:149-150` | **lệch** (#9) |
| 2 | Xác nhận 18 tuổi và thời điểm đồng ý | `profiles.confirmed_18_at`, `agreed_terms_at`, `agreed_data_at` ghi ở `M/20261128002659_auth_onboarding_hardening.sql:201-205` | khớp |
| 2 | Hồ sơ bắt buộc: trường, năm học, nhóm ngành; không bắt buộc: giới tính, độ tuổi, đi làm, nhu cầu, nhận lời mời | Bảng `profiles` `M/20261127095620_core_schema.sql:20`; bắt buộc `M/20261128002659_auth_onboarding_hardening.sql:232-233`; form `components/onboarding/profile-step.tsx` | khớp |
| 2 | Form đăng kể cả danh sách email loại trừ | `surveys.excluded_emails`, dùng ở `M/20261207090000_b1a_paid_turns.sql:426, 988` | khớp |
| 2 | Lượt: mã, giờ bắt đầu, báo gửi, kết quả sàng lọc, cờ | `turns` (`code`, `started_at`, `submitted_at`, `flag_speed`, `flag_over_daily`); `screening_results.answers` `M/20261127095620_core_schema.sql:166-174` | khớp (lưu cả câu trả lời của câu sàng lọc Fillback, không phải câu trả lời khảo sát) |
| 2 | Lịch sử xu; khiếu nại, góp ý, thông báo | `point_transactions`, `disputes`, `feedback`, `notifications` | khớp |
| 2 | Sự kiện sử dụng như xem, bấm lời chào Gói Tăng tốc | `events.name` chỉ nhận `offer_view`, `offer_interest`, `offer_blocked`, `visit` `M/20261206110000_a6_coming_soon.sql:10`; ghi ở `components/poster/boost-coming-soon.tsx:32,44`; `offer_blocked` ghi trong DB khi đơn bị chặn; `visit` chưa dùng | khớp |
| 2 | Khi mua gói: mã chuyển khoản, số tiền, thông tin tài khoản trên sao kê | `boost_orders` `M/20261207090000_b1a_paid_turns.sql:67-100` | **lệch nhỏ** (#10, sau Paid GO) |
| 2 | Không thu số điện thoại, MSSV, ảnh thẻ | Không có cột nào như vậy trong `profiles` | khớp |
| 3 | Điền trong Fillback: câu trả lời qua máy chủ để gửi Google và chấm câu kiểm tra, rồi bỏ đi, không ghi DB hay nhật ký | `app/api/form/relay/route.ts:86-112`: chỉ đếm số câu sai, gửi Google, không `console.log` câu trả lời (chú thích `:95`); lỗi mạng không in nội dung (`:96-101`). DB chỉ ghi số câu sai vào `reject_note` (`M/20261203100000_growth_features.sql:1044`) | khớp |
| 3 | Điền trên Google Form: câu trả lời đi thẳng tới Google | Nút **Mở form** mở link Google (`start-turn-panel.tsx:296`) | khớp |
| 4 | Mục đích; chỉ số tổng hợp không nêu tên, email | `fn_admin_metrics` trả số đếm (`M/20261207090000_b1a_paid_turns.sql:1031`), loại tài khoản nhóm/test | khớp |
| 5 | Xử lý dựa trên đồng ý; rút đồng ý bằng email | Đồng ý: `fn_accept_terms`; rút đồng ý: quy trình | khớp phần đồng ý; rút đồng ý **không tìm thấy** (#11) |
| 6 | Người đăng không thấy email, hồ sơ người điền | `v_poster_turns` `M/20261127095632_rls_grants.sql:53-60`; `fn_survey_pending_turns` `M/20261205200000_a3_deadlines.sql:262-266`; `fn_reconcile` | khớp |
| 6 | Người đăng chỉ thấy mã, trạng thái, cờ | Như trên, thêm giờ gửi, số phút, số xu | **lệch nhỏ** (#12) |
| 6 | Người điền không thấy email người đăng | `fn_list_surveys_for_me`, `fn_get_survey_by_slug` không trả email người đăng (`M/20261207090000_b1a_paid_turns.sql:955-1060`) | khớp |
| 6 | Nhóm vận hành xem dữ liệu khi duyệt, đối soát, khiếu nại | Hàng chờ quản trị có email người đăng/người điền (`components/account/admin-queues.tsx:209`), chỉ `is_admin` gọi được | khớp |
| 6 | Không bán, không chia sẻ trừ Supabase, Vercel, Google | Free GO: khớp. Paid: `img.vietqr.io` (`lib/boost.ts:147-150`) | khớp cho Free GO; **lệch** khi bật Paid (#13) |
| 7 | Lưu trên Supabase, Vercel, có thể ngoài Việt Nam | (hạ tầng) | khớp |
| 7 | Giữ tới hết môn học, chậm nhất 31/03/2027, rồi xóa/ẩn danh | (quy trình) | **không tìm thấy** (#14) |
| 7 | Lịch sử xu ghi nối tiếp, không sửa từng dòng | `tg_append_only` `M/20261127095607_wallet.sql:62`; FB020 | khớp |
| 7 | Xóa tài khoản: xóa hồ sơ và email, giữ lịch sử xu không gắn danh tính | Xem mục 3 | **không tìm thấy** (#15) |
| 8 | Xem và sửa hồ sơ ở trang Hồ sơ | `app/(app)/profile/page.tsx:8`, `components/account/profile-form.tsx` | khớp |
| 8 | Yêu cầu bản sao, sửa, xóa, rút đồng ý qua email; xác nhận trong 72 giờ | (quy trình); link xóa tài khoản `app/(app)/settings/page.tsx:83` ghi "7 ngày" | **không tìm thấy** (#11) |
| 9 | Fillback không đọc bảng phản hồi của người đăng; người đăng chỉ dán cột Mã Fillback | Robot đọc bảng phản hồi có trong code (`lib/google-forms.ts`, `app/api/google-form/sync/route.ts:75-80`) nhưng chỉ chạy khi có `GOOGLE_SA_EMAIL`, `GOOGLE_SA_PRIVATE_KEY`. Pilot không đặt 2 biến này (docs/env-checklist.md) | khớp khi robot tắt |
| 10 | Đăng bản mới kèm ngày cập nhật | `UPDATED` | khớp |

## 3. Trả lời các câu hỏi kiểm tra riêng

1. **Lượt điền trong Fillback có được chấp nhận ngay không?** Có, khi Google nhận câu trả lời, không có cờ tốc độ/lượt thứ 21 và không sai câu bẫy tới ngưỡng. Route gọi `fn_plugin_submit` với `p_graded = true`; hàm thay người điền báo gửi, ghi `submit_source = reconcile`, `matched_at`, rồi thay người đăng gọi `fn_accept_turns` (`decided_by = poster`). Có cờ thì lượt nằm ở `pending_review`, người điền thấy "Đã ghi nhận lượt của bạn".
2. **Xu kiếm được hạn 24 tháng?** Đúng, mọi đường cộng xu (chấp nhận lượt, lượt Paid, điều chỉnh cộng) đều tạo lô `earned` hạn `now() + 24 months`.
3. **10 xu khởi đầu dùng ngay, hạn 30 ngày?** Đúng, nhưng cấp lúc hoàn tất hồ sơ (#1).
4. **Người đăng có thấy email hay hồ sơ người điền không?** Không. Chỉ quản trị thấy email trong hàng chờ.
5. **Câu trả lời khi điền trong Fillback có bị ghi log không?** Không có dòng nào ghi câu trả lời: route chỉ `console.error` thông báo lỗi RPC ở route cron, không có ở route relay; không lưu `localStorage`; DB chỉ lưu số câu sai. Lưu ý: Vercel mặc định không lưu thân request POST.
6. **Có lưu tên hiển thị Google không?** Bảng của app thì không. Supabase Auth thì có, tự động (#9). Muốn khớp văn bản: sửa văn bản (thêm "tên hiển thị và ảnh đại diện do Google cung cấp, lưu trong hệ thống đăng nhập") hoặc batch sau dọn `raw_user_meta_data`.
7. **Sự kiện nào được ghi?** `offer_view`, `offer_interest` (trình duyệt gọi `fn_track`), `offer_blocked` (DB ghi khi đơn bị chặn). `visit` có trong danh sách cho phép nhưng chưa dùng.
8. **Xóa được tài khoản khi sổ xu chỉ ghi thêm không, và tách lịch sử khỏi email được không?** (chỉ trả lời, không viết code)
   - Không xóa hẳn được: `wallets.user_id` và `point_transactions.user_id` tham chiếu `auth.users` với `on delete restrict` (`M/20261127095607_wallet.sql:16, 44`), `turns`, `surveys` tham chiếu `profiles`, và trigger chỉ ghi thêm cấm xóa dòng sổ. Xóa `auth.users` sẽ bị chặn.
   - Tách được bằng **ẩn danh hóa**, giữ nguyên `uuid`: xóa trắng `profiles.email` và các cột hồ sơ, đổi email trong `auth.users` thành giá trị vô danh, xóa `raw_user_meta_data`, xóa dòng `auth.identities` (cắt liên kết Google), cấm đăng nhập; xóa email trong `surveys.excluded_emails` của người khác nếu có. Sổ xu vẫn cân vì không đụng `point_transactions`. Cần một hàm quản trị riêng (ghi `audit_log`) ở batch sau; hiện chưa có.
9. **Nút Khiếu nại có thật không?** Có: `components/participant/appeal-button.tsx:59`, hiện ở trang "Lượt đã điền" (`app/(app)/turns/page.tsx:186`) khi lượt bị từ chối và còn hạn 48 giờ.
