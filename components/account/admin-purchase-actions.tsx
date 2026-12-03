"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { createClient } from "@/lib/supabase/client";
import { rpc } from "@/lib/cqcl";

// Nút duyệt hoặc hủy đơn chuyển khoản trên trang Quản trị.
export function AdminPurchaseActions({ id }: { id: string }) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  async function run(fn: "fn_admin_confirm_purchase" | "fn_admin_cancel_purchase") {
    if (fn === "fn_admin_cancel_purchase" && !window.confirm("Hủy đơn này?")) return;
    setBusy(true);
    setError(null);
    try {
      await rpc(createClient(), fn, { p_id: id });
      router.refresh();
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }
  return (
    <span className="flex flex-wrap items-center gap-2">
      <button type="button" disabled={busy} onClick={() => run("fn_admin_confirm_purchase")} className="press h-9 rounded-full bg-primary px-4 text-[13px] font-semibold text-primary-foreground disabled:opacity-50">
        Đã nhận tiền
      </button>
      <button type="button" disabled={busy} onClick={() => run("fn_admin_cancel_purchase")} className="press h-9 rounded-full border border-border bg-card px-4 text-[13px] font-semibold disabled:opacity-50">
        Hủy
      </button>
      {error && <span className="text-sm text-destructive">{error}</span>}
    </span>
  );
}

// Đánh dấu đã chuyển trả tiền cho phần lượt trả trước chưa dùng.
export function AdminRefundButton({ batchId }: { batchId: string }) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  async function run() {
    if (!window.confirm("Xác nhận đã chuyển trả tiền cho người mua?")) return;
    setBusy(true);
    setError(null);
    try {
      await rpc(createClient(), "fn_admin_mark_refunded", { p_batch_id: batchId });
      router.refresh();
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }
  return (
    <span className="flex items-center gap-2">
      <button type="button" disabled={busy} onClick={run} className="press h-9 rounded-full bg-primary px-4 text-[13px] font-semibold text-primary-foreground disabled:opacity-50">
        Đã hoàn tiền
      </button>
      {error && <span className="text-sm text-destructive">{error}</span>}
    </span>
  );
}
