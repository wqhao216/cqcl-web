"use client";

// M5-01, M5-02: trả lời câu sàng lọc, bấm Bắt đầu, mở form có mã, báo "Tôi đã gửi form".
// Props theo docs/contracts.md mục 8.
import Link from "next/link";
import { useState } from "react";
import { createClient } from "@/lib/supabase/client";
import { FLAG_LABEL, formatDate, rpc } from "@/lib/cqcl";

type Props = {
  surveyId: string;
  points: 1 | 2;
  minutes: number;
  screeningQuestions: { id: string; text: string }[];
  isLoggedIn: boolean;
  isOwner: boolean;
};

type StartResult =
  | { result: "started" | "resumed"; turn_id: string; code: string; form_url: string; hold_until: string; points: number }
  | { result: "screened_out" };

type ReportResult = { result: string; flags?: string[] };

export function StartTurnPanel({ surveyId, points, minutes, screeningQuestions, isLoggedIn, isOwner }: Props) {
  const [answers, setAnswers] = useState<Record<string, boolean>>({});
  const [turn, setTurn] = useState<Extract<StartResult, { turn_id: string }> | null>(null);
  const [screenedOut, setScreenedOut] = useState(false);
  const [report, setReport] = useState<ReportResult | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  if (isOwner) return <p className="t-sub">Đây là bài của bạn nên bạn không điền được.</p>;
  if (!isLoggedIn) {
    return (
      <Link href="/login" className="press inline-block rounded-lg bg-primary px-4 py-2 text-sm text-primary-foreground">
        Đăng nhập để tham gia
      </Link>
    );
  }

  const allAnswered = screeningQuestions.every((q) => q.id in answers);

  async function start() {
    setBusy(true);
    setError(null);
    try {
      const r = await rpc<StartResult>(createClient(), "fn_start_turn", { p_survey_id: surveyId, p_answers: answers });
      if (r.result === "screened_out") setScreenedOut(true);
      else setTurn(r);
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  async function reportSubmitted() {
    if (!turn) return;
    setBusy(true);
    setError(null);
    try {
      setReport(await rpc<ReportResult>(createClient(), "fn_report_submitted", { p_turn_id: turn.turn_id }));
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  const errorBox = error && <p className="t-sub rounded-lg bg-red-50 px-3 py-2 text-red-700">{error}</p>;

  if (screenedOut) {
    return (
      <div className="space-y-2">
        <p className="t-hl">Cảm ơn bạn!</p>
        <p className="t-sub text-muted-foreground">Bài này đang tìm người có điều kiện khác. Bạn xem thử các bài khác nhé.</p>
        <Link href="/surveys" className="t-sub text-primary">
          Xem bài phù hợp với bạn
        </Link>
      </div>
    );
  }

  if (report) {
    if (report.result === "late_unrecorded") {
      return (
        <p className="t-sub rounded-lg bg-amber-50 px-3 py-2 text-amber-800">
          Bạn báo sau giờ giữ chỗ và bài đã hết lượt, nên lượt này chưa thể ghi nhận. Xin lỗi bạn nhé.
        </p>
      );
    }
    return (
      <div className="space-y-2">
        <p className="t-hl">Đã ghi nhận! 🎉</p>
        <p className="t-sub text-muted-foreground">
          Người đăng sẽ kiểm tra mã <b className="font-mono">{turn?.code}</b> trong Sheet và chấp nhận trong 72 giờ. Khi được chấp
          nhận, bạn nhận {points} điểm.
        </p>
        {report.flags?.length ? (
          <p className="t-foot text-amber-700">Lưu ý: lượt có cờ {report.flags.map((f) => FLAG_LABEL[f] ?? f).join(", ")}.</p>
        ) : null}
        <Link href="/turns" className="t-sub text-primary">
          Xem các lượt đã điền
        </Link>
      </div>
    );
  }

  if (turn) {
    return (
      <div className="space-y-3">
        <p className="t-sub">
          Mã của bạn: <b className="font-mono text-lg tracking-widest">{turn.code}</b>
        </p>
        <p className="t-foot text-muted-foreground">
          Mã đã được điền sẵn trong form, bạn đừng xóa nhé. Chỗ của bạn được giữ tới {formatDate(turn.hold_until)}.
        </p>
        <ol className="t-sub list-decimal space-y-1 pl-5">
          <li>Bấm Mở form, điền và bấm Gửi trên Google Form.</li>
          <li>Quay lại đây, bấm Tôi đã gửi form.</li>
        </ol>
        <div className="flex flex-wrap gap-2">
          <a
            href={turn.form_url}
            target="_blank"
            rel="noopener noreferrer"
            className="press rounded-lg bg-primary px-4 py-2 text-sm text-primary-foreground"
          >
            Mở form
          </a>
          <button type="button" disabled={busy} onClick={reportSubmitted} className="press rounded-lg border border-border px-4 py-2 text-sm">
            {busy ? "Đang gửi..." : "Tôi đã gửi form"}
          </button>
        </div>
        {errorBox}
      </div>
    );
  }

  return (
    <div className="space-y-4">
      <p className="t-sub">
        Khoảng {minutes} phút · nhận {points} điểm khi được chấp nhận
      </p>
      {screeningQuestions.map((q) => (
        <div key={q.id} className="space-y-2">
          <p className="t-sub font-medium">{q.text}</p>
          <div className="flex gap-2">
            {[true, false].map((v) => (
              <button
                key={String(v)}
                type="button"
                onClick={() => setAnswers({ ...answers, [q.id]: v })}
                className={`press rounded-full border px-4 py-1.5 text-sm ${
                  answers[q.id] === v ? "border-primary bg-secondary text-secondary-foreground" : "border-border"
                }`}
              >
                {v ? "Có" : "Không"}
              </button>
            ))}
          </div>
        </div>
      ))}
      <button
        type="button"
        disabled={busy || !allAnswered}
        onClick={start}
        className="press rounded-lg bg-primary px-4 py-2 text-sm text-primary-foreground disabled:opacity-50"
      >
        {busy ? "Đang xử lý..." : "Bắt đầu"}
      </button>
      {errorBox}
    </div>
  );
}
