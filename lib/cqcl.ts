// Tiện ích dùng chung cho phần người đăng: gọi RPC, nhãn tiếng Việt, định dạng ngày.

type RpcClient = {
  rpc: (
    fn: string,
    args?: Record<string, unknown>,
  ) => PromiseLike<{ data: unknown; error: { message: string } | null }>;
};

// Gọi RPC không phụ thuộc lib/database.types.ts (các hàm mới chưa có trong file kiểu).
export async function rpc<T>(client: unknown, fn: string, args?: Record<string, unknown>): Promise<T> {
  const { data, error } = await (client as RpcClient).rpc(fn, args);
  if (error) throw new Error(friendlyError(error.message));
  return data as T;
}

// "MISSING_FIELDS: thiếu ..." -> "thiếu ..."
export function friendlyError(message: string): string {
  const m = message.match(/^[A-Z_]+:\s*([\s\S]*)$/);
  return m ? m[1] : message;
}

export const SURVEY_STATUS: Record<string, string> = {
  draft: "Nháp",
  pending_review: "Chờ duyệt",
  returned: "Trả về",
  rejected: "Từ chối duyệt",
  open: "Đang mở",
  paused: "Tạm dừng",
  closed: "Đã đóng",
};

export const PAUSE_REASON: Record<string, string> = {
  insufficient_fund: "quỹ bài không đủ cho 1 lượt",
  unreconciled_48h: "có lượt chờ đối soát quá 48 giờ",
};

export const CLOSE_REASON: Record<string, string> = {
  quota_met: "đủ lượt",
  deadline: "qua hạn chót",
  owner_closed: "bạn đóng sớm",
  refund_7day: "hoàn theo cam kết 7 ngày",
};

export const REJECT_REASON: Record<string, string> = {
  code_not_found: "Câu trả lời không có mã lượt (mã điền sẵn trong form bị xóa hoặc sửa)",
  criteria_mismatch: "Người điền không đúng đối tượng form cần",
  attention_check_failed: "Trả lời sai câu kiểm tra sự tập trung",
};

export const TURN_STATUS: Record<string, string> = {
  filling: "Đang điền",
  hold_expired: "Hết giờ giữ chỗ",
  pending_review: "Chờ duyệt",
  accepted: "Đã duyệt",
  rejected: "Bị từ chối",
  ops_review: "Chờ nhóm vận hành",
  disputed: "Tranh chấp",
};

export const SKIP_REASON: Record<string, string> = {
  NOT_FOUND: "không tìm thấy lượt",
  NOT_OWNER: "không phải bài của bạn",
  INVALID_STATE: "lượt không ở trạng thái chấp nhận được",
  SELF_REVIEW: "không tự duyệt lượt của mình",
  ALREADY_DECIDED: "đã xử lý trước đó",
  REASON_NOT_ALLOWED: "lý do này chưa được khai báo khi đăng form",
};

export const FLAG_LABEL: Record<string, string> = {
  speed: "điền nhanh bất thường",
  over_daily: "quá 20 lượt trong ngày",
};

export type Option = { code: string; label: string };

export const SCHOOLS_FALLBACK: Option[] = ["UEH", "UFM", "UEL", "HUB", "FTU2", "OTHER"].map((c) => ({
  code: c,
  label: c === "OTHER" ? "Trường khác" : c,
}));

export const MAJOR_GROUPS_FALLBACK: Option[] = [
  "KT", "QTKD", "TCNH", "KTKT", "KDQT", "LUAT", "CNTT", "NNTT", "KTCN", "XHNV", "YD", "KHAC",
].map((c) => ({ code: c, label: c }));

export type Criteria = { schools?: string[]; years?: number[]; major_groups?: string[] };

export function criteriaText(c: Criteria | null | undefined): string {
  const parts: string[] = [];
  if (c?.schools?.length) parts.push(`Trường: ${c.schools.join(", ")}`);
  if (c?.years?.length) parts.push(`Năm: ${c.years.join(", ")}`);
  if (c?.major_groups?.length) parts.push(`Ngành: ${c.major_groups.join(", ")}`);
  return parts.length ? parts.join(" · ") : "Mọi sinh viên";
}

export function formatDate(iso: string | null | undefined): string {
  if (!iso) return "chưa đặt";
  return new Intl.DateTimeFormat("vi-VN", {
    timeZone: "Asia/Ho_Chi_Minh",
    day: "2-digit",
    month: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
  }).format(new Date(iso));
}

export const vnd = (n: number) => new Intl.NumberFormat("vi-VN").format(n) + "đ";

// Xu mỗi lượt theo độ dài ước tính (được duyệt): Ngắn 3–5 phút = 1, Vừa 6–10 phút = 2, Dài 11–15 phút = 3.
export function pointsFor(minutes: number | null | undefined): number {
  if (!minutes) return 0;
  return minutes <= 5 ? 1 : minutes <= 10 ? 2 : 3;
}

export const LENGTH_TIERS = [
  { name: "Ngắn", range: "3–5 phút", points: 1 },
  { name: "Vừa", range: "6–10 phút", points: 2 },
  { name: "Dài", range: "11–15 phút", points: 3 },
] as const;

export function lengthTier(minutes: number | null | undefined) {
  return LENGTH_TIERS[Math.max(0, pointsFor(minutes) - 1)];
}

// Gói Tăng tốc: 45.000đ = 100 lượt cho mọi độ dài form (khớp fn__pack_turns trong DB)
export const PACK_PRICE = 45000;
/** Số lượt của 1 gói: 100 lượt, form Ngắn, Vừa hay Dài đều vậy. Tham số giữ lại để sau này nhóm muốn chia mức thì sửa ở đây. */
// eslint-disable-next-line @typescript-eslint/no-unused-vars
export function packTurns(_points?: number | null): number {
  return 100;
}
/** Số gói tối đa chọn trong một lần mua. Người điền form đang chạy gói được thưởng thêm 1 xu mỗi lượt (điền gấp). */
export const MAX_PACKS = 10;
export const BOOST_BONUS = 1;

export type MySurvey = {
  id: string;
  status: string;
  title: string | null;
  objective: string | null;
  form_url: string | null;
  prefill_url: string | null;
  declared_minutes: number | null;
  approved_minutes: number | null;
  points: number | null;
  turns_needed: number | null;
  deadline: string | null;
  target_criteria: Criteria;
  screening_questions: { id: string; text: string; pass_answer: boolean }[];
  has_attention_check: boolean;
  allowed_reject_reasons: string[];
  ack_72h_rule: boolean;
  share_slug: string | null;
  review_note: string | null;
  paused_reason: string | null;
  close_reason: string | null;
  accepted: number;
  pending: number;
  fund: number;
  // Có từ migration growth_features (robot Google Form)
  form_connected?: boolean;
  form_connected_at?: string | null;
  form_synced_at?: string | null;
  form_sync_error?: string | null;
  // Phần 6: điền ngay trên Fillback
  fill_mode?: "link" | "relay";
  relay_form_id?: string | null;
};
