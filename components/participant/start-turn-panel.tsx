"use client";

// M5-01, M5-02: trả lời câu sàng lọc, bấm Bắt đầu, mở form có mã, báo "Tôi đã gửi form".
// Props theo docs/contracts.md mục 8.
import Link from "next/link";
import { useEffect, useState } from "react";
import { TurnRating } from "@/components/account/turn-rating";
import { Formi } from "@/components/brand/formi";
import { LoopArrow } from "@/components/brand/decor";
import { RelayForm, type RelayResult } from "@/components/participant/relay-form";
import { PushInvite } from "@/components/pwa/push-toggle";
import { createClient } from "@/lib/supabase/client";
import { FLAG_LABEL, formatDate, rpc } from "@/lib/cqcl";
import { CHAM_NHAT_NGAY, MOC_TU_DUYET_GIO } from "@/lib/moc-doi-soat";
import { requestTour } from "@/lib/tour";
import { cn } from "@/lib/utils";

type Props = {
  surveyId: string;
  points: number;
  minutes: number;
  screeningQuestions: { id: string; text: string }[];
  isLoggedIn: boolean;
  isOwner: boolean;
  /** relay = điền ngay trên Fillback; link = mở form ngoài có mã */
  fillMode?: "link" | "relay";
};

type StartResult =
  | { result: "started" | "resumed"; turn_id: string; code: string; form_url: string; hold_until: string; points: number }
  | { result: "screened_out" };

type ReportResult = { result: string; flags?: string[] };

const btnPrimary =
  "press inline-flex h-12 items-center justify-center gap-2 rounded-full bg-primary px-6 text-[15px] font-semibold text-primary-foreground disabled:opacity-50";
const btnOutline =
  "press inline-flex h-12 items-center justify-center gap-2 rounded-full border border-border bg-card px-6 text-[15px] font-semibold disabled:opacity-50";

export function StartTurnPanel({ surveyId, points, minutes, screeningQuestions, isLoggedIn, isOwner, fillMode = "link" }: Props) {
  const relay = fillMode === "relay";
  const [answers, setAnswers] = useState<Record<string, boolean>>({});
  const [turn, setTurn] = useState<Extract<StartResult, { turn_id: string }> | null>(null);
  const [screenedOut, setScreenedOut] = useState(false);
  const [report, setReport] = useState<ReportResult | null>(null);
  const [opened, setOpened] = useState(false);
  const [copied, setCopied] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  // Batch UX4: thẻ "Mã lượt của bạn" hiện lần đầu thì xin chạy hướng dẫn Mã Fillback (chỉ form dùng mã, không phải
  // form điền ngay trong Fillback). Đã xem thì launcher bỏ qua.
  const codeTurnId = turn && !relay ? turn.turn_id : null;
  useEffect(() => {
    if (codeTurnId) requestTour("dien-ma");
  }, [codeTurnId]);

  if (isOwner) return <p className="t-sub">Đây là form của bạn nên bạn không điền được.</p>;
  if (!isLoggedIn) {
    return (
      <Link href="/login" className={btnPrimary}>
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
      const client = createClient();
      const r = await rpc<ReportResult>(client, "fn_report_submitted", { p_turn_id: turn.turn_id });
      setReport(r);
      // Nhờ robot đọc ngay câu trả lời mới của form này. Form đã kết nối robot thì lượt được duyệt luôn.
      if (r.result === "pending_review") {
        try {
          const res = await fetch("/api/google-form/sync", {
            method: "POST",
            headers: { "content-type": "application/json" },
            body: JSON.stringify({ surveyId }),
          });
          if (res.ok) setReport(await rpc<ReportResult>(client, "fn_report_submitted", { p_turn_id: turn.turn_id }));
        } catch {
          // Robot chưa bật hoặc mạng chậm: giữ trạng thái chờ duyệt
        }
      }
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  function onRelayDone(r: RelayResult) {
    if (r.result === "accepted") setReport({ result: "accepted" });
    else if (r.result === "rejected") setReport({ result: "rejected" });
    else if (r.result === "late_unrecorded") setReport({ result: "late_unrecorded" });
    else setReport({ result: "pending_review" });
  }

  async function copyCode() {
    if (!turn) return;
    try {
      await navigator.clipboard.writeText(turn.code);
      setCopied(true);
      setTimeout(() => setCopied(false), 2000);
    } catch {
      window.prompt("Sao chép mã này:", turn.code);
    }
  }

  const errorBox = error && (
    <p role="alert" className="t-sub rounded-2xl bg-destructive/10 px-4 py-3 text-destructive">
      {error}
    </p>
  );

  if (screenedOut) {
    return (
      <div className="flex items-center gap-4">
        <Formi state="idle" size={72} className="flex-none" />
        <div className="space-y-1">
          <p className="t-hl">Cảm ơn bạn đã quan tâm</p>
          <p className="t-sub c2">Form này đang tìm người tham gia có điều kiện khác. Bạn có thể xem các form khác.</p>
          <Link href="/surveys" className="t-sub font-semibold underline underline-offset-4">
            Xem form hợp với bạn
          </Link>
        </div>
      </div>
    );
  }

  if (report) {
    if (report.result === "late_unrecorded") {
      return (
        <div className="flex items-center gap-4">
          <Formi state="sleep" size={72} className="flex-none" />
          <p className="t-sub">
            Bạn báo sau giờ giữ chỗ và form đã hết lượt, nên lượt này chưa thể ghi nhận. Rất tiếc về sự bất tiện này.
          </p>
        </div>
      );
    }
    if (report.result === "rejected") {
      return (
        <div className="space-y-4">
          <div className="flex items-center gap-4">
            <Formi state="sleep" size={80} className="flex-none" />
            <div className="space-y-1">
              <p className="t-hl">Lượt này chưa được duyệt</p>
              <p className="t-sub c2">
                Bạn trả lời chưa đúng câu kiểm tra sự tập trung mà người đăng đã báo trước, nên câu trả lời không được gửi
                và không được cộng xu. Vui lòng đọc kỹ từng câu ở các lượt sau.
              </p>
            </div>
          </div>
          <div className="flex flex-wrap gap-2">
            <Link href="/surveys" className={btnPrimary}>
              Điền form khác
            </Link>
            <Link href="/turns" className={btnOutline}>
              Xem lượt đã điền
            </Link>
          </div>
        </div>
      );
    }
    if (report.result === "accepted") {
      return (
        <div className="space-y-4">
          <div className="bg-mesh flex items-center gap-4 rounded-3xl p-4">
            <Formi state="happy" size={92} className="flex-none" />
            <div className="space-y-1">
              <p className="t-hl">Lượt điền đã được duyệt</p>
              <p className="t-sub c2">
                {relay ? (
                  "Câu trả lời đã về form của người đăng."
                ) : (
                  <>
                    Fillback đã thấy mã <b className="font-mono tracking-wider text-foreground">{turn?.code}</b> trong form.
                  </>
                )}
              </p>
              <span className="inline-flex items-center gap-1.5 rounded-full bg-butter px-3 py-1 text-[15px] font-extrabold">★ +{points} xu</span>
            </div>
          </div>
          {turn && <TurnRating turnId={turn.turn_id} />}
          <div className="flex flex-wrap gap-2">
            <Link href="/surveys" className={btnPrimary}>
              Điền form tiếp
            </Link>
            <Link href="/wallet" className={btnOutline}>
              Xem ví xu
            </Link>
          </div>
          {/* Batch NT1: mời bật thông báo sau khi nộp lượt thành công */}
          <PushInvite context="turn" />
        </div>
      );
    }
    return (
      <div className="space-y-4">
        <div className="flex items-center gap-4">
          <Formi state="wait" size={84} className="flex-none" />
          <div className="space-y-1">
            <p className="t-hl">Đã ghi nhận lượt của bạn</p>
            <p className="t-sub c2">
              Fillback đang chờ xác nhận mã <b className="font-mono tracking-wider text-foreground">{turn?.code}</b>. Khi được duyệt,
              bạn nhận {points} xu. Thường trong {MOC_TU_DUYET_GIO} giờ, chậm nhất khoảng {CHAM_NHAT_NGAY} ngày.
            </p>
          </div>
        </div>
        {turn && <TurnRating turnId={turn.turn_id} />}
        {report.flags?.length ? (
          <p className="t-foot rounded-2xl bg-warning-soft px-4 py-2.5">
            Lưu ý: lượt có cờ {report.flags.map((f) => FLAG_LABEL[f] ?? f).join(", ")}. Chủ form sẽ xem kỹ hơn.
          </p>
        ) : null}
        <div className="flex flex-wrap gap-2">
          <Link href="/turns" className={btnPrimary}>
            Xem lượt đã điền
          </Link>
          <Link href="/surveys" className={btnOutline}>
            Điền form khác
          </Link>
        </div>
        {/* Batch NT1: mời bật thông báo sau khi nộp lượt thành công */}
        <PushInvite context="turn" />
      </div>
    );
  }

  if (turn && relay) {
    return (
      <div className="space-y-4">
        <div className="flex items-center justify-between gap-3 rounded-2xl bg-muted/70 px-4 py-3">
          <div className="space-y-0.5">
            <p className="text-[15px] font-bold">Điền ngay tại đây</p>
            <p className="t-foot c2">Chỗ được giữ tới {formatDate(turn.hold_until)} · gửi xong là được duyệt ngay</p>
          </div>
          <Formi state="wait" size={48} className="flex-none" />
        </div>
        {/* Batch FM1: hướng dẫn "dien-ngay" lần đầu điền trên Fillback, xin chạy khi form đã tải (đã xem thì launcher bỏ qua) */}
        <RelayForm surveyId={surveyId} onDone={onRelayDone} onLoaded={() => requestTour("dien-ngay")} />
      </div>
    );
  }

  if (turn) {
    return (
      <div className="space-y-5">
        <div data-tour="ma-luot" className="ticket flex items-center justify-between gap-4 rounded-3xl bg-muted/70 px-5 py-4">
          <div className="space-y-1">
            <p className="t-foot c2">Mã lượt của bạn</p>
            <p className="font-mono text-[28px] font-bold tracking-[0.2em]">{turn.code}</p>
            <div className="flex flex-wrap items-center gap-x-4 gap-y-1">
              <button type="button" onClick={copyCode} className="t-foot font-semibold text-peri">
                {copied ? "Đã sao chép ✓" : "Sao chép mã"}
              </button>
              {/* Batch UX4: xem lại hướng dẫn Mã Fillback dù đã xem */}
              <button
                type="button"
                onClick={() => requestTour("dien-ma", true)}
                className="t-foot c2 font-semibold underline underline-offset-4"
              >
                Xem hướng dẫn
              </button>
            </div>
          </div>
          <div className="h-16 border-l-2 border-dashed border-border" aria-hidden />
          <div className="flex flex-col items-center">
            <Formi state="wait" size={56} />
            <span className="t-cap c2">Đang giữ chỗ</span>
          </div>
        </div>

        <ol className="space-y-3">
          {[
            turn.form_url.includes(turn.code)
              ? { t: "Mở form", d: "Mã đã được điền sẵn vào form, vui lòng không xóa.", done: opened, tour: "mo-form", prefilled: true }
              : { t: "Mở form và dán mã", d: "Tới câu “Mã Fillback” ở cuối form, dán mã ở trên vào. Thiếu mã thì lượt không được duyệt.", done: opened, tour: "mo-form", prefilled: false },
            { t: "Điền và bấm Gửi", d: `Khoảng ${minutes} phút. Chỗ được giữ tới ${formatDate(turn.hold_until)}.`, done: false },
            { t: "Quay lại bấm “Tôi đã gửi form”", d: "Fillback sẽ đối chiếu mã và cộng xu cho bạn.", done: false },
          ].map((s, i) => (
            <li
              key={s.t}
              className="flex gap-3"
              data-tour={"tour" in s ? s.tour : undefined}
              data-prefilled={"prefilled" in s ? (s.prefilled ? "1" : "0") : undefined}
            >
              <span
                className={cn(
                  "flex h-7 w-7 flex-none items-center justify-center rounded-full text-[13px] font-extrabold",
                  s.done ? "bg-primary text-primary-foreground" : "border border-border bg-card",
                )}
              >
                {s.done ? "✓" : i + 1}
              </span>
              <span className="space-y-0.5">
                <span className="block text-[15px] font-bold">{s.t}</span>
                <span className="t-foot c2 block">{s.d}</span>
              </span>
            </li>
          ))}
        </ol>

        <div className="flex flex-wrap gap-2">
          <a href={turn.form_url} target="_blank" rel="noopener noreferrer" onClick={() => setOpened(true)} className={btnPrimary}>
            Mở form
            <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden>
              <path d="M7 17L17 7M9 7h8v8" />
            </svg>
          </a>
          <button type="button" data-tour="da-gui" disabled={busy} onClick={reportSubmitted} className={btnOutline}>
            {busy ? "Đang gửi..." : "Tôi đã gửi form"}
          </button>
        </div>
        {errorBox}
      </div>
    );
  }

  return (
    <div className="space-y-5">
      <div className="space-y-1">
        <p className="t-hl">Sẵn sàng điền?</p>
        <p className="t-sub c2">
          Khoảng {minutes} phút · nhận {points} xu khi lượt được duyệt
        </p>
      </div>
      {screeningQuestions.length > 0 && (
        <div className="space-y-4 rounded-3xl bg-muted/60 p-4">
          <p className="t-cap c2">Trả lời nhanh {screeningQuestions.length} câu để xem bạn có hợp với form không</p>
          {screeningQuestions.map((q) => (
            <div key={q.id} className="space-y-2">
              <p className="text-[15px] font-semibold">{q.text}</p>
              <div className="inline-flex rounded-full bg-card p-1" role="radiogroup" aria-label={q.text}>
                {[true, false].map((v) => (
                  <button
                    key={String(v)}
                    type="button"
                    role="radio"
                    aria-checked={answers[q.id] === v}
                    onClick={() => setAnswers({ ...answers, [q.id]: v })}
                    className={cn(
                      "press h-9 min-w-[72px] rounded-full px-4 text-sm font-semibold outline-none transition-colors focus-visible:ring-2 focus-visible:ring-ring",
                      answers[q.id] === v ? "bg-primary text-primary-foreground" : "text-muted-foreground",
                    )}
                  >
                    {v ? "Có" : "Không"}
                  </button>
                ))}
              </div>
            </div>
          ))}
        </div>
      )}
      <button type="button" disabled={busy || !allAnswered} onClick={start} className={btnPrimary}>
        {busy ? "Đang xử lý..." : "Bắt đầu điền"}
        {!busy && <LoopArrow size={18} />}
      </button>
      {errorBox}
    </div>
  );
}
