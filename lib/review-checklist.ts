// Batch PO1: checklist duyệt 6 bước (CLAUDE.md) dùng chung cho thẻ duyệt của người quản trị
// (components/account/admin-review-card.tsx) và phần "Tự kiểm tra trước khi gửi" của người đăng
// (components/poster/self-check.tsx). Người đăng và người duyệt nhìn cùng một danh sách, không lệch nhau.
// Chữ giữ nguyên như bản cũ trong admin-review-card.tsx (Batch A5).

export type FillMode = "link" | "relay";

export function reviewSteps(mode: FillMode): string[] {
  return [
    "Link mở được, không cần đăng nhập",
    mode === "relay"
      ? "Nút Kiểm tra trong Fillback đọc được form"
      : "Form có câu Mã Fillback, dạng trả lời ngắn, bắt buộc",
    mode === "relay"
      ? "Tin nhắn xác nhận: không bắt buộc với form điền trong Fillback, tick để xác nhận đã xem"
      : "Tin nhắn xác nhận của form có link quay lại Fillback",
    "Đã chạy thử, chốt thời lượng trong 3 đến 15 phút",
    "Chủ đề rủi ro thấp, không hỏi thông tin nhạy cảm",
    "Tiêu chí đúng phân khúc sinh viên; câu sàng lọc, lý do từ chối và câu bẫy rõ ràng",
  ];
}
