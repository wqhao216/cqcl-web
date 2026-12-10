"use client";

// Batch FD1: bỏ form Nháp hoặc Trả về (fn_discard_survey). Form đã bỏ biến mất khỏi danh sách của người đăng,
// không sửa, không gửi duyệt được nữa và không còn chặn form khác cùng link. Database không xóa dòng, không đụng xu.
// Dùng ở thẻ form trong /poster/surveys và trang sửa /poster/surveys/[id].
// Batch GH1: trang Gia hạn dùng để bỏ form nháp cùng link, rồi quay lại chính trang Gia hạn (redirectTo).
import { useRouter } from "next/navigation";
import { useEffect, useState } from "react";
import { createClient } from "@/lib/supabase/client";
import { rpc } from "@/lib/cqcl";

export function DiscardSurveyButton({
  surveyId,
  title,
  className,
  redirectTo = "/poster/surveys",
}: {
  surveyId: string;
  title: string | null;
  className?: string;
  /** Trang mở sau khi bỏ form. Mặc định danh sách Form của tôi. */
  redirectTo?: string;
}) {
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

  async function discard() {
    setBusy(true);
    setError(null);
    try {
      await rpc<{ result: string }>(createClient(), "fn_discard_survey", { p_survey_id: surveyId });
      setOpen(false);
      router.push(redirectTo);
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
        className={className ?? "press inline-flex h-10 items-center rounded-full px-3 text-sm font-semibold text-muted-foreground"}
      >
        Bỏ form này
      </button>
      {open && (
        <div
          className="fixed inset-0 z-50 flex items-end justify-center bg-black/30 p-3 sm:items-center"
          role="dialog"
          aria-modal="true"
          aria-labelledby={`discard-${surveyId}`}
          onClick={() => !busy && setOpen(false)}
        >
          <div className="card-soft w-full max-w-[440px] space-y-4 p-6" onClick={(e) => e.stopPropagation()}>
            <p id={`discard-${surveyId}`} className="t-t2">
              Bỏ form “{title || "Chưa đặt tên"}”? Form sẽ biến mất khỏi danh sách của bạn và không khôi phục được.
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
                autoFocus
                className="press h-11 rounded-full px-5 text-[15px] font-semibold text-muted-foreground"
              >
                Thôi
              </button>
              <button
                type="button"
                disabled={busy}
                onClick={discard}
                className="press h-11 rounded-full bg-destructive px-6 text-[15px] font-semibold text-white disabled:opacity-50"
              >
                {busy ? "Đang bỏ form..." : "Bỏ form"}
              </button>
            </div>
          </div>
        </div>
      )}
    </>
  );
}
