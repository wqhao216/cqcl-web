// Batch GY1: ghim một form lên đầu trang Khám phá, ở chỗ banner đối tác (lib/doi-tac.ts).
// Thẻ chỉ hiện khi form có trong danh sách Khám phá của người xem (fn_list_surveys_for_me): đang mở, còn suất,
// người xem điền được và chưa có lượt. Không thì không hiện gì. Form được ghim thì bỏ khỏi danh sách bên dưới.
// Xu hiện trên thẻ = xu của lượt + xu thưởng. Xu thưởng KHÔNG do code cộng: nhóm cộng bằng SQL (fn_admin_adjust)
// sau khi lượt được duyệt, xem câu lệnh trong chat ngày 14/12. Tắt thẻ: đặt dangHoatDong = false.

export type FormGhim = {
  shareSlug: string; // đoạn sau /s/ của form
  tongXu: number; // tổng xu người điền nhận được (xu của lượt + xu thưởng)
  tieuDe: string; // dòng lớn trên thẻ, thay cho tiêu đề form (tiêu đề form hiện nhỏ bên dưới)
  maSuKien: string; // p_partner_slug khi ghi partner_banner_view/click (fn_track), chỉ chữ thường, số, gạch ngang
  dangHoatDong: boolean;
};

export const FORM_GHIM: FormGhim = {
  shareSlug: "fj5d6s44",
  tongXu: 4,
  tieuDe: "Góp ý cho Fillback, nhận 4 xu",
  maSuKien: "fillback-gop-y",
  dangHoatDong: true,
};
