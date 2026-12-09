"use client";

// Batch FM1: nút "Xem gợi ý cách điền" trong thẻ duyệt form của người quản trị.
// Gọi lại /api/form/inspect với link form (người quản trị đã đăng nhập), hiện số hình, video, câu Mã Fillback,
// Fillback đề xuất gì và người đăng chọn gì. Chỉ đọc, không đổi database.
import { useState } from "react";
import { FILL_MODE_LABEL, codeQuestionStatus, type FillAdvice, type FillMode, type MediaSummary } from "@/lib/fill-mode";
import type { CodeQuestion } from "@/lib/form-schema";

type Result = { advice: FillAdvice; media: MediaSummary | null; codeQuestion: CodeQuestion | null; formRead: boolean };

const CODE_TEXT = {
  ok: "Có, đúng tên, trả lời ngắn, bắt buộc",
  fix_kind: "Có, đúng tên nhưng không phải trả lời ngắn hoặc không bắt buộc",
  fix_name: "Có câu gần giống nhưng sai tên",
  missing: "Không có",
  manual: "Không đọc được form, cần mở form để xem",
} as const;

export function FillAdviceCheck({ formUrl, chosen }: { formUrl: string; chosen: FillMode }) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [r, setR] = useState<Result | null>(null);

  async function load() {
    setBusy(true);
    setError(null);
    try {
      const res = await fetch("/api/form/inspect", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ url: formUrl }),
      });
      const d = await res.json();
      if (!res.ok || !d.advice) throw new Error(d.error ?? "Không đọc được gợi ý.");
      setR({ advice: d.advice, media: d.media ?? null, codeQuestion: d.codeQuestion ?? null, formRead: !!d.formRead });
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  if (!r) {
    return (
      <div className="space-y-1">
        <button
          type="button"
          disabled={busy}
          onClick={load}
          className="press inline-flex h-10 items-center rounded-full border border-border bg-card px-4 text-sm font-semibold disabled:opacity-50"
        >
          {busy ? "Đang đọc form..." : "Xem gợi ý cách điền"}
        </button>
        {error && <p className="t-foot text-destructive">{error}</p>}
      </div>
    );
  }

  const m = r.media;
  const differ = r.advice.recommended !== chosen;
  return (
    <div className="t-sub space-y-1.5 rounded-2xl bg-muted/60 px-4 py-3">
      <p>
        <b>Fillback đề xuất:</b> {FILL_MODE_LABEL[r.advice.recommended]}
        {r.advice.strength === "required" ? " (cách duy nhất)" : r.advice.strength === "strong" ? " (đề xuất mạnh)" : ""}
      </p>
      <p>
        <b>Người đăng chọn:</b> {FILL_MODE_LABEL[chosen]}
        {differ && <span className="font-semibold text-warning"> · Người đăng chọn khác đề xuất</span>}
      </p>
      <p className="t-foot c2">{r.advice.reasons.join(" ")}</p>
      {m && (
        <p className="t-foot">
          {m.images} hình · {m.optionImages} câu chọn bằng hình · {m.videos} video
        </p>
      )}
      <p className="t-foot">Câu Mã Fillback: {CODE_TEXT[codeQuestionStatus(r.formRead, r.codeQuestion)]}</p>
    </div>
  );
}
