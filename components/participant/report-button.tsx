"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { createClient } from "@/lib/supabase/client";
import { rpc } from "@/lib/cqcl";

// Nút "Tôi đã gửi form" trên trang Lượt đã điền.
export function ReportButton({ turnId }: { turnId: string }) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function report() {
    setBusy(true);
    setError(null);
    try {
      await rpc(createClient(), "fn_report_submitted", { p_turn_id: turnId });
      router.refresh();
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  return (
    <>
      <button type="button" disabled={busy} onClick={report} className="press rounded-lg border border-border px-3 py-1.5 text-sm">
        {busy ? "Đang gửi..." : "Tôi đã gửi form"}
      </button>
      {error && <span className="text-sm text-red-700">{error}</span>}
    </>
  );
}
