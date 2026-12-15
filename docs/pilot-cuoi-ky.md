# Fillback · Pilot cuối kỳ: batch, công tắc, tắt khẩn cấp

Cập nhật 15/12/2026. Pilot chạy tới 23:59 ngày 15/12/2026 (giờ Việt Nam). Từ 16/12 đến 25/12 mở cho người chấm (Batch PX1).

## 1. Công tắc nhanh

### Kiểm tra giá trị công tắc (chỉ đọc)

Chạy ở [Supabase SQL Editor] của dự án production.

```sql
select name, value from public.app_settings
where name in ('paid_enabled', 'digest_reconcile_v2', 'boost_offer_cards', 'boost_offer_notify',
               'recip_near_full', 'filler_invites', 'push_kinds')
order by name;
```

### Tắt khẩn cấp các tính năng mới

```sql
update public.app_settings set value = 'off'
where name in ('digest_reconcile_v2', 'boost_offer_cards', 'boost_offer_notify', 'recip_near_full', 'filler_invites');
```

Câu này tắt các tính năng mới của đợt tăng trưởng (TT2, TT3, D1). Kết quả sau khi chạy:

- Tin tóm tắt 08:00 và 20:00 vẫn gửi, nhưng quay về bản cũ v1 (không có phần đối soát).
- Thẻ chào Gói Tăng tốc mốc D, E1, E2 biến mất. Luật "1 đơn đang giao" và "chờ 3 giờ sau đơn không đạt cung" ngừng áp dụng; mua gói chạy như bản B1a.
- Không tạo thêm tin "người từng giúp bạn sắp đủ lượt" và tin mời nhóm B, C. Tin đã gửi vẫn còn trong chuông thông báo.

Câu này KHÔNG đụng xu hay tiền thật: không đổi `paid_enabled` (thu tiền), không đổi `push_kinds`, không xóa thông báo, không đổi ví, quỹ, lượt hay đơn. Bật lại thì đặt từng công tắc về giá trị ở mục 2.

## 2. Công tắc và giá trị hiện tại

Giá trị "hiện tại" là theo Hạo báo ngày 12/12. Muốn chắc chắn, chạy câu kiểm tra ở mục 1.

| Công tắc (`app_settings`) | Hiện tại | Mặc định khi tạo | Batch | Tác dụng |
|---|---|---|---|---|
| `paid_enabled` | `true` | `false` | Paid GO | Thu tiền Gói Tăng tốc. Chỉ đổi qua `docs/sql/paid-go-switch.sql` và Vercel. KHÔNG nằm trong câu tắt khẩn cấp. |
| `digest_reconcile_v2` | `on` | `off` | TT2 | Tin tóm tắt bản mới có phần đối soát. `off` = bản cũ v1. |
| `boost_offer_cards` | `team` | `off` | TT3 | Thẻ chào mốc D, E1, E2 và 2 luật mua mới. `team` = chỉ tài khoản nhóm và tài khoản test; `on` = người dùng thật. |
| `boost_offer_notify` | `off` | `off` | TT3 | Thông báo chào gói (phần 2 đã bỏ, không có code dùng). |
| `recip_near_full` | `on` | `off` | D1 | Tin "người từng giúp bạn sắp đủ lượt". |
| `filler_invites` | `on` | `off` | D1 | Tin mời nhóm B, C lúc 19:00 hằng ngày (lần đầu 19:05 ngày 12/12). |
| `pilot_end` | `2026-12-15 23:59:59+07` | `2026-12-15 23:59:59+07` | PX1 | Mốc kết thúc pilot thật, chỉ để ghi nhớ và lọc số liệu. Không công tắc, hàm hay trigger nào đọc giá trị này. |
| `max_deadline` | `2026-12-25 23:59:59+07` (sau khi chạy PX1) | `2026-12-15 23:59:59+07` (A1) | A1, PX1 | Hạn chót muộn nhất của form, đọc qua `fn__max_deadline()`. PX1 nới lên 25/12 cho người chấm. Đổi thì sửa luôn `MAX_DEADLINE` trong `lib/cqcl.ts`. Hoàn tác: `update public.app_settings set value = '2026-12-15 23:59:59+07' where name = 'max_deadline';` |

Số cấu hình đi kèm (mặc định khi tạo, đổi trong `app_settings`):

- TT2: `digest_reconcile_min_hours` 6, `digest_reconcile_max_forms` 2.
- TT3: `boost_offer_low_slots` 2, `boost_offer_min_hours` 24, `boost_offer_after_close_hours` 48, `boost_retry_cooldown_hours` 3.
- QR1 (`app_config`, không phải `app_settings`): `boost_qr_minutes` 25 (mã QR đơn gói hiệu lực 25 phút). Hoàn tác về 24 giờ: `update public.app_config set value = 1440 where key = 'boost_qr_minutes';`
- Mốc đối soát (`app_config`, Hạo đổi bằng SQL ngày 12/12/2026): `auto_accept_hours` 24 (cũ 72), `ops_hours` 48 (cũ 120), `pause_hours` 48. Đổi lại thì sửa luôn `lib/moc-doi-soat.ts`. Hoàn tác: `update public.app_config set value = 72 where key = 'auto_accept_hours'; update public.app_config set value = 120 where key = 'ops_hours';`
- D1: `recip_near_full_missing` 3, `filler_invite_hour_vn` 19, `filler_invite_retry_hours` 48, `filler_invite_max` 2, `invite_quiet_hours_vn` 22-7.
- NT1, AD2 (thông báo đẩy): `push_kinds` digest,survey_full; `push_daily_cap` 4; `push_quiet_hours_vn` 22-7; `digest_hours_vn` 8,20; `admin_digest_hours_vn` 8,20.

Job pg_cron đang chạy:

- `fillback-deadlines`: mỗi 5 phút (mốc 48, 72, 120 giờ, đơn gói).
- `fillback-push`: mỗi 2 phút (gửi tin đẩy).
- `fillback-digest`: đầu mỗi giờ (tin tóm tắt).
- `fillback-admin-digest`: đầu mỗi giờ (tóm tắt cho quản trị).
- `fillback-invites`: mỗi 15 phút (D1; công tắc tắt thì không làm gì).

## 3. Danh sách batch

PR là số pull request trên GitHub `wqhao216/cqcl-web`. "Chỉ giao diện" là batch không có migration.

### Nền tảng và luật pilot (trước PR #31)

| Batch | Nội dung | Migration |
|---|---|---|
| Lõi | Ví xu, sổ xu, lượt, form, hồ sơ, RLS | `20261127…` tới `20261130…` |
| Growth | Gói, bảng giá, plugin robot, cấu hình | `20261203100000_growth_features` |
| A1 | Luật form: 1 form một lúc, hạn chót 15/12 | `20261204090000_a1_survey_rules` |
| A2 | Nhãn tài khoản nhóm, test; điều chỉnh xu | `20261205100000_a2_labels_adjust` |
| A3 | Mốc 6, 48, 72, 120 giờ | `20261205200000_a3_deadlines` |
| B2 | Mã lỗi PT0xx sang FB0xx | `20261205300000_b2_error_codes`, `…310000_b2_guard_open_errcode` |
| A4 | Khiếu nại | `20261206090000_a4_appeal` |
| A5 | Hàng đợi quản trị | `20261206100000_a5_admin_queues` |
| A6 | Thẻ "Gói Tăng tốc sắp mở", sự kiện | `20261206110000_a6_coming_soon` |
| A7 | Thông báo trong app | `20261206120000_a7_notifications` |
| B1a | Gói Tăng tốc bán lượt | `20261207090000_b1a_paid_turns` |

### Sau Free GO và Paid GO

| Batch | Nội dung | PR | Migration |
|---|---|---|---|
| B1b | Giao diện mua gói, quản trị đơn | #31 | `20261207100000_b1b_admin_orders_detail` |
| B2 trang | Trang chính sách hoàn tiền | #33 | chỉ giao diện |
| Free GO | Chuẩn bị Free GO | #34, #35 | |
| CRON | pg_cron thay GitHub Actions | #36 | `20261207110000_pg_cron_scheduled` |
| UX1 | Hướng dẫn lần đầu | #37 | chỉ giao diện |
| Paid GO | Mở thu tiền | #38, #39 | |
| UX2, UX3 | Hướng dẫn Tài khoản, lối vào Gói Tăng tốc | #40, #41 | chỉ giao diện |
| AD1 | Báo quản trị mọi form chờ duyệt | #42 | `20261209090000_ad1_admin_notify_all_forms` |
| PO1 | Trang tình trạng form, chia sẻ | #43 | `20261209100000_po1_share_notify_text` |
| RL1, RL2 | Ảnh trong form điền trên Fillback | #44, #45 | chỉ giao diện |
| UX4 | Hướng dẫn Mã Fillback | #46 | chỉ giao diện |
| DM1 | Tên miền fillback.io.vn | #47 | chỉ giao diện |
| ED1 | Rút form chờ duyệt về Nháp | #48 | `20261209110000_ed1_withdraw_survey` |
| FD1 | Chặn form trùng link | #49 | `20261209130000_fd1_duplicate_form_guard` |
| CQ1 | Có qua có lại | #50 | `20261210090000_cq1_reciprocity` |
| FM1 | Chọn cách điền | #51 | `20261210100000_fm1_fill_mode_track` |
| MB1–MB3 | Sửa giao diện điện thoại | #53–#55 | chỉ giao diện |
| EX1 | Xuất số liệu cho quản trị | #56 | `20261210130000_ex1_admin_export` |
| SG1 | Báo form bắt đăng nhập | #57 | `20261210160000_sg1_signin_notify` |
| FL1, FL1b | Bộ lọc Khám phá | #58, #59 | `20261210170000_fl1_explore_filters` |
| GH1 | Gia hạn form | #60 | `20261211090000_gh1_extend_survey` |
| GH2 | Gia hạn kèm sửa, cần duyệt | #61, #62 | `20261212090000_gh2_extend_review` |
| ML1 | Mail báo form đóng | #63 | `20261212100000_ml1_survey_closed_mail` |
| NT1 | Cài app, thông báo đẩy, tin tóm tắt | #64 | `20261212110000_nt1_push_digest` |
| NT1b (cài app) | Hướng dẫn cài app | #65 | chỉ giao diện |
| AD2 | Thông báo đẩy cho quản trị | #66 | `20261212120000_ad2_admin_push` |

### Đợt tăng trưởng (11/12 – 12/12)

| Batch | Nội dung | PR | Migration | Công tắc |
|---|---|---|---|---|
| TT1 | offer_view ở mọi chỗ chào bán; thẻ form dừng vì suất đang giữ | #67 | `20261213090000_tt1_offer_view_pricing` | không |
| TT2 | Tin tóm tắt có phần đối soát | #68 | `20261213100000_tt2_digest_reconcile` | `digest_reconcile_v2` |
| TT2b | Sửa chữ tin tóm tắt | #69 | `20261213110000_tt2b_digest_wording` | như TT2 |
| TT3 | Thẻ chào gói mốc D, E1, E2; 1 đơn đang giao; chờ 3 giờ | #70 | `20261213120000_tt3_offer_moments` | `boost_offer_cards` |
| D1 | Tin "sắp đủ lượt", tin mời nhóm B, C | #71 | `20261213130000_d1_filler_invites` | `recip_near_full`, `filler_invites` |
| NT1b (dọn PT003) + D1b | Bỏ code chết PT003 trong `fn__push_check_secret`; chữ tin "sắp đủ lượt" 2 câu, tên form rút còn khoảng 40 ký tự | #72 | `20261213140000_nt1b_d1b_cleanup` | không |
| Sửa ô Email | Điền trên Fillback hiện ô Email khi form bắt người trả lời nhập email | #73 | chỉ giao diện | không |
| QR1 | Mã QR 25 phút; người mua và quản trị hủy đơn chưa báo chuyển khoản; nút X, "Để sau" ở màn QR | #74, #75 | `20261213150000_qr1_cancel_order_qr_minutes` | `boost_qr_minutes` (cấu hình) |
| EX2 | Chỉ số gia hạn và đăng lại form trong dữ liệu xuất (8 cột form, 3 cột người dùng, KPI EXT1–EXT8, TT33–TT40) | #76 | `20261213160000_ex2_extension_repost_metrics` | không |
| MG1 | Chữ giao diện, điều khoản, CLAUDE.md theo mốc đối soát mới (tự duyệt 24 giờ, vận hành 48 giờ); `lib/moc-doi-soat.ts` | #77 | không | không (mốc đổi bằng SQL trên `app_config`) |
| MG2 | Tin quản trị "Lượt cần vận hành quyết" đọc số giờ từ `ops_hours` thay cho "120 giờ" | #78 | `20261213170000_mg2_ad2_push_text` | không |
| TRAP1 | Câu bẫy chỉ chọn được câu bắt buộc (bỏ trống bị tính là sai nên câu không bắt buộc loại oan người điền) | chưa có | không | không |
| TRAP2 | Cảnh báo câu bẫy không có chỉ dẫn chọn đáp án (câu ý kiến, tuổi…) ở chỗ chọn câu bẫy và thẻ duyệt quản trị | chưa có | không | không |
| PTN1 | Banner đối tác Between Us ở trang Khám phá (thẻ tĩnh, nút X ẩn trong ngày); sự kiện `partner_banner_view/click/dismiss` qua `fn_track(p_name, p_partner_slug, p_survey_id)`; đối tác khai ở `lib/doi-tac.ts` | chưa có | `20261213180000_ptn1_partner_banner` | không (tắt banner: `dangHoatDong: false` rồi deploy) |

### Sau pilot (16/12 – 25/12)

| Batch | Nội dung | PR | Migration | Công tắc |
|---|---|---|---|---|
| PX1 | Nới hạn chót muộn nhất lên 23:59 ngày 25/12/2026 cho giảng viên và nhà đầu tư dùng thử; ghi mốc `pilot_end` 15/12; không gắn nhãn test cho tài khoản mới | chưa có | `20261215210000_px1_post_pilot_window` | `max_deadline`, `pilot_end` (giá trị) |
| PX2 | Sửa mốc hoàn tiền trên trang Chính sách thanh toán vì vẫn thu tiền tới 25/12 | chưa có | Không | không |

## 4. File SQL hay dùng

- `docs/sql/tt-theo-doi.sql`: số theo dõi hằng ngày TT01–TT40 (TT33–TT40: gia hạn và đăng lại form, Batch EX2), chỉ đọc.
- `docs/sql/tt2-chay-thu.sql`: chạy thử tin tóm tắt.
- `docs/sql/d1-chay-thu.sql`: chạy thử tin mời D1, kèm các câu bật, tắt.
- `docs/sql/paid-go-switch.sql`: công tắc thu tiền (chỉ Hạo dùng).
