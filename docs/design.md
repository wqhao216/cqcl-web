# Fillback · Quy ước giao diện

Bản 5 "Bơ và xanh dịu". Bảng thiết kế gốc: https://claude.ai/artifact/Le3aP7yeWLqxGrj9YrCpLH

## Tên và logo
- Tên: **Fillback**. Khẩu hiệu: **Có đi, có form.**
- `components/brand-logo.tsx`:
  - `<Wordmark />` là logo chữ: biểu tượng đứng vào vị trí chữ f.
  - `<BrandLogo />` là biểu tượng vuông, dùng cho icon app, favicon và ảnh đại diện.
- Không đặt biểu tượng cạnh chữ "fillback", vì chữ f bị lặp.
- Không đặt chữ f trắng trên nền xanh dương, vì giống Facebook.

## Màu
Tất cả màu nằm trong `app/globals.css`, khối `:root`. Đổi màu cả app chỉ cần sửa khối đó.

| Tên | Mã | Dùng cho | Lớp Tailwind |
|---|---|---|---|
| Ink | #1B2340 | chữ, nút chính | `text-foreground`, `bg-primary` |
| Butter | #FFD45C | điểm thưởng, tiến độ, logo | `bg-butter` |
| Butter soft | #FFF3CC | nhãn điểm | `bg-butter-soft` |
| Peri | #6F8FE8 | chấm nhãn, icon minh họa | `text-peri` |
| Peri soft | #E3E9FF | mục đang chọn | `bg-secondary`, `bg-peri-soft` |
| Peach soft | #FFE2D3 | dải chuyển màu | `bg-peach-soft` |
| Mist | #F8F7F4 | nền trang | `bg-background` |

Màu bơ chỉ xuất hiện khi có tin vui (điểm, tiến độ, lượt được duyệt). Nút chính dùng màu xanh than.

## Chữ
- Tiêu đề dùng **Lora**, có chân. Các lớp: `font-display`, `.t-lt` (34px), `.t-t2` (24px).
- Nội dung dùng **Be Vietnam Pro**. Các lớp: `.t-hl`, `.t-sub`, `.t-foot`, `.t-cap`.
- Giãn dòng nội dung 1,6. Khoảng cách theo lưới 8pt.

## Họa tiết đặt ở đâu

Màn hình được chia làm hai loại.

**Màn hình cảm xúc:** người dùng mới đến, vừa xong việc, hoặc gặp chỗ trống. Ở đây được dùng quầng màu `bg-mesh`, ngôi sao `<Sparkle />` và linh vật `<Formi />`.

**Màn hình làm việc:** người dùng đang đọc, điền hoặc so số. Ở đây chỉ dùng nền Mist trơn và thẻ trắng. Mỗi màn hình được tối đa **một** thẻ nổi bật `bg-glow`.

Lý do: nền phải nhạt để không lẫn với nội dung. Nếu cái gì cũng nổi thì không còn gì nổi.

| Màn hình | Loại | Được dùng |
|---|---|---|
| Đăng nhập, onboarding, trang chào | Cảm xúc | `bg-mesh`, Formi idle |
| Lượt được duyệt, nhận điểm | Cảm xúc | `bg-mesh`, Formi happy, Sparkle |
| Danh sách trống | Cảm xúc | Formi sleep, một câu và một nút |
| 404 | Cảm xúc | Formi sleep, nút về trang chủ |
| Khám phá form (/surveys) | Làm việc | 1 thẻ `bg-glow` (form của bạn, kèm vòng tiến độ) |
| Chi tiết form (/s/[slug]) | Làm việc | 1 thẻ `bg-glow-cool` ở đầu trang, vé mã lượt `.ticket` |
| Lượt đã điền (/turns) | Làm việc | Formi wait cỡ nhỏ trên vé đang chờ |
| Đăng form, Form của tôi, Đối soát | Làm việc | Không trang trí, chỉ thẻ trắng |
| Ví điểm | Làm việc | Số điểm trên nền `bg-butter-soft`, không quầng màu |
| Điều khoản | Làm việc | Không trang trí |

Không đặt Sparkle cạnh ô nhập liệu hoặc bảng số liệu.

## Thành phần
- **Nút:** bo tròn hẳn. Kiểu `default` màu xanh than, `butter` cho hành động có thưởng, `outline` nền trắng viền mảnh.
- **Thẻ:** `rounded-3xl bg-card shadow-soft`, hoặc lớp `.card-soft`.
- **Icon:** `<Icon name="..." />` trong `components/brand/icons.tsx`. Nét 1,5px. Khi đang chọn thì thêm `solid`. Không dùng lucide cho điều hướng.
- **Vòng tiến độ:** `<ProgressRing value={70} />`.
- **Mã lượt:** đặt trong thẻ có lớp `.ticket` (hai khuyết tròn hai bên). Chữ mã dùng `font-mono tracking-[0.2em]`.
- **Chuyển động:** Formi và `<LoopArrow />` tự động tắt khi người dùng bật giảm chuyển động (prefers-reduced-motion).
