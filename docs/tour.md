# Hướng dẫn sử dụng (product tour)

Batch UX1. Dùng thư viện [driver.js](https://driverjs.com) (giấy phép MIT).

## Tour chạy ở đâu

| Tour | Tự chạy lần đầu ở | Xem lại |
|---|---|---|
| `chung` | `/surveys` (Khám phá) | Cài đặt › Hướng dẫn sử dụng › Xem lại hướng dẫn chung (`/surveys?tour=chung`) |
| `dang-form` | `/poster/surveys/new` (Đăng form) | Cài đặt › Hướng dẫn sử dụng › Xem lại hướng dẫn đăng form (`/poster/surveys/new?tour=dang-form`) |
| `tai-khoan` | `/account` (Tài khoản) | Cài đặt › Hướng dẫn sử dụng › Xem lại hướng dẫn trang Tài khoản (`/account?tour=tai-khoan`) |
| `goi-tang-toc` | `/pricing` (Gói Tăng tốc), chỉ khi đã mở thu tiền | Cài đặt › Hướng dẫn sử dụng › Xem lại hướng dẫn Gói Tăng tốc (`/pricing?tour=goi-tang-toc`) |

`goi-tang-toc` thêm ở Batch UX3 (06/12, hướng C, xem CLAUDE.md): Gói Tăng tốc là gì, giá và số lượt (`goi-gia`), mua cho form nào (`goi-mua`), thanh toán và người nhận tiền (`goi-thanh-toan`), đơn của bạn (`goi-don`, chỉ khi đã có đơn), giao lượt và hoàn tiền (`goi-hoi-dap`). Chưa mở thu tiền thì trang `/pricing` không có neo `goi-gia`, tour không chạy. Tour `chung` có thêm bước `nav-goi` chỉ vào mục Gói Tăng tốc (thanh bên trên máy tính, nút trên thanh đầu trang ở điện thoại); chưa mở thu tiền thì bước này bị bỏ qua.

`tai-khoan` thêm ở Batch UX2 (06/12): giới thiệu xu, dòng **Bảng giá Gói Tăng tốc** (ngoại lệ nhóm chốt, xem CLAUDE.md), đơn Gói Tăng tốc (chỉ khi đã có đơn), hồ sơ, cài đặt, góp ý. Tour `chung` có thêm bước `nav-tai-khoan` chỉ vào mục Tài khoản trên thanh điều hướng. Người đã xem tour `chung` (khóa v1) không thấy bước mới này, nhưng sẽ thấy tour `tai-khoan` lần đầu mở trang Tài khoản.

- `<TourLauncher />` gắn trong `app/(app)/layout.tsx`, nên chỉ có trong khung app. `/login`, `/onboarding`, `/s/[slug]`, `/legal` nằm ngoài nhóm `(app)`, không có tour.
- Đã xem thì lưu `localStorage` khóa `fillback.tour.v1.<tên tour>`. Bấm Xong, bấm ×, phím Esc hay bấm ra ngoài đều tính là đã xem.
- URL có `?tour=<tên>` trên đúng trang của tour thì chạy dù đã xem, sau đó tham số bị xóa khỏi URL.
- Tour chờ nội dung trang tải xong (neo `ready` trong `lib/tour.ts`), kiểm tra mỗi 200ms, tối đa 4 giây. Quá 4 giây thì không chạy và không đánh dấu đã xem.
- Không chạy khi trang đang có hộp thoại mở, không chạy 2 tour cùng lúc, rời trang thì tour tự đóng.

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

Thêm một mục vào `TOURS` trong `lib/tour.ts` với `path` (trang tự chạy), `ready` (neo báo trang đã tải xong) và `steps`, rồi thêm tên vào kiểu `TourName`.

## Cho mọi người xem lại

Đổi `TOUR_VERSION` trong `lib/tour.ts` từ `"v1"` thành `"v2"`. Khóa lưu đổi theo, nên mọi người thấy tour thêm một lần.

## Lưu ý

Trạng thái đã xem nằm trong `localStorage`, nên tính riêng cho mỗi trình duyệt và mỗi tên miền. Đổi sang tên miền mới thì người dùng sẽ thấy tour lại một lần.
