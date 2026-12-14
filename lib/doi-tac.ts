// Batch PTN1: danh sách đối tác quảng bá chéo (không đổi xu, chỉ đổi quảng bá).
// Banner hiện ở trang Khám phá (components/partner/partner-banner.tsx), chỉ đối tác đầu tiên đang hoạt động.

export type DoiTac = {
  slug: string; // dùng làm mã sự kiện (fn_track p_partner_slug) và khóa localStorage, chỉ chữ thường, số, gạch ngang
  ten: string; // tên hiển thị, dùng trong alt ảnh, nhãn "Fillback x <ten>" và nhãn nút
  moTa: string; // Batch PTN1d: 1 câu giới thiệu ngắn về ứng dụng đối tác, hiện trên đáy banner
  anh: string; // đường dẫn ảnh banner trong /public
  link: string; // URL ngoài, mở tab mới
  dangHoatDong: boolean;
};

// Thêm đối tác mới: thêm 1 dòng vào đây, không cần sửa component.
export const DANH_SACH_DOI_TAC: DoiTac[] = [
  {
    slug: "between-us",
    ten: "BetweenUs",
    moTa: "Ứng dụng web cho các cặp đôi: kết nối, chia sẻ cảm xúc và lưu giữ khoảnh khắc cùng nhau.",
    anh: "/partners/between-us.png",
    link: "https://betweenus-mvp-8a77d.web.app",
    // Batch GY1 (14/12): gỡ banner theo yêu cầu của Hạo, nhường chỗ cho form góp ý được ghim. Bật lại: đổi thành true.
    dangHoatDong: false,
  },
];

/** Đối tác hiện banner: người đầu tiên đang hoạt động trong danh sách (batch này không làm carousel). */
export function doiTacDangHien(): DoiTac | undefined {
  return DANH_SACH_DOI_TAC.find((d) => d.dangHoatDong);
}
