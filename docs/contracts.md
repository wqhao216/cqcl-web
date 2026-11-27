# Contracts · Có Qua Có Lại MVP · theo bản chốt 1.2

File này là nguồn chuẩn cho tên bảng, trạng thái, tên hàm, tham số và kiểu trả về.
Muốn đổi: sửa file này trong PR trước, nhắn người kia, rồi mới sửa code.

## 0. Quy ước
- Client gọi hàm: `supabase.rpc('fn_ten_ham', { p_tham_so: ... })`. Tham số luôn có tiền tố `p_`.
- Hàm báo lỗi bằng `MA_LOI: mô tả`. Client lấy phần trước dấu `:` trong `error.message` để hiện câu tiếng Việt.
- "Nội bộ" = chỉ gọi được từ hàm khác trong database. Client gọi sẽ bị từ chối.
- Client không bao giờ insert hoặc update: point_*, wallets, fund_allocations, turns, screening_results, audit_log và cột status của surveys.
- "Trong ngày" (ngưỡng 20 lượt) tính theo giờ Asia/Ho_Chi_Minh.
- Duyệt bài trước 02/12: chạy `select public.fn_review_survey(...)` trong SQL Editor. Không sửa status trong Table Editor (trigger sẽ chặn).

## 1. Bảng và quyền của client
| Bảng / view | Một dòng là | Client được |
|---|---|---|
| profiles | 1 người dùng | đọc của mình; sửa trường hồ sơ (không sửa is_admin, restricted, school_verified, mốc đồng ý) |
| surveys | 1 bài | đọc bài của mình; tạo Nháp; sửa nội dung khi Nháp hoặc Trả về |
| turns | 1 lượt | người điền đọc lượt của mình |
| v_poster_turns | 1 lượt của bài mình đăng | người đăng đọc; không có filler_id |
| fund_allocations | phần quỹ bài lấy từ 1 lô | đọc phần mình góp |
| wallets, point_batches, point_transactions | ví, lô điểm, sổ cái | đọc của mình |
| v_my_wallet | 1 dòng tổng hợp ví | available, starter_locked, starter_expires_at, held_in_funds |
| screening_results | 1 lần trả lời câu sàng lọc | đọc của mình |
| audit_log | 1 thao tác quản trị | không |

### Trạng thái bài (survey_status)
| Giá trị | Nhãn hiển thị | Hàm được đổi sang trạng thái này |
|---|---|---|
| draft | Nháp | client khi tạo; fn_submit_survey khi thiếu điểm |
| pending_review | Chờ duyệt | fn_submit_survey |
| returned | Trả về | fn_review_survey |
| rejected | Từ chối duyệt | fn_review_survey |
| open | Đang mở | fn_review_survey (sau hold_to_fund), fn_refresh_survey_status |
| paused | Tạm dừng (insufficient_fund hoặc unreconciled_48h) | fn_refresh_survey_status |
| closed | Đã đóng (quota_met, deadline, owner_closed, refund_7day) | fn_close_survey |

### Trạng thái lượt (turn_status)
filling Đang điền · hold_expired Hết giờ giữ chỗ · pending_review Chờ đối soát · accepted Được chấp nhận ·
rejected Bị từ chối · ops_review Chờ nhóm vận hành · disputed Tranh chấp.
Điểm của lượt bị khóa trong quỹ khi lượt ở filling (còn trong 60 phút), pending_review, ops_review, disputed.

### Lý do từ chối (reject_reason)
code_not_found (1, bài nào cũng có) · criteria_mismatch (2) · attention_check_failed (3, chỉ khi has_attention_check).

## 2. Cấu trúc JSON
- target_criteria: `{"schools": ["UEH","UFM"], "years": [3,4], "major_groups": ["III"]}`.
  Khóa thiếu hoặc mảng rỗng = không giới hạn. Mã trường: UEH, UFM, UEL, HUB, FTU2, OTHER.
- screening_questions: `[{"id": "q1", "text": "Bạn đang đi làm thêm?", "pass_answer": true}]`.
  1 đến 2 câu, người có Gói Tăng tốc tối đa 3. pass_answer không bao giờ trả xuống trình duyệt người điền.
- p_answers của fn_start_turn: `{"q1": true, "q2": false}`.

## 3. Hàm điểm · Hạo viết · nội bộ
### hold_to_fund(p_survey_id uuid, p_amount int, p_reference text) → jsonb
- Việc làm: trừ p_amount điểm từ ví người đăng, lô gần hết hạn trước; ghi fund_allocations theo từng lô; ghi 1 dòng sổ loại hold, amount âm.
- Không đổi status bài. Hàm gọi tự đổi status sau khi hàm này chạy xong.
- p_reference: `survey:<id>:open` khi mở bài; `survey:<id>:topup:<n>` khi tăng số lượt (M3-04).
- Trả về: `{"duplicate": false, "held": 80, "fund_remaining": 80}`. Cùng p_reference gọi lại: `{"duplicate": true, ...}`, không trừ thêm.
- Lỗi: INSUFFICIENT_POINTS (mô tả có số còn thiếu), INVALID_STATE (bài không ở pending_review, open hoặc paused).
- Ai gọi: fn_review_survey (Uyên), fn_edit_open_survey (Uyên, M3-04).

### release_from_fund(p_survey_id uuid) → jsonb
- Việc làm: trả toàn bộ điểm còn trống trong quỹ (fund_free_points) về đúng lô gốc của người đã góp. Lô gốc đã quá hạn thì tạo lô refund_extension hạn 30 ngày. Mỗi người góp nhận 1 dòng sổ loại release.
- Điểm đang khóa cho lượt chờ đối soát vẫn ở lại quỹ.
- Gọi bao nhiêu lần cũng được: lần sau không còn gì thì trả `{"released": 0}`.
- Trả về: `{"released": 10}`.
- Ai gọi: fn_close_survey (Uyên); fn_refresh_survey_status khi bài đã đóng mà quỹ còn điểm trống, ví dụ lượt bị từ chối sau khi đóng (Uyên); M8-05.

### credit_purchase(p_user_id uuid, p_payment_ref text) → jsonb
- Việc làm: tạo lô purchased 100 điểm, hạn 12 tháng; ghi 1 dòng sổ loại purchase, mã tham chiếu `payment:<p_payment_ref>`.
- p_payment_ref là nội dung chuyển khoản riêng của giao dịch.
- Trả về: `{"duplicate": false, "batch_id": "...", "points": 100}`. Cùng p_payment_ref gọi lại thì không cộng thêm.
- Ai gọi: chỉ fn_confirm_payment (Uyên, M8-04), sau khi nhóm vận hành đối chiếu sao kê.

### Hàm đọc
- wallet_available(p_user_id uuid) → int: điểm dùng được, đã trừ điểm khóa và lô quá hạn.
- has_active_boost(p_user_id uuid) → boolean: còn Gói Tăng tốc trong hạn, quyết định giới hạn 1 hay 3 bài.
- fund_free_points(p_survey_id uuid) → int: điểm trong quỹ trừ điểm đang khóa cho lượt.

### ledger_post
Hàm ghi sổ cấp thấp, chỉ dùng bên trong các hàm trên. Uyên không gọi trực tiếp.

## 4. Hàm Uyên viết
### fn_refresh_survey_status(p_survey_id uuid) → void · nội bộ · M7-01
Nơi duy nhất tự đổi Đang mở ↔ Tạm dừng và tự đóng bài:
1. open và fund_free_points < points_per_turn → paused, insufficient_fund.
2. paused vì insufficient_fund và quỹ đủ lại → open.
3. open và có lượt pending_review với submitted_at quá 48 giờ mà last_paste_at rỗng hoặc trước submitted_at → paused, unreconciled_48h.
4. paused vì unreconciled_48h và không còn lượt nào như ở bước 3 → open.
5. Số lượt accepted ≥ turns_needed → fn_close_survey(quota_met). Quá deadline → fn_close_survey(deadline).
6. closed và fund_free_points > 0 → release_from_fund.
Hạo gọi ở cuối fn_start_turn, fn_report_submitted, fn_reconcile, fn_accept_turns, fn_reject_turn. M9 gọi mỗi giờ.

### fn_submit_survey(p_survey_id uuid) → jsonb · RPC · M3-02
- Kiểm tra: đúng chủ bài; bài ở draft hoặc returned; đủ trường bắt buộc; deadline sau hiện tại; ack_72h_rule = true;
  có 1 đến 2 câu sàng lọc (3 nếu has_active_boost); số bài pending_review, open, paused hiện có < 1 (3 nếu has_active_boost).
- Đủ điểm (wallet_available ≥ turns_needed × expected_points): chuyển pending_review, trả `{"result": "pending_review"}`.
- Thiếu điểm: chuyển hoặc giữ draft, trả `{"result": "insufficient_points", "needed": 80, "available": 32, "shortfall": 48}`.
- Lỗi: NOT_OWNER, INVALID_STATE, MISSING_FIELDS, OPEN_LIMIT_REACHED.

### fn_review_survey(p_survey_id uuid, p_decision text, p_approved_minutes int, p_reason text) → jsonb · M3-03
- Trước 02/12 chỉ chạy trong SQL Editor (lúc đó auth.uid() là null). Từ M12, người có is_admin gọi; không duyệt bài của chính mình.
- p_decision: approve | return | reject.
- approve, theo đúng thứ tự: (1) ghi approved_minutes; (2) gọi hold_to_fund(id, turns_needed × points_per_turn, 'survey:<id>:open');
  (3) chuyển open, tạo share_slug 8 ký tự, ghi opened_at, reviewed_by, reviewed_at; (4) ghi audit_log.
  Nếu bước 2 báo INSUFFICIENT_POINTS (mức điểm chốt cao hơn dự kiến): chuyển returned, review_note ghi số điểm cần bổ sung.
- return hoặc reject: bắt buộc p_reason, ghi vào review_note.

### fn_close_survey(p_survey_id uuid, p_reason close_reason) → jsonb · RPC cho owner_closed, nội bộ cho các lý do khác · M7-01
Chuyển closed, ghi closed_at và close_reason, gọi release_from_fund. Trả `{"released": n}`.

### fn_list_surveys_for_me() và fn_get_survey_by_slug(p_slug text) · M4-01, M4-02
Uyên tự định cấu trúc trả về, chỉ cần không trả pass_answer, form_url, prefill_url, poster_id.
fn_get_survey_by_slug cấp quyền cho cả anon (trang công khai). Bài không tồn tại hoặc đã đóng → trả null để trang hiện "Không tìm thấy bài".

## 5. RPC vòng lõi · Hạo viết · Uyên gọi trên trang
### fn_start_turn(p_survey_id uuid, p_answers jsonb) → jsonb · M5-01
- Đạt sàng lọc: `{"result": "started", "turn_id": "...", "code": "K7M2QX", "form_url": "<link điền sẵn đã thay CQCLCODE>", "hold_until": "...", "points": 2}`.
- Không đạt: `{"result": "screened_out"}`, ghi screening_results, không tạo lượt.
- Lỗi: PROFILE_INCOMPLETE, SURVEY_NOT_OPEN, OWN_SURVEY, EXCLUDED_MEMBER, ALREADY_TAKEN, SCREENED_OUT, FUND_EXHAUSTED.

### fn_report_submitted(p_turn_id uuid) → jsonb · M5-02
`{"result": "pending_review", "flags": ["speed", "over_daily"]}` hoặc `{"result": "late_unrecorded"}` khi báo muộn mà quỹ đã hết.

### fn_reconcile(p_survey_id uuid, p_codes text[]) → jsonb · M5-03
```
{
  "matched":         [{"turn_id", "code", "points", "submitted_at"}],
  "matched_flagged": [{"turn_id", "code", "points", "submitted_at", "flags": ["speed"]}],
  "late_recorded":   [{"turn_id", "code", "points"}],
  "late_unrecorded": [{"code"}],
  "not_found":       [{"turn_id", "code", "submitted_at"}],
  "duplicates":      [{"code", "rows": 2}],
  "ignored": 3
}
```
- Mã được chuẩn hóa: bỏ khoảng trắng, viết hoa.
- Mã lặp vẫn tính 1 lượt trong matched; duplicates chỉ dùng để nhắc người đăng xóa dòng thừa.
- Ô trống và mã không thuộc bài cộng vào ignored.
- Nút "Chấp nhận tất cả mã khớp" = fn_accept_turns(matched + late_recorded). Không gồm matched_flagged.

### fn_accept_turns(p_turn_ids uuid[]) → jsonb · M5-04
`{"accepted": ["..."], "skipped": [{"turn_id": "...", "reason": "ALREADY_DECIDED"}]}`. Gọi lại cùng danh sách không cộng điểm thêm.

### fn_reject_turn(p_turn_id uuid, p_reason reject_reason, p_note text default null) → void · M5-04
Lỗi: REASON_NOT_ALLOWED, INVALID_STATE.

## 6. Component StartTurnPanel · Hạo viết · gắn vào trang /s/[share_slug] của Uyên
File: components/participant/start-turn-panel.tsx
```
type StartTurnPanelProps = {
  surveyId: string;
  points: 1 | 2;
  minutes: number;
  screeningQuestions: { id: string; text: string }[];
  isLoggedIn: boolean;
  isOwner: boolean;
};
```
Hiện câu sàng lọc → gọi fn_start_turn → mở form_url ở tab mới → hiện nút "Tôi đã gửi form" (fn_report_submitted).
Chưa đăng nhập thì nút Tham gia dẫn tới /login?next=/s/<slug>.

## 7. Mã lỗi
| Mã | Câu hiện cho người dùng |
|---|---|
| PROFILE_INCOMPLETE | Bạn cần hoàn tất hồ sơ trước |
| NOT_OWNER | Bạn không phải người đăng bài này |
| INVALID_STATE | Bài hoặc lượt không ở trạng thái cho phép thao tác này |
| MISSING_FIELDS | Bài còn thiếu thông tin bắt buộc |
| OPEN_LIMIT_REACHED | Bạn đã có bài đang mở hoặc đang chờ duyệt |
| INSUFFICIENT_POINTS | Không đủ điểm để giữ trước cho bài |
| SURVEY_NOT_OPEN | Bài đang tạm dừng hoặc đã đóng |
| OWN_SURVEY | Bạn không thể điền bài của chính mình |
| EXCLUDED_MEMBER | Thành viên nhóm không điền bài của nhóm mình |
| ALREADY_TAKEN | Bạn đã tham gia bài này |
| SCREENED_OUT | Bạn chưa phù hợp với tiêu chí của bài này |
| FUND_EXHAUSTED | Bài vừa hết lượt, mời bạn chọn bài khác |
| REASON_NOT_ALLOWED | Lý do từ chối này không áp dụng cho bài |
| SURVEY_OPEN_NEEDS_FUND | Lỗi kỹ thuật: mở bài phải qua hàm duyệt |
| APPEND_ONLY | Lỗi kỹ thuật: sổ điểm không cho sửa |

## 8. Lịch sử
- 27/11/2026: bản đầu, theo bản chốt 1.2 và góp ý của Uyên.
