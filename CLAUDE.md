# Fillback (repo cqcl-web) · Bối cảnh cho Claude Code

## Dự án
Fillback là website giúp sinh viên tuyển người trả lời khảo sát Google Forms bằng cách trao đổi "xu": điền form của người khác để kiếm xu, dùng xu tuyển lượt cho form của mình. Sau này có thêm Gói Tăng tốc trả phí. Đây là MVP cho đợt pilot thật 06/12 đến 15/12/2026 (Free GO 06/12; Paid GO cũng mở 06/12 theo quyết định của nhóm, sớm hơn kế hoạch 09/12). Người dùng thật, xu thật, sau này có tiền thật. Sau pilot, Batch PX1 mở thêm tới 23:59 ngày 25/12/2026 cho người chấm; tài khoản mới sau 15/12 không có nhãn đặc biệt.

Stack: Next.js (App Router) + Supabase (Postgres, RLS, hàm security definer) + Vercel. Tên miền chính thức: https://fillback.io.vn; cqcl-web.vercel.app chỉ còn chuyển hướng (308) về tên miền này (Batch DM1, `lib/site-url.ts`, `proxy.ts`). Tác vụ định kỳ: pg_cron trong Supabase, job `fillback-deadlines` mỗi 5 phút gọi `public.fn__run_scheduled()` (Batch CRON). GitHub Actions `.github/workflows/fillback-sync.yml` chỉ còn chạy tay dự phòng (workflow_dispatch) qua `/api/google-form/sync`.

Người làm việc với em là Hạo (sinh viên năm 3, nền tảng code chưa vững). Sau mỗi batch, giải thích ngắn bằng tiếng Việt: mỗi thay đổi làm gì, vì sao đặt ở đó.

## Nguồn sự thật
1. Mục "Quy tắc sản phẩm" bên dưới (rút từ Product Document 1.0) là cao nhất.
2. Code hiện có trên main.
3. docs/contracts.md, docs/co-che-diem-va-goi.md, docs/ban-giao-03-12.md chỉ để tham khảo. Khi khác mục 1 thì theo mục 1.
Gặp chỗ quy tắc tự mâu thuẫn hoặc thiếu, mà chỗ đó đụng tới xu, tiền hay trạng thái lượt: DỪNG và hỏi, không tự đoán.

## Luật làm việc (bắt buộc)
- Không sửa file migration cũ. Mỗi batch đúng 1 file mới `supabase/migrations/<YYYYMMDDHHMMSS>_<ten>.sql`, dùng `create or replace`, `if not exists` để chạy lại không lỗi.
- Hàm mới: `security definer set search_path = ''`, ghi tên schema đầy đủ (`public.`), `revoke all ... from public, anon, authenticated` rồi chỉ `grant execute` đúng vai trò cần. Hàm quản trị gọi `public.fn__require_admin()` ở dòng đầu. Không mở quyền ghi bảng trực tiếp từ client; RLS luôn bật.
- Sổ xu: mọi thay đổi số dư chỉ qua `public.ledger_post`, có `reference_code` chống trùng. Không bao giờ update hoặc delete `point_transactions`. Không số dư âm, quỹ âm hay suất âm. Số lượt được chấp nhận của một form không vượt mục tiêu. Mọi thao tác chạy lại nhiều lần chỉ có tác động một lần.
- Mỗi batch viết 1 file test `supabase/manual-tests/<ten>_test.sql` theo kiểu các file test đang có (khối DO, sai thì raise exception, chạy xong ra "Success. No rows returned"), phủ đủ tiêu chí "Xong khi" của batch. Test phải tự dọn dữ liệu hoặc chạy trong transaction rollback.
- Không chạy `supabase db push`, `npm run gen:types`, `git push`, không merge. Được tạo nhánh và commit trong máy. Hạo tự đẩy code và chạy migration.
- Không đọc, in hay ghi giá trị bí mật (PLUGIN_SECRET, CRON_SECRET, khóa Google, khóa service role). Không thêm tiền tố NEXT_PUBLIC_ cho biến bí mật. Không commit `.env.local`. Robot Google Form giữ TẮT: không đặt GOOGLE_SA_EMAIL, GOOGLE_SA_PRIVATE_KEY, NEXT_PUBLIC_ROBOT_EMAIL.
- Thu tiền ĐANG BẬT từ 06/12 (nhóm quyết định; Hạo chạy Khối B trong `docs/sql/paid-go-switch.sql`). Batch code không tự đổi `NEXT_PUBLIC_PAID_ENABLED` hay `app_settings.paid_enabled`: bật hay tắt chỉ qua file công tắc đó và Vercel, do Hạo làm.
- Chữ trên giao diện: tiếng Việt, dùng "form", "xu", "Mã Fillback", "lượt". Không hiện "điểm" (nghĩa xu) hay "CQCL". Giờ theo Asia/Ho_Chi_Minh.
- Gọi RPC theo kiểu đang dùng trong `lib/cqcl.ts` (hàm `rpc`). Báo lỗi theo mã lỗi có sẵn trong `lib/errors.ts`, thêm mã mới vào đó nếu cần.
- Kết thúc mỗi batch phải chạy `npm run lint`, `npx tsc --noEmit`, `npm run build` và sửa cho sạch.

## Báo cáo cuối mỗi batch (đúng mẫu)
1. Tên nhánh, danh sách file đã thêm, sửa, xóa.
2. Hàm và bảng mới, quyền đã grant cho ai.
3. Giải thích ngắn từng thay đổi (vì sao).
4. Việc Hạo cần làm, ghi rõ nơi làm: [Supabase SQL Editor], [Terminal VS Code], [Vercel], [GitHub].
5. Điểm chưa chắc hoặc rủi ro, phần nào chưa làm.

## Quy tắc sản phẩm (rút từ Product Document 1.0)
Tài khoản và hồ sơ
- Đăng nhập Google. OTP tạm ẩn. Bước 18+ và đồng ý 2 văn bản đã có.
- 10 xu khởi đầu, mỗi tài khoản 1 lần, dùng được ngay, hạn 30 ngày (đã có).
- Hồ sơ bắt buộc trường, năm học, nhóm ngành. Không thu số điện thoại, MSSV, ảnh thẻ.

Form
- Mức xu: Ngắn 3 đến 5 phút được 1 xu; Vừa 6 đến 10 phút được 2 xu; Dài 11 đến 15 phút được 3 xu. Dưới 3 hoặc trên 15 phút thì trả về (đã có).
- Mỗi tài khoản chỉ 1 form ở trạng thái Chờ duyệt, Chờ tài trợ, Đang mở hoặc Tạm dừng. Gói Tăng tốc KHÔNG tăng giới hạn này.
- Hạn chót form không muộn hơn 23:59 ngày 25/12/2026 (giờ VN). Pilot thật kết thúc 23:59 ngày 15/12/2026 (app_settings.pilot_end); từ 16/12 đến 25/12 mở cho giảng viên và nhà đầu tư dùng thử (Batch PX1).
- Người duyệt chốt t (phút) sau khi chạy thử. Checklist duyệt 6 bước:
  (1) link mở được không cần đăng nhập;
  (2) form ngoài Google có câu Mã Fillback dạng trả lời ngắn bắt buộc, còn form điền trong Fillback thì nút Kiểm tra đọc được form;
  (3) form ngoài Google có tin nhắn xác nhận kèm link quay lại Fillback;
  (4) chạy thử, chốt t trong 3 đến 15 phút;
  (5) chủ đề rủi ro thấp, không hỏi thông tin nhạy cảm;
  (6) tiêu chí đúng phân khúc sinh viên, câu sàng lọc, lý do từ chối và câu bẫy rõ ràng.

Gia hạn form (Batch GH1, Hạo chốt 10/12)
- Form Đang mở, Tạm dừng hoặc Đã đóng: người đăng thêm lượt, lùi hạn chót (trong giới hạn max_deadline, hiện là 25/12), sửa mô tả mà không cần duyệt lại.
- Form Đã đóng mở lại ngay khi gia hạn; tính vào luật 1 form; không mở lại khi còn lượt chờ quá 48 giờ chưa đối soát.
- Mục tiêu mới của form đã đóng = lượt đã duyệt + lượt đang giữ suất + lượt thêm. Giữ trước đúng (lượt thêm × xu mỗi lượt).
- Link form và cách điền không đổi khi gia hạn. Gói Tăng tốc của đợt trước không sống lại.
- Tạo form mới cùng link với form đã đóng của chính mình bị chặn, hướng sang Gia hạn (FB029).
- Người đã gửi câu trả lời cho cùng Google Form ở bất kỳ đợt nào, của bất kỳ người đăng nào, không điền lại được (FB028). Người chỉ giữ chỗ rồi hết giờ thì thấy lại form.

Gia hạn kèm sửa nội dung (Batch GH2, Hạo chốt 11/12)
- Yêu cầu gia hạn là một dòng riêng trong `survey_extensions` (kind `review`), không tạo bản Nháp. Form giữ trạng thái Đã đóng khi chờ duyệt; chỉ form Đã đóng mới gửi được yêu cầu kèm sửa. Form đang mở hoặc tạm dừng muốn sửa thì đóng trước.
- Sửa được (cần duyệt lại): tiêu đề, thời lượng khai báo, tiêu chí người điền, câu sàng lọc, có câu kiểm tra chú ý, lý do từ chối. Không cần duyệt: thêm lượt, hạn chót, mô tả. Không đổi được: link form, link điền sẵn, cách điền, câu bẫy.
- Yêu cầu chờ duyệt tính vào luật 1 form. Mỗi form tối đa 1 yêu cầu chờ duyệt; người đăng rút được (form vẫn Đã đóng).
- Còn lượt chưa quyết (đang điền, chờ đối soát, chờ vận hành) thì không sửa tiêu chí người điền, câu sàng lọc, câu kiểm tra chú ý hay lý do từ chối (FB031), vì các lượt đó được xét theo điều kiện cũ.
- Xu chỉ giữ trước lúc duyệt. Duyệt: kiểm tra ví TRƯỚC khi áp thay đổi (thiếu xu thì yêu cầu tự trả về, form không đổi); áp thay đổi kèm thời lượng chốt mới; câu sàng lọc đổi thì xóa kết quả sàng lọc cũ của người chưa có lượt; mở lại form như GH1 với mã `survey:<id>:extend:<extension_id>`.
- Trả về hoặc từ chối: ghi lý do, form cũ không đổi gì. Người đăng sửa yêu cầu bị trả về và gửi lại thành yêu cầu mới.

Lượt và đối soát
- Bắt đầu: tạo mã 6 ký tự, giữ chỗ 60 phút, khóa xu của lượt trong quỹ form.
- Cờ tốc độ khi thời gian điền dưới 1/3 t. Cờ cho lượt báo gửi thứ 21 trở đi trong ngày của một người. Cờ không tự từ chối, không tự chấp nhận.
- Chỉ 3 lý do từ chối:
  (1) mã không có trong bảng phản hồi;
  (2) không đúng tiêu chí đã hỏi ở sàng lọc hoặc có trong hồ sơ;
  (3) trượt câu kiểm tra chú ý đã công bố.
- Câu bẫy khi điền trong Fillback: Ngắn sai 1 câu, Vừa và Dài sai từ 2 câu thì lượt bị loại tự động (đã có).
  - Batch TRAP1 (Hạo chốt 12/12): bỏ trống tính là sai (`countWrong`), nên CHỈ câu bắt buộc mới làm câu bẫy được (`trapCandidates`, `invalidTraps` ở `lib/form-schema.ts`). Form sửa lại mà có câu bẫy không bắt buộc thì Gửi duyệt bị chặn ở giao diện. Chỉ chặn ở giao diện, database không biết form nào bắt buộc câu nào. Form đã duyệt hoặc đang mở có câu bẫy không bắt buộc từ trước KHÔNG tự đổi; từng ca khiếu nại do quản trị quyết.
  - Batch TRAP2 (Hạo chốt 12/12): câu bẫy phải có chỉ dẫn chọn đúng đáp án đã đặt ("hãy chọn …", "vui lòng chọn mức 2"). `trapLooksInstructed` dò động từ chọn, đánh dấu, tick, select… mà cách tối đa 4 từ là đúng đáp án. Không có thì CẢNH BÁO (không chặn) ở chỗ chọn câu bẫy và trên thẻ duyệt của quản trị. Đây là phỏng đoán theo từ khóa.
- Mốc thời gian, T0 là lúc báo đã gửi, hoặc lúc gửi thành công tới Google khi điền trong Fillback:
  - T0 + 6 giờ: báo người đăng có lượt chờ, gom theo form, mỗi form tối đa 1 lần mỗi 6 giờ.
  - 24 giờ (`auto_accept_hours`): tự chấp nhận lượt đủ 6 điều kiện:
    (1) chưa được chấp nhận hay từ chối;
    (2) mã đã khớp;
    (3) không có cờ tốc độ;
    (4) không phải lượt thứ 21 trở đi trong ngày;
    (5) không có tranh chấp đang mở với lượt hoặc form;
    (6) tài khoản người điền không bị hạn chế (`profiles.restricted`).
  - 48 giờ (`pause_hours`): nhắc người đăng. Nếu người đăng chưa dán mã lần nào kể từ T0 của lượt thì tạm dừng form. Dán mã thì form mở lại.
  - 48 giờ (`ops_hours`): lượt chưa có quyết định chuyển sang `ops_review` cho nhóm vận hành quyết định trong 24 giờ. Hệ thống KHÔNG tự chấp nhận ở mốc này. Người điền có kết quả chậm nhất khoảng 3 ngày sau T0.
  - Mốc đổi ngày 12/12/2026 bằng SQL trên app_config (Hạo chốt); hằng số giao diện ở lib/moc-doi-soat.ts.
  - Tin quản trị "Lượt cần vận hành quyết" (`tg_notify_admin_ops`) đọc số giờ từ `ops_hours` (Batch MG2). Câu "quyết trong 24 giờ" vẫn ghi cứng.
  - `docs/` còn mốc cũ (72 giờ, 120 giờ), cập nhật sau pilot. Khi đọc docs, mốc đúng là mục này và `app_config`.
- Quy tắc vận hành ở mốc vận hành (48 giờ):
  - Người đăng đã dán mã mà không có mã của lượt: từ chối theo lý do 1.
  - Người đăng chưa dán mã lần nào dù đã được nhắc: chấp nhận lượt không cờ và thỏa điều kiện 4 đến 6.
  - Lượt có cờ: quyết định theo nhật ký.
  - Mọi quyết định ghi người quyết định, thời điểm, lý do.
- Khiếu nại: mở 48 giờ kể từ lúc từ chối, mỗi lượt 1 lần, vận hành quyết định trong 48 giờ, quyết định là cuối cùng.
  - Chấp nhận: ghi xu cho người điền đúng 1 lần.
  - Giữ từ chối: trả suất về quỹ; nếu form đã đóng thì xu về ví người đăng.
  - Trong pilot, khiếu nại nhận qua form góp ý trong app và email fillback.team@gmail.com.
  - Tự chuyển tranh chấp khi tỷ lệ từ chối trên 30%: làm sau pilot.

Gói Tăng tốc (sau Paid GO)
- Bán LƯỢT đã xác minh cho một form, không bán xu.
- 45.000đ mỗi gói: Ngắn 30 lượt, Vừa 15 lượt, Dài 10 lượt. Mỗi lần mua 1 đến 5 gói.
- Lời chào bán chỉ hiện ở 3 thời điểm:
  (a) thiếu xu khi gửi duyệt;
  (b) còn dưới 72 giờ tới hạn chót mà chưa đạt 70% mục tiêu;
  (c) form tạm dừng vì hết suất.
- Ngoại lệ nhóm chốt 06/12 (hướng B): trang Tài khoản có dòng "Bảng giá Gói Tăng tốc" dẫn tới /pricing, và hướng dẫn trang Tài khoản giới thiệu dòng đó. Đây là thông tin người dùng tự mở, không phải lời chào bán.
- Ngoại lệ Hạo chốt 06/12 (hướng C, Batch UX3), mở rộng hướng B: khi đã mở thu tiền, có mục "Gói Tăng tốc" dẫn tới /pricing ở thanh bên (máy tính) và nút trên thanh đầu trang (điện thoại), kèm hướng dẫn `goi-tang-toc` khi mở /pricing lần đầu và một bước trong hướng dẫn chung. Ở thời điểm (a) có link "Xem bảng giá Gói Tăng tốc". Chỗ này lệch với câu "Lời chào bán chỉ hiện ở 3 thời điểm" của Product Document 1.0: nhóm cần sửa Product Document cho khớp. Ngoài các chỗ trên và ngoại lệ TT3 bên dưới, không thêm Gói Tăng tốc vào chỗ nào khác.
- Ngoại lệ TT3 (Hạo chốt 11/12, nhóm đang xác nhận): thẻ chào đúng lúc ở trang Form của tôi và đầu trang một form, mỗi form tối đa 1 thẻ, ưu tiên E rồi D rồi (b), (c).
  - Mốc D (sắp hết suất): form Đang mở, không còn suất Tăng tốc, chưa đủ mục tiêu, còn từ 0 tới `boost_offer_low_slots` (2) suất trống, còn ít nhất `boost_offer_min_hours` (24) giờ tới hạn chót. Thẻ nói rõ mua gói trước khi form đóng, vì đóng rồi chỉ gia hạn được bằng xu.
  - Mốc E1: form Tạm dừng vì không còn suất trống mà không còn lượt nào giữ suất, chưa đủ mục tiêu, còn ít nhất 24 giờ tới hạn chót.
  - Mốc E2: form Đã đóng vì đủ lượt trong `boost_offer_after_close_hours` (48) giờ, chưa qua hạn chót muộn nhất của pilot, không có yêu cầu gia hạn chờ duyệt. CHỈ chào gia hạn bằng xu, không chào gói, không mở luồng mua gói trên form đã đóng. Gia hạn bị chặn (luật 1 form, lượt chờ quá 48 giờ) thì thẻ nói đúng lý do và dẫn tới chỗ gỡ chặn.
  - Thẻ D, E1: (a) 1 gói đúng mức của form, chỉ khi kiểm tra cung đạt; không đạt thì nút "Báo tôi khi đủ người điền" (chỉ ghi sự kiện `offer_supply_wait`, không tự báo lại); (b) tự kiếm xu: K = lượt của 1 gói, X = max(0, K × xu mỗi lượt − ví), N = làm tròn lên X / xu trung bình mỗi lượt; X = 0 thì "Bạn đủ xu để gia hạn thêm K lượt ngay".
  - Mỗi form 1 đơn đang hoạt động (kiểm tra cung, chờ thanh toán còn hạn QR, chờ xác nhận, đang giao: FB033). Đơn không đạt cung thì form chờ `boost_retry_cooldown_hours` (3) giờ mới tạo đơn mới (FB034).
  - Tất cả nằm sau công tắc `app_settings.boost_offer_cards` ('off' mặc định, 'team' chỉ tài khoản nhóm và test, 'on' người dùng thật). Thông báo chào gói (phần 2) nằm sau `boost_offer_notify`, mặc định 'off'. Hạo bật tay khi nhóm đồng ý.
- Đơn gói và mã QR (Batch QR1, Hạo chốt 12/12): mã QR hiệu lực 25 phút (`app_config.boost_qr_minutes`, hoàn tác = 1440; `boost_qr_hours` bỏ dùng). Người mua (`fn_cancel_boost_order`) và quản trị (`fn_admin_cancel_order`, có lý do, không có luật SELF_REVIEW) hủy được đơn ở `supply_check` và `awaiting_payment`, kể cả QR quá hạn mà cron chưa chuyển; từ `awaiting_confirm` trở đi không hủy được (FB002). Trạng thái `cancelled` là kết thúc, không đụng xu hay tiền, không tính vào trần 5 gói, FB033, FB034 hay thẻ TT3. Đóng màn QR (X, "Để sau", Esc, bấm nền) không hủy đơn. Giao diện coi đơn `awaiting_payment` quá `qr_expires_at` là hết hạn ngay, không chờ cron.
- Trước Paid GO, đúng 3 thời điểm đó hiện thẻ "Gói Tăng tốc sắp mở" và nút "Báo tôi khi mở bán". Không hiện mã QR, không hứa số lượt.

Có qua có lại (Batch CQ1, Hạo chốt 09/12)
- Trang /co-qua-co-lai hiện form đang mở của người từng điền form cho mình mà mình điền được (cùng điều kiện với Khám phá, `public.fn__eligible_for`). Người từng giúp (helper) của P: có lượt được tính trên form của P, không tính tài khoản bị hạn chế.
- (1) Riêng tư: chỉ hiện FORM của người kia và số lượt người đó đã điền cho mình. Không bao giờ trả email hay cột hồ sơ, kể cả trong JSON.
- (2) Lượt được tính: trạng thái `pending_review`, `ops_review` hoặc `accepted` và có `submitted_at`.
- (3) Thông báo: (A) `reciprocity_open` báo P khi người từng giúp P có form P điền được (lúc họ nộp lượt cho P, hoặc lúc form của họ được duyệt và mở lần đầu), chống trùng theo cặp P và form, tối đa 3 thông báo mỗi 24 giờ; (B) `reciprocity_back` báo người kia chỉ khi lượt điền lại được CHẤP NHẬN, không ghi mã lượt.
- (4) Không có thưởng xu riêng: batch này không ghi `point_transactions`, `point_batches`, không gọi `ledger_post`. Lượt điền lại nhận xu như mọi lượt.
- Trang Đối soát và danh sách lượt chờ KHÔNG có dấu hiệu nào cho biết lượt nào là lượt điền lại (để người đăng đối soát công bằng).

Kéo người điền (Batch D1, Hạo chốt 11/12)
- Tin "người từng giúp bạn sắp đủ lượt": cùng loại `reciprocity_open`, dùng chung giới hạn 3 tin mỗi 24 giờ của loại này. Báo khi form đang mở của người từng điền cho P chỉ còn thiếu 1 tới `recip_near_full_missing` (3) lượt; mỗi cặp P và form 1 lần (khóa `recipnear:`); P phải điền được form; không tạo trong `invite_quiet_hours_vn` (22-7).
- Tin mời loại `filler_invite`, chỉ trong app, KHÔNG thuộc `push_kinds`. Nhóm B: đã gửi duyệt ít nhất 1 form, chưa nộp lượt nào, không có form tạm dừng. Nhóm C: hoàn tất hồ sơ, chưa nộp lượt nào, chưa gửi duyệt form nào. N = số form đang mở điền được ngay, M = số phút trung bình; N = 0 thì không gửi. Tối đa 2 lần trong pilot, lần 2 sau 48 giờ và chỉ khi lần 1 không có lượt nào bắt đầu trong 48 giờ đó; tối đa 1 tin mời mỗi người mỗi ngày; gửi lúc `filler_invite_hour_vn` (19).
- Loại tài khoản nhóm, test, bị hạn chế, form seed, form test. Hai công tắc `recip_near_full`, `filler_invites` mặc định 'off'; chạy thử bằng `docs/sql/d1-chay-thu.sql` trước khi bật. Job pg_cron `fillback-invites` mỗi 15 phút.

Cách điền (Batch FM1, Hạo chốt 10/12)
- Hai cách: điền ngay trên Fillback (relay) hoặc điền trên form gốc dùng Mã Fillback (link). Bấm Kiểm tra link thì Fillback gợi ý (`lib/fill-mode.ts`, `adviseFillMode`), xét theo thứ tự:
  (1) form ngoài Google → form gốc, bắt buộc;
  (2) Google Form không đọc được hoặc không gửi hộ được (bắt đăng nhập, câu tải tệp, đang đóng…) → form gốc, bắt buộc, kèm cách sửa;
  (3) có câu chọn bằng hình hoặc có video → form gốc, đề xuất mạnh;
  (4) có hình → form gốc;
  (5) chỉ có chữ → điền ngay trên Fillback.
- Người đăng được chọn ngược gợi ý, trừ khi điền trên Fillback không dùng được (1, 2). Chọn điền trên Fillback ngược gợi ý mạnh thì chỉ hiện cảnh báo.
- Form gốc là Google Form có câu đúng tên "Mã Fillback", dạng trả lời ngắn: Fillback tự tạo link điền sẵn mã (`prefill_url`), người điền không phải dán mã. Batch này không đổi cách điền hay `prefill_url` của form đã gửi duyệt hoặc đang mở.
- Chọn form gốc: Gửi duyệt bị chặn khi chưa có câu Mã Fillback (hoặc người đăng chưa xác nhận đã thêm, hoặc chưa xác nhận câu mã đặt tên khác) và khi chưa xác nhận tin nhắn xác nhận có link quay lại Fillback.
- Điền ngay trên Fillback mà form có câu "Mã Fillback" (đã ẩn với người điền): server gửi kèm mã lượt vào câu đó khi gửi câu trả lời và khi đi qua các phần để lấy ảnh.

Banner đối tác (Batch PTN1, Hạo chốt 12/12)
- Quảng bá chéo, không đổi xu. Đối tác khai ở `lib/doi-tac.ts`; ảnh ở `public/partners/`. Trang Khám phá hiện đúng 1 banner (đối tác đầu tiên đang hoạt động) dưới InstallHintCard. Không carousel, không tự chuyển, không đổi thẻ "Form của bạn" hay PostCta.
- Nút X ẩn tới hết ngày theo giờ VN (localStorage `fb:doi-tac-an:<slug>:<YYYY-MM-DD>`). Sự kiện `partner_banner_view`, `partner_banner_click`, `partner_banner_dismiss` qua bản `fn_track(p_name, p_partner_slug, p_survey_id)`; bản `fn_track(text, uuid, jsonb)` giữ nguyên. Không gọi API của đối tác.

Form ghim (Batch GY1, Hạo chốt 14/12)
- Form góp ý của tài khoản nhóm (`lib/ghim-form.ts`, slug `fj5d6s44`) đứng ở chỗ banner đối tác trên Khám phá, chỉ khi form có trong `fn_list_surveys_for_me` của người xem; form ghim bỏ khỏi danh sách bên dưới. Banner Between Us tắt (`dangHoatDong: false`).
- Thẻ ghi tổng 4 xu = xu của lượt + xu thưởng. Xu thưởng không do code cộng: Hạo chạy SQL `fn_admin_adjust` cho lượt đã chấp nhận (request id `md5('feedback-bonus:' || turn_id)::uuid`, chạy lại không cộng trùng). Ngoại lệ có chủ đích với mức xu 1, 2, 3 ở mục Form.
- Sự kiện dùng lại `partner_banner_view`, `partner_banner_click` với `p_partner_slug = 'fillback-gop-y'` và `p_survey_id`; không có migration.

Vận hành và dữ liệu
- Quản trị đánh dấu bằng `profiles.is_admin`. Người quản trị không xử lý giao dịch, lượt hay tranh chấp liên quan đến chính mình. Mọi thao tác quản trị ghi `audit_log` (người làm, thời điểm, lý do).
- Tài khoản thành viên nhóm (`is_team_member`), tài khoản test, form seed và form test phải gắn nhãn và bị loại khỏi số liệu.
- Xuất dữ liệu quản trị (`fn_admin_export`, Batch EX1): chỉ thêm cột vào cuối, không đổi tên hay thứ tự cột cũ. EX2 thêm 8 cột form, 3 cột người dùng, KPI EXT1 đến EXT8 (không ngưỡng; tiền tố EXT thay GH vì GH1, GH2 là tên batch), TT33 đến TT40.
- Không lưu câu trả lời của người điền.