"use client";

// Góp ý chung cho Fillback: điểm giới thiệu 0–10 (NPS) và một câu góp ý.
import { usePathname } from "next/navigation";
import { useState } from "react";
import { Formi } from "@/components/brand/formi";
import { createClient } from "@/lib/supabase/client";
import { rpc } from "@/lib/cqcl";
import { cn } from "@/lib/utils";

export function FeedbackDialog({ trigger, className }: { trigger?: React.ReactNode; className?: string }) {
  const pathname = usePathname();
  const [open, setOpen] = useState(false);
  const [score, setScore] = useState<number | null>(null);
  const [message, setMessage] = useState("");
  const [busy, setBusy] = useState(false);
  const [done, setDone] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function send() {
    setBusy(true);
    setError(null);
    try {
      await rpc(createClient(), "fn_submit_feedback", {
        p_kind: score === null ? "general" : "nps",
        p_score: score,
        p_message: message || null,
        p_page: pathname,
      });
      setDone(true);
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  function close() {
    setOpen(false);
    setTimeout(() => {
      setDone(false);
      setScore(null);
      setMessage("");
      setError(null);
    }, 200);
  }

  return (
    <>
      <button type="button" onClick={() => setOpen(true)} className={className}>
        {trigger ?? "Góp ý"}
      </button>
      {open && (
        <div className="fixed inset-0 z-50 flex items-end justify-center bg-black/30 p-3 sm:items-center" role="dialog" aria-modal="true" aria-label="Góp ý cho Fillback" onClick={close}>
          <div className="card-soft w-full max-w-[480px] space-y-5 p-6" onClick={(e) => e.stopPropagation()}>
            {done ? (
              <div className="flex flex-col items-center gap-3 py-4 text-center">
                <Formi state="happy" size={96} />
                <p className="t-hl">Cảm ơn bạn đã góp ý!</p>
                <p className="t-sub c2">Nhóm Fillback đọc từng góp ý và sửa trong tuần này.</p>
                <button type="button" onClick={close} className="press mt-1 h-11 rounded-full bg-primary px-6 text-[15px] font-semibold text-primary-foreground">
                  Đóng
                </button>
              </div>
            ) : (
              <>
                <div className="space-y-1">
                  <p className="t-t2">Góp ý cho Fillback</p>
                  <p className="t-sub c2">Bạn có muốn giới thiệu Fillback cho bạn bè không?</p>
                </div>
                <div>
                  <div className="grid grid-cols-11 gap-1" role="radiogroup" aria-label="Điểm từ 0 đến 10">
                    {Array.from({ length: 11 }, (_, i) => (
                      <button
                        key={i}
                        type="button"
                        role="radio"
                        aria-checked={score === i}
                        onClick={() => setScore(i)}
                        className={cn(
                          "press h-10 rounded-xl text-sm font-bold outline-none focus-visible:ring-2 focus-visible:ring-ring",
                          score === i ? "bg-primary text-primary-foreground" : i >= 9 ? "bg-success-soft" : i >= 7 ? "bg-butter-soft" : "bg-muted",
                        )}
                      >
                        {i}
                      </button>
                    ))}
                  </div>
                  <div className="t-cap c2 mt-1.5 flex justify-between">
                    <span>Không bao giờ</span>
                    <span>Chắc chắn có</span>
                  </div>
                </div>
                <label className="block space-y-1.5">
                  <span className="t-hl block">Điều gì làm bạn thấy khó dùng, hoặc muốn có thêm?</span>
                  <textarea
                    value={message}
                    onChange={(e) => setMessage(e.target.value)}
                    maxLength={2000}
                    rows={4}
                    placeholder="Ví dụ: mình muốn lọc form theo số phút…"
                    className="w-full rounded-2xl border border-input bg-card px-4 py-3 text-[15px] outline-none focus-visible:ring-2 focus-visible:ring-ring"
                  />
                </label>
                {error && <p role="alert" className="t-sub rounded-2xl bg-destructive/10 px-4 py-3 text-destructive">{error}</p>}
                <div className="flex justify-end gap-2">
                  <button type="button" onClick={close} className="press h-11 rounded-full px-5 text-[15px] font-semibold text-muted-foreground">
                    Để sau
                  </button>
                  <button
                    type="button"
                    disabled={busy || (score === null && !message.trim())}
                    onClick={send}
                    className="press h-11 rounded-full bg-primary px-6 text-[15px] font-semibold text-primary-foreground disabled:opacity-50"
                  >
                    {busy ? "Đang gửi..." : "Gửi góp ý"}
                  </button>
                </div>
              </>
            )}
          </div>
        </div>
      )}
    </>
  );
}
