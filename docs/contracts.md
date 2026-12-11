# Contracts · Có Qua Có Lại MVP · bản 1.5

File này là nguồn chuẩn cho tên bảng, trạng thái, tên hàm, tham số, kiểu trả về, mã lỗi và quy tắc khóa.
Muốn đổi: sửa file này trong PR trước, nhắn người kia, rồi mới sửa code. Quy trình nghiệp vụ ở docs/flows.

## 0. Quy ước chung
- Client gọi hàm: `supabase.rpc('fn_ten_ham', { p_tham_so: giá_trị })`. Tham số luôn có tiền tố `p_`.
- Lỗi nghiệp vụ: `raise exception 'MA_LOI: mô tả' using errcode = 'PTxxx'` theo bảng mục 9. Client đọc `error.code` (SQLSTATE) để chọn câu tiếng Việt. Hàm SQL bắt lỗi của hàm khác bằng `exception when sqlstate 'PTxxx'`, lỗi khác thì raise lại.
- "Nội bộ" = không grant cho anon và authenticated; chỉ hàm khác trong database gọi được.
- Quyền: migration 4 đã chặn quyền mặc định cho hàm, bảng, sequence tạo sau. Mỗi migration tạo hàm vẫn phải `revoke all on function public.<tên>(<kiểu tham số>) from public, anon, authenticated;` rồi `grant execute ... to authenticated` chỉ cho RPC công bố trong file này. Không đụng quyền của service_role.
- Hàm `security definer` luôn có `set search_path = ''` và gọi mọi đối tượng kèm tên schema.
- View mặc định `security_invoker = on`. Ngoại lệ duy nhất: `v_poster_turns` chạy bằng quyền chủ sở hữu, bắt buộc lọc `poster_id = auth.uid()`.
- Client không bao giờ insert hoặc update: point_*, wallets, fund_allocations, turns, screening_results, audit_log, disputes, payments và cột status của surveys.
- Giờ máy chủ; "trong ngày" (ngưỡng 20 lượt) tính theo Asia/Ho_Chi_Minh.
- Duyệt bài trước 02/12: chạy `select public.fn_review_survey('<id bài>', 'approve', <số phút>, null);` trong SQL Editor. Không sửa status trong Table Editor (trigger chặn với FB019).
- Migration đã push lên database thì không sửa; muốn đổi thì viết migration mới.
- Sau mỗi lần push chạy 2 câu kiểm tra ở mục 10.

### 0.1 Khóa dòng
- Thứ tự khóa cố định: profiles (chỉ khi cần) → surveys (theo id) → turns (theo id) → wallets (theo user_id) → point_batches (theo id) → payments, disputes.
- Hàm nào đổi point_batches phải khóa dòng wallets của chủ lô đó trước. Khóa nhiều ví thì order by user_id tăng dần. Áp dụng cho mọi hàm hiện có và sau này: hold_to_fund, release_from_fund, credit_purchase, fn_accept_turns, fn_admin_adjust, tác vụ hết hạn điểm.
- Hàm bắt đầu từ một dòng ở cuối chuỗi (một tranh chấp, một giao dịch, một lượt): đọc id liên quan mà không khóa, rồi khóa lại theo đúng thứ tự trên, rồi kiểm tra lại trạng thái trước khi làm.
- Quỹ bài là số tính ra (`fund_free_points`), không có ràng buộc chặn âm. Hàm nào dựa vào quỹ để quyết định (bắt đầu lượt, mở lại lượt, đối soát, chấp nhận, giữ trước, hoàn) phải đang khóa dòng surveys.

### 0.2 Chống trùng trong sổ điểm
Khóa chống trùng là unique `(reference_code, type, user_id)` của point_transactions.

| Sự kiện | type | reference_code |
|---|---|---|
| Nhận 10 điểm khởi đầu | starter_grant | `starter:<user_id>` |
| Mở khóa điểm khởi đầu | starter_unlock | `starter:<user_id>` |
| Giữ trước khi mở bài | hold | `survey:<id>:open` |
| Giữ thêm khi tăng số lượt | hold | `survey:<id>:topup:<n>` |
| Hoàn điểm trống từ quỹ | release | `survey:<id>:release:<release_seq>` |
| Lượt được chấp nhận | earn | `turn:<turn_id>` |
| Mua gói | purchase | `payment:<mã chuyển khoản>` |
| Điều chỉnh tay | admin_adjust | `admin:<p_request_id>` (mã client sinh cho mỗi lần xác nhận, từ Batch A2) |
| Hoàn tiền cam kết 7 ngày | refund_out | `refund:<mã chuyển khoản>` |
| Hết hạn lô (sau pilot) | expire | `expire:<batch_id>` |

### 0.3 Khóa điểm của lượt
- Trạng thái dòng turns là nguồn sự thật cho việc khóa điểm. Bảng disputes chỉ lưu hồ sơ.
- Điểm của lượt khóa trong quỹ khi: `filling` còn `hold_until`, `pending_review`, `ops_review`, `disputed`, hoặc `rejected` mà `dispute_until > now()`.
- Mở tranh chấp phải đổi lượt sang `disputed` trong cùng giao dịch. Tranh chấp có kết quả: thắng thì `accepted`; giữ từ chối thì về `rejected` và đặt `dispute_until = now()`.

## 1. Bảng và quyền của client
| Bảng / view | Một dòng là | Client được |
|---|---|---|
| schools, major_groups | 1 mã danh mục | anon và authenticated đọc |
| profiles | 1 người dùng | đọc của mình; sửa 9 trường hồ sơ (không sửa is_admin, restricted, school_verified, mốc đồng ý, onboarded_at) |
| surveys | 1 bài | đọc bài của mình; tạo Nháp; sửa nội dung khi Nháp hoặc Trả về |
| turns | 1 lượt | người điền đọc lượt của mình |
| v_poster_turns | 1 lượt của bài mình đăng | người đăng đọc; không có filler_id |
| fund_allocations | phần quỹ bài lấy từ 1 lô | đọc phần mình góp |
| wallets, point_batches, point_transactions | ví, lô điểm, sổ cái | đọc của mình |
| v_my_wallet | 1 dòng tổng hợp ví | available, starter_locked, starter_expires_at, held_in_funds |
| screening_results | 1 lần trả lời câu sàng lọc | đọc của mình |
| audit_log | 1 thao tác quản trị | không |

Cột mới ở bản 1.1: `turns.dispute_until` (hạn khiếu nại), `turns.ops_reasons` (lý do lượt vào Chờ nhóm vận hành), `surveys.release_seq` (số lần hoàn điểm của bài).

### Trạng thái bài (survey_status)
| Giá trị | Nhãn hiển thị | Hàm được đổi sang trạng thái này |
|---|---|---|
| draft | Nháp | client khi tạo; fn_submit_survey khi thiếu điểm; fn_withdraw_survey (người đăng rút form chờ duyệt, Batch ED1) |
| pending_review | Chờ duyệt | fn_submit_survey; fn_edit_open_survey khi đổi link, thời lượng, tiêu chí |
| returned | Trả về | fn_review_survey |
| rejected | Từ chối duyệt | fn_review_survey |
| open | Đang mở | fn_review_survey (sau hold_to_fund), fn_refresh_survey_status |
| paused | Tạm dừng (insufficient_fund hoặc unreconciled_48h) | fn_refresh_survey_status |
| closed | Đã đóng (quota_met, deadline, owner_closed, refund_7day) | fn_close_survey |

### Trạng thái lượt (turn_status)
filling Đang điền · hold_expired Hết giờ giữ chỗ · pending_review Chờ đối soát · accepted Được chấp nhận ·
rejected Bị từ chối · ops_review Chờ nhóm vận hành · disputed Tranh chấp.

`ops_reasons` chỉ nhận: unmatched (chưa khớp mã), flagged (cờ tốc độ), over_daily (lượt thứ 21 trở đi trong ngày), restricted (tài khoản bị hạn chế), dispute_open (bài có tranh chấp đang mở). Lượt ở ops_review phải có ít nhất 1 lý do.

### Lý do từ chối (reject_reason)
code_not_found (1, bài nào cũng có) · criteria_mismatch (2) · attention_check_failed (3, chỉ khi has_attention_check).

## 2. Danh mục và cấu trúc JSON
- Trường học (bảng schools): UEH, UFM, UEL, HUB, FTU2, OTHER. Chọn OTHER thì bắt buộc ghi school_other khi hoàn tất hồ sơ.
- Nhóm ngành (bảng major_groups): KT, QTKD, TCNH, KTKT, KDQT, LUAT, CNTT, NNTT, KTCN, XHNV, YD, KHAC. Nhãn hiển thị đọc từ cột label.
- Trường không bắt buộc lưu bằng mã, nhãn do giao diện lo:
  - gender: female, male, other, na
  - age_range: 18_19, 20_21, 22_23, 24_plus
  - employment_status: none, part_time, full_time
- target_criteria: `{"schools": ["UEH","UFM"], "years": [3,4], "major_groups": ["CNTT","KT"]}`. Khóa thiếu hoặc mảng rỗng = không giới hạn. Mã phải có trong danh mục; fn_submit_survey kiểm tra. Trong MVP chỉ nhắm theo 3 trường bắt buộc này.
- screening_questions: `[{"id": "q1", "text": "Bạn đang đi làm thêm?", "pass_answer": true}]`. Trong pilot tối đa 2 câu cho mọi người (câu thứ 3 cho người mua gói là Should S3, làm sau 06/12). pass_answer không bao giờ trả xuống trình duyệt người điền.
- p_answers của fn_start_turn: `{"q1": true, "q2": false}`.

## 3. Hàm điểm · Hạo viết · nội bộ
### hold_to_fund(p_survey_id uuid, p_amount int, p_reference text) → jsonb
- Khóa: surveys của bài, rồi wallets người đăng, rồi point_batches theo id.
- Việc làm: trừ p_amount điểm từ lô đã mở khóa, còn hạn, hết hạn sớm nhất trước; ghi fund_allocations theo từng lô; ghi 1 dòng sổ loại hold, amount âm.
- Không đổi status bài.
- Trả về: `{"duplicate": false, "held": 80, "fund_remaining": 80}`. Cùng p_reference gọi lại: `{"duplicate": true, "held": 0, "fund_remaining": 80}`.
- Lỗi: FB001 INSUFFICIENT_POINTS (mô tả có số còn thiếu), FB002 INVALID_STATE (bài không ở pending_review, open hoặc paused).
- Ai gọi: fn_review_survey, fn_edit_open_survey (Uyên).

### release_from_fund(p_survey_id uuid) → jsonb
- Khóa: surveys của bài, rồi wallets của những người đã góp theo user_id, rồi point_batches.
- Việc làm: nếu fund_free_points > 0 thì tăng surveys.release_seq lên 1 và trả phần trống về đúng lô gốc của từng người góp; lô gốc đã quá hạn thì tạo lô refund_extension hạn 30 ngày. Mỗi người góp nhận 1 dòng sổ loại release với mã `survey:<id>:release:<release_seq>`.
- Điểm đang khóa theo mục 0.3 vẫn ở lại quỹ.
- Không còn gì để hoàn: trả `{"released": 0}`, không tăng release_seq.
- Trả về: `{"released": 10, "release_seq": 3}`. Hoàn phần có lô gốc hết hạn muộn nhất trước.
- Ai gọi: fn_close_survey, fn_refresh_survey_status (Uyên).

### credit_purchase(p_user_id uuid, p_payment_ref text) → jsonb
- Khóa: wallets của người mua.
- Việc làm: tạo lô purchased 100 điểm, hạn 12 tháng; ghi 1 dòng sổ loại purchase, mã `payment:<p_payment_ref>`.
- Trả về: `{"duplicate": false, "batch_id": "<uuid>", "points": 100}`. Cùng p_payment_ref gọi lại thì không cộng thêm.
- Ai gọi: chỉ fn_confirm_payment (Uyên, M8-04).

### Hàm đọc
- wallet_available(p_user_id uuid) → int: điểm dùng được, đã trừ điểm khóa và lô quá hạn.
- has_active_boost(p_user_id uuid) → boolean: còn Gói Tăng tốc trong hạn. Từ Batch A1 không còn ảnh hưởng giới hạn số form (luôn là 1).
- fund_free_points(p_survey_id uuid) → int: điểm trong quỹ trừ điểm đang khóa theo mục 0.3.

### ledger_post(p_user_id uuid, p_type ledger_type, p_amount int, p_reference text, p_breakdown jsonb default '[]', p_survey_id uuid default null, p_turn_id uuid default null, p_reason text default null) → bigint
Hàm ghi sổ cấp thấp, nội bộ, chỉ dùng bên trong các hàm điểm; Uyên không gọi trực tiếp. Không tự chống trùng: hàm gọi phải kiểm tra (reference_code, type, user_id) trong lúc đang khóa ví rồi mới đổi lô và gọi ledger_post. Unique của sổ là lớp chặn cuối, trùng thì cả giao dịch lỗi.

## 4. Hồ sơ và onboarding · Hạo · đã có trong migration 4
### Trigger on_auth_user_created → handle_new_user()
Tạo 1 dòng profiles (id, email) khi có tài khoản mới. Lỗi thì chỉ ghi cảnh báo, không chặn đăng ký.

### fn_accept_terms(p_is_18 boolean, p_agree_terms boolean, p_agree_data boolean) → jsonb · RPC
- p_is_18 = false: xóa tài khoản (hồ sơ tự xóa theo on delete cascade), trả `{"result": "deleted"}`. Client phải sign out ngay vì JWT còn hạn. Nếu database không đủ quyền xóa thì trả `{"result": "delete_failed"}` và app xóa bằng server action dùng secret key.
- Thiếu 1 trong 2 ô đồng ý: lỗi FB014 CONSENT_REQUIRED.
- Hợp lệ: tạo hồ sơ nếu còn thiếu, ghi 3 mốc đồng ý theo giờ máy chủ (gọi lại không đổi mốc cũ), trả `{"result": "accepted"}`.

### fn_complete_onboarding() → jsonb · RPC
- Gọi sau khi client đã lưu school, year_of_study, major_group (và school_other nếu OTHER).
- Kiểm tra đủ 3 mốc đồng ý (FB014) và đủ 3 trường bắt buộc (FB006).
- Ghi onboarded_at, tạo ví, tạo lô starter 10 điểm khóa, ghi sổ starter_grant. Gọi lại nhiều lần không sinh trùng.
- Trả `{"result": "onboarded"}`.

### Trigger profiles_lock_verified_school
Hồ sơ đã có school_verified = true thì giữ nguyên school và school_other khi sửa.

## 5. Hàm Uyên viết
### fn_refresh_survey_status(p_survey_id uuid) → void · nội bộ · M7-01
Khóa dòng surveys. Gọi lại nhiều lần không sai lệch. Thứ tự:
1. Bài closed và fund_free_points > 0 → release_from_fund.
2. Bài open hoặc paused: số lượt accepted ≥ turns_needed → fn_close_survey(quota_met); quá deadline → fn_close_survey(deadline).
3. Bài open và fund_free_points < points_per_turn → paused, insufficient_fund.
4. Bài open và có lượt pending_review với submitted_at quá 48 giờ mà last_paste_at rỗng hoặc trước submitted_at → paused, unreconciled_48h.
5. Bài paused: chỉ mở lại khi cả 2 lý do tạm dừng đều đã hết (quỹ đủ 1 lượt và không còn lượt như bước 4).
Hạo gọi ở cuối fn_start_turn, fn_report_submitted, fn_reconcile, fn_accept_turns, fn_reject_turn. Tác vụ mỗi giờ gọi cho mọi bài open, paused và bài closed còn quỹ trống.

### fn_submit_survey(p_survey_id uuid) → jsonb · RPC · M3-02
- Kiểm tra: đúng chủ bài; bài ở draft hoặc returned; đủ trường bắt buộc; deadline sau hiện tại và không muộn hơn app_settings.max_deadline (FB021); ack_72h_rule = true; 0 đến 2 câu sàng lọc; mã trong target_criteria có trong danh mục; số bài pending_review, open, paused hiện có < 1, kể cả khi có Gói Tăng tốc.
- Số điểm cần = turns_needed × coalesce(points_per_turn, expected_points).
- Đủ điểm: chuyển pending_review, trả `{"result": "pending_review"}`.
- Thiếu điểm: bài về hoặc giữ draft, trả `{"result": "insufficient_points", "needed": 80, "available": 32, "shortfall": 48}`.
- Lỗi: FB003, FB002, FB004, FB005, FB006.

### Trigger surveys_reset_approved_minutes · M3
Before update trên surveys: form_url, prefill_url hoặc declared_minutes đổi (so bằng is distinct from) thì approved_minutes về null. Duyệt lại bắt buộc chạy thử.

### fn_review_survey(p_survey_id uuid, p_decision text, p_approved_minutes int, p_reason text) → jsonb · M3-03
- Trước 02/12 chỉ chạy trong SQL Editor (auth.uid() rỗng, ghi tên người làm trong p_reason). Từ M12, người có is_admin gọi; không duyệt bài của chính mình (FB016).
- (0) Khóa dòng surveys, kiểm tra status = pending_review; sai thì FB002.
- p_decision approve: p_approved_minutes bắt buộc (3 đến 15); hạn chót quá max_deadline thì FB021; người đăng còn form khác pending_review, open hoặc paused thì FB005. (1) ghi approved_minutes; (2) kiểm tra wallet_available của người đăng; không đủ thì chuyển returned, review_note ghi số điểm cần bổ sung, kết thúc; (3) gọi hold_to_fund(id, turns_needed × points_per_turn, 'survey:<id>:open') trong khối `begin … exception when sqlstate 'FB001'`; bắt được thì xử lý như bước 2, lỗi khác raise lại; (4) chuyển open, tạo share_slug 8 ký tự, ghi opened_at, reviewed_by, reviewed_at; (5) ghi audit_log.
- return hoặc reject: bắt buộc p_reason, ghi vào review_note, ghi audit_log.

### fn_close_survey(p_survey_id uuid, p_reason close_reason) → jsonb · RPC cho owner_closed, nội bộ cho lý do khác · M7-01
Khóa surveys; chuyển closed, ghi closed_at và close_reason, gọi release_from_fund. Trả `{"released": n}`. Phần đang khóa theo mục 0.3 ở lại quỹ, được hoàn sau qua fn_refresh_survey_status.

### fn_list_surveys_for_me() và fn_get_survey_by_slug(p_slug text) · M4-01, M4-02
Không trả pass_answer, form_url, prefill_url, poster_id. fn_get_survey_by_slug cấp quyền cho cả anon; bài không tồn tại hoặc đã đóng trả null.

### fn_save_survey_draft(p_survey_id uuid, p_fields jsonb) → uuid · RPC
- p_survey_id null: tạo bài mới, trả id vừa tạo.
- p_survey_id có giá trị: kiểm đúng chủ bài (FB003), status phải draft hoặc returned (FB002), rồi cập nhật các trường cho phép sửa.

### fn_withdraw_survey(p_survey_id uuid) → jsonb · RPC · Batch ED1
- Người đăng rút form đang chờ duyệt về Nháp để sửa (nút "Rút lại để sửa" và "Hoàn tác" 20 giây sau khi gửi).
- Khóa dòng surveys; đúng chủ form (FB003); status phải pending_review (FB002, câu báo theo trạng thái, ví dụ "Form đã được duyệt nên không rút lại được.").
- Tối đa 5 lần rút mỗi form trong 24 giờ, đếm từ audit_log action survey_withdraw; quá thì FB024.
- Đặt status draft, submitted_at null; giữ review_note, reviewed_by, reviewed_at (lịch sử lần trả về trước) và mọi trường đã nhập. Xóa thông báo admin_survey_pending chưa đọc của form. Ghi audit_log. Không đụng ví hay sổ xu (gửi duyệt không khóa xu).
- Trả `{"result": "draft"}`. Form đã được duyệt thì không sửa được thời lượng, số lượt hay tiêu chí.

### fn_my_surveys() → jsonb · RPC
Trả mảng bài của người gọi (lọc poster_id = auth.uid()), kèm accepted, pending, fund. Dùng cho trang Bài của tôi và Đối soát. Từ Batch FD1 không trả form đã bỏ (discarded_at).

### Mã form và form trùng link · Batch FD1
- Cột sinh `surveys.form_key` = `fn__form_key(form_url, relay_form_id)`: có relay_form_id thì `g:<relay_form_id>`; `docs.google.com/forms/[u/N/]d/e/<id>` → `g:<id>`; `/d/<id>` (link sửa) → `ge:<id>`; `forms.gle/<code>` → `s:<code viết thường>`; nền tảng khác → `u:<host viết thường, bỏ www.><path bỏ / cuối>`. Bỏ query và #. Link trống → null, không so trùng. Giới hạn: link sửa và link công khai của cùng một Google Form ra 2 mã khác nhau; forms.gle là link rút gọn, database không mở ra được.
- fn_submit_survey (trước luật 1 form) và fn_review_survey (khi duyệt) khóa `pg_advisory_xact_lock` theo mã form rồi kiểm tra: form khác của chính mình đang chờ duyệt/mở/tạm dừng → FB025; form khác của chính mình đang Nháp/Trả về, chưa bỏ → FB026 (chỉ lúc gửi duyệt); tài khoản khác đang đăng (chờ duyệt/mở/tạm dừng) → FB027, câu báo không có tiêu đề, email hay id của người kia. FB025, FB026 có id form trùng ở `details` của lỗi (RpcError.detail). Form đã đóng, bị từ chối hoặc đã bỏ không chặn.
- Đợt mới cùng link sau khi form cũ đóng: được. Người đã có lượt ở form khác cùng người đăng, cùng mã form, trạng thái pending_review/accepted/rejected/ops_review/disputed và có submitted_at (trừ lượt relay trượt câu bẫy: rejected, attention_check_failed, decided_by auto_check) thì: không thấy form trong fn_list_surveys_for_me, fn_start_turn báo FB028, fn_get_survey_by_slug trả `filled_before: true`.
- `surveys.discarded_at`: fn_save_survey_draft và fn_submit_survey từ chối form đã bỏ (FB002 "Form này đã bị bỏ."). fn_admin_list_surveys vẫn trả form đã bỏ (cả Nháp), xếp cuối, kèm `discarded_at`; mỗi form trả thêm `duplicates` (form khác cùng mã form, trừ form đã bỏ: id, title, status, poster_email) và lý do mismatch `filled_before`.

### fn_discard_survey(p_survey_id uuid) → jsonb · RPC · Batch FD1
Chủ form (FB003) bỏ form Nháp hoặc Trả về (trạng thái khác FB002, câu báo nói việc cần làm). Đặt discarded_at, ghi audit_log survey_discard. Không xóa dòng, không đụng ví hay sổ xu. Gọi lại trên form đã bỏ: trả kết quả cũ. Trả `{"result": "discarded", "discarded_at"}`.

### fn_my_duplicate_form(p_form_url text, p_exclude uuid default null, p_relay_form_id text default null) → jsonb · RPC · Batch FD1
Cảnh báo sớm ở trang Đăng form: form đầu tiên của chính người gọi cùng mã form ở Nháp, Trả về, Chờ duyệt, Đang mở hoặc Tạm dừng (chưa bỏ), trừ p_exclude; ưu tiên form đang chiếm chỗ. Trả `{id, title, status}` hoặc null. Chỉ để cảnh báo, chặn thật ở fn_submit_survey.
### fn_edit_open_survey · M3-04 · fn_confirm_payment · M8-04
Tham số do Uyên chốt và bổ sung vào file này trước khi code.

### Khiếu nại · Batch A4 (đã làm, thay cho bản thiết kế fn_file_dispute, fn_resolve_dispute)
- Bảng `disputes (id bigint, turn_id unique, survey_id, filler_id, message ≤ 1000, status open|accepted|rejected, created_at, decided_by, decided_at, decision_note)`. RLS bật, client không đọc ghi trực tiếp. Mốc `app_config.appeal_hours` = 48.
- Trigger `turns_dispute_until`: lượt chuyển sang rejected (trừ từ disputed) thì `dispute_until = rejected_at + appeal_hours`. Xu của lượt khóa trong quỹ tới hạn đó (fund_free_points đã tính sẵn); hết hạn thì về quỹ, form đã đóng thì tác vụ định kỳ (khối f) hoàn về ví người đăng.
- `fn_submit_appeal(p_turn_id uuid, p_message text) → jsonb {result 'opened', dispute_id, turn_id, decide_by}` · RPC người điền. Khóa surveys → turns. Chỉ người điền của lượt; lượt rejected, rejected_at và dispute_until còn trong hạn; mỗi lượt 1 lần. Lượt sang disputed, ghi 1 dòng feedback page 'appeal' (kind 'turn', hoặc 'general' nếu người điền đã đánh giá lượt đó). Lỗi: FB003, FB004, FB022, FB002, FB017.
- `fn_ops_resolve_appeal(p_dispute_id bigint, p_accept boolean, p_note text) → jsonb {result accepted|rejected|already_decided, dispute_id, turn_id}` · RPC quản trị (fn__require_admin). Không phải người điền, không phải người đăng (FB016). Lý do 5 đến 1000 ký tự (FB004). Khóa surveys → turns → (wallets trong fn_accept_turns) → disputes. Chấp nhận: gọi fn_accept_turns (decided_by ops, chống trùng turn:<id>), không vượt turns_needed. Giữ từ chối: lượt về rejected, dispute_until = now(), fn_refresh_survey_status. Ghi audit_log appeal_accept hoặc appeal_uphold. Khiếu nại đã có quyết định: trả already_decided, không làm gì.
- `fn_admin_list_disputes(p_limit int default 100) → jsonb[]`: khiếu nại đang mở trước, kèm is_self. `fn_my_turns` thêm rejected_at, appeal_until, dispute_status, disputed_at, dispute_note.

## 6. RPC vòng lõi · Hạo viết · Uyên gọi trên trang
### fn_start_turn(p_survey_id uuid, p_answers jsonb) → jsonb · M5-01
- Khóa dòng surveys trước khi kiểm tra quỹ.
- Kiểm tra thêm hồ sơ khớp target_criteria; không khớp thì FB018 CRITERIA_MISMATCH.
- Đạt sàng lọc: `{"result": "started", "turn_id": "<uuid>", "code": "K7M2QX", "form_url": "<link điền sẵn đã thay CQCLCODE>", "hold_until": "<thời điểm>", "points": 2}`.
- Người gọi đã có lượt hold_expired ở bài này và quỹ còn trống đủ: mở lại đúng dòng, đúng mã, hold_until = now() + 60 phút, giữ nguyên started_at, không hỏi lại câu sàng lọc; trả như trên với `"result": "resumed"`.
- Không đạt sàng lọc: `{"result": "screened_out"}`, ghi screening_results, không tạo lượt.
- Gọi lại khi lượt đang điền còn giờ giữ chỗ: trả lại đúng lượt đó với `"result": "resumed"`, không báo FB010. Trước khi có M9, lượt filling quá hold_until được coi là hết giờ ngay lúc đọc (fn_start_turn, fn_report_submitted, fn_reconcile).
- Lỗi: FB006, FB007, FB008, FB009, FB010, FB011, FB012, FB018, FB004 (thiếu câu trả lời).

### fn_report_submitted(p_turn_id uuid) → jsonb · M5-02
`{"result": "pending_review", "flags": ["speed", "over_daily"]}` hoặc `{"result": "late_unrecorded"}` khi báo muộn mà quỹ đã hết. Gọi lần hai trả lại trạng thái hiện tại.

### fn_reconcile(p_survey_id uuid, p_codes text[]) → jsonb · M5-03
```
{
  "matched":         [{"turn_id": "<uuid>", "code": "K7M2QX", "points": 2, "submitted_at": "<thời điểm>"}],
  "matched_flagged": [{"turn_id": "<uuid>", "code": "A2B3C4", "points": 2, "submitted_at": "<thời điểm>", "flags": ["speed"]}],
  "late_recorded":   [{"turn_id": "<uuid>", "code": "D5E6F7", "points": 2}],
  "late_unrecorded": [{"code": "G8H9J2"}],
  "not_found":       [{"turn_id": "<uuid>", "code": "K3M4N5", "submitted_at": "<thời điểm>"}],
  "duplicates":      [{"code": "K7M2QX", "rows": 2}],
  "already_decided": [{"turn_id": "<uuid>", "code": "P2Q3R4", "status": "accepted"}],
  "ignored": 3
}
```
- Mã được chuẩn hóa: bỏ khoảng trắng, viết hoa.
- Mã lặp vẫn tính 1 lượt trong matched; duplicates chỉ để nhắc người đăng xóa dòng thừa.
- Ô trống và mã không thuộc bài cộng vào ignored.
- already_decided: mã của lượt đã xử lý (accepted, rejected, ops_review, disputed); chỉ báo lại, không đổi gì.
- Nút "Chấp nhận tất cả mã khớp" = fn_accept_turns(matched + late_recorded), không gồm matched_flagged.

### fn_accept_turns(p_turn_ids uuid[]) → jsonb · M5-04
- Chủ bài gọi; hoặc người có is_admin gọi cho lượt ops_review hay disputed (decided_by = ops, có audit_log).
- Sau mốc 72 giờ, người đăng vẫn chấp nhận được lượt ops_review.
- `{"accepted": ["<uuid>"], "skipped": [{"turn_id": "<uuid>", "reason": "ALREADY_DECIDED"}]}`. Gọi lại cùng danh sách không cộng điểm thêm.

### fn_reject_turn(p_turn_id uuid, p_reason reject_reason, p_note text default null) → void · M5-04 · làm sau Final Demo, chưa có ở migration 6
- Ghi rejected_at và dispute_until = rejected_at + 48 giờ.
- Bài đã xử lý từ 10 lượt (accepted + rejected, tính cả lượt đã sang disputed) và tỷ lệ từ chối vượt 30%: lượt sang disputed thay vì rejected, tạo dòng disputes nguồn auto.
- Người đăng không từ chối được lượt ops_review; nhóm vận hành (is_admin) từ chối thì p_note bắt buộc.
- Lỗi: FB013, FB002, FB003.

## 7. Tác vụ định kỳ · Batch A3 (đã làm)
`fn_run_deadlines(p_secret text) → jsonb {run_id, holds_expired, forms_paused, auto_accepted, moved_to_ops, forms_closed, funds_released, notifications_sent, error}`.
GitHub Actions gọi `/api/google-form/sync` mỗi 5 phút, route gọi hàm này (`fn_auto_accept_due` còn lại làm vỏ gọi sang).
Mốc đọc từ bảng `app_config` (hold_minutes 60, pause_hours 48, auto_accept_hours 72, ops_hours 120); đổi bằng SQL.
Mỗi lần chạy ghi 1 dòng `job_runs`; mỗi khối bọc exception riêng, lỗi ghi vào `job_runs.error`.
Thứ tự khối: (a) filling quá hold_until → hold_expired; (c) tự chấp nhận đủ 6 điều kiện, decided_by auto_72h,
gồm cả form đã đóng; (d) pending_review quá ops_hours → ops_review kèm ops_reasons, ghi audit_log, không cộng xu;
(e) form open/paused quá hạn chót → fn_close_survey(deadline); (b) fn_refresh_survey_status cho form open/paused
(tạm dừng unreconciled_48h hoặc mở lại); (f, từ A4) form closed còn xu trống → fn_refresh_survey_status (hoàn về ví).
Điều kiện 5 (từ A4): không có dòng disputes status 'open' theo turn_id của lượt hoặc survey_id của form.
(g, từ A7) thông báo cho người đăng: lượt chờ đối soát và nhắc mốc 48 giờ (xem 7e).

Bản thiết kế cũ (pg_cron, mỗi giờ):
1. Lượt filling quá hold_until → hold_expired.
2. Lượt pending_review đến T0 + 48 giờ → email nhắc; gọi fn_refresh_survey_status.
3. Lượt pending_review đến T0 + 72 giờ: đủ 6 điều kiện → accepted (auto_72h); còn lại → ops_review kèm ops_reasons.
4. Lượt ops_review đến T0 + 120 giờ, chỉ có lý do unmatched và người đăng chưa dán mã lần nào kể từ T0 → accepted (auto_120h).
5. Gọi fn_refresh_survey_status cho mọi bài open, paused, và bài closed còn quỹ trống.

## 7b. Nhãn và điều chỉnh xu · Batch A2 · RPC quản trị (dòng đầu gọi fn__require_admin, FB015)
- Cột nhãn: `profiles.is_test`, `surveys.is_seed`, `surveys.is_test` (mặc định false, client không ghi được). Trigger `surveys_test_title`: tiêu đề bắt đầu `[TEST]` thì `is_test = true` (chỉ bật, không tự tắt).
- `fn_admin_label_accounts(p_emails text[], p_label text) → text[]`: p_label 'team' (is_team_member) hoặc 'test' (is_test), chỉ bật nhãn; trả về email không tìm thấy; tối đa 500 email; ghi audit_log khi nhãn thật sự đổi. Lỗi: FB004.
- `fn_admin_set_survey_label(p_survey_id uuid, p_label text, p_on boolean) → jsonb {id, title, is_seed, is_test}`: p_label 'seed' hoặc 'test'; ghi audit_log. Lỗi: FB004, FB002.
- `fn_admin_find_user(p_email text) → jsonb {id, email, available, is_team_member, is_test, is_admin, is_self}` hoặc null.
- `fn_admin_adjust(p_user_id uuid, p_amount int, p_reason text, p_request_id uuid) → jsonb {duplicate, transaction_id, user_id, amount, available}`: cộng tạo lô earned hạn 24 tháng; trừ theo lô dùng được hết hạn sớm nhất trước, không đụng quỹ form và lô khóa; lý do ít nhất 5 ký tự; cùng p_request_id gọi lại trả duplicate. Lỗi: FB004, FB016 (tự điều chỉnh cho mình), FB002, FB001 (trừ quá số dư).
- `fn_admin_metrics()`: người dùng thật = không is_team_member, không is_test; số chính bỏ form test, form seed và lượt của chúng; thêm khóa `seed` (surveys, turns, points_earned) và `excluded` (team_accounts, test_accounts, test_surveys).

## 7c. Hàng chờ của người trực · Batch A5 · RPC quản trị (dòng đầu gọi fn__require_admin, FB015)
Trang /admin đặt khối "Việc cần làm" (5 tab có số đếm) lên trên số liệu. Mỗi hàng chờ sắp chờ lâu nhất lên đầu, mỗi dòng có is_self.
- `fn_admin_queue_surveys() → jsonb[]`: form pending_review, theo submitted_at. Trả title, objective, form_url, fill_mode, robot_connected, declared_minutes, expected_points, turns_needed, target_criteria, screening_questions (kèm pass_answer), has_attention_check, allowed_reject_reasons, traps, deadline, submitted_at, waited_minutes, poster_email, poster_available, is_test, is_seed.
- `fn_admin_queue_flagged()`: lượt pending_review có cờ (flag_speed hoặc flag_over_daily), báo gửi quá auto_accept_hours.
- `fn_admin_queue_unmatched()`: lượt pending_review chưa khớp mã, không cờ, quá auto_accept_hours (lượt vừa cờ vừa chưa khớp nằm ở hàng có cờ).
- `fn_admin_queue_ops()`: lượt ops_review, kèm `suggest` accept | reject | by_log theo quy tắc vận hành mốc 120 giờ (chỉ gợi ý).
- `fn_admin_queue_disputes()`: khiếu nại status open, theo created_at.
- Dòng lượt (b, c, d) có: turn_id, code, points, status, submitted_at, matched_at, waited_hours, elapsed_seconds, approved_minutes, flags, ops_reasons, survey_title, survey_status, poster_email, filler_email, filler_restricted, poster_pasted_since, dispute_open, is_self.
- `fn_admin_review_survey(p_survey_id uuid, p_decision text, p_approved_minutes int, p_reason text, p_checklist boolean[6]) → jsonb` (kết quả của fn_review_survey): chặn tự duyệt (FB016); approve cần đủ 6 ô (FB004); return và reject cần lý do ít nhất 5 ký tự (FB004). review_note: duyệt ghi "Checklist duyệt: đạt đủ 6/6 bước.", trả về hoặc từ chối ghi lý do kèm các bước chưa đạt. Ghi audit_log admin_review_survey kèm mảng checklist.
- `fn_ops_decide_turn(p_turn_id uuid, p_accept boolean, p_reason text) → jsonb {result accepted|rejected|already_decided, turn_id}`: chỉ lượt ops_review (FB002); không phải người điền hay người đăng (FB016); lý do 5 đến 300 ký tự (FB004). Chấp nhận qua fn_accept_turns (decided_by ops), không vượt turns_needed. Từ chối chỉ lý do code_not_found, decided_by ops, mở 48 giờ khiếu nại (trigger A4). Ghi audit_log ops_accept_turn hoặc ops_reject_turn.

## 7d. Đo ý định mua · Batch A6 (trước Paid GO)
- Bảng `events (id, name, user_id, survey_id, props jsonb, created_at)`: RLS bật, client không đọc ghi trực tiếp. name chỉ nhận offer_view, offer_interest, offer_blocked, visit.
- `fn_track(p_name text, p_survey_id uuid, p_props jsonb) → jsonb {recorded, interested}` · RPC authenticated. user_id = auth.uid() (FB003 nếu chưa đăng nhập); tên lạ FB004. offer_*: form của chính người gọi (FB003), props.moment là a (thiếu xu khi gửi duyệt), b (dưới 72 giờ tới hạn chót, chưa đạt 70%), c (tạm dừng vì hết suất), sai thì FB004. offer_view cùng người, cùng form, cùng moment trong 1 giờ chỉ ghi 1 lần. offer_interest mỗi người mỗi form 1 lần (chỉ mục duy nhất).
- Giao diện: NEXT_PUBLIC_PAID_ENABLED tắt thì 3 thời điểm trên hiện thẻ "Gói Tăng tốc sắp mở" (components/poster/boost-coming-soon.tsx) với nút "Báo tôi khi mở bán"; ngoài 3 thời điểm không có lời chào bán, /pricing không có giá và nút mua.
- `fn_admin_metrics` thêm `offers {viewers, interested, by_moment {a, b, c}}`: đếm người đăng duy nhất, loại tài khoản nhóm, tài khoản test, form test và form seed.

## 7d2. Gói Tăng tốc bán LƯỢT · Batch B1a (thu tiền vẫn TẮT)
Bán lượt đã xác minh cho một form, không bán xu. Cờ `app_settings.paid_enabled` vẫn false nên client chưa tạo được đơn (FB002 "Gói Tăng tốc sắp mở"). Giao diện làm ở B1b.
- Bảng `boost_orders`: RLS bật, client không có quyền trên bảng, đọc qua RPC. Cột chính: survey_id, buyer_id, packs 1 đến 5, points_per_turn, turns, unit_price_vnd (`fn__turn_price` = 45.000 / số lượt một gói: 1.500, 3.000, 4.500đ), amount_vnd = turns × đơn giá, status, supply_snapshot, transfer_code (FB + 6 ký tự, duy nhất), qr_expires_at, bank_ref (duy nhất), received_vnd, delivery_ends_at, delivered_turns, refund_vnd, refund_ref.
- Trạng thái đơn: supply_check (form có câu sàng lọc, chờ quản trị kiểm tra cung) · supply_failed · awaiting_payment (QR 25 phút từ QR1, `app_config.boost_qr_minutes`; trước đó 24 giờ) · payment_expired · awaiting_confirm (người mua đã bấm "Tôi đã chuyển khoản") · payment_mismatch (kết thúc, hoàn đủ số đã nhận) · delivering · awaiting_settlement · refund_due · completed · cancelled (QR1: người mua hoặc quản trị hủy khi đơn còn supply_check hoặc awaiting_payment; kết thúc, không đụng xu hay tiền).
- Cung: `fn__boost_supply(survey, turns) → jsonb {eligible, required, factor, order_turns, open_paid_slots, active_days, screening_questions, upper_bound, computed_at}`. eligible đếm người điền thật (đã onboard, không phải nhóm, không phải tài khoản test, không phải người đăng, không bị loại trừ, khớp tiêu chí, chưa có lượt ở form, chưa bị sàng lọc ra, có bắt đầu lượt trong 3 ngày). Đạt khi eligible ≥ 2 × (số lượt đơn mới + suất Paid còn trống của các đơn đang giao). Trượt thì đơn supply_failed và ghi events `offer_blocked`.
- Trần hệ thống 5 gói cùng lúc (`app_config.boost_system_cap`), đếm awaiting_payment còn hạn QR, awaiting_confirm, delivering. Vượt thì FB023. Khóa advisory `fillback:boost_cap` khi cấp QR.
- Nguồn lượt: `turns.source` ('free' hoặc 'paid') và `turns.order_id`, gán lúc bấm Bắt đầu, trigger `turns_source_locked` không cho đổi (FB002). Suất Paid dùng trước, hết suất Paid mới dùng quỹ Free. `fund_free_points` chỉ còn đếm lượt Free. `fn__boost_left(survey)` = tổng suất Paid còn trống của các đơn đang giao chưa hết hạn giao.
- Lượt Paid được chấp nhận: hệ thống cấp 2 dòng `paid_grant` cho người điền, `paid:<lượt>:base` (xu cơ bản) và `paid:<lượt>:bonus` (bằng xu cơ bản), mỗi dòng một lô earned 24 tháng; quỹ form và ví người mua không bị trừ. `point_transactions.order_id` ghi đơn nguồn.
- RPC authenticated (người mua): `fn_create_boost_order(p_survey_id, p_packs default 1) → jsonb` (form của mình, đang mở hoặc tạm dừng, hạn chót chưa qua; bấm lại trả đơn đang chờ kèm `existing: true`; FB003, FB004, FB002, FB023) · `fn_mark_order_paid(p_order_id) → jsonb` (bấm lại không đổi gì; QR hết hạn FB002) · `fn_my_boost_orders() → jsonb[]`.
- RPC quản trị (dòng đầu fn__require_admin, FB015; đơn của chính mình FB016; mỗi thao tác ghi audit_log): `fn_admin_review_supply(p_order_id, p_pass, p_note)` · `fn_admin_confirm_order(p_order_id, p_bank_ref)` (cộng lượt vào mục tiêu form đúng 1 lần, xác nhận lại trả `duplicate: true`; giao tới min(7 ngày, hạn chót)) · `fn_admin_payment_mismatch(p_order_id, p_received_vnd, p_note)` · `fn_admin_mark_refunded(p_order_id, p_refund_ref)` (lặp lại trả `already_refunded`) · `fn_admin_list_orders(p_limit default 100)`.
- QR1 (12/12): `fn_cancel_boost_order(p_order_id) → jsonb` (authenticated, chỉ người mua; supply_check hoặc awaiting_payment kể cả QR quá hạn mà cron chưa chuyển; đã hủy thì trả lại đơn; từ awaiting_confirm trở đi FB002; đơn người khác FB003; ghi audit_log `boost_order_cancelled`) · `fn_admin_cancel_order(p_order_id, p_reason) → jsonb {result: cancelled | already_cancelled}` (fn__require_admin, lý do 5 đến 500 ký tự FB004, không có luật SELF_REVIEW, không báo người mua). `fn_admin_payment_mismatch` nhận thêm đơn cancelled. `fn_admin_list_orders` trả thêm `cancelled_at`. Cột mới `boost_orders.cancelled_at`; ràng buộc trạng thái đặt tên cố định `boost_orders_status_check`. `app_config.boost_qr_hours` bỏ dùng. Đơn cancelled không tính vào trần 5 gói, FB033, FB034 hay thẻ TT3. Giao diện coi awaiting_payment quá `qr_expires_at` là hết hạn ngay (`effectiveStatus` trong lib/boost.ts).
- Tác vụ định kỳ `fn_run_boost_orders(p_secret) → jsonb {payments_expired, deliveries_closed, orders_settled, error}`, route /api/google-form/sync gọi sau fn_run_deadlines. QR quá hạn thì payment_expired; hết hạn giao, form đóng, qua hạn chót hoặc đủ lượt thì awaiting_settlement; khi mọi lượt Paid của đơn đã có kết quả cuối (lượt bị từ chối đã qua 48 giờ khiếu nại) thì quyết toán: hoàn (turns − lượt Paid được chấp nhận) × đơn giá, refund_due hoặc completed. Chạy lại không quyết toán lần hai.
- Mục tiêu form không giảm sau quyết toán. Lượt Paid bị từ chối khi đơn còn giao thì suất trả về đơn; khi đơn đã chờ quyết toán thì lượt đó tính vào tiền hoàn.
- Đã bỏ luồng cũ (xu mua vào quỹ): fn_create_purchase_request, fn_mark_purchase_submitted, fn_my_purchase_requests, fn_admin_list_purchases, fn_admin_confirm_purchase, fn_admin_cancel_purchase, fn_admin_list_refunds, fn_admin_mark_refunded(uuid), trigger boost_bonus. Bảng purchase_requests giữ lại để đối chiếu, đơn chưa trả bị hủy.
- `fn_admin_metrics.purchases` đọc boost_orders: paid và revenue_vnd đếm đơn từ delivering trở đi, thêm refund_vnd; waiting đếm supply_check, awaiting_payment, awaiting_confirm.

## 7d3. Giao diện Gói Tăng tốc · Batch B1b (thu tiền vẫn TẮT)
- Migration `20261207100000_b1b_admin_orders_detail.sql`: chỉ `create or replace fn_admin_list_orders`, giữ nguyên quyền (authenticated, dòng đầu fn__require_admin). Mỗi đơn trả thêm `screening_questions` (mảng, rỗng là `[]`), `target_criteria` (object, rỗng là `{}`), `share_slug`, `survey_status`, `deadline` để người trực kiểm tra cung không phải mở form.
- /pricing chỉ đến được từ 3 thẻ chào bán (thiếu xu khi gửi duyệt, dưới 72 giờ chưa đạt 70%, tạm dừng vì hết suất). Đã gỡ lối vào ở thanh bên, Tài khoản, Cài đặt, Ví. Trang Tài khoản chỉ hiện dòng "Đơn Gói Tăng tốc của bạn" khi người dùng đã có đơn (link /pricing#orders).
- Cờ tắt: /pricing hiện "Fillback đang miễn phí" và danh sách đơn cũ (nếu có), không có nút mua. Cờ bật mà thiếu 4 biến NEXT_PUBLIC_BANK_* thì khóa nút mua.
- Bảng mua (components/boost/buy-sheet.tsx) gọi `fn_create_boost_order`; mã QR (order-pay.tsx) tạo từ đơn database trả về: số tiền `amount_vnd`, nội dung `transfer_code`, đếm ngược tới `qr_expires_at`; nút "Tôi đã chuyển khoản" gọi `fn_mark_order_paid`. Link "Mở lại mã QR" là `/pricing?order=<id>`.
- Trang quản trị: components/account/admin-orders.tsx, 5 tab (kiểm tra cung, chờ xác nhận tiền, đang giao, cần hoàn tiền, đã xong), gọi 4 RPC quản trị của B1a; đơn của chính mình ẩn nút.
- `rpc()` trong lib/cqcl.ts ném `RpcError` có `code` (FBxxx) để giao diện phân biệt FB002, FB003, FB023.
- /dev/b1b: trang minh họa bằng dữ liệu mẫu, không gọi database, chỉ chạy khi `npm run dev`; bản build production trả 404.

## 7d4. Chính sách thanh toán và hoàn tiền · Batch B2 (không có migration)
- Trang công khai /legal/refund (app/legal/refund/page.tsx), dùng chung layout với /legal/terms và /legal/data-notice. 7 mục: thứ được bán, giá, thời gian giao lượt, quyết toán, công thức tiền hoàn, thời hạn hoàn tiền, kênh liên hệ. Mỗi mục còn chỗ trống "[Nhóm điền]" kèm dòng hướng dẫn và nguồn trong Product Document; điền xong thì dòng hướng dẫn tự ẩn.
- Còn bất kỳ chỗ "[Nhóm điền]" nào thì trang có `robots: noindex, nofollow` và nhãn "Bản nháp".
- Link: trang Cài đặt, nhóm Pháp lý (chỉ khi NEXT_PUBLIC_PAID_ENABLED bật); bảng mua dưới nút "Tiếp tục" và bước QR dưới nút "Tôi đã chuyển khoản" (mở tab mới, `REFUND_POLICY_HREF` trong lib/boost.ts).

## 7e. Thông báo trên web · Batch A7 (pilot chưa gửi email)
- Bảng `notifications (id, user_id, kind, title, body, link, read_at, created_at, dedupe_key unique)`: RLS bật, policy chỉ cho authenticated đọc dòng `user_id = auth.uid()`; client chỉ có quyền select, không insert, update, delete. link chỉ nhận đường dẫn nội bộ bắt đầu bằng `/`.
- `fn__notify(p_user, p_kind, p_title, p_body, p_link, p_dedupe) → boolean` · nội bộ, không grant cho client. `on conflict (dedupe_key) do nothing`: trả false khi khóa đã có, chạy lại sự kiện không tạo dòng trùng.
- Sự kiện và dedupe_key:
  - Trigger `surveys_notify` (after update of status, paused_reason): pending_review → open `survey:<id>:approved`; → returned `survey:<id>:returned:<epoch reviewed_at>` (kèm review_note); → rejected `survey:<id>:rejected` (kèm review_note); → paused unreconciled_48h `survey:<id>:paused48:<epoch now>`, link trang đối soát.
  - Trigger `turns_notify` (after update of status): → accepted `turn:<id>:accepted` (kèm số xu, link /wallet); → rejected `turn:<id>:rejected` (kèm lý do và hạn khiếu nại theo giờ VN, link /turns). Lượt đi từ disputed không báo ở đây.
  - Trigger `disputes_notify`: open → accepted hoặc rejected `dispute:<id>:result` (kèm số xu hoặc "quyết định cuối cùng", và ghi chú của nhóm vận hành).
  - fn_run_deadlines khối g: lượt pending_review qua T0 + 6 giờ, gom theo form, tối đa 1 thông báo mỗi 6 giờ mỗi form và chỉ khi có lượt mới qua mốc từ lần báo trước, `pending:<survey>:<lúc báo gửi của lượt mới nhất đã qua mốc>`; mốc 48 giờ nhắc người đăng cùng luật, `remind48:<survey>:<...>`, bỏ qua form đang tạm dừng unreconciled_48h (đã có thông báo tạm dừng).
  - Trigger bắt lỗi riêng (raise warning): thông báo lỗi không làm hỏng thao tác chính.
- RPC authenticated: `fn_my_notifications(p_limit int default 50) → jsonb[]` (mới nhất trước, tối đa 200); `fn_notifications_unread() → int`; `fn_mark_notifications_read(p_ids bigint[] default null) → int` (null là đánh dấu hết; id của người khác bị bỏ qua; FB003 nếu chưa đăng nhập).
- Giao diện: chuông `components/notification-bell.tsx` ở cột trái (máy tính) và thanh trên (điện thoại), đọc lại số chưa đọc mỗi lần đổi trang; trang /notifications, bấm thông báo thì đánh dấu đã đọc và mở link; nút "Đánh dấu đã đọc hết".

## 7f. Xuất dữ liệu quản trị · Batch EX1, EX2
- `fn_admin_export(p_kind text, p_scope text default 'real') → jsonb {kind, scope, generated_at, columns, rows, truncated}` · RPC authenticated, dòng đầu gọi fn__require_admin (FB015); loại hoặc phạm vi sai FB004. 9 loại: tong_hop, nguoi_dung, form, luot_dien, so_xu, khieu_nai, don_goi, gop_y, nhat_ky. Phạm vi 'real' bỏ tài khoản thành viên nhóm, tài khoản test, form test, form seed; tong_hop luôn 'real', nhat_ky luôn 'all'. Mỗi lần xuất ghi 1 dòng audit_log `admin_export`. Route `/api/admin/export` đổi sang CSV hoặc ZIP 9 file; mô tả cột ở `EXPORT_DEFS` (lib/admin-export.ts), tên cột khớp từng chữ với `columns`.
- Quy tắc thêm cột: chỉ THÊM vào cuối, không đổi tên hay thứ tự cột cũ.
- EX2 (12/12), chỉ đọc. Gia hạn có hiệu lực = dòng `survey_extensions` có status `applied` hoặc `approved`; thời điểm có hiệu lực = `coalesce(reviewed_at, created_at)`. Đăng lại = cùng người đăng có từ 2 form cùng `surveys.form_key` (kể cả form đã bỏ), đếm trong phạm vi đang xuất.
  - form, 8 cột cuối: `so_lan_gia_han`, `so_lan_gia_han_dong` (before_status = closed), `luot_them_gia_han`, `gia_han_dau_luc`, `so_yeu_cau_gia_han_sua` (kind review, mọi trạng thái), `luot_duyet_sau_gia_han` (lượt accepted có decided_at sau lần gia hạn đầu, trống nếu chưa gia hạn), `so_lan_rut_ve_nhap` (audit_log survey_withdraw), `so_form_cung_ma` (trống nếu form_key null).
  - nguoi_dung, 3 cột cuối: `so_form_da_gia_han`, `so_lan_gia_han`, `so_lan_dang_lai_cung_ma` (tổng số form cùng mã trừ 1, với mỗi mã có từ 2 form). Người chưa gia hạn là 0, không trống.
  - tong_hop: khối "Gia hạn và đăng lại" ngay sau "Số liệu nền", mã EXT1 tới EXT8 (không dùng GH1 tới GH8 vì trùng tên batch Gia hạn): EXT1 form đã gia hạn / form thật đã mở (c08); EXT2 tổng lần gia hạn; EXT3 lần gia hạn khi đã đóng / EXT2; EXT4 form có lượt được chấp nhận sau gia hạn / form đã gia hạn; EXT5 yêu cầu kèm sửa (ghi chú tách duyệt, trả về, từ chối, chờ, đã rút); EXT6 người đăng có gia hạn / người đăng có form thật đã mở; EXT7 người đăng lại cùng link / người đăng có form thật đã gửi duyệt (c07); EXT8 người đăng từ 2 form thật đã gửi duyệt / cùng mẫu số EXT7. Không ngưỡng: `chieu`, `nguong` trống, `dat` = tham_chieu (mẫu số 0 thì khong_co_so). Khối riêng "Theo ngày (gia hạn)" ở cuối: `gia_han_trong_ngay`, `rut_form_trong_ngay` (khối "Theo ngày" của EX1 giữ 5 dòng mỗi ngày).
  - Hàm nội bộ mới (không cấp cho client): `fn__export_gia_han_dem()`, `fn__export_gia_han_kpi(jsonb)`, `fn__export_gia_han()`, `fn__export_tong_hop_ex2()`. `fn__export_tong_hop()` của EX1 không sửa.
  - `docs/sql/tt-theo-doi.sql` TT33 tới TT40: cùng định nghĩa, chỉ đọc.

## 8. Component StartTurnPanel · Hạo viết · gắn vào trang /s/[share_slug] của Uyên
File: components/participant/start-turn-panel.tsx
```
type StartTurnPanelProps = {
  surveyId: string;
  points: 1 | 2 | 3; // Ngắn 3–5 phút = 1, Vừa 6–10 = 2, Dài 11–15 = 3 (migration growth_features)
  minutes: number;
  screeningQuestions: { id: string; text: string }[];
  isLoggedIn: boolean;
  isOwner: boolean;
};
```
Hiện câu sàng lọc → gọi fn_start_turn → mở form_url ở tab mới → hiện nút "Tôi đã gửi form" (fn_report_submitted).
Chưa đăng nhập thì nút Tham gia dẫn tới /login?next=/s/<slug>.

## 9. Mã lỗi
Batch B2 (05/12/2026) đổi lớp mã từ PT sang FB, giữ nguyên số (PT005 thành FB005). Lý do: PostgREST đọc SQLSTATE `PTxyz` thành HTTP status xyz, nên PT001 đến PT021 thành status 1 đến 21, cổng mạng Supabase cắt kết nối (502) và mất câu báo lỗi. Lớp FB không có nghĩa riêng với PostgREST nên trả HTTP 400, `code` là FBxxx, `message` là "MÃ_CHỮ: câu báo lỗi". Các file migration trước B2 vẫn ghi PT0xx: chép hàm từ file cũ sang migration mới thì phải đổi thành FB0xx (test E1 của b2_error_codes_test.sql bắt chỗ sót). Không dùng lại lớp PT.

| Mã | SQLSTATE | Câu hiện cho người dùng |
|---|---|---|
| INSUFFICIENT_POINTS | FB001 | Không đủ điểm để giữ trước cho bài |
| INVALID_STATE | FB002 | Bài hoặc lượt không ở trạng thái cho phép thao tác này |
| NOT_OWNER | FB003 | Bạn không có quyền với mục này |
| MISSING_FIELDS | FB004 | Còn thiếu thông tin bắt buộc |
| OPEN_LIMIT_REACHED | FB005 | Mỗi tài khoản chỉ có 1 form chờ duyệt, đang mở hoặc tạm dừng |
| PROFILE_INCOMPLETE | FB006 | Bạn cần hoàn tất hồ sơ trước |
| SURVEY_NOT_OPEN | FB007 | Bài đang tạm dừng hoặc đã đóng |
| OWN_SURVEY | FB008 | Bạn không thể điền bài của chính mình |
| EXCLUDED_MEMBER | FB009 | Thành viên nhóm không điền bài của nhóm mình |
| ALREADY_TAKEN | FB010 | Bạn đã tham gia bài này |
| SCREENED_OUT | FB011 | Bạn chưa phù hợp với tiêu chí của bài này |
| FUND_EXHAUSTED | FB012 | Bài vừa hết lượt, mời bạn chọn bài khác |
| REASON_NOT_ALLOWED | FB013 | Lý do từ chối này không áp dụng cho bài |
| CONSENT_REQUIRED | FB014 | Bạn cần đồng ý Điều khoản và Thông báo xử lý dữ liệu để tiếp tục |
| NOT_ADMIN | FB015 | Bạn không có quyền quản trị |
| SELF_REVIEW | FB016 | Bạn không thể xử lý việc liên quan đến chính mình |
| DISPUTE_WINDOW_CLOSED | FB017 | Đã hết hạn khiếu nại |
| CRITERIA_MISMATCH | FB018 | Hồ sơ của bạn chưa khớp tiêu chí đối tượng của bài |
| SURVEY_OPEN_NEEDS_FUND | FB019 | Lỗi kỹ thuật: mở bài phải qua hàm duyệt |
| APPEND_ONLY | FB020 | Lỗi kỹ thuật: sổ điểm không cho sửa |
| DEADLINE_TOO_LATE | FB021 | Hạn chót không được muộn hơn mốc app_settings.max_deadline |
| ALREADY_APPEALED | FB022 | Lượt này đã khiếu nại, mỗi lượt chỉ khiếu nại 1 lần |
| BOOST_CAP_REACHED | FB023 | Hệ thống đang giao đủ số gói Tăng tốc cho phép, chưa nhận thêm đơn |
| WITHDRAW_LIMIT | FB024 | Bạn đã rút lại form này 5 lần trong 24 giờ (Batch ED1) |
| DUPLICATE_ACTIVE | FB025 | Form trùng link với form khác của chính mình đang chờ duyệt, đang mở hoặc tạm dừng; details = id form đó (Batch FD1) |
| DUPLICATE_DRAFT | FB026 | Đã có form cùng link ở Nháp hoặc Trả về; details = id form đó (Batch FD1) |
| DUPLICATE_OTHER | FB027 | Link form đang được tài khoản khác đăng (Batch FD1) |
| FILLED_BEFORE | FB028 | Đã điền form này ở một đợt trước nên không điền lại được (Batch FD1) |

Bản ghi không tìm thấy: với người dùng trả FB003 để không lộ bản ghi có tồn tại hay không; với quản trị trả FB002.

## 10. Kiểm tra quyền sau mỗi lần push
Hàm mà anon hoặc authenticated gọi được, phải khớp đúng danh sách RPC đã công bố:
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
Bảng và view (quyền theo cột chỉ thấy qua has_any_column_privilege):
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

## 11. Lịch sử
- 27/11/2026 · 1.0: bản đầu, theo bản chốt 1.2 và góp ý của Uyên.
- 28/11/2026 · 1.1: bịt quyền mặc định; trigger tạo hồ sơ, fn_accept_terms, fn_complete_onboarding; danh mục schools và major_groups; mã trường không bắt buộc; mã lỗi SQLSTATE PT001–PT020 (Batch B2 đổi thành FB); quy tắc khóa dòng và chống trùng; khóa điểm lượt bị từ chối trong 48 giờ khiếu nại (dispute_until, lệch bản chốt 1.2, chờ ghi bản 1.3); ops_reasons; release_seq; mở lại lượt hết giờ; chặn hồ sơ không khớp tiêu chí; câu sàng lọc tối đa 2 trong pilot; v_my_wallet đổi sang security_invoker.
- 28/11/2026 · 1.2: chữ ký ledger_post và quy tắc chống trùng; release_from_fund trả thêm release_seq và hoàn phần lô hết hạn muộn nhất trước. Thân 4 hàm điểm ở migration 5, kiểm thử ở supabase/manual-tests/wallet_core_test.sql.
- 29/11/2026 · 1.3: quy tắc khóa ví của chủ lô trước khi đổi point_batches (góp ý Uyên ở PR #2); file kiểm thử M6 tự bọc begin/rollback.
- 29/11/2026 · 1.4: thân fn_start_turn, fn_report_submitted, fn_reconcile, fn_accept_turns ở migration 6, kiểm thử ở supabase/manual-tests/participant_core_test.sql; fn_start_turn trả resumed khi lượt còn giờ giữ chỗ; fn_reconcile thêm already_decided; skipped của fn_accept_turns có NOT_FOUND, NOT_OWNER, INVALID_STATE, SELF_REVIEW, ALREADY_DECIDED; fn_reject_turn để sau Final Demo.
- 30/11/2026 · 1.5: migration poster_core (Uyên) — fn_submit_survey, fn_review_survey, trigger surveys_reset_approved_minutes, fn_close_survey, fn_refresh_survey_status (M3, M7-01); thêm fn_save_survey_draft và fn_my_surveys ngoài bản chốt ban đầu.
- 05/12/2026 · Batch B2: mã lỗi SQLSTATE đổi từ PT0xx sang FB0xx (migration b2_error_codes đổi trong thân các hàm đang chạy), sửa lỗi 502 khi hàm báo lỗi.
- 05/12/2026 · Batch B2 bổ sung: trả lại errcode FB019 cho trigger tg_surveys_guard_open (growth_features làm rơi mất), để fn_review_survey trả form về fund_not_enough thay vì báo lỗi.
- 06/12/2026 · Batch A4: khiếu nại (bảng disputes, fn_submit_appeal, fn_ops_resolve_appeal, fn_admin_list_disputes); trigger turns_dispute_until khóa xu lượt bị từ chối 48 giờ; fn_run_deadlines đọc disputes và thêm khối f; mã FB022.
- 06/12/2026 · Batch A5: 5 hàm hàng chờ fn_admin_queue_*, fn_admin_review_survey (duyệt form trên web theo checklist 6 bước), fn_ops_decide_turn (mốc 120 giờ).
- 06/12/2026 · Batch A6: bảng events, fn_track, thẻ Gói Tăng tốc sắp mở ở 3 thời điểm, fn_admin_metrics thêm offers.
- 06/12/2026 · Batch A7: bảng notifications, fn__notify, 3 trigger thông báo, fn_run_deadlines thêm khối g (lượt chờ 6 giờ, nhắc 48 giờ), chuông và trang /notifications.
- 07/12/2026 · Batch B1a: Gói Tăng tốc bán lượt (bảng boost_orders, turns.source và order_id, ledger_type paid_grant, 5 RPC quản trị, 3 RPC người mua, fn_run_boost_orders), bỏ luồng mua xu cũ, mã FB023. Thu tiền vẫn tắt.
- 07/12/2026 · Batch B1b: giao diện Gói Tăng tốc (bảng mua, mã VietQR, đơn của tôi, dải tiến độ trên thẻ form, 5 tab quản trị), fn_admin_list_orders trả thêm câu sàng lọc và tiêu chí. Gỡ lối vào /pricing ngoài 3 thẻ chào bán. Thu tiền vẫn tắt.
- 07/12/2026 · Batch B2: trang khung /legal/refund (Chính sách thanh toán và hoàn tiền, 7 chỗ "[Nhóm điền]"), link ở Cài đặt khi bật thu tiền và trong luồng mua gói. Không có migration.
- 06/12/2026 · Batch B2 (bổ sung): nhóm điền đủ 7 mục /legal/refund; trang hết nhãn "Bản nháp" và hết noindex.
- 12/12/2026 · Batch QR1: mã QR 25 phút (boost_qr_minutes), trạng thái đơn cancelled, fn_cancel_boost_order, fn_admin_cancel_order; màn QR có nút X, "Để sau", "Hủy đơn này".
- 12/12/2026 · Batch EX2: fn_admin_export thêm 8 cột form, 3 cột nguoi_dung, khối KPI "Gia hạn và đăng lại" (EXT1 tới EXT8, không ngưỡng) và "Theo ngày (gia hạn)" (mục 7f).
- 09/12/2026 · Batch FD1: mã form (surveys.form_key), chặn form trùng link khi gửi duyệt và khi duyệt (FB025, FB026, FB027), bỏ form Nháp/Trả về (surveys.discarded_at, fn_discard_survey), chặn điền lại ở đợt sau (FB028), fn_my_duplicate_form, fn_admin_list_surveys thêm duplicates và discarded_at.
