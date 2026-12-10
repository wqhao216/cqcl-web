// Batch FM1: chọn cách người điền làm form (fill mode). Hàm thuần, không gọi mạng: dùng được ở server
// (app/api/form/inspect/route.ts) và trình duyệt (components/poster/survey-form.tsx, link-mode-checklist.tsx).
//   relay: điền ngay trên Fillback (câu trả lời gửi hộ về Google Form)
//   link:  điền trên form gốc, dùng Mã Fillback
// Luật gợi ý Hạo chốt 10/12 (CLAUDE.md, mục "Cách điền"): form có hình hoặc video thì đề xuất form gốc.
import type { CodeQuestion, FormItem } from "@/lib/form-schema";
import type { FillMode } from "@/lib/review-checklist";

export type { FillMode };

export type MediaSummary = { images: number; optionImages: number; videos: number; laterSectionImages: boolean };

export type FillAdvice = {
  /** Điền trên Fillback có dùng được không (false: thẻ "Điền ngay trên Fillback" bị khóa) */
  relayAvailable: boolean;
  recommended: FillMode;
  /** required: chỉ có 1 cách · strong: chọn ngược thì hiện cảnh báo · normal: gợi ý thường */
  strength: "required" | "strong" | "normal";
  reasons: string[];
  /** Cách sửa để điền trên Fillback được (form bắt đăng nhập, đang đóng…) */
  fixHint?: string;
};

/** Lý do Fillback không đọc được Google Form (chuyển từ lib/gform-public.ts, file đó xuất lại hằng này). */
export const READ_REASON: Record<string, string> = {
  login: "Form đang bắt người điền đăng nhập Google (thường do giới hạn trong trường/tổ chức, bật “Giới hạn 1 câu trả lời” hoặc thu email đã xác minh).",
  closed: "Form đang tắt nhận câu trả lời.",
  unreadable: "Fillback chưa đọc được form này.",
  not_found: "Link không phải Google Form hoặc form không tồn tại.",
  network: "Không kết nối được tới Google, bạn thử lại sau ít phút.",
  upload: "Form có câu tải tệp lên, cần đăng nhập Google.",
  shortlink: "Fillback chưa mở được link rút gọn forms.gle này. Vui lòng dán link đầy đủ của form (bắt đầu bằng docs.google.com/forms).",
  // Batch SG1: form mở được không cần đăng nhập, nhưng Google bắt đăng nhập lúc bấm Gửi
  signin:
    "Google Form đang bắt người điền đăng nhập tài khoản Google lúc bấm Gửi (thường do bật “Giới hạn ở 1 câu trả lời” hoặc “Thu thập địa chỉ email: Đã xác minh”), nên Fillback không gửi hộ câu trả lời được.",
};

/**
 * Batch SG1: cách tắt các cài đặt khiến Google bắt đăng nhập lúc gửi. Dùng chung cho gợi ý khi bấm Kiểm tra link,
 * thẻ duyệt của người quản trị và thông báo gửi người đăng (bản SQL trong migration sg1 giữ cùng nội dung).
 */
export const SIGNIN_FIX =
  "Vào Google Form → Cài đặt → Câu trả lời: tắt “Giới hạn ở 1 câu trả lời”; ở “Thu thập địa chỉ email” chọn “Không thu thập”; nếu form chỉ cho người trong trường hoặc tổ chức trả lời thì tắt giới hạn đó.";

/** Batch SG1: câu báo người điền khi form điền trên Fillback bị Google bắt đăng nhập lúc gửi. */
export const SIGNIN_FILLER_MESSAGE =
  "Form gốc đang yêu cầu đăng nhập Google khi gửi nên Fillback chưa gửi hộ được câu trả lời. Đây không phải lỗi của bạn: Fillback đã báo người đăng tắt cài đặt đó. Bạn không bị trừ xu, chỗ giữ sẽ tự hết hạn. Bạn điền form khác trước nhé.";

const REVIEW_RETURN = "Nhóm duyệt sẽ trả về form cần đăng nhập hoặc đang đóng. Bạn sửa cài đặt rồi bấm Kiểm tra lại.";

/** Gợi ý cách gỡ, theo lý do Fillback chưa đọc được form (chuyển từ survey-form.tsx). */
export function blockedHint(reason?: string): string {
  if (reason === "shortlink") return "Bạn dán link đầy đủ rồi bấm Kiểm tra lại để người điền làm ngay trong app được.";
  if (reason === "closed") return "Bạn mở lại nhận câu trả lời trong Google Forms rồi bấm Kiểm tra lại.";
  if (reason === "signin") return `${SIGNIN_FIX} Sau đó bấm Kiểm tra lại để người điền làm ngay trên Fillback được.`;
  if (reason === "login" || reason === "upload")
    return "Bạn tắt cài đặt đó (hoặc bỏ câu tải tệp) rồi bấm Kiểm tra lại để người điền làm ngay trong app được.";
  return "Bạn có thể bấm Kiểm tra lại sau ít phút.";
}

/** Đếm hình và video của form (mục đã đọc được). */
export function summarizeMedia(items: FormItem[]): MediaSummary {
  let images = 0;
  let optionImages = 0;
  let videos = 0;
  let laterSectionImages = false;
  for (const it of items) {
    const hasImage = (it.image !== null && it.image !== undefined) || it.kind === "image";
    const hasOptionImage = (it.options ?? []).some((o) => o.image !== null && o.image !== undefined);
    const hasVideo = !!it.video || it.kind === "video";
    if (hasImage) images++;
    if (hasOptionImage) optionImages++;
    if (hasVideo) videos++;
    if (it.section > 0 && (hasImage || hasOptionImage || hasVideo)) laterSectionImages = true;
  }
  return { images, optionImages, videos, laterSectionImages };
}

export type AdviceInput = {
  platform: "google" | "other";
  readable: boolean;
  /** Mã lý do trong READ_REASON (login, signin, closed, upload, unreadable, shortlink…) */
  blockReason?: string;
  media?: MediaSummary;
};

/** Gợi ý cách điền theo kết quả bấm Kiểm tra. Luật xét đúng thứ tự (superprompt FM1, mục 1b). */
export function adviseFillMode(input: AdviceInput): FillAdvice {
  // 1. Form ngoài Google
  if (input.platform === "other") {
    return { relayAvailable: false, recommended: "link", strength: "required", reasons: ["Form ngoài Google chỉ điền được trên form gốc."] };
  }
  // 2. Google Form không đọc được hoặc không gửi hộ được
  if (!input.readable) {
    const reason = input.blockReason ?? "unreadable";
    const reasons = [READ_REASON[reason] ?? READ_REASON.unreadable];
    if (reason === "login" || reason === "upload" || reason === "closed") reasons.push(REVIEW_RETURN);
    // Batch SG1: link vẫn mở được, chỉ lúc gửi mới cần đăng nhập, nên form gốc vẫn dùng được (người điền tự đăng nhập)
    if (reason === "signin") reasons.push("Bạn vẫn đăng được bằng cách Điền trên form gốc: người điền đăng nhập Google rồi gửi.");
    return { relayAvailable: false, recommended: "link", strength: "required", reasons, fixHint: blockedHint(reason) };
  }
  const m = input.media ?? { images: 0, optionImages: 0, videos: 0, laterSectionImages: false };
  // 3, 4. Có hình hoặc video
  if (m.images > 0 || m.optionImages > 0 || m.videos > 0) {
    const parts: string[] = [];
    if (m.images) parts.push(`${m.images} hình`);
    if (m.optionImages) parts.push(`${m.optionImages} câu chọn bằng hình`);
    if (m.videos) parts.push(`${m.videos} video`);
    const media = m.videos && !m.images && !m.optionImages ? "video" : m.videos ? "hình và video" : "hình";
    return {
      relayAvailable: true,
      recommended: "link",
      strength: m.optionImages > 0 || m.videos > 0 ? "strong" : "normal",
      reasons: [
        `Form có ${parts.join(", ")}.`,
        `Trên Fillback, ${media} có thể tải chậm hoặc không hiện${m.laterSectionImages ? ", nhất là ở phần sau" : ""}. Người điền thấy đủ ${media} khi làm trên form gốc.`,
      ],
    };
  }
  // 5. Chỉ có chữ
  return {
    relayAvailable: true,
    recommended: "relay",
    strength: "normal",
    reasons: ["Form chỉ có chữ, điền ngay trên Fillback nhanh nhất và bạn khỏi đối soát."],
  };
}

/** Lời khuyên khi kiểm tra link lỗi và người đăng chọn "Đăng bằng mã lượt, không cần kiểm tra". */
export const UNCHECKED_ADVICE: FillAdvice = {
  relayAvailable: false,
  recommended: "link",
  strength: "required",
  reasons: ["Fillback chưa kiểm tra được link này."],
};

/** Link điền sẵn mã cho form gốc. fn_start_turn thay CQCLCODE bằng mã lượt (ràng buộc surveys_prefill_has_placeholder). */
export function buildPrefillUrl(formId: string, entry: string): string {
  return `https://docs.google.com/forms/d/e/${formId}/viewform?usp=pp_url&entry.${entry}=CQCLCODE`;
}

/** Link do buildPrefillUrl tạo (để phân biệt với link điền sẵn cũ người đăng tự dán, kiểu "legacy"). */
export const AUTO_PREFILL_RE = /^https:\/\/docs\.google\.com\/forms\/d\/e\/[A-Za-z0-9_-]{20,}\/viewform\?usp=pp_url&entry\.\d+=CQCLCODE$/;

/**
 * Trạng thái câu Mã Fillback của form gốc.
 * ok: đúng tên, trả lời ngắn, bắt buộc · fix_kind: đúng tên mà sai dạng hoặc không bắt buộc ·
 * fix_name: có câu gần giống mà sai tên · missing: không có · manual: Fillback không đọc được form, người đăng tự xác nhận.
 */
export type CodeStatus = "ok" | "fix_kind" | "fix_name" | "missing" | "manual";

export function codeQuestionStatus(formRead: boolean, q: CodeQuestion | null | undefined): CodeStatus {
  if (!formRead) return "manual";
  if (!q) return "missing";
  if (!q.exactName) return "fix_name";
  if (q.kind !== "short" || !q.required) return "fix_kind";
  return "ok";
}

/** Giá trị code_question của sự kiện fill_mode_choice. */
export function codeStatusForTrack(s: CodeStatus): "ok" | "fix" | "missing" | "manual" {
  return s === "fix_kind" || s === "fix_name" ? "fix" : s;
}

/** Chữ thường, bỏ dấu tiếng Việt (đ → d). */
function fold(s: string): string {
  return s.toLowerCase().normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/đ/g, "d");
}

/** Tiêu đề gần giống câu Mã Fillback (bỏ dấu, chữ thường, chứa "ma fillback" hoặc "fillback code"). */
export function isLooseCodeTitle(title: string): boolean {
  const t = fold(title).replace(/\s+/g, " ");
  return t.includes("ma fillback") || t.includes("fillback code");
}

export const FILL_MODE_LABEL: Record<FillMode, string> = {
  relay: "Điền ngay trên Fillback",
  link: "Điền trên form gốc",
};
