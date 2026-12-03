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
      <button
        type="button"
        disabled={busy}
        onClick={report}
        className="press inline-flex h-10 items-center rounded-full border border-border bg-card px-4 text-sm font-semibold disabled:opacity-50"
      >
        {busy ? "Đang gửi..." : "Tôi đã gửi form"}
      </button>
      {error && (
        <span role="alert" className="text-sm text-destructive">
          {error}
        </span>
      )}
    </>
  );
}
