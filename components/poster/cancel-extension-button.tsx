"use client";

// Batch GH2: rút yêu cầu gia hạn đang chờ duyệt (fn_cancel_extension). Form vẫn Đã đóng như trước khi gửi, không có xu
// nào bị giữ (xu chỉ giữ trước lúc yêu cầu được duyệt). Dùng ở danh sách Form của tôi và trang /poster/surveys/[id].
import { useRouter } from "next/navigation";
import { useEffect, useState } from "react";
import { rpc } from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/client";

export function CancelExtensionButton({ extensionId, className }: { extensionId: string; className?: string }) {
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

  async function cancel() {
    setBusy(true);
    setError(null);
    try {
      await rpc<{ result: string }>(createClient(), "fn_cancel_extension", { p_extension_id: extensionId });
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
      <button
        type="button"
        onClick={() => {
          setError(null);
          setOpen(true);
        }}
        className={className ?? "press inline-flex h-10 items-center rounded-full border border-border bg-card px-4 text-sm font-semibold"}
      >
        Rút yêu cầu
      </button>
      {open && (
        <div
          className="fixed inset-0 z-50 flex items-end justify-center bg-black/30 p-3 sm:items-center"
          role="dialog"
          aria-modal="true"
          aria-labelledby={`cancel-ext-${extensionId}`}
          onClick={() => !busy && setOpen(false)}
        >
          <div className="card-soft w-full max-w-[440px] space-y-4 p-6" onClick={(e) => e.stopPropagation()}>
            <div className="space-y-1">
              <p id={`cancel-ext-${extensionId}`} className="t-t2">
                Rút yêu cầu gia hạn?
              </p>
              <p className="t-sub c2">
                Form giữ nguyên trạng thái Đã đóng. Sau đó bạn gia hạn ngay (không sửa nội dung) hoặc gửi một yêu cầu mới.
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
                onClick={cancel}
                autoFocus
                className="press h-11 rounded-full bg-primary px-6 text-[15px] font-semibold text-primary-foreground disabled:opacity-50"
              >
                {busy ? "Đang rút..." : "Rút yêu cầu"}
              </button>
            </div>
          </div>
        </div>
      )}
    </>
  );
}
