# Checklist biến môi trường cho Free GO

Danh sách TÊN mọi biến `process.env` mà code đọc (quét toàn repo ngày 06/12/2026, trừ `node_modules`, `.next`; code không đọc biến theo kiểu `process.env[...]` động). File này không ghi giá trị nào.

Nơi kiểm tra:
- **[Vercel]** Project `cqcl-web` → Settings → Environment Variables → lọc **Production**. Chỉ xem tên và môi trường áp dụng; không cần bấm hiện giá trị.
- **[GitHub]** repo → Settings → Secrets and variables → Actions → tab **Secrets**. GitHub chỉ hiện tên, không hiện giá trị.
- Biến `NEXT_PUBLIC_*` được gắn vào mã lúc build: đổi xong phải **Redeploy** bản Production thì mới có tác dụng.

## 1. Biến trên Vercel (Production)

| Tên biến | Dùng ở | Bí mật / công khai | Trạng thái đúng cho Free GO | Ghi chú |
|---|---|---|---|---|
| `NEXT_PUBLIC_SUPABASE_URL` | `lib/supabase/client.ts:5`, `lib/supabase/server.ts:13`, `lib/supabase/proxy.ts:45`, `lib/utils.ts:10`, `app/onboarding/actions.ts:26` | Công khai | **phải có** | Thiếu thì app không kết nối được DB. |
| `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` | `lib/supabase/client.ts:6`, `lib/supabase/server.ts:14`, `lib/supabase/proxy.ts:46`, `lib/utils.ts:11` | Công khai (khóa publishable, quyền theo RLS) | **phải có** | |
| `SUPABASE_SECRET_KEY` | `app/onboarding/actions.ts:27` | **Bí mật** | **phải có** (dự phòng) | Xem mục 3. Không bao giờ thêm tiền tố `NEXT_PUBLIC_`. |
| `PLUGIN_SECRET` | `app/api/form/relay/route.ts:17`, `app/api/google-form/sync/route.ts:29`, `app/api/push/dispatch/route.ts` (Batch NT1: pg_cron gọi route gửi thông báo đẩy bằng mã này) | **Bí mật** | **phải có** | Phải trùng giá trị `app_secrets.plugin` trong DB (đừng mở ra xem; FG10 trong `docs/sql/free-go-checks.sql` chạy đạt nghĩa là hai bên khớp). Thiếu thì: điền ngay trong Fillback báo lỗi, route cron trả 503 và mọi mốc 60 phút/48/72/120 giờ ngừng chạy. |
| `CRON_SECRET` | `app/api/google-form/sync/route.ts:32` | **Bí mật** | **phải có** | Phải trùng secret `CRON_SECRET` trên GitHub. Sai hoặc thiếu thì lần gọi cron không được tính là cron, các mốc thời gian không chạy. |
| `GOOGLE_SA_EMAIL` | `lib/google-forms.ts:22,31`; `scripts/check-robot.mjs:36`, `scripts/robot-lib.mjs:18,26` (script chạy tay) | **Bí mật** | **phải KHÔNG có** | Robot Google Form tắt trong pilot. Có biến này cùng `GOOGLE_SA_PRIVATE_KEY` thì route sync đọc bảng phản hồi Google Form, trái với Thông báo xử lý dữ liệu mục 9. |
| `GOOGLE_SA_PRIVATE_KEY` | `lib/google-forms.ts:22,32`; `scripts/check-robot.mjs:37`, `scripts/robot-lib.mjs:18,27` | **Bí mật** | **phải KHÔNG có** | Như trên. |
| `NEXT_PUBLIC_ROBOT_EMAIL` | `lib/cqcl.ts:179` (`ROBOT_ENABLED`), `components/poster/robot-connect.tsx:9` | Công khai | **phải KHÔNG có** | Có biến này thì màn đăng form hiện mục kết nối robot. |
| `NEXT_PUBLIC_PAID_ENABLED` | `lib/cqcl.ts:177` (`PAID_ENABLED`, chỉ bật khi đúng chuỗi `true`) | Công khai | **phải là false** (hoặc không có) | DB chặn riêng bằng `app_settings.paid_enabled` (FG09). Hai chỗ phải cùng tắt. |
| `NEXT_PUBLIC_BANK_ID` | `lib/boost.ts:134` | Công khai | **để trống được** | Chỉ dùng khi thu tiền bật (mã QR). |
| `NEXT_PUBLIC_BANK_NAME` | `lib/boost.ts:135` | Công khai | **để trống được** | Như trên. |
| `NEXT_PUBLIC_BANK_ACCOUNT` | `lib/boost.ts:136` | Công khai | **để trống được** | Như trên. |
| `NEXT_PUBLIC_BANK_HOLDER` | `lib/boost.ts:137` | Công khai | **để trống được** | Như trên. |
| `NEXT_PUBLIC_SUPPORT_EMAIL` | `app/(app)/pricing/page.tsx:17`, `app/(app)/settings/page.tsx:13` | Công khai | **để trống được** | Để trống thì dùng `fillback.team@gmail.com`. Nếu đặt thì phải đúng địa chỉ này (văn bản pháp lý ghi địa chỉ này). |
| `NEXT_PUBLIC_SITE_URL` | `lib/site-url.ts` (dùng ở `proxy.ts`, `app/layout.tsx`, `components/poster/copy-link-button.tsx`, `components/poster/share-survey-card.tsx`) | Công khai | **phải có, chỉ đặt cho Production**, giá trị `https://fillback.io.vn` (không có dấu `/` ở cuối) | Tên miền chính thức. Bản Production chuyển hướng 308 mọi trang (trừ `/api/*`) về tên miền này; link chia sẻ form và `metadataBase` dùng nó. Không đặt cho Preview/Development, để bản xem trước không bị chuyển về tên miền chính. Đổi xong phải Redeploy. |
| `VERCEL_URL` | `lib/site-url.ts` | Công khai | **để trống được** | Vercel tự đặt. Không tự thêm tay. Chỉ dùng làm dự phòng khi thiếu `NEXT_PUBLIC_SITE_URL`. |
| `VERCEL_ENV` | `proxy.ts` | Công khai | **để trống được** | Vercel tự đặt (`production`/`preview`). Chỉ khi là `production` thì mới chuyển hướng về tên miền chính. |
| `NODE_ENV` | `app/auth/callback/route.ts:45`, `app/dev/b1b/page.tsx:13` | Công khai | **để trống được** | Next.js/Vercel tự đặt `production`. Không tự thêm tay (trang `/dev/b1b` tự ẩn khi là production). |
| `NEXT_PUBLIC_VAPID_PUBLIC_KEY` | `lib/push.ts` (nút bật thông báo), `app/api/push/dispatch/route.ts` | Công khai (khóa công khai VAPID) | **phải có** từ Batch NT1 | Thiếu thì nút bật thông báo ẩn và route gửi trả 503 (tin nằm chờ, không mất). Đổi xong phải Redeploy vì gắn vào mã lúc build. |
| `VAPID_PRIVATE_KEY` | `app/api/push/dispatch/route.ts` | **Bí mật** | **phải có** từ Batch NT1 | Cặp với khóa công khai trên (tạo cùng lúc bằng `npx web-push generate-vapid-keys`). Không bao giờ thêm tiền tố `NEXT_PUBLIC_`. Đổi cặp khóa thì mọi thiết bị đã bật phải bật lại. |
| `VAPID_SUBJECT` | `app/api/push/dispatch/route.ts` | Công khai | **phải có** từ Batch NT1, giá trị `mailto:fillback.team@gmail.com` | Địa chỉ liên hệ gửi kèm tin đẩy để dịch vụ đẩy (Google, Apple) báo khi có sự cố. |

Không có biến nào khác trong code. `.env.example` liệt kê đúng các tên trên (trừ `VERCEL_URL`, `VERCEL_ENV`, `NODE_ENV` do nền tảng tự đặt).

## 2. Secrets của GitHub Actions

Workflow `.github/workflows/fillback-sync.yml` chạy mỗi 5 phút, gọi `POST <FILLBACK_URL>/api/google-form/sync` với header `Authorization: Bearer <CRON_SECRET>`.

| Tên secret | Dùng ở | Trạng thái đúng | Kiểm tra ở đâu |
|---|---|---|---|
| `FILLBACK_URL` | `.github/workflows/fillback-sync.yml:19` | **phải có**, là `https://fillback.io.vn` (không có dấu `/` ở cuối) | [GitHub] Settings → Secrets and variables → Actions |
| `CRON_SECRET` | `.github/workflows/fillback-sync.yml:20` | **phải có**, trùng `CRON_SECRET` trên Vercel | Như trên |

Kiểm tra chạy thật: [GitHub] tab **Actions** → workflow **fillback-sync** → các lần chạy gần nhất phải xanh, cách nhau khoảng 5 phút (GitHub có thể trễ vài phút khi đông). Rồi [Supabase SQL Editor] chạy `docs/sql/free-go-checks.sql`: FG10 `true`. Lần chạy đỏ thì mở log, route trả 500 kèm nội dung lỗi (`--fail-with-body`).

Lưu ý: GitHub tự tắt workflow theo lịch nếu repo không có hoạt động 60 ngày. Không ảnh hưởng pilot 06/12 đến 15/12.

## 3. `SUPABASE_SECRET_KEY` có cần cho T01 không

Kiểm tra trong code:
1. Người dùng chọn "Tôi chưa đủ 18 tuổi" → **Xoá tài khoản và thoát** gọi RPC `fn_accept_terms(false, false, false)` (`components/onboarding/consent-step.tsx:48-52`).
2. Hàm này (security definer, chủ sở hữu `postgres`) tự `delete from auth.users` (`supabase/migrations/20261128002659_auth_onboarding_hardening.sql:180-189`). Nếu DB không cho xóa (lỗi `insufficient_privilege`) thì trả `{"result": "delete_failed"}`.
3. Chỉ khi nhận `delete_failed`, trình duyệt mới gọi server action `deleteOwnAccount` (`consent-step.tsx:60-61`), và chỉ action này đọc `SUPABASE_SECRET_KEY` (`app/onboarding/actions.ts:27`) để xóa bằng quyền quản trị Auth.

Kết luận: khóa **không bắt buộc** nếu hàm DB tự xóa được (trường hợp thường gặp trên Supabase), nhưng là **đường dự phòng duy nhất** khi DB báo thiếu quyền. Thiếu khóa mà DB không xóa được thì người dùng thấy câu "Chưa cấu hình SUPABASE_SECRET_KEY nên app không xoá được tài khoản. Mời bạn nhắn nhóm vận hành để xoá giúp." (`actions.ts:31-32`). Vì vậy trạng thái đúng là **phải có**. T01 trong `docs/runbook-free-go.md` cho biết đường nào đang chạy.

## 4. Thứ tự kiểm tra cho Hạo

1. [Vercel] Production: có đủ 5 biến "phải có"; không có `GOOGLE_SA_EMAIL`, `GOOGLE_SA_PRIVATE_KEY`, `NEXT_PUBLIC_ROBOT_EMAIL`; `NEXT_PUBLIC_PAID_ENABLED` không có hoặc là `false`.
2. Nếu vừa xóa hoặc sửa biến: [Vercel] Deployments → bản Production mới nhất → **Redeploy**.
3. [GitHub] có `FILLBACK_URL`, `CRON_SECRET`; tab Actions có lần chạy xanh trong 10 phút gần nhất.
4. [Supabase SQL Editor] chạy `docs/sql/free-go-checks.sql`: FG09, FG10, FG15 `true`.
5. Không commit `.env.local`. Không dán giá trị bí mật vào chat, issue hay tài liệu.
