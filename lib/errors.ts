/**
 * Mã lỗi nghiệp vụ theo docs/contracts.md mục 9.
 * Hàm SQL raise kèm `errcode = 'PTxxx'`; supabase-js trả mã đó ở `error.code`.
 */
const PT_MESSAGES: Record<string, string> = {
  PT001: "Không đủ điểm để giữ trước cho bài.",
  PT002: "Bài hoặc lượt không ở trạng thái cho phép thao tác này.",
  PT003: "Bạn không có quyền với mục này.",
  PT004: "Còn thiếu thông tin bắt buộc.",
  PT005: "Bạn đã có bài đang mở hoặc đang chờ duyệt.",
  PT006: "Bạn cần hoàn tất hồ sơ trước.",
  PT007: "Bài đang tạm dừng hoặc đã đóng.",
  PT008: "Bạn không thể điền bài của chính mình.",
  PT009: "Thành viên nhóm không điền bài của nhóm mình.",
  PT010: "Bạn đã tham gia bài này.",
  PT011: "Bạn chưa phù hợp với tiêu chí của bài này.",
  PT012: "Bài vừa hết lượt, mời bạn chọn bài khác.",
  PT013: "Lý do từ chối này không áp dụng cho bài.",
  PT014: "Bạn cần đồng ý Điều khoản và Thông báo xử lý dữ liệu để tiếp tục.",
  PT015: "Bạn không có quyền quản trị.",
  PT016: "Bạn không thể xử lý việc liên quan đến chính mình.",
  PT017: "Đã hết hạn khiếu nại.",
  PT018: "Hồ sơ của bạn chưa khớp tiêu chí đối tượng của bài.",
  PT019: "Lỗi kỹ thuật: mở bài phải qua hàm duyệt.",
  PT020: "Lỗi kỹ thuật: sổ điểm không cho sửa.",
};

export const DEFAULT_ERROR_MESSAGE = "Có lỗi xảy ra, mời bạn thử lại.";

/** Đổi lỗi của supabase-js thành một câu tiếng Việt cho người dùng. */
export function ptMessage(
  error: { code?: string | null; message?: string } | null | undefined,
  fallback: string = DEFAULT_ERROR_MESSAGE,
): string {
  if (!error) return fallback;
  const code = error.code ?? "";
  return PT_MESSAGES[code] ?? fallback;
}
