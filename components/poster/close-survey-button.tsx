"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { createClient } from "@/lib/supabase/client";
import { rpc } from "@/lib/cqcl";

export function CloseSurveyButton({ surveyId }: { surveyId: string }) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [confirming, setConfirming] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function close() {
    setBusy(true);
    setError(null);
    try {
      await rpc(createClient(), "fn_close_survey", { p_survey_id: surveyId, p_reason: "owner_closed" });
      router.refresh();
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
      setConfirming(false);
    }
  }

  if (!confirming) {
    return (
      <button type="button" onClick={() => setConfirming(true)} className="press rounded-lg border border-border px-3 py-1.5 text-sm">
        Đóng bài sớm
      </button>
    );
  }
  return (
    <span className="flex flex-wrap items-center gap-2 text-sm">
      <span>Đóng bài? Điểm còn trống sẽ về ví.</span>
      <button type="button" disabled={busy} onClick={close} className="press rounded-lg bg-red-600 px-3 py-1.5 text-white">
        Đóng
      </button>
      <button type="button" onClick={() => setConfirming(false)} className="text-muted-foreground">
        Hủy
      </button>
      {error && <span className="text-red-700">{error}</span>}
    </span>
  );
}
