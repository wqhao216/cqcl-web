// Tiện ích dùng chung cho phần người đăng: gọi RPC, nhãn tiếng Việt, định dạng ngày.
import { GATEWAY_ERROR_MESSAGE, isGatewayError } from "./errors";

type RpcClient = {
  rpc: (
    fn: string,
    args?: Record<string, unknown>,
  ) => PromiseLike<{ data: unknown; error: { message: string; code?: string | null; details?: string | null } | null }>;
};

/** Lỗi của hàm SQL: message là câu tiếng Việt đã làm gọn, code là SQLSTATE (FBxxx) để giao diện rẽ nhánh (Batch B1b). */
export class RpcError extends Error {
  code: string | null;
  /** Phần "detail" của lỗi SQL (PostgREST trả ở trường details). Batch FD1: id form trùng (FB025, FB026). */
  detail: string | null;
  constructor(message: string, code: string | null, detail: string | null = null) {
    super(message);
    this.name = "RpcError";
    this.code = code;
    this.detail = detail;
  }
}

/** Mã lỗi FBxxx của một lỗi bắt được (null nếu không phải lỗi hàm SQL). */
export function errorCode(e: unknown): string | null {
  return e instanceof RpcError ? e.code : null;
}

// Gọi RPC không phụ thuộc lib/database.types.ts (các hàm mới chưa có trong file kiểu).
export async function rpc<T>(client: unknown, fn: string, args?: Record<string, unknown>): Promise<T> {
  const { data, error } = await (client as RpcClient).rpc(fn, args);
  if (error)
    throw new RpcError(
      friendlyError(error.message),
      (error.code ?? "").replace(/^PT(?=0\d\d$)/, "FB") || null,
      error.details || null,
    );
  return data as T;
}

// "MISSING_FIELDS: thiếu ..." -> "thiếu ..."
export function friendlyError(message: string): string {
  // Database chưa chạy migration mới (hàm chưa có): báo dễ hiểu thay vì lỗi kỹ thuật tiếng Anh
  if (/Could not find the function|schema cache/i.test(message))
    return "Máy chủ chưa cập nhật phần dữ liệu mới nên chưa lưu được. Vui lòng báo nhóm kỹ thuật chạy cập nhật database.";
  // Cổng mạng Supabase cắt kết nối: không hiện câu kỹ thuật tiếng Anh.
  if (isGatewayError(message)) return GATEWAY_ERROR_MESSAGE;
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
  // Batch TT1: quỹ đã giữ đủ xu cho cả mục tiêu từ lúc duyệt; form dừng khi không còn suất trống cho 1 lượt nữa
  // (thường vì các suất còn lại đang có lượt giữ). Câu cũ "quỹ bài không đủ cho 1 lượt" làm người đăng tưởng hết xu.
  insufficient_fund: "không còn suất trống",
  unreconciled_48h: "có lượt chờ đối soát quá 48 giờ",
};

/**
 * Batch TT1: form tạm dừng vì không còn suất trống (insufficient_fund) mà các suất còn lại đang có lượt giữ.
 * pending: lượt chờ người đăng đối soát. other: lượt đang điền còn giờ, chờ nhóm vận hành, đang khiếu nại,
 * hoặc vừa bị từ chối còn trong 48 giờ khiếu nại (inflight của fn_my_surveys trừ pending).
 * Trả null khi form không ở trường hợp này (khi đó form thật sự thiếu xu cho 1 lượt nữa).
 */
export function slotHold(
  s: Pick<MySurvey, "status" | "paused_reason" | "pending" | "inflight">,
): { pending: number; other: number } | null {
  if (s.status !== "paused" || s.paused_reason !== "insufficient_fund") return null;
  const total = s.inflight ?? s.pending ?? 0;
  if (total <= 0) return null;
  const pending = Math.min(s.pending ?? 0, total);
  return { pending, other: total - pending };
}

/** Lý do tạm dừng để ghi sau chữ "Tạm dừng vì". Form dừng vì suất đang có lượt giữ thì nói đúng lý do đó. */
export function pauseText(s: Pick<MySurvey, "status" | "paused_reason" | "pending" | "inflight">): string {
  const hold = slotHold(s);
  if (hold) return hold.pending > 0 ? "các suất còn lại đang chờ bạn đối soát" : "các suất còn lại đang có người giữ";
  return s.paused_reason ? (PAUSE_REASON[s.paused_reason] ?? s.paused_reason) : "";
}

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
  disputed: "Đang khiếu nại",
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

/** Batch ED1: ngày giờ đủ năm theo giờ Việt Nam, ví dụ "20:00 thứ Hai, 14/12/2026". */
export function formatDateFull(iso: string | null | undefined): string {
  if (!iso) return "chưa đặt";
  const d = new Date(iso);
  const time = new Intl.DateTimeFormat("vi-VN", { timeZone: "Asia/Ho_Chi_Minh", hour: "2-digit", minute: "2-digit" }).format(d);
  const day = new Intl.DateTimeFormat("vi-VN", {
    timeZone: "Asia/Ho_Chi_Minh", weekday: "long", day: "2-digit", month: "2-digit", year: "numeric",
  }).format(d);
  return `${time} ${day}`;
}

/** Batch ED1: còn bao lâu tới mốc, ví dụ "còn 2 ngày 5 giờ", "còn 40 phút", "đã qua". */
export function timeLeftText(iso: string | null | undefined, now: number = Date.now()): string {
  if (!iso) return "";
  const ms = new Date(iso).getTime() - now;
  if (ms <= 0) return "đã qua";
  const min = Math.ceil(ms / 60000);
  const d = Math.floor(min / 1440);
  const h = Math.floor((min % 1440) / 60);
  const m = min % 60;
  if (d) return h ? `còn ${d} ngày ${h} giờ` : `còn ${d} ngày`;
  if (h) return m ? `còn ${h} giờ ${m} phút` : `còn ${h} giờ`;
  return `còn ${m} phút`;
}

export const vnd = (n: number) => new Intl.NumberFormat("vi-VN").format(n) + "đ";

/** Giờ Việt Nam (UTC+7, không đổi giờ mùa hè) của một thời điểm, dạng "YYYY-MM-DDTHH:mm" của ô datetime-local. */
export function vnLocalInput(iso: string): string {
  return new Date(new Date(iso).getTime() + 7 * 3600_000).toISOString().slice(0, 16);
}

/** Hạn chót muộn nhất của form. Khớp app_settings.max_deadline trong database: đổi mốc thì đổi cả hai.
 *  Batch PX1 nới từ 15/12 lên 25/12/2026 cho giảng viên và nhà đầu tư dùng thử; pilot thật kết thúc ở
 *  app_settings.pilot_end (23:59:59 ngày 15/12/2026). */
export const MAX_DEADLINE = "2026-12-25T23:59:59+07:00";
export const MAX_DEADLINE_INPUT = vnLocalInput(MAX_DEADLINE);
/** "23:59 ngày 25/12/2026" */
export const MAX_DEADLINE_LABEL = (() => {
  const [date, time] = MAX_DEADLINE_INPUT.split("T");
  const [y, m, d] = date.split("-");
  return `${time} ngày ${d}/${m}/${y}`;
})();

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

// Gói Tăng tốc: 45.000đ = 30 lượt Ngắn · 15 lượt Vừa · 10 lượt Dài (khớp fn__pack_turns trong DB)
export const PACK_PRICE = 45000;
/** Số lượt của 1 gói theo xu mỗi lượt: Ngắn 30, Vừa 15, Dài 10. Khớp fn__pack_turns trong database. */
export function packTurns(points: number | null | undefined): number {
  return points === 3 ? 10 : points === 2 ? 15 : 30;
}
/** Mỗi form tối đa 5 gói. */
export const MAX_PACKS = 5;
export const BOOST_MULTIPLIER = 1;
/** Xu thưởng cho người điền lượt trả phí: bằng xu cơ bản (Ngắn +1, Vừa +2, Dài +3). Khớp fn__boost_bonus trong DB.
 *  Bảng giá nhóm chưa duyệt chính thức: muốn đổi thì sửa BOOST_MULTIPLIER và fn__boost_bonus. */
export function boostBonus(points: number | null | undefined): number {
  return Math.max(0, points ?? 1) * BOOST_MULTIPLIER;
}
/** Bật phần mua Gói Tăng tốc (Paid GO). Pilot Free GO để trống: nút mua hiện thẻ "Sắp mở".
 *  Database cũng chặn riêng bằng app_settings.paid_enabled. */
export const PAID_ENABLED = process.env.NEXT_PUBLIC_PAID_ENABLED === "true";
/** Robot Google Form chỉ hiện khi đã cấu hình email robot. Pilot không bật robot. */
export const ROBOT_ENABLED = !!process.env.NEXT_PUBLIC_ROBOT_EMAIL;
/** Trạng thái form mua được Gói Tăng tốc (còn hạn chót). Khớp fn__create_boost_order (Batch B1a). */
export const BUYABLE_STATUS = ["open", "paused"];
/** Batch GH1: trạng thái form gia hạn được (thêm lượt, lùi hạn chót). Khớp fn_extend_survey. */
export const EXTENDABLE_STATUS = ["open", "paused", "closed"];
/** Còn gia hạn được theo thời gian: chưa qua hạn chót muộn nhất của pilot. */
export function beforeMaxDeadline(now: number = Date.now()): boolean {
  return now < new Date(MAX_DEADLINE).getTime();
}
/** Trạng thái tính vào giới hạn 1 form mỗi tài khoản. Khớp public.fn__active_survey_count. */
export const ACTIVE_STATUS = ["pending_review", "open", "paused"];

/** Form khác (không phải exceptId) đang chiếm suất 1 form của tài khoản, nếu có.
 *  Batch GH2: form đã đóng có yêu cầu gia hạn chờ duyệt cũng chiếm suất. */
export function activeSurveyOf<T extends { id: string; status: string; extension_pending?: unknown }>(
  list: T[],
  exceptId?: string | null,
): T | null {
  return list.find((s) => (ACTIVE_STATUS.includes(s.status) || !!s.extension_pending) && s.id !== exceptId) ?? null;
}

/** Batch GH2: phần người đăng sửa khi gia hạn kèm duyệt lại (chỉ các trường thay đổi). Khớp fn__extension_changes. */
export type ExtensionChanges = {
  title?: string;
  declared_minutes?: number;
  target_criteria?: Criteria;
  screening_questions?: { id: string; text: string; pass_answer: boolean }[];
  has_attention_check?: boolean;
  allowed_reject_reasons?: string[];
};
/** Batch GH2: yêu cầu gia hạn đang chờ duyệt. */
export type ExtensionPending = {
  id: string;
  created_at: string;
  add_turns: number;
  new_deadline: string;
  changes: ExtensionChanges;
};
/** Batch GH2: yêu cầu gia hạn gần nhất đã có kết quả (duyệt, trả về, từ chối, đã rút). */
export type ExtensionLast = ExtensionPending & {
  status: "approved" | "returned" | "rejected" | "cancelled";
  review_note: string | null;
  reviewed_at: string | null;
  objective_changed: boolean;
  new_objective: string | null;
};

/** Batch GH2: tên các trường sửa được khi gia hạn kèm duyệt lại, theo thứ tự hiển thị. */
export const EXTENSION_FIELD_LABEL: Record<keyof ExtensionChanges, string> = {
  title: "Tiêu đề",
  declared_minutes: "Thời lượng",
  target_criteria: "Ai được điền",
  screening_questions: "Câu sàng lọc",
  has_attention_check: "Câu kiểm tra chú ý",
  allowed_reject_reasons: "Lượt bị từ chối nếu",
};

/** Batch GH2: một giá trị của phần sửa nội dung, dạng chữ để so trước và sau. */
export function extensionValueText(key: keyof ExtensionChanges, v: unknown): string {
  switch (key) {
    case "title":
      return (v as string | null) || "Chưa đặt tên";
    case "declared_minutes": {
      const m = v as number | null;
      return m ? `${m} phút (${lengthTier(m).name}, ${pointsFor(m)} xu / lượt)` : "chưa đặt";
    }
    case "target_criteria":
      return criteriaText(v as Criteria | null);
    case "screening_questions": {
      const qs = (v as { text: string; pass_answer: boolean }[] | null) ?? [];
      return qs.length ? qs.map((q) => `${q.text} (đạt: ${q.pass_answer ? "Có" : "Không"})`).join(" · ") : "Không có";
    }
    case "has_attention_check":
      return v ? "Có" : "Không";
    case "allowed_reject_reasons": {
      const rs = (v as string[] | null) ?? [];
      return rs.length ? rs.map((r) => REJECT_REASON[r] ?? r).join("; ") : "Không có";
    }
  }
}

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
  // Batch GH1: gia hạn form
  points_per_turn?: number | null;
  /** Lượt đang giữ suất trong quỹ: đang điền còn giờ, chờ duyệt, chờ vận hành, tranh chấp, mới bị từ chối còn khiếu nại được. */
  inflight?: number;
  opened_at?: string | null;
  closed_at?: string | null;
  /** Số lần đã gia hạn. */
  extensions?: number;
  /** Số lượt chờ duyệt quá 48 giờ mà người đăng chưa dán mã kể từ lúc đó. Còn lượt như vậy thì chưa mở lại form đã đóng được. */
  stale_pending?: number;
  // Batch GH2: gia hạn kèm sửa nội dung
  /** Lượt chưa có quyết định: đang điền còn giờ, chờ duyệt, chờ vận hành. Còn lượt thì chưa sửa người điền, sàng lọc, chất lượng được. */
  undecided_turns?: number;
  extension_pending?: ExtensionPending | null;
  extension_last?: ExtensionLast | null;
};

// Batch CQ1 "Có qua có lại" (fn_reciprocity_for_me). Không có danh tính người kia: chỉ form và số lượt.
export type ReciprocityItem = {
  survey_id: string;
  share_slug: string | null;
  title: string | null;
  minutes: number | null;
  points: number | null;
  deadline: string | null;
  target_criteria: Criteria | null;
  fill_mode: "link" | "relay" | null;
  boosted: boolean;
  helped_turns: number;
  last_helped_at: string | null;
};

export type ReciprocityReturned = {
  survey_id: string;
  share_slug: string | null;
  title: string | null;
  my_turn_status: string;
  my_turn_started_at: string;
  helped_turns: number;
  is_open: boolean;
};

export type Reciprocity = {
  helpers_total: number;
  returned_count: number;
  available: ReciprocityItem[];
  returned: ReciprocityReturned[];
  unavailable_count: number;
};

// fn_admin_reciprocity_stats (chỉ quản trị)
export type ReciprocityStats = {
  pairs: number;
  submitted_turns: number;
  reciprocal_turns: number;
  reciprocal_accepted: number;
  reciprocal_share: number | null;
  notify_open_sent: number;
  notify_open_converted: number;
  by_day: { day: string; reciprocal_turns: number }[];
};
