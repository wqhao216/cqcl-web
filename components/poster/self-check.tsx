"use client";

// Batch PO1: "Tự kiểm tra trước khi gửi". Cùng 6 bước với thẻ duyệt của người quản trị (lib/review-checklist.ts).
// Mỗi mục có 1 trong 3 trạng thái: ✓ ổn (Fillback tự nhận ra) · ! nên sửa (kèm cách sửa) · ○ người đăng tự xác nhận.
// KHÔNG chặn nút Gửi duyệt (problemsFor trong survey-form.tsx giữ nguyên, database vẫn kiểm tra). Dấu tick không lưu.
// Batch FM1: bước 2 và 3 theo cách điền người đăng chọn ở bước 2 của bộ sửa, lấy trạng thái từ checklist
// "Chuẩn bị form gốc" (components/poster/link-mode-checklist.tsx).
import { useState } from "react";
import { SIGNIN_FIX } from "@/lib/fill-mode";
import type { FormItem } from "@/lib/form-schema";
import { reviewSteps, type FillMode } from "@/lib/review-checklist";
import { cn } from "@/lib/utils";

export type State = "ok" | "warn" | "confirm";
type Check = { state: State; note?: string };

export type SelfCheckInput = {
  /** Kết quả bấm Kiểm tra link ở bước 1 (Inspect.kind của survey-form.tsx) */
  inspectKind: "idle" | "checking" | "relay" | "blocked" | "other" | "legacy" | "error";
  blockedReason?: string;
  robotOn: boolean;
  /** Batch FM1: cách điền đang chọn (null: chưa chọn, coi như form gốc) */
  mode: FillMode | null;
  /** Batch FM1: câu Mã Fillback theo checklist Chuẩn bị form gốc: ✓ có / ! cần sửa / ○ tự xác nhận */
  codeCheck: State;
  /** Batch FM1: đã tick "Tôi đã thêm tin nhắn xác nhận" ở checklist */
  confirmDone: boolean;
  declaredMinutes: number;
  estimateMinutes: number | null;
  /** Câu hỏi Fillback đọc được (form điền trong Fillback hoặc robot), null nếu không đọc được */
  items: FormItem[] | null;
  /** Bật câu kiểm tra chú ý mà chưa chọn câu bẫy, khi câu bẫy dùng được */
  attentionWithoutTraps: boolean;
  /** Chọn đúng 1 trường hoặc đúng 1 nhóm ngành */
  narrowCriteria: boolean;
  /** Hạn chót dạng ô datetime-local (giờ máy người dùng), rỗng nếu chưa đặt */
  deadline: string;
};

const SENSITIVE = [
  "số điện thoại",
  "sđt",
  "sdt",
  "cccd",
  "căn cước",
  "cmnd",
  "mssv",
  "mã số sinh viên",
  "số tài khoản",
  "ngân hàng",
  "mật khẩu",
  "địa chỉ nhà",
];

/** Chữ thường, bỏ dấu tiếng Việt (đ → d), để dò từ khóa cả khi người viết gõ không dấu. */
function fold(s: string): string {
  return s.toLowerCase().normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/đ/g, "d");
}
const SENSITIVE_FOLDED = SENSITIVE.map(fold);

/** Tiêu đề câu hỏi có hỏi thông tin nhạy cảm (tối đa 3 câu). */
export function sensitiveQuestions(items: FormItem[]): string[] {
  const out: string[] = [];
  for (const it of items) {
    const text = fold(`${it.title ?? ""} ${it.description ?? ""}`);
    if (SENSITIVE_FOLDED.some((k) => new RegExp(`(^|[^a-z0-9])${k}([^a-z0-9]|$)`).test(text))) {
      out.push(it.title || "Câu không có tiêu đề");
      if (out.length >= 3) break;
    }
  }
  return out;
}

export function evaluate(x: SelfCheckInput): Check[] {
  // Fillback đọc được form (link mở được không cần đăng nhập) và người đăng chọn điền trên Fillback (Batch FM1)
  const readable = x.inspectKind === "relay";
  const relay = readable && x.mode === "relay";

  // 1. Link mở được không cần đăng nhập
  let c1: Check;
  if (readable) c1 = { state: "ok" };
  else if (x.inspectKind === "blocked" && x.blockedReason === "login")
    c1 = { state: "warn", note: "Form đang bắt đăng nhập Google. Vào Cài đặt của form, tắt Giới hạn 1 câu trả lời và giới hạn trong tổ chức." };
  // Batch SG1: link mở được nhưng Google bắt đăng nhập lúc bấm Gửi
  else if (x.inspectKind === "blocked" && x.blockedReason === "signin")
    c1 = { state: "warn", note: `Google bắt người điền đăng nhập lúc bấm Gửi. ${SIGNIN_FIX}` };
  else if (x.inspectKind === "idle" || x.inspectKind === "checking" || x.inspectKind === "error")
    c1 = { state: "warn", note: "Bấm Kiểm tra link ở bước 1." };
  else c1 = { state: "confirm", note: "Mở link ở tab ẩn danh, không đăng nhập vẫn thấy form." };

  // 2. Form điền trong Fillback thì Fillback đọc được form; form dùng Mã Fillback thì có câu Mã Fillback
  //    (trạng thái lấy từ checklist Chuẩn bị form gốc ở bước 2)
  const c2: Check =
    relay || x.robotOn || x.codeCheck === "ok"
      ? { state: "ok" }
      : x.codeCheck === "warn"
        ? { state: "warn", note: "Xem mục Câu Mã Fillback ở bước 2: thêm câu, đặt đúng tên, trả lời ngắn, bắt buộc." }
        : { state: "confirm", note: "Form có câu Mã Fillback, trả lời ngắn, bắt buộc" };

  // 3. Tin nhắn xác nhận (không bắt buộc với form điền trong Fillback). Đã tick ở bước 2 thì coi như ổn.
  const c3: Check =
    relay || x.confirmDone ? { state: "ok" } : { state: "confirm", note: "Tin nhắn xác nhận của form có link quay lại Fillback" };

  // 4. Thời lượng: số khai lệch ước tính của Fillback từ 3 phút
  const c4: Check =
    x.estimateMinutes !== null && Math.abs(x.declaredMinutes - x.estimateMinutes) >= 3
      ? {
          state: "warn",
          note: `Bạn khai ${x.declaredMinutes} phút, Fillback ước tính ${x.estimateMinutes} phút. Người duyệt sẽ chạy thử và chốt lại, số xu giữ trước có thể đổi.`,
        }
      : { state: "ok" };

  // 5. Thông tin nhạy cảm
  let c5: Check;
  if (x.items && x.items.length) {
    const hits = sensitiveQuestions(x.items);
    c5 = hits.length
      ? { state: "warn", note: `Câu có thể hỏi thông tin nhạy cảm: ${hits.map((t) => `“${t}”`).join(", ")}. Bỏ câu đó hoặc để không bắt buộc.` }
      : { state: "ok" };
  } else {
    c5 = { state: "confirm", note: "Chủ đề rủi ro thấp, không hỏi thông tin nhạy cảm" };
  }

  // 6. Tiêu chí, câu sàng lọc, câu bẫy
  const hoursLeft = x.deadline ? (new Date(x.deadline).getTime() - Date.now()) / 3_600_000 : null;
  let c6: Check;
  if (x.attentionWithoutTraps)
    c6 = { state: "warn", note: "Bạn bật câu kiểm tra chú ý nhưng chưa chọn câu bẫy. Chọn câu bẫy ở bước 5 hoặc bỏ lý do từ chối này." };
  else if (x.narrowCriteria && hoursLeft !== null && hoursLeft > 0 && hoursLeft < 48)
    c6 = { state: "warn", note: "Tiêu chí hẹp mà hạn ngắn thì khó đủ lượt, nên lùi hạn chót." };
  else c6 = { state: "confirm", note: "Tiêu chí, câu sàng lọc, lý do từ chối rõ ràng" };

  return [c1, c2, c3, c4, c5, c6];
}

const MARK: Record<State, { sign: string; tone: string; label: string }> = {
  ok: { sign: "✓", tone: "bg-success-soft text-success", label: "ổn" },
  warn: { sign: "!", tone: "bg-warning-soft", label: "nên sửa" },
  confirm: { sign: "○", tone: "bg-muted text-muted-foreground", label: "tự xác nhận" },
};

export function SelfCheck(props: SelfCheckInput) {
  const [open, setOpen] = useState(false);
  const [ticked, setTicked] = useState<boolean[]>(() => Array(6).fill(false));
  const checks = evaluate(props);
  const labels = reviewSteps(props.inspectKind === "relay" && props.mode === "relay" ? "relay" : "link");

  const okCount = checks.filter((c, i) => c.state === "ok" || (c.state === "confirm" && ticked[i])).length;
  const warnCount = checks.filter((c) => c.state === "warn").length;
  const waitCount = checks.filter((c, i) => c.state === "confirm" && !ticked[i]).length;
  const summary = [
    `${okCount}/6 mục ổn`,
    warnCount ? `${warnCount} mục nên xem lại` : null,
    waitCount ? `${waitCount} mục chờ bạn xác nhận` : null,
  ]
    .filter(Boolean)
    .join(" · ");

  const shown = checks.map((c, i) => ({ c, i })).filter(({ c }) => open || c.state === "warn");

  return (
    <section className="card-soft space-y-3 p-5" aria-label="Tự kiểm tra trước khi gửi">
      <div className="flex flex-wrap items-baseline justify-between gap-x-3 gap-y-1">
        <p className="text-[15px] font-bold">Tự kiểm tra trước khi gửi (30 giây)</p>
        <p className={cn("t-foot", warnCount ? "font-semibold" : "c2")}>{summary}</p>
      </div>
      {shown.length > 0 && (
        <ul className="space-y-2.5">
          {shown.map(({ c, i }) => {
            const m = MARK[c.state];
            return (
              <li key={i} className="flex items-start gap-3">
                <span
                  aria-label={m.label}
                  className={cn("mt-0.5 flex h-6 w-6 flex-none items-center justify-center rounded-full text-[13px] font-extrabold", m.tone)}
                >
                  {m.sign}
                </span>
                <div className="min-w-0 flex-1 space-y-0.5">
                  <p className="t-sub">{labels[i]}</p>
                  {c.note && c.state !== "confirm" && <p className="t-foot c2">{c.note}</p>}
                  {c.state === "confirm" && (
                    <label className="t-foot flex items-center gap-2">
                      <input
                        type="checkbox"
                        className="h-4 w-4 accent-[hsl(var(--primary))]"
                        checked={ticked[i]}
                        onChange={(e) => setTicked(ticked.map((t, j) => (j === i ? e.target.checked : t)))}
                      />
                      <span className="c2">Mình đã kiểm tra{c.note && c.note !== labels[i] ? `: ${c.note}` : ""}</span>
                    </label>
                  )}
                </div>
              </li>
            );
          })}
        </ul>
      )}
      <button type="button" onClick={() => setOpen(!open)} className="t-foot font-semibold underline underline-offset-2">
        {open ? "Thu gọn" : "Xem cả 6 mục"}
      </button>
      <p className="t-cap c2">Phần này chỉ để bạn tự xem trước, không chặn nút Gửi duyệt. Nhóm Fillback vẫn duyệt đủ 6 bước.</p>
    </section>
  );
}
