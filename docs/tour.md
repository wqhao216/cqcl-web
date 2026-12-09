# Hướng dẫn sử dụng (product tour)

Batch UX1. Dùng thư viện [driver.js](https://driverjs.com) (giấy phép MIT).

## Tour chạy ở đâu

| Tour | Tự chạy lần đầu ở | Xem lại |
|---|---|---|
| `chung` | `/surveys` (Khám phá) | Cài đặt › Hướng dẫn sử dụng › Xem lại hướng dẫn chung (`/surveys?tour=chung`) |
| `dang-form` | `/poster/surveys/new` (Đăng form) | Cài đặt › Hướng dẫn sử dụng › Xem lại hướng dẫn đăng form (`/poster/surveys/new?tour=dang-form`) |
| `tai-khoan` | `/account` (Tài khoản) | Cài đặt › Hướng dẫn sử dụng › Xem lại hướng dẫn trang Tài khoản (`/account?tour=tai-khoan`) |
| `goi-tang-toc` | `/pricing` (Gói Tăng tốc), chỉ khi đã mở thu tiền | Cài đặt › Hướng dẫn sử dụng › Xem lại hướng dẫn Gói Tăng tốc (`/pricing?tour=goi-tang-toc`) |
| `dien-ma` | `/s/[slug]` (`match: /^\/s\/[^/]+$/`, `trigger: "event"`): không tự chạy khi vào trang, chạy khi thẻ "Mã lượt của bạn" hiện lần đầu (form dùng Mã Fillback, không phải form điền ngay trong Fillback) | Nút "Xem hướng dẫn" cạnh "Sao chép mã" (`requestTour("dien-ma", true)`) |
| `doi-soat` | `/poster/surveys/[id]/reconcile` (Quản lý lượt, `match: /^\/poster\/surveys\/[^/]+\/reconcile$/`), chỉ form có khối "Đối soát bằng mã" | Link "Xem hướng dẫn" ở đầu khối Đối soát bằng mã (`?tour=doi-soat`) |
| `co-qua-co-lai` | `/co-qua-co-lai` (Có qua có lại) | Cài đặt › Hướng dẫn sử dụng › Xem lại hướng dẫn Có qua có lại (`/co-qua-co-lai?tour=co-qua-co-lai`) |
| `cach-dien` | `/poster/surveys/new` và trang sửa form Nháp, Trả về (`match: /^\/poster\/surveys\/[^/]+$/`, `trigger: "event"`): chạy lần đầu bước 2 "Cách người điền làm form" hiện ra (sau khi bấm Kiểm tra) | Cài đặt › Hướng dẫn sử dụng có dòng ghi chú "Hướng dẫn cách điền" (không phải link, cần một form đã bấm Kiểm tra) |
| `dien-ngay` | `/s/[slug]` (`match: /^\/s\/[^/]+$/`, `trigger: "event"`): chạy khi form điền ngay trong Fillback tải xong lần đầu (lượt relay) | Cùng dòng ghi chú "Hướng dẫn cách điền" ở Cài đặt |

`goi-tang-toc` thêm ở Batch UX3 (06/12, hướng C, xem CLAUDE.md): Gói Tăng tốc là gì, giá và số lượt (`goi-gia`), mua cho form nào (`goi-mua`), thanh toán và người nhận tiền (`goi-thanh-toan`), đơn của bạn (`goi-don`, chỉ khi đã có đơn), giao lượt và hoàn tiền (`goi-hoi-dap`). Chưa mở thu tiền thì trang `/pricing` không có neo `goi-gia`, tour không chạy. Tour `chung` có thêm bước `nav-goi` chỉ vào mục Gói Tăng tốc (thanh bên trên máy tính, nút trên thanh đầu trang ở điện thoại); chưa mở thu tiền thì bước này bị bỏ qua.

`tai-khoan` thêm ở Batch UX2 (06/12): giới thiệu xu, dòng **Bảng giá Gói Tăng tốc** (ngoại lệ nhóm chốt, xem CLAUDE.md), đơn Gói Tăng tốc (chỉ khi đã có đơn), hồ sơ, cài đặt, góp ý. Tour `chung` có thêm bước `nav-tai-khoan` chỉ vào mục Tài khoản trên thanh điều hướng. Người đã xem tour `chung` (khóa v1) không thấy bước mới này, nhưng sẽ thấy tour `tai-khoan` lần đầu mở trang Tài khoản.

- `<TourLauncher />` gắn trong `app/(app)/layout.tsx` (khung app) và trong `app/s/[slug]/page.tsx` (Batch UX4, bọc `Suspense` vì launcher đọc `useSearchParams`). `/login`, `/onboarding`, `/legal` không có tour.
- Cài đặt › Hướng dẫn sử dụng có dòng ghi chú "Hướng dẫn Mã Fillback" (không phải link, vì cần một lượt hoặc form cụ thể).
- Đã xem thì lưu `localStorage` khóa `fillback.tour.v1.<tên tour>`. Bấm Xong, bấm ×, phím Esc hay bấm ra ngoài đều tính là đã xem.
- URL có `?tour=<tên>` trên đúng trang của tour thì chạy dù đã xem, sau đó tham số bị xóa khỏi URL.
- Tour chờ nội dung trang tải xong (neo `ready` trong `lib/tour.ts`), kiểm tra mỗi 200ms, tối đa 4 giây. Quá 4 giây thì không chạy và không đánh dấu đã xem.
- Không chạy khi trang đang có hộp thoại mở, không chạy 2 tour cùng lúc, rời trang thì tour tự đóng.

`dien-ma` thêm ở Batch UX4: form dùng Mã Fillback (`dien-ma`, 4 bước sau lời mở đầu: mã của riêng bạn `ma-luot`, dán mã vào form `mo-form`, gửi rồi quay lại `da-gui`, khi nào nhận xu). Chữ bước `mo-form` đổi theo `data-prefilled` của neo (link mở form đã chứa mã thì mã được điền sẵn). `doi-soat` thêm ở Batch UX4: Mã Fillback dùng để làm gì, robot tự đối soát (`ds-robot`, chỉ khi có khối robot), lượt đang chờ (`ds-cho-xem`), dán cả cột Mã Fillback (`ds-dan-ma`), hạn xem lượt. Form điền ngay trong Fillback không có khối dán mã nên không có neo `ds-dan-ma`: tour không chạy và không bị đánh dấu đã xem.

`co-qua-co-lai` thêm ở Batch CQ1 (10/12): đây là form của người từng điền cho bạn (`cq-tieu-de`, cũng là neo `ready`), bấm Điền lại để điền như bình thường, vẫn nhận xu, vẫn phải đúng tiêu chí và nghiêm túc (`cq-dien-lai`, nút Điền lại của thẻ đầu tiên; chưa có form điền được thì bước này bị bỏ qua), hai bên không thấy danh tính nhau (`cq-rieng-tu`, dòng chữ nhỏ cuối trang).

Batch FM1 (10/12): thêm `cach-dien` và `dien-ngay`, sửa chữ 3 tour cũ.
- `cach-dien`: `survey-form.tsx` gọi `requestTour("cach-dien")` lần đầu có gợi ý cách điền. 3 bước: khối đề xuất (`cach-dien-goi-y`), hai thẻ chọn (`cach-dien-the`), checklist Chuẩn bị form gốc (`cach-dien-chuan-bi`, chỉ khi chọn form gốc; không có neo thì bước bị bỏ). Neo `ready` là cả bước 2 (`cach-dien`). Nếu lúc đó tour `dang-form` đang chạy thì yêu cầu bị bỏ qua, chưa tính là đã xem; lần sau bấm Kiểm tra sẽ chạy.
- `dien-ngay`: `start-turn-panel.tsx` truyền `onLoaded` cho `RelayForm` và gọi `requestTour("dien-ngay")` khi form đã tải. 2 bước: khung form (`dien-ngay-form`, trong `relay-form.tsx`, không gắn ở bản xem thử của người đăng), rồi ô giữa màn hình "Hình chưa hiện?".
- Sửa chữ: `dang-form` bước 1 (Fillback gợi ý cách người điền làm form), `chung` bước "Điền một form" (thẻ ghi rõ điền ngay trong app hay mở form gốc), `dien-ma` bước 1 (form mở ở trang gốc để thấy đủ hình ảnh, nội dung).

### Trang có tham số và tour chạy theo sự kiện (Batch UX4)

- `match?: RegExp`: tour có `match` thì khớp trang bằng `match.test(pathname)`; không có thì so `path === pathname` như cũ. Với tour có `match`, `path` chỉ để ghi tài liệu. `?tour=<tên>` cũng dùng `match`.
- `trigger?: "event"`: tour không tự chạy khi vào trang. Component gọi `requestTour(tên, force?)` trong `lib/tour.ts`, hàm này phát `window.dispatchEvent(new CustomEvent("fillback:tour", { detail: { name, force } }))`. Launcher chạy nếu tên hợp lệ, `match` khớp trang, chưa xem (hoặc `force: true`) và không có tour khác đang chạy; rồi chờ neo `ready` và không có hộp thoại mở, tối đa 4 giây tính từ lúc nhận sự kiện.
- `requestTour` dùng được cho cả tour thường (ví dụ nút "Xem hướng dẫn" với `force: true`).
- `TourStep.body` có thể là hàm `() => string`, đọc lúc tour chạy (ví dụ theo `data-` của neo).

## File

- `lib/tour.ts`: danh sách bước và chữ, khóa lưu, hàm `findVisible` tìm phần tử đang hiển thị.
- `components/tour/tour-launcher.tsx`: quyết định khi nào chạy và gọi driver.js.
- `app/globals.css`: khối `.driver-popover.fillback-tour` (kiểu ô giải thích).

## Thêm một bước

1. Gắn `data-tour="ten-neo"` vào phần tử cần tô sáng. Không dùng class hay chữ để tìm.
   - Phần tử có 2 bản (thanh bên trên máy tính, thanh dưới trên điện thoại) thì gắn cùng tên cho cả hai. `findVisible` tự lấy bản đang hiển thị.
2. Thêm vào mảng `steps` của tour trong `lib/tour.ts`:
   ```ts
   { anchor: "ten-neo", title: "Tiêu đề ngắn", body: "Một hai câu giải thích." },
   ```
   Bỏ `anchor` nếu muốn ô giải thích hiện giữa màn hình.
3. Đối chiếu chữ với code và mục "Quy tắc sản phẩm" trong `CLAUDE.md`. Dùng "form", "xu", "lượt", "Mã Fillback"; không viết "điểm" hay "CQCL".

Bước có neo mà không tìm thấy phần tử lúc chạy (ví dụ danh sách form trống) sẽ bị bỏ qua.

## Thêm một tour mới

Thêm một mục vào `TOURS` trong `lib/tour.ts` với `path` (trang tự chạy), `ready` (neo báo trang đã tải xong) và `steps`, rồi thêm tên vào kiểu `TourName`. Trang có tham số thì thêm `match`; tour chỉ chạy khi có việc xảy ra trên trang thì thêm `trigger: "event"` và gọi `requestTour` trong component.

## Cho mọi người xem lại

Đổi `TOUR_VERSION` trong `lib/tour.ts` từ `"v1"` thành `"v2"`. Khóa lưu đổi theo, nên mọi người thấy tour thêm một lần.

## Lưu ý

Trạng thái đã xem nằm trong `localStorage`, nên tính riêng cho mỗi trình duyệt và mỗi tên miền. Đổi sang tên miền mới thì người dùng sẽ thấy tour lại một lần.
