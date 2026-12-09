"use client";

// Batch FM1: "Chuẩn bị form gốc" ở bước 2 của trang đăng form, khi người đăng chọn Điền trên form gốc.
// 3 mục, cùng kiểu hiển thị với self-check.tsx: ✓ ổn · ! cần sửa · ○ bạn tự xác nhận · i thông tin.
//   a. Câu Mã Fillback: Fillback tự kiểm tra khi đọc được Google Form (lib/fill-mode.ts, codeQuestionStatus).
//   b. Tin nhắn xác nhận có link quay lại Fillback: người đăng tự xác nhận.
//   c. Đối soát: dán cột Mã Fillback; chưa dán lần nào sau pause_hours (48 giờ, app_config) thì form tạm dừng.
// Dấu tick không lưu vào database; survey-form.tsx giữ trạng thái và chặn Gửi duyệt khi chưa đủ (problemsFor).
import { useState } from "react";
import type { CodeStatus } from "@/lib/fill-mode";
import { publicSiteUrl } from "@/lib/site-url";
import { cn } from "@/lib/utils";

/** Số giờ khớp app_config.pause_hours (migration a3_deadlines) */
const PAUSE_HOURS = 48;
const CODE_TITLE = "Mã Fillback";

type Mark = "ok" | "warn" | "confirm" | "info";
const MARK: Record<Mark, { sign: string; tone: string; label: string }> = {
  ok: { sign: "✓", tone: "bg-success-soft text-success", label: "ổn" },
  warn: { sign: "!", tone: "bg-warning-soft", label: "cần sửa" },
  confirm: { sign: "○", tone: "bg-muted text-muted-foreground", label: "bạn tự xác nhận" },
  info: { sign: "i", tone: "bg-peri-soft text-peri", label: "thông tin" },
};

/** Tin nhắn xác nhận soạn sẵn. base: tên miền của Fillback (NEXT_PUBLIC_SITE_URL, không có thì địa chỉ đang mở). */
export function confirmMessage(base: string): string {
  return `Cảm ơn bạn đã điền! Quay lại Fillback và bấm “Tôi đã gửi form” để nhận xu: ${base}/turns`;
}

export function LinkModeChecklist({
  status,
  isGoogle,
  robotOn,
  codeAck,
  onCodeAck,
  confirmAck,
  onConfirmAck,
  onRecheck,
  checking,
}: {
  status: CodeStatus;
  /** Link là Google Form (đối soát bằng Sheet); không thì file kết quả */
  isGoogle: boolean;
  robotOn: boolean;
  /** ! : "Câu mã của tôi đặt tên khác, tôi đã thêm rồi" · ○ : "Tôi đã thêm câu Mã Fillback" */
  codeAck: boolean;
  onCodeAck: (v: boolean) => void;
  confirmAck: boolean;
  onConfirmAck: (v: boolean) => void;
  onRecheck: () => void;
  checking: boolean;
}) {
  // Khối này chỉ hiện sau khi bấm Kiểm tra (không vẽ ở server), nên đọc được window ngay lúc tạo state
  const [base] = useState(() => publicSiteUrl() ?? (typeof window !== "undefined" ? window.location.origin : ""));
  const message = confirmMessage(base);

  const codeMark: Mark = robotOn || status === "ok" ? "ok" : status === "manual" ? (codeAck ? "ok" : "confirm") : "warn";
  const steps = (
    <ol className="t-foot list-decimal space-y-0.5 pl-4">
      <li>Mở form trong Google Forms (form khác: mở trang sửa form).</li>
      <li>Thêm câu hỏi Trả lời ngắn ở cuối form.</li>
      <li>
        Đặt tên đúng <b>{CODE_TITLE}</b>.
      </li>
      <li>Bật Bắt buộc.</li>
    </ol>
  );

  return (
    <div className="space-y-3 rounded-2xl border border-border bg-card p-4" data-tour="cach-dien-chuan-bi">
      <p className="text-[15px] font-bold">Chuẩn bị form gốc</p>
      <ul className="space-y-3.5">
        <Row mark={codeMark} title="Câu Mã Fillback">
          {robotOn ? (
            <p className="t-foot c2">Robot đã kết nối, Fillback điền sẵn mã cho người điền.</p>
          ) : status === "ok" ? (
            <p className="t-foot c2">Đã có. Fillback điền sẵn mã cho người điền.</p>
          ) : (
            <div className="space-y-2">
              {status === "fix_kind" && <p className="t-foot">Đổi câu Mã Fillback thành Trả lời ngắn và bật Bắt buộc.</p>}
              {status === "fix_name" && (
                <p className="t-foot">Đổi tên câu thành đúng “{CODE_TITLE}” để Fillback điền sẵn mã cho người điền.</p>
              )}
              {status === "missing" && <p className="t-foot">Form chưa có câu Mã Fillback. Người điền dán mã của họ vào câu này.</p>}
              {status === "manual" && <p className="t-foot c2">Fillback chưa đọc được form này nên bạn tự thêm và xác nhận.</p>}
              {(status === "missing" || status === "manual") && steps}
              <div className="flex flex-wrap gap-2">
                {(status === "missing" || status === "manual") && <CopyButton text={CODE_TITLE} label="Sao chép tên câu" />}
                {status !== "manual" && (
                  <button
                    type="button"
                    disabled={checking}
                    onClick={onRecheck}
                    className="press inline-flex min-h-11 items-center rounded-full border border-border bg-card px-4 text-sm font-semibold disabled:opacity-50"
                  >
                    {checking ? "Đang đọc form..." : "Kiểm tra lại"}
                  </button>
                )}
              </div>
              <Tick checked={codeAck} onChange={onCodeAck}>
                {status === "manual" ? "Tôi đã thêm câu Mã Fillback" : "Câu mã của tôi đặt tên khác, tôi đã thêm rồi"}
              </Tick>
            </div>
          )}
        </Row>

        <Row mark={confirmAck ? "ok" : "confirm"} title="Tin nhắn xác nhận có link quay lại Fillback">
          <div className="space-y-2">
            <p className="t-foot c2">
              {isGoogle ? "Google Forms → Cài đặt → Bản trình bày → Tin nhắn xác nhận." : "Trong phần cài đặt trang cảm ơn của form."} Dán đoạn này:
            </p>
            <p className="t-foot break-words rounded-xl bg-muted/60 px-3 py-2">{message}</p>
            <CopyButton text={message} label="Sao chép" />
            <Tick checked={confirmAck} onChange={onConfirmAck}>
              Tôi đã thêm tin nhắn xác nhận
            </Tick>
          </div>
        </Row>

        <Row mark="info" title="Đối soát">
          <p className="t-foot c2">
            {isGoogle
              ? "Khi có câu trả lời, mở Sheet câu trả lời, chép cột Mã Fillback dán ở Quản lý lượt."
              : "Khi có câu trả lời, tải file kết quả (Excel/CSV), chép cột Mã Fillback dán ở Quản lý lượt."}{" "}
            Chưa dán lần nào sau {PAUSE_HOURS} giờ thì form tạm dừng.
          </p>
        </Row>
      </ul>
    </div>
  );
}

function Row({ mark, title, children }: { mark: Mark; title: string; children: React.ReactNode }) {
  const m = MARK[mark];
  return (
    <li className="flex items-start gap-3">
      <span
        aria-label={m.label}
        className={cn("mt-0.5 flex h-6 w-6 flex-none items-center justify-center rounded-full text-[13px] font-extrabold", m.tone)}
      >
        {m.sign}
      </span>
      <div className="min-w-0 flex-1 space-y-1">
        <p className="t-sub font-semibold">{title}</p>
        {children}
      </div>
    </li>
  );
}

function Tick({ checked, onChange, children }: { checked: boolean; onChange: (v: boolean) => void; children: React.ReactNode }) {
  return (
    <label className="t-foot flex min-h-11 items-center gap-2.5">
      <input type="checkbox" className="h-5 w-5 flex-none accent-[hsl(var(--primary))]" checked={checked} onChange={(e) => onChange(e.target.checked)} />
      <span>{children}</span>
    </label>
  );
}

function CopyButton({ text, label }: { text: string; label: string }) {
  const [copied, setCopied] = useState(false);
  return (
    <button
      type="button"
      onClick={async () => {
        try {
          await navigator.clipboard.writeText(text);
          setCopied(true);
          setTimeout(() => setCopied(false), 1800);
        } catch {
          setCopied(false);
        }
      }}
      className="press inline-flex min-h-11 items-center rounded-full border border-border bg-card px-4 text-sm font-semibold"
      aria-live="polite"
    >
      {copied ? "Đã chép" : label}
    </button>
  );
}
