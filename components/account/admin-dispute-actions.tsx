"use client";

// Batch A4: nhóm vận hành quyết định khiếu nại trên trang Quản trị.
// Bắt buộc ghi lý do (ít nhất 5 ký tự). Quyết định là cuối cùng nên hỏi lại trước khi gửi.
import { useRouter } from "next/navigation";
import { useState } from "react";
import { createClient } from "@/lib/supabase/client";
import { rpc } from "@/lib/cqcl";

export function AdminDisputeActions({ id, points }: { id: number; points: number }) {
  const router = useRouter();
  const [note, setNote] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function resolve(accept: boolean) {
    const ask = accept
      ? `Chấp nhận khiếu nại? Người điền được cộng ${points} xu. Quyết định là cuối cùng.`
      : "Giữ từ chối? Xu của lượt trả về quỹ form (form đã đóng thì về ví người đăng). Quyết định là cuối cùng.";
    if (!window.confirm(ask)) return;
    setBusy(true);
    setError(null);
    try {
      await rpc(createClient(), "fn_ops_resolve_appeal", { p_dispute_id: id, p_accept: accept, p_note: note.trim() });
      router.refresh();
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  const ok = note.trim().length >= 5;
  return (
    <div className="space-y-2">
      <input
        value={note}
        onChange={(e) => setNote(e.target.value)}
        maxLength={1000}
        placeholder="Lý do quyết định (người điền sẽ thấy)"
        className="h-10 w-full rounded-full border border-input bg-card px-4 text-sm outline-none focus-visible:ring-2 focus-visible:ring-ring"
      />
      <span className="flex flex-wrap items-center gap-2">
        <button
          type="button"
          disabled={busy || !ok}
          onClick={() => resolve(true)}
          className="press h-9 rounded-full bg-primary px-4 text-[13px] font-semibold text-primary-foreground disabled:opacity-50"
        >
          Chấp nhận
        </button>
        <button
          type="button"
          disabled={busy || !ok}
          onClick={() => resolve(false)}
          className="press h-9 rounded-full border border-border bg-card px-4 text-[13px] font-semibold disabled:opacity-50"
        >
          Giữ từ chối
        </button>
        {error && <span className="text-sm text-destructive">{error}</span>}
      </span>
    </div>
  );
}
