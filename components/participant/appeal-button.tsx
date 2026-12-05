"use client";

// Batch A4: nút "Khiếu nại" cho lượt bị từ chối trên trang Lượt đã điền.
// Hiện kèm đồng hồ còn bao lâu; hết hạn (appeal_until) thì tự ẩn. Database vẫn chặn lại nếu quá hạn (FB017).
import { useRouter } from "next/navigation";
import { useEffect, useState } from "react";
import { createClient } from "@/lib/supabase/client";
import { rpc } from "@/lib/cqcl";

export const APPEAL_EMAIL = "fillback.team@gmail.com";
const MAX = 1000;

function left(ms: number): string {
  const min = Math.max(1, Math.ceil(ms / 60000));
  const h = Math.floor(min / 60);
  const m = min % 60;
  if (h === 0) return `${m} phút`;
  return m ? `${h} giờ ${m} phút` : `${h} giờ`;
}

export function AppealButton({ turnId, code, until }: { turnId: string; code: string; until: string }) {
  const router = useRouter();
  const deadline = new Date(until).getTime();
  const [now, setNow] = useState(() => Date.now());
  const [open, setOpen] = useState(false);
  const [message, setMessage] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    const id = setInterval(() => setNow(Date.now()), 30000);
    return () => clearInterval(id);
  }, []);

  if (deadline - now <= 0) return null;

  async function send() {
    setBusy(true);
    setError(null);
    try {
      await rpc(createClient(), "fn_submit_appeal", { p_turn_id: turnId, p_message: message.trim() });
      setOpen(false);
      router.refresh();
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  return (
    <>
      <div className="flex flex-wrap items-center gap-2">
        <button
          type="button"
          onClick={() => setOpen(true)}
          className="press inline-flex h-10 items-center rounded-full border border-border bg-card px-4 text-sm font-semibold"
        >
          Khiếu nại
        </button>
        <span className="t-cap c2" suppressHydrationWarning>
          Còn {left(deadline - now)} để khiếu nại
        </span>
      </div>
      {open && (
        <div
          className="fixed inset-0 z-50 flex items-end justify-center bg-black/30 p-3 sm:items-center"
          role="dialog"
          aria-modal="true"
          aria-label="Khiếu nại lượt bị từ chối"
          onClick={() => !busy && setOpen(false)}
        >
          <div className="card-soft w-full max-w-[480px] space-y-4 p-6" onClick={(e) => e.stopPropagation()}>
            <div className="space-y-1">
              <p className="t-t2">Khiếu nại lượt {code}</p>
              <p className="t-sub c2">
                Mỗi lượt chỉ khiếu nại 1 lần. Nhóm Fillback trả lời trong 48 giờ và quyết định đó là cuối cùng.
              </p>
            </div>
            <label className="block space-y-1.5">
              <span className="t-hl block">Vì sao bạn nghĩ lượt này không nên bị từ chối?</span>
              <textarea
                value={message}
                onChange={(e) => setMessage(e.target.value)}
                maxLength={MAX}
                rows={4}
                placeholder="Ví dụ: mình đã điền đủ và không sửa câu Mã Fillback…"
                className="w-full rounded-2xl border border-input bg-card px-4 py-3 text-[15px] outline-none focus-visible:ring-2 focus-visible:ring-ring"
              />
              <span className="t-cap c2 block text-right">
                {message.length}/{MAX}
              </span>
            </label>
            <p className="t-cap c2">
              Không gửi được? Gửi email tới{" "}
              <a href={`mailto:${APPEAL_EMAIL}?subject=Khiếu nại lượt ${code}`} className="font-semibold underline">
                {APPEAL_EMAIL}
              </a>{" "}
              kèm mã lượt {code}.
            </p>
            {error && (
              <p role="alert" className="t-sub rounded-2xl bg-destructive/10 px-4 py-3 text-destructive">
                {error}
              </p>
            )}
            <div className="flex justify-end gap-2">
              <button
                type="button"
                disabled={busy}
                onClick={() => setOpen(false)}
                className="press h-11 rounded-full px-5 text-[15px] font-semibold text-muted-foreground"
              >
                Để sau
              </button>
              <button
                type="button"
                disabled={busy || !message.trim()}
                onClick={send}
                className="press h-11 rounded-full bg-primary px-6 text-[15px] font-semibold text-primary-foreground disabled:opacity-50"
              >
                {busy ? "Đang gửi..." : "Gửi khiếu nại"}
              </button>
            </div>
          </div>
        </div>
      )}
    </>
  );
}
