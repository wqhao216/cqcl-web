"use client";

// Batch FM1: phần đầu bước 2 "Cách người điền làm form" của trang đăng form.
// Khối đề xuất (Fillback gợi ý cách nào, vì sao) và hai thẻ chọn kiểu radio. Thẻ được đề xuất đứng trước
// (điện thoại: nằm trên; máy tính: cột trái). Người đăng chọn ngược gợi ý được, trừ khi điền trên Fillback không dùng được.
import { useRef } from "react";
import { Icon } from "@/components/brand/icons";
import { FILL_MODE_LABEL, type FillAdvice, type FillMode } from "@/lib/fill-mode";
import { cn } from "@/lib/utils";

const CARDS: Record<FillMode, { title: string; lines: { k: string; v: string }[] }> = {
  relay: {
    title: "Điền ngay trên Fillback",
    lines: [
      { k: "Người điền", v: "làm ngay trong app, không chép mã." },
      {
        k: "Bạn",
        v: "không cần thêm câu Mã Fillback, không phải dán mã. Lượt không có cờ được duyệt ngay khi gửi. Có câu bẫy Fillback tự chấm.",
      },
      { k: "Lưu ý", v: "hình và video có thể tải chậm hoặc không hiện. Không dùng được với form bắt đăng nhập hoặc có câu tải tệp." },
      { k: "Hợp với", v: "form chữ, trắc nghiệm, thang điểm." },
    ],
  },
  link: {
    title: "Điền trên form gốc (dùng Mã Fillback)",
    lines: [
      { k: "Người điền", v: "thấy form đúng như bạn thiết kế, đủ hình và video." },
      { k: "Bạn", v: "thêm 1 câu Mã Fillback vào form, rồi dán cột mã ở Quản lý lượt để duyệt, ít nhất mỗi 48 giờ." },
      { k: "Lưu ý", v: "câu bẫy không được tự chấm, bạn tự xem câu trả lời (trừ khi robot đã kết nối)." },
      { k: "Hợp với", v: "form có hình, video, form ngoài Google." },
    ],
  },
};

export function FillModeChooser({
  advice,
  mode,
  onChange,
  onRecheck,
  checking,
}: {
  advice: FillAdvice;
  mode: FillMode | null;
  onChange: (m: FillMode) => void;
  onRecheck: () => void;
  checking: boolean;
}) {
  const order: FillMode[] = advice.recommended === "relay" ? ["relay", "link"] : ["link", "relay"];
  const enabled = (m: FillMode) => m === "link" || advice.relayAvailable;
  const refs = useRef<Record<string, HTMLButtonElement | null>>({});

  // Bàn phím kiểu radio: mũi tên chuyển giữa các thẻ dùng được và chọn luôn
  function onKey(e: React.KeyboardEvent, current: FillMode) {
    if (!["ArrowLeft", "ArrowRight", "ArrowUp", "ArrowDown"].includes(e.key)) return;
    e.preventDefault();
    const choices = order.filter(enabled);
    const i = choices.indexOf(current);
    const step = e.key === "ArrowLeft" || e.key === "ArrowUp" ? -1 : 1;
    const next = choices[(i + step + choices.length) % choices.length];
    if (!next) return;
    onChange(next);
    refs.current[next]?.focus();
  }

  // Ô đang được Tab tới: thẻ đang chọn; chưa chọn thì thẻ đầu dùng được
  const tabTarget = mode && enabled(mode) ? mode : order.find(enabled);

  return (
    <div className="space-y-4">
      <div className="space-y-1.5 rounded-2xl bg-butter-soft px-4 py-3.5" data-tour="cach-dien-goi-y">
        <p className="text-[15px] font-bold">
          <span aria-hidden>★ </span>Fillback đề xuất: {FILL_MODE_LABEL[advice.recommended]}
        </p>
        <ul className="t-foot list-disc space-y-0.5 pl-4">
          {advice.reasons.map((r) => (
            <li key={r}>{r}</li>
          ))}
        </ul>
        {advice.fixHint && (
          <div className="flex flex-wrap items-center gap-x-3 gap-y-2 pt-1">
            <p className="t-foot min-w-0 flex-1">{advice.fixHint}</p>
            <button
              type="button"
              disabled={checking}
              onClick={onRecheck}
              className="press inline-flex min-h-11 flex-none items-center rounded-full border border-border bg-card px-4 text-sm font-semibold disabled:opacity-50"
            >
              {checking ? "Đang đọc form..." : "Kiểm tra lại"}
            </button>
          </div>
        )}
      </div>

      <div role="radiogroup" aria-label="Cách người điền làm form" className="grid grid-cols-1 gap-3 lg:grid-cols-2" data-tour="cach-dien-the">
        {order.map((m) => {
          const card = CARDS[m];
          const on = mode === m;
          const ok = enabled(m);
          const recommended = advice.recommended === m;
          return (
            <button
              key={m}
              ref={(el) => {
                refs.current[m] = el;
              }}
              type="button"
              role="radio"
              aria-checked={on}
              aria-disabled={!ok}
              tabIndex={tabTarget === m ? 0 : -1}
              onClick={() => ok && onChange(m)}
              onKeyDown={(e) => onKey(e, m)}
              className={cn(
                "relative flex min-h-11 flex-col gap-2 rounded-2xl border bg-card p-4 text-left outline-none transition-colors focus-visible:ring-2 focus-visible:ring-ring",
                on ? "border-2 border-primary" : "border-border",
                ok ? "press" : "cursor-not-allowed opacity-55",
              )}
            >
              <span className="flex items-start justify-between gap-2">
                <span className="text-[15px] font-bold leading-snug">{card.title}</span>
                <span className="flex flex-none items-center gap-1.5">
                  {recommended && <span className="t-cap rounded-full bg-butter px-2 py-0.5">Đề xuất</span>}
                  <span
                    aria-hidden
                    className={cn(
                      "flex h-6 w-6 items-center justify-center rounded-full border",
                      on ? "border-primary bg-primary text-primary-foreground" : "border-border",
                    )}
                  >
                    {on && <Icon name="check" size={14} />}
                  </span>
                </span>
              </span>
              {!ok && <span className="t-foot font-semibold text-warning">{advice.reasons[0]}</span>}
              <span className="t-foot block space-y-1">
                {card.lines.map((l) => (
                  <span key={l.k} className="block">
                    <b>{l.k}:</b> {l.v}
                  </span>
                ))}
              </span>
            </button>
          );
        })}
      </div>

      {mode === "relay" && advice.recommended === "link" && advice.strength === "strong" && (
        <p role="status" className="t-sub rounded-2xl bg-warning-soft px-4 py-3">
          Form có hình hoặc video, người điền có thể không thấy khi làm trên Fillback và trả lời sai. Bạn vẫn muốn điền trên Fillback?
        </p>
      )}
    </div>
  );
}
