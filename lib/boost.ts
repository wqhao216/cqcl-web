// Batch B1b: dùng chung cho giao diện Gói Tăng tốc (bán LƯỢT cho một form, không bán xu).
// Kiểu dữ liệu khớp public.fn__order_json (B1a) và fn_admin_list_orders (B1b). Kiểm tra thật nằm ở hàm database:
// giao diện chỉ khóa nút, đọc số tiền và mã chuyển khoản từ đơn database trả về, không tự tính tiền cho mã QR.
import { errorCode, formatDate, vnd } from "@/lib/cqcl";

/** Hộp thư nhận báo chuyển khoản trễ hoặc sai (Product Document Bảng 13: email hỗ trợ chính thức). Đổi ở đây là đủ. */
export const BOOST_SUPPORT_EMAIL = "fillback.team@gmail.com";

/** Trang Chính sách thanh toán và hoàn tiền (Batch B2). Luồng mua mở trang này ở tab mới để không mất đơn đang làm. */
export const REFUND_POLICY_HREF = "/legal/refund";

/** Nhãn thẻ form còn suất Paid (Product Document mục 3.4 và E5). */
export const BOOST_LABEL = "Tăng tốc · gấp đôi xu";

export type OrderStatus =
  | "supply_check"
  | "supply_failed"
  | "awaiting_payment"
  | "payment_expired"
  | "awaiting_confirm"
  | "payment_mismatch"
  | "delivering"
  | "awaiting_settlement"
  | "refund_due"
  | "completed"
  | "cancelled";

export type Supply = {
  eligible?: number;
  required?: number;
  upper_bound?: boolean;
  screening_questions?: number;
};

/** Một đơn như fn__order_json trả về. transfer_code chỉ có khi đơn đang chờ thanh toán hoặc chờ xác nhận. */
export type BoostOrder = {
  id: string;
  survey_id: string;
  survey_title: string | null;
  packs: number;
  points_per_turn: number;
  turns: number;
  unit_price_vnd: number;
  amount_vnd: number;
  status: OrderStatus;
  transfer_code: string | null;
  qr_expires_at: string | null;
  supply: Supply | null;
  supply_note: string | null;
  activated_at: string | null;
  delivery_ends_at: string | null;
  delivered_turns: number | null;
  refund_vnd: number | null;
  refunded_at: string | null;
  slots_left: number | null;
  accepted_turns: number;
  created_at: string;
  existing?: boolean;
};

/** Thêm các khóa chỉ quản trị thấy (fn_admin_list_orders). */
export type AdminBoostOrder = BoostOrder & {
  buyer_email: string;
  is_self: boolean;
  paid_marked_at: string | null;
  bank_ref: string | null;
  received_vnd: number | null;
  mismatch_note: string | null;
  refund_ref: string | null;
  transfer_code_admin: string | null;
  /** Batch QR1: lúc hủy đơn (người mua hoặc quản trị). */
  cancelled_at?: string | null;
  screening_questions: { id: string; text: string; pass_answer: boolean }[];
  target_criteria: Record<string, unknown>;
  share_slug: string | null;
  survey_status: string;
  deadline: string | null;
};

/** Nhãn ngắn và màu chip theo trạng thái đơn. */
export const ORDER_STATUS: Record<OrderStatus, { label: string; chip: string }> = {
  supply_check: { label: "Đang kiểm tra người phù hợp", chip: "bg-peri-soft" },
  supply_failed: { label: "Chưa đủ người phù hợp", chip: "bg-muted" },
  awaiting_payment: { label: "Chờ chuyển khoản", chip: "bg-butter" },
  payment_expired: { label: "Mã QR đã hết hạn", chip: "bg-muted" },
  awaiting_confirm: { label: "Đang kiểm tra chuyển khoản", chip: "bg-peri-soft" },
  payment_mismatch: { label: "Chuyển khoản chưa khớp", chip: "bg-warning-soft" },
  delivering: { label: "Đang giao lượt", chip: "bg-success-soft" },
  awaiting_settlement: { label: "Chờ quyết toán", chip: "bg-peach-soft" },
  refund_due: { label: "Chờ hoàn tiền", chip: "bg-warning-soft" },
  completed: { label: "Hoàn tất", chip: "bg-muted" },
  cancelled: { label: "Đã hủy", chip: "bg-muted" },
};

/**
 * Batch QR1: trạng thái người dùng nên thấy. Đơn "Chờ chuyển khoản" đã quá hạn QR coi là "Mã QR đã hết hạn" ngay,
 * không chờ tác vụ định kỳ (5 phút) đổi trạng thái trong database.
 */
export function effectiveStatus(o: Pick<BoostOrder, "status" | "qr_expires_at">, now: number = Date.now()): OrderStatus {
  if (o.status === "awaiting_payment" && o.qr_expires_at && new Date(o.qr_expires_at).getTime() <= now) return "payment_expired";
  return o.status;
}

/** Batch QR1: chỉ đơn chưa báo chuyển khoản mới hủy được (database kiểm lại ở fn_cancel_boost_order). */
export function canCancel(o: Pick<BoostOrder, "status" | "qr_expires_at">, now: number = Date.now()): boolean {
  const st = effectiveStatus(o, now);
  return st === "supply_check" || st === "awaiting_payment";
}

/** Đơn còn đang mở với người mua (chưa tới trạng thái kết thúc). */
export const ORDER_OPEN: OrderStatus[] = [
  "supply_check",
  "awaiting_payment",
  "awaiting_confirm",
  "delivering",
  "awaiting_settlement",
  "refund_due",
];

/** Câu giải thích cho người mua theo trạng thái đơn (QR quá hạn coi là hết hạn, xem effectiveStatus). */
export function buyerNote(o: BoostOrder, now?: number): string {
  switch (effectiveStatus(o, now)) {
    case "supply_check":
      return "Form có câu sàng lọc nên nhóm Fillback kiểm tra số người phù hợp trước khi cấp mã QR. Bạn chưa phải chuyển khoản.";
    case "supply_failed":
      return `Hiện chưa đủ người điền phù hợp cho ${o.turns} lượt nên Fillback chưa bán đơn này, bạn không mất tiền. Bạn thử lại sau vài giờ, khi có thêm người dùng hoạt động.`;
    case "awaiting_payment":
      return `Quét mã QR để chuyển ${vnd(o.amount_vnd)}. Mã hiệu lực tới ${formatDate(o.qr_expires_at)}.`;
    case "payment_expired":
      return `Mã QR đã hết hạn. Nếu bạn đã lỡ chuyển khoản, gửi mã chuyển khoản tới ${BOOST_SUPPORT_EMAIL} để được hoàn tiền.`;
    case "awaiting_confirm":
      return "Đã ghi nhận. Nhóm Fillback đối chiếu sao kê rồi mở lượt cho form của bạn.";
    case "payment_mismatch":
      return o.refunded_at
        ? `Chuyển khoản chưa khớp đơn. Fillback đã hoàn ${vnd(o.refund_vnd ?? 0)} vào tài khoản bạn đã chuyển.`
        : `Chuyển khoản chưa khớp đơn nên lượt chưa được mở. Fillback hoàn ${vnd(o.refund_vnd ?? 0)} vào tài khoản bạn đã chuyển.`;
    case "delivering":
      return `Form đang nhận lượt Tăng tốc tới ${formatDate(o.delivery_ends_at)}.`;
    case "awaiting_settlement":
      return "Đơn đã ngừng nhận lượt mới. Fillback chờ các lượt cuối có kết quả (kể cả 48 giờ khiếu nại) rồi quyết toán.";
    case "refund_due":
      return `Giao được ${o.delivered_turns ?? o.accepted_turns}/${o.turns} lượt. Fillback hoàn ${vnd(o.refund_vnd ?? 0)} vào tài khoản bạn đã chuyển.`;
    case "completed":
      return o.refund_vnd
        ? `Giao được ${o.delivered_turns ?? o.accepted_turns}/${o.turns} lượt. Đã hoàn ${vnd(o.refund_vnd)} vào tài khoản bạn đã chuyển.`
        : `Giao đủ ${o.delivered_turns ?? o.accepted_turns}/${o.turns} lượt.`;
    case "cancelled":
      return `Bạn đã hủy đơn này, không mất tiền. Nếu lỡ chuyển khoản, gửi mã chuyển khoản tới ${BOOST_SUPPORT_EMAIL} để được hoàn.`;
  }
}

/** Tài khoản nhận tiền (KB-06 chưa chốt): đọc từ biến môi trường, không ghi cứng trong code.
 *  Số tài khoản nhận tiền vốn hiện công khai cho người mua nên dùng tiền tố NEXT_PUBLIC_ là đúng (không phải bí mật). */
export const BANK = {
  id: process.env.NEXT_PUBLIC_BANK_ID ?? "",
  name: process.env.NEXT_PUBLIC_BANK_NAME ?? "",
  account: process.env.NEXT_PUBLIC_BANK_ACCOUNT ?? "",
  holder: process.env.NEXT_PUBLIC_BANK_HOLDER ?? "",
};
export type Bank = typeof BANK;

/** Đủ 4 biến ngân hàng thì mới mở nút mua (thiếu thì không tạo đơn, không chiếm suất trong trần 5 gói). */
export function bankReady(bank: Bank = BANK): boolean {
  return !!(bank.id && bank.name && bank.account && bank.holder);
}

// Batch PG (điều kiện Paid GO, Bảng 16): giảng viên cho thu tiền khi website nói rõ đây là dự án môn học
// ở mọi chỗ người dùng thấy giá hoặc trả tiền. Câu chuẩn khớp Điều khoản sử dụng mục 1. Dùng lại đúng chữ, không viết lại.
export const COURSE_PROJECT_NOTE =
  "Fillback là dự án của một nhóm sinh viên trong một môn học về khởi nghiệp, đang chạy thử đến ngày 15/12/2026.";

/**
 * Câu người nhận tiền: tiền vào tài khoản CÁ NHÂN của một thành viên nhóm, nên phải nói rõ để người mua đối chiếu
 * tên trên mã QR và chống giả mạo. Tên lấy từ biến môi trường (BANK), không ghi cứng. Thiếu biến thì trả null
 * để không chỗ nào hiện tên rỗng.
 */
export function payeeNote(bank: Bank = BANK): string | null {
  if (!bankReady(bank)) return null;
  return `Tiền chuyển vào tài khoản cá nhân của ${bank.holder} (${bank.name}), thành viên nhóm phụ trách thanh toán và hoàn tiền. Fillback chỉ nhận tiền qua mã QR trong ứng dụng, vào đúng tài khoản này.`;
}

/** Ảnh mã VietQR: số tiền và nội dung lấy từ đơn database trả về, mỗi đơn đúng 1 nội dung (mã chuyển khoản). */
export function vietqrUrl(o: Pick<BoostOrder, "amount_vnd" | "transfer_code">, bank: Bank = BANK): string | null {
  if (!bankReady(bank) || !o.transfer_code || !(o.amount_vnd > 0)) return null;
  const q = new URLSearchParams({ amount: String(o.amount_vnd), addInfo: o.transfer_code, accountName: bank.holder });
  return `https://img.vietqr.io/image/${encodeURIComponent(bank.id)}-${encodeURIComponent(bank.account)}-compact2.png?${q}`;
}

// Batch TT3: thẻ chào Gói Tăng tốc đúng lúc (fn_my_boost_offers). Mốc D sắp hết suất, E1 hết suất thật, E2 vừa đủ lượt.
export type OfferMomentTT3 = "d" | "e1" | "e2";

/** Phần mua gói của thẻ D, E1 (E2 không chào gói nên là null). */
export type OfferPack =
  | { status: "ok"; turns: number; price_vnd: number; upper_bound: boolean }
  | { status: "supply"; waiting: boolean }
  | { status: "cooldown"; retry_at: string; waiting: boolean }
  | { status: "active_order"; order_status: OrderStatus }
  | { status: "cap" | "too_many" | "paid_off" };

/** Một thẻ như public.fn__boost_offer_for trả về. */
export type BoostOffer = {
  survey_id: string;
  moment: OfferMomentTT3;
  title: string | null;
  points_per_turn: number;
  accepted: number;
  turns_needed: number | null;
  free_slots: number | null;
  deadline: string | null;
  closed_at: string | null;
  pack: OfferPack | null;
  /** wallet: xu dùng được; k: lượt của 1 gói; need = k × xu mỗi lượt; x = max(0, need - wallet); n: số lượt cần điền (null khi không ước được). */
  self: { wallet: number; k: number; need: number; x: number; e: number | null; e_source: "mine" | "open" | null; n: number | null };
  extend:
    | { ok: true; reason: null }
    | { ok: false; reason: "one_form"; other_id: string; other_title: string; other_status: string }
    | { ok: false; reason: "stale_pending"; stale: number; pause_hours: number };
};

/** Câu báo lỗi khi tạo đơn, báo đã chuyển khoản hoặc hủy đơn, theo mã FBxxx của hàm database. */
export function boostErrorText(e: unknown, action: "create" | "mark_paid" | "cancel"): string {
  const code = errorCode(e);
  const msg = e instanceof Error ? e.message : "";
  if (code === "FB023") return "Hệ thống đang giao đủ số gói Tăng tốc cho phép, chưa nhận thêm đơn. Bạn thử lại sau nhé.";
  if (code === "FB003") return action === "create" ? "Không tìm thấy form của bạn." : "Không tìm thấy đơn.";
  if (action === "mark_paid" && code === "FB002" && /hết hạn/i.test(msg))
    return `Mã QR đã hết hạn. Nếu bạn đã chuyển khoản, gửi mã chuyển khoản tới ${BOOST_SUPPORT_EMAIL} để được hoàn tiền; nếu chưa, tạo đơn mới.`;
  if (action === "create" && code === "FB002" && !/sắp mở/i.test(msg))
    return "Form cần đang mở hoặc tạm dừng và còn hạn chót mới mua được Gói Tăng tốc.";
  return msg || "Có lỗi xảy ra, mời bạn thử lại.";
}

/** Database còn tắt cờ thu tiền (paid_enabled): giao diện hiện thẻ "Gói Tăng tốc sắp mở" thay cho lỗi. */
export function isComingSoonError(e: unknown): boolean {
  return errorCode(e) === "FB002" && e instanceof Error && /sắp mở/i.test(e.message);
}

/** Số giây còn lại tới một thời điểm (âm là đã qua). */
export function secondsLeft(iso: string | null, now: number = Date.now()): number {
  return iso ? Math.floor((new Date(iso).getTime() - now) / 1000) : -1;
}
