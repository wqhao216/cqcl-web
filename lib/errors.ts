/**
 * Mã lỗi nghiệp vụ theo docs/contracts.md mục 9.
 * Hàm SQL raise kèm `errcode = 'PTxxx'`; supabase-js trả mã đó ở `error.code`.
 */
const PT_MESSAGES: Record<string, string> = {
  PT001: "Không đủ xu để giữ trước cho bài.",
  PT002: "Bài hoặc lượt không ở trạng thái cho phép thao tác này.",
  PT003: "Bạn không có quyền với mục này.",
  PT004: "Còn thiếu thông tin bắt buộc.",
  PT005: "Mỗi tài khoản chỉ có 1 form chờ duyệt, đang mở hoặc tạm dừng.",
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
  PT020: "Lỗi kỹ thuật: sổ xu không cho sửa.",
  PT021: "Hạn chót muộn hơn mốc cho phép của đợt thử nghiệm.",
};

export const DEFAULT_ERROR_MESSAGE = "Có lỗi xảy ra, mời bạn thử lại.";

/**
 * Cổng mạng của Supabase cắt kết nối (502, "upstream connect error ... protocol error").
 * Hiện tại chuyện này xảy ra mỗi khi hàm SQL báo lỗi bằng mã PTxxx: PostgREST đọc
 * "PT005" thành HTTP status 5, không hợp lệ, nên câu báo lỗi thật bị mất. Sẽ sửa tận gốc ở Batch A2.
 */
export const GATEWAY_ERROR_MESSAGE =
  "Thao tác chưa thực hiện được. Bạn tải lại trang để xem tình trạng mới nhất, nếu vẫn lỗi thì báo nhóm Fillback.";

/** Câu báo lỗi là của cổng mạng Supabase chứ không phải của hàm SQL. */
export function isGatewayError(message: string): boolean {
  return /upstream connect error|disconnect\/reset before headers|reset reason: protocol error/i.test(message);
}

/** Đổi lỗi của supabase-js thành một câu tiếng Việt cho người dùng. */
export function ptMessage(
  error: { code?: string | null; message?: string } | null | undefined,
  fallback: string = DEFAULT_ERROR_MESSAGE,
): string {
  if (!error) return fallback;
  const code = error.code ?? "";
  return PT_MESSAGES[code] ?? fallback;
}
