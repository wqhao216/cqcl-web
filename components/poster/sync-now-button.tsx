"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";

// Bắt robot đọc câu trả lời mới ngay, không chờ lịch 5 phút.
export function SyncNowButton({ surveyId }: { surveyId: string }) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState<string | null>(null);
  async function run() {
    setBusy(true);
    setNote(null);
    try {
      const res = await fetch("/api/google-form/sync", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ surveyId }),
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error ?? "Không đọc được form");
      const accepted = (data.results ?? []).filter((r: { result: string }) => r.result === "accepted").length;
      setNote(data.forms ? `Đã đọc form · ${accepted} lượt được duyệt` : "Không có lượt nào đang chờ");
      router.refresh();
    } catch (e) {
      setNote((e as Error).message);
    } finally {
      setBusy(false);
    }
  }
  return (
    <span className="flex flex-wrap items-center gap-2">
      <button type="button" disabled={busy} onClick={run} className="press inline-flex h-10 items-center rounded-full border border-border bg-card px-4 text-sm font-semibold disabled:opacity-50">
        {busy ? "Đang đọc..." : "Đọc câu trả lời ngay"}
      </button>
      {note && <span className="t-foot c2">{note}</span>}
    </span>
  );
}
