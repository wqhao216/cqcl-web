/**
 * Mã lỗi nghiệp vụ theo docs/contracts.md mục 9.
 * Hàm SQL raise kèm `errcode = 'FBxxx'`; supabase-js trả mã đó ở `error.code`.
 * Trước Batch B2 mã có dạng PTxxx (cùng số), vẫn nhận để không lệch khi database chưa chạy migration B2.
 */
const FB_MESSAGES: Record<string, string> = {
  FB001: "Không đủ xu để giữ trước cho bài.",
  FB002: "Bài hoặc lượt không ở trạng thái cho phép thao tác này.",
  FB003: "Bạn không có quyền với mục này.",
  FB004: "Còn thiếu thông tin bắt buộc.",
  FB005: "Mỗi tài khoản chỉ có 1 form chờ duyệt, đang mở hoặc tạm dừng.",
  FB006: "Bạn cần hoàn tất hồ sơ trước.",
  FB007: "Bài đang tạm dừng hoặc đã đóng.",
  FB008: "Bạn không thể điền bài của chính mình.",
  FB009: "Thành viên nhóm không điền bài của nhóm mình.",
  FB010: "Bạn đã tham gia bài này.",
  FB011: "Bạn chưa phù hợp với tiêu chí của bài này.",
  FB012: "Bài vừa hết lượt, mời bạn chọn bài khác.",
  FB013: "Lý do từ chối này không áp dụng cho bài.",
  FB014: "Bạn cần đồng ý Điều khoản và Thông báo xử lý dữ liệu để tiếp tục.",
  FB015: "Bạn không có quyền quản trị.",
  FB016: "Bạn không thể xử lý việc liên quan đến chính mình.",
  FB017: "Đã hết hạn khiếu nại.",
  FB018: "Hồ sơ của bạn chưa khớp tiêu chí đối tượng của bài.",
  FB019: "Lỗi kỹ thuật: mở bài phải qua hàm duyệt.",
  FB020: "Lỗi kỹ thuật: sổ xu không cho sửa.",
  FB021: "Hạn chót muộn hơn mốc cho phép (23:59 ngày 25/12/2026).",
  FB022: "Lượt này đã khiếu nại, mỗi lượt chỉ khiếu nại 1 lần.",
  FB023: "Hệ thống đang giao đủ số gói Tăng tốc cho phép, chưa nhận thêm đơn. Bạn thử lại sau nhé.",
  FB024: "Bạn đã rút lại form này 5 lần trong 24 giờ. Vui lòng chờ nhóm Fillback duyệt hoặc trả về.",
  // Batch FD1: form trùng link (so theo mã form, không so chuỗi link nguyên văn)
  FB025: "Form này trùng link với một form khác của bạn đang chờ duyệt, đang mở hoặc tạm dừng. Bạn đóng hoặc sửa form cũ thay vì gửi form này.",
  FB026: "Bạn đã có form cùng link ở trạng thái Nháp hoặc Trả về. Hãy sửa form đó rồi gửi duyệt lại, hoặc bỏ form đó trước.",
  FB027: "Link form này đang được một tài khoản khác đăng trên Fillback. Mỗi form chỉ do một người đăng tại một thời điểm. Nếu bạn cùng nhóm với người đó, hãy để một người đăng.",
  FB028: "Bạn đã điền form này ở một đợt trước nên không điền lại được.",
  // Batch GH1: gia hạn form
  FB029: "Bạn đã đăng form này trước đây và form đó đã đóng. Gia hạn form cũ để người đã điền không phải điền lại.",
  FB030: "Form còn lượt chờ quá 48 giờ chưa đối soát. Bạn đối soát trước rồi gia hạn.",
  // Batch GH2: gia hạn kèm sửa nội dung (Hạo chốt 11/12)
  FB031:
    "Form còn lượt đang điền hoặc chờ đối soát. Xử lý xong các lượt đó rồi mới sửa người điền, câu sàng lọc, câu kiểm tra chú ý hay lý do từ chối.",
  // Batch NT1: thông báo đẩy
  FB032: "Bạn đã gửi thử 3 lần trong 1 giờ. Đợi một lát rồi thử lại nhé.",
  // Batch TT3: mỗi form 1 đơn Gói Tăng tốc đang hoạt động, chờ sau đơn không đạt cung (câu từ database có giờ thử lại)
  FB033: "Form đang nhận lượt từ một đơn Gói Tăng tốc. Mỗi form 1 đơn một lúc: đợi đơn đó giao xong rồi mua thêm.",
  FB034: "Chưa đủ người điền phù hợp cho form này. Bạn thử lại sau vài giờ.",
};

export const DEFAULT_ERROR_MESSAGE = "Có lỗi xảy ra, mời bạn thử lại.";

/**
 * Cổng mạng của Supabase cắt kết nối (502, "upstream connect error ... protocol error").
 * Trước Batch B2 chuyện này xảy ra mỗi khi hàm SQL báo lỗi bằng mã PTxxx: PostgREST đọc
 * "PT005" thành HTTP status 5, không hợp lệ, nên câu báo lỗi thật bị mất. B2 đổi sang mã FBxxx
 * (HTTP 400, giữ câu báo lỗi); phần này giữ lại phòng khi cổng mạng lỗi vì lý do khác.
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
  const code = (error.code ?? "").replace(/^PT(?=0\d\d$)/, "FB");
  return FB_MESSAGES[code] ?? fallback;
}
