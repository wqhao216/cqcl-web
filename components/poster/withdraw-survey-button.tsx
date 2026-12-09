"use client";

// Batch ED1: rút form đang chờ duyệt về Nháp để sửa (fn_withdraw_survey). Dùng ở danh sách Form của tôi và trang
// /poster/surveys/[id]. Nút "Hoàn tác" ngay sau khi gửi duyệt (components/poster/survey-form.tsx) gọi cùng hàm.
// Form đã được duyệt thì không sửa được thời lượng, số lượt hay tiêu chí (database báo FB002).
import { useRouter } from "next/navigation";
import { useEffect, useState } from "react";
import { createClient } from "@/lib/supabase/client";
import { rpc } from "@/lib/cqcl";

/** Gọi fn_withdraw_survey. Lỗi ném RpcError với câu tiếng Việt của database. */
export async function withdrawSurvey(surveyId: string): Promise<void> {
  await rpc<{ result: string }>(createClient(), "fn_withdraw_survey", { p_survey_id: surveyId });
}

export function WithdrawSurveyButton({ surveyId, className }: { surveyId: string; className?: string }) {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape" && !busy) setOpen(false);
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [open, busy]);

  async function withdraw() {
    setBusy(true);
    setError(null);
    try {
      await withdrawSurvey(surveyId);
      setOpen(false);
      // Trang /poster/surveys/[id] của form Nháp là bộ sửa
      router.push(`/poster/surveys/${surveyId}`);
      router.refresh();
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  return (
    <>
      <button
        type="button"
        onClick={() => {
          setError(null);
          setOpen(true);
        }}
        className={
          className ?? "press inline-flex h-10 items-center rounded-full border border-border bg-card px-4 text-sm font-semibold"
        }
      >
        Rút lại để sửa
      </button>
      {open && (
        <div
          className="fixed inset-0 z-50 flex items-end justify-center bg-black/30 p-3 sm:items-center"
          role="dialog"
          aria-modal="true"
          aria-labelledby={`withdraw-${surveyId}`}
          onClick={() => !busy && setOpen(false)}
        >
          <div className="card-soft w-full max-w-[440px] space-y-4 p-6" onClick={(e) => e.stopPropagation()}>
            <div className="space-y-1">
              <p id={`withdraw-${surveyId}`} className="t-t2">
                Rút form về Nháp để sửa?
              </p>
              <p className="t-sub c2">
                Form rời hàng chờ duyệt. Gửi duyệt lại thì form xếp hàng lại từ đầu, nhóm Fillback duyệt trong 12 giờ (08:00–22:00).
              </p>
            </div>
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
                Thôi
              </button>
              <button
                type="button"
                disabled={busy}
                onClick={withdraw}
                autoFocus
                className="press h-11 rounded-full bg-primary px-6 text-[15px] font-semibold text-primary-foreground disabled:opacity-50"
              >
                {busy ? "Đang rút lại..." : "Rút lại"}
              </button>
            </div>
          </div>
        </div>
      )}
    </>
  );
}
