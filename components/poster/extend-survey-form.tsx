"use client";

// Batch GH1: bộ nhập Gia hạn form / Thêm lượt (trang /poster/surveys/[id]/extend).
// - Tóm tắt form: lượt đã duyệt, lượt đang chờ, xu mỗi lượt, link chia sẻ giữ nguyên.
// - Chỗ chặn (chỉ khi mở lại form đã đóng): form khác đang chiếm suất 1 form, lượt chờ quá 48 giờ chưa đối soát,
//   form nháp cùng link. Database chặn lại lần nữa trong fn_extend_survey.
// - Số lượt thêm, hạn chót, mô tả, kiểm tra form Google còn nhận câu trả lời (/api/form/inspect).
// - Bấm nút thì mở hộp thoại xem lại (SubmitReviewDialog). Mã yêu cầu (p_request_id) tạo 1 lần khi mở hộp thoại và
//   giữ nguyên khi thử lại vì lỗi mạng, nên bấm lại không gia hạn 2 lần.
import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useRef, useState } from "react";
import { DiscardSurveyButton } from "@/components/poster/discard-survey-button";
import { SubmitReviewDialog, type ReviewRow } from "@/components/poster/submit-review-dialog";
import {
  MAX_DEADLINE,
  MAX_DEADLINE_INPUT,
  MAX_DEADLINE_LABEL,
  errorCode,
  formatDateFull,
  pointsFor,
  rpc,
  timeLeftText,
  type RpcError,
} from "@/lib/cqcl";
import { READ_REASON, blockedHint } from "@/lib/fill-mode";
import { isGoogleFormUrl } from "@/lib/form-schema";
import { createClient } from "@/lib/supabase/client";
import { cn } from "@/lib/utils";

export type ExtendSurvey = {
  id: string;
  status: string;
  title: string | null;
  objective: string | null;
  form_url: string | null;
  accepted: number;
  /** Lượt đang giữ suất trong quỹ (đang điền còn giờ, chờ duyệt, tranh chấp...) */
  inflight: number;
  /** Xu mỗi lượt đã chốt lúc duyệt */
  points: number;
  turns_needed: number;
  deadline: string | null;
};

type Blockers = {
  other: { id: string; title: string | null } | null;
  stale: number;
  draftDup: { id: string; title: string | null } | null;
};

type ExtendResult =
  | { result: "insufficient_points"; needed: number; available: number; shortfall: number; max_add: number }
  | { result: string; survey_id: string; turns_needed: number; duplicate?: boolean };

/** Kết quả kiểm tra form còn nhận câu trả lời */
type Accepting = { kind: "checking" } | { kind: "accepting" } | { kind: "closed" } | { kind: "unknown" };

const DEFAULT_ADD = 10;

/** Mã yêu cầu chống trùng. Trình duyệt cũ không có crypto.randomUUID thì tự tạo UUID v4. */
function newRequestId(): string {
  if (typeof crypto !== "undefined" && typeof crypto.randomUUID === "function") return crypto.randomUUID();
  const b = new Uint8Array(16);
  crypto.getRandomValues(b);
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  const h = Array.from(b, (x) => x.toString(16).padStart(2, "0")).join("");
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20)}`;
}

/** Ô datetime-local (giờ Việt Nam) sang thời điểm ISO */
function vnInputToIso(value: string): string {
  return new Date(`${value}:00+07:00`).toISOString();
}

export function ExtendSurveyForm({
  survey: s,
  available: availableAtLoad,
  defaultDeadline,
  oldDeadlineInput,
  blockers,
}: {
  survey: ExtendSurvey;
  /** Xu dùng được (fn_my_wallet.available). null: không đọc được, không báo thiếu xu trước. */
  available: number | null;
  /** Hạn chót mặc định, dạng ô datetime-local theo giờ Việt Nam */
  defaultDeadline: string;
  /** Hạn cũ của form đang chạy (dạng ô datetime-local). Hạn mới không được sớm hơn. */
  oldDeadlineInput: string | null;
  blockers: Blockers;
}) {
  const router = useRouter();
  const closed = s.status === "closed";
  const [add, setAdd] = useState<number>(DEFAULT_ADD);
  const [deadline, setDeadline] = useState(defaultDeadline);
  const [objective, setObjective] = useState(s.objective ?? "");
  const [available, setAvailable] = useState<number | null>(availableAtLoad);
  const [accepting, setAccepting] = useState<Accepting>(() =>
    s.form_url && isGoogleFormUrl(s.form_url) ? { kind: "checking" } : { kind: "unknown" },
  );
  const [manualAck, setManualAck] = useState(false);
  const [estimate, setEstimate] = useState<number | null>(null);
  const [problems, setProblems] = useState<string[]>([]);
  const [review, setReview] = useState(false);
  const [busy, setBusy] = useState(false);
  // network: lỗi mạng, chưa rõ database đã nhận chưa (nút trong hộp thoại thành "Thử lại")
  const [error, setError] = useState<{ text: string; network?: boolean; link?: { href: string; label: string } } | null>(null);
  // Thiếu xu theo câu trả lời của database (số dư có thể đã đổi từ lúc mở trang)
  const [serverShort, setServerShort] = useState(false);
  const requestId = useRef<string | null>(null);
  // Lỗi mạng: chưa biết database đã gia hạn chưa. Giữ mã yêu cầu kể cả khi người đăng sửa số, để không gia hạn 2 lần.
  const uncertain = useRef(false);

  const points = Math.max(1, s.points);
  const addOk = Number.isInteger(add) && add >= 1;
  const target = (closed ? s.accepted + s.inflight : s.turns_needed) + (addOk ? add : 0);
  const needed = (addOk ? add : 0) * points;
  const shortfall = available !== null ? needed - available : 0;
  const maxAdd = available !== null ? Math.floor(available / points) : null;
  const confirmAccepting = accepting.kind === "accepting" || (accepting.kind === "unknown" && manualAck);
  const blocked = closed && (!!blockers.other || blockers.stale > 0 || !!blockers.draftDup);
  const longer = estimate !== null && pointsFor(estimate) > points;
  const actionLabel = closed ? "Gia hạn và mở lại" : "Thêm lượt";

  async function checkAccepting() {
    if (!s.form_url || !isGoogleFormUrl(s.form_url)) return setAccepting({ kind: "unknown" });
    setAccepting({ kind: "checking" });
    try {
      const res = await fetch("/api/form/inspect", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ url: s.form_url }),
      });
      const d = await res.json();
      if (!res.ok) return setAccepting({ kind: "unknown" });
      if (typeof d.estimatedMinutes === "number" && d.estimatedMinutes > 0) setEstimate(d.estimatedMinutes);
      if (d.reason === "closed") return setAccepting({ kind: "closed" });
      setAccepting(d.formRead ? { kind: "accepting" } : { kind: "unknown" });
    } catch {
      setAccepting({ kind: "unknown" });
    }
  }

  useEffect(() => {
    void checkAccepting();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  /** Người đăng đổi số liệu: lần gửi sau là một yêu cầu mới (trừ khi lần trước lỗi mạng, chưa rõ kết quả). */
  function changed() {
    if (!uncertain.current) requestId.current = null;
    setServerShort(false);
    setProblems([]);
  }

  /** Hạn chót gửi lên database. Giữ đúng giây của hạn cũ và hạn muộn nhất (ô nhập chỉ có tới phút). */
  function deadlineIso(): string {
    if (oldDeadlineInput && deadline === oldDeadlineInput && s.deadline) return s.deadline;
    if (deadline === MAX_DEADLINE_INPUT) return new Date(MAX_DEADLINE).toISOString();
    return vnInputToIso(deadline);
  }

  function problemsNow(): string[] {
    const p: string[] = [];
    if (!addOk) p.push("Số lượt thêm từ 1 trở lên");
    else if (target > 500) p.push(`Mục tiêu mới tối đa 500 lượt (đang là ${target} lượt)`);
    else if (available !== null && shortfall > 0) p.push(`Bạn còn thiếu ${shortfall} xu`);
    if (!deadline) p.push("Chọn hạn chót");
    else {
      const t = new Date(deadlineIso()).getTime();
      if (!(t > Date.now())) p.push("Hạn chót phải sau hiện tại");
      else if (t > new Date(MAX_DEADLINE).getTime()) p.push(`Hạn chót muộn nhất là ${MAX_DEADLINE_LABEL}`);
      else if (oldDeadlineInput && s.deadline && t < new Date(s.deadline).getTime()) p.push("Hạn chót mới không được sớm hơn hạn cũ");
    }
    if (objective.trim().length > 300) p.push("Mô tả tối đa 300 ký tự");
    if (accepting.kind === "checking") p.push("Đang kiểm tra form còn nhận câu trả lời, bạn chờ chút");
    else if (accepting.kind === "closed") p.push("Form đang tắt nhận câu trả lời");
    else if (!confirmAccepting) p.push("Xác nhận form vẫn đang nhận câu trả lời");
    return p;
  }

  function openReview() {
    const p = problemsNow();
    setProblems(p);
    setError(null);
    if (p.length) return;
    // Mã yêu cầu tạo 1 lần khi mở hộp thoại; giữ nguyên khi thử lại vì lỗi mạng
    requestId.current ??= newRequestId();
    setReview(true);
  }

  async function confirm() {
    if (busy) return;
    // Thường đã tạo lúc mở hộp thoại; database vừa từ chối thì lần bấm lại là yêu cầu mới
    requestId.current ??= newRequestId();
    setBusy(true);
    setError(null);
    const objTrim = objective.trim();
    try {
      const r = await rpc<ExtendResult>(createClient(), "fn_extend_survey", {
        p_request_id: requestId.current,
        p_survey_id: s.id,
        p_add_turns: add,
        p_deadline: deadlineIso(),
        // null = giữ mô tả cũ; chuỗi rỗng = xóa mô tả
        p_objective: objTrim === (s.objective ?? "").trim() ? null : objTrim,
        p_confirm_accepting: confirmAccepting,
        p_estimated_minutes: estimate,
      });
      uncertain.current = false;
      if (r.result === "insufficient_points") {
        // Số dư vừa đổi: quay về phần số lượt với số mới, lần gửi sau là yêu cầu mới
        const short = r as Extract<ExtendResult, { result: "insufficient_points" }>;
        requestId.current = null;
        setAvailable(short.available);
        setServerShort(true);
        setReview(false);
        setTimeout(() => document.getElementById("buoc-luot")?.scrollIntoView({ behavior: "smooth", block: "start" }), 50);
        return;
      }
      router.push(`/poster/surveys/${s.id}`);
      router.refresh();
    } catch (e) {
      const code = errorCode(e);
      if (!code) {
        // Lỗi mạng: chưa rõ database đã nhận chưa. Giữ mã yêu cầu, bấm lại không bị gia hạn 2 lần.
        uncertain.current = true;
        setError({
          text: "Kết nối mạng không ổn định, chưa rõ đã gia hạn chưa. Bạn bấm Thử lại, form không bị gia hạn 2 lần.",
          network: true,
        });
      } else {
        // Database đã trả lời (từ chối): lần gửi sau là yêu cầu mới
        uncertain.current = false;
        requestId.current = null;
        const detail = (e as RpcError).detail;
        const link =
          code === "FB030"
            ? { href: `/poster/surveys/${s.id}/reconcile`, label: "Đối soát trước" }
            : detail && ["FB005", "FB025", "FB026"].includes(code)
              ? { href: `/poster/surveys/${detail}`, label: "Xem form đó" }
              : undefined;
        setError({ text: (e as Error).message, link });
      }
    } finally {
      setBusy(false);
    }
  }

  const rows: ReviewRow[] = [
    { label: "Form", value: s.title || "Chưa đặt tên" },
    { label: "Thêm", value: `${add} lượt`, target: "buoc-luot" },
    { label: "Mục tiêu mới", value: `${target} lượt` },
    {
      label: "Giữ trước",
      value: available !== null ? `${needed} xu (ví còn ${available - needed} xu)` : `${needed} xu`,
    },
    {
      label: "Hạn chót",
      value: (now: number) => `${formatDateFull(deadlineIso())} (${timeLeftText(deadlineIso(), now)})`,
      target: "buoc-han",
    },
    {
      label: "Mô tả",
      value: objective.trim() === (s.objective ?? "").trim() ? "Giữ nguyên" : objective.trim() || "Bỏ mô tả",
      target: "buoc-mo-ta",
    },
  ];

  const input = "h-12 w-full rounded-2xl border border-input bg-card px-4 text-[15px] outline-none focus-visible:ring-2 focus-visible:ring-ring";
  const box = "card-soft space-y-4 p-5 sm:p-6";
  const secondary = "press inline-flex h-10 items-center rounded-full border border-border bg-card px-4 text-sm font-semibold";

  return (
    <div className="space-y-4 pb-10">
      {/* Tóm tắt */}
      <section className={box}>
        <p className="line-clamp-2 text-[17px] font-bold leading-snug">{s.title || "Form chưa có tiêu đề"}</p>
        <p className="t-sub">
          <b>{s.accepted}</b> lượt đã duyệt · <b>{s.inflight}</b> lượt đang chờ · <b>{points}</b> xu mỗi lượt
        </p>
        <p className="t-foot c2">Link chia sẻ và cách điền giữ nguyên.</p>
      </section>

      {/* Chỗ chặn khi mở lại form đã đóng */}
      {blocked && (
        <section className="space-y-3">
          {blockers.other && (
            <div role="alert" className="t-sub space-y-3 rounded-2xl bg-warning-soft px-4 py-3">
              <p>
                Bạn đang có form <b>“{blockers.other.title || "Chưa đặt tên"}”</b> chờ duyệt, đang mở hoặc tạm dừng. Mỗi tài khoản 1 form một
                lúc, nên form này chưa mở lại được.
              </p>
              <Link href={`/poster/surveys/${blockers.other.id}`} className={secondary}>
                Xem form đó
              </Link>
            </div>
          )}
          {blockers.stale > 0 && (
            <div role="alert" className="t-sub space-y-3 rounded-2xl bg-warning-soft px-4 py-3">
              <p>
                Form còn {blockers.stale} lượt chờ quá 48 giờ chưa đối soát. Đối soát trước rồi gia hạn, nếu không form sẽ tạm dừng ngay khi
                mở lại.
              </p>
              <Link
                href={`/poster/surveys/${s.id}/reconcile`}
                className="press inline-flex h-10 items-center rounded-full bg-primary px-4 text-sm font-semibold text-primary-foreground"
              >
                Đối soát trước
              </Link>
            </div>
          )}
          {blockers.draftDup && (
            <div role="alert" className="t-sub space-y-3 rounded-2xl bg-warning-soft px-4 py-3">
              <p>Bạn có form nháp cùng link. Bỏ form nháp đó rồi gia hạn form này.</p>
              <div className="flex flex-wrap items-center gap-2">
                <Link href={`/poster/surveys/${blockers.draftDup.id}`} className={secondary}>
                  Mở form nháp
                </Link>
                <DiscardSurveyButton
                  surveyId={blockers.draftDup.id}
                  title={blockers.draftDup.title}
                  redirectTo={`/poster/surveys/${s.id}/extend`}
                  className={secondary}
                />
              </div>
            </div>
          )}
        </section>
      )}

      {/* Số lượt */}
      <section id="buoc-luot" className={cn(box, "scroll-mt-24")}>
        <p className="t-hl">Thêm bao nhiêu lượt?</p>
        <input
          type="number"
          inputMode="numeric"
          min={1}
          max={500}
          className={cn(input, "max-w-[160px]")}
          value={Number.isFinite(add) && add > 0 ? add : ""}
          onChange={(e) => {
            const v = Math.floor(Number(e.target.value));
            setAdd(Number.isFinite(v) ? Math.max(0, v) : 0);
            changed();
          }}
          aria-label="Số lượt thêm"
        />
        <p className="t-sub">
          Mục tiêu mới: <b>{target} lượt</b>. Cần giữ trước <b>{needed} xu</b>.
          {available !== null && (
            <>
              {" "}
              Bạn đang có <b>{available} xu</b>.
            </>
          )}
        </p>
        {closed && (
          <p className="t-foot c2">
            Mục tiêu mới = {s.accepted} lượt đã duyệt + {s.inflight} lượt đang chờ + số lượt thêm.
          </p>
        )}
        {target > 500 && addOk && <p className="t-sub text-destructive">Mục tiêu mới tối đa 500 lượt. Bạn giảm số lượt thêm.</p>}
        {available !== null && addOk && shortfall > 0 && maxAdd !== null && (
          <div role="status" className="t-sub space-y-3 rounded-2xl bg-warning-soft px-4 py-3">
            <p>
              {serverShort && "Số xu trong ví vừa thay đổi. "}Bạn còn thiếu {shortfall} xu. Với {available} xu, bạn thêm được tối đa {maxAdd}{" "}
              lượt.
            </p>
            {maxAdd > 0 ? (
              <button
                type="button"
                onClick={() => {
                  setAdd(maxAdd);
                  changed();
                }}
                className={secondary}
              >
                Đổi thành {maxAdd} lượt
              </button>
            ) : (
              <Link href="/surveys" className={secondary}>
                Điền form để kiếm xu
              </Link>
            )}
          </div>
        )}
      </section>

      {/* Hạn chót */}
      <section id="buoc-han" className={cn(box, "scroll-mt-24")}>
        <p className="t-hl">Hạn chót</p>
        <input
          type="datetime-local"
          className={cn(input, "max-w-[260px]")}
          value={deadline}
          min={oldDeadlineInput ?? undefined}
          max={MAX_DEADLINE_INPUT}
          onChange={(e) => {
            setDeadline(e.target.value);
            changed();
          }}
          aria-label="Hạn chót mới (giờ Việt Nam)"
        />
        <p className="t-foot c2">
          Giờ Việt Nam. Muộn nhất {MAX_DEADLINE_LABEL}.{oldDeadlineInput ? " Không sớm hơn hạn cũ." : ""}
        </p>
      </section>

      {/* Mô tả */}
      <section id="buoc-mo-ta" className={cn(box, "scroll-mt-24")}>
        <p className="t-hl">Mô tả</p>
        <textarea
          className="min-h-[96px] w-full rounded-2xl border border-input bg-card px-4 py-3 text-[15px] outline-none focus-visible:ring-2 focus-visible:ring-ring"
          value={objective}
          maxLength={300}
          onChange={(e) => {
            setObjective(e.target.value);
            changed();
          }}
          aria-label="Mô tả form"
        />
        <p className="t-foot c2">{objective.trim().length}/300 ký tự. Sửa mô tả không cần duyệt lại.</p>
      </section>

      {/* Form còn nhận câu trả lời */}
      <section className={box}>
        <p className="t-hl">Form còn nhận câu trả lời?</p>
        {accepting.kind === "checking" && <p className="t-sub c2">Đang kiểm tra form...</p>}
        {accepting.kind === "accepting" && (
          <p role="status" className="t-sub rounded-2xl bg-success-soft px-4 py-3">
            Form đang nhận câu trả lời.
          </p>
        )}
        {accepting.kind === "closed" && (
          <div role="alert" className="t-sub space-y-3 rounded-2xl bg-warning-soft px-4 py-3">
            <p>
              {READ_REASON.closed} {blockedHint("closed")}
            </p>
            <button type="button" onClick={() => void checkAccepting()} className={secondary}>
              Kiểm tra lại
            </button>
          </div>
        )}
        {accepting.kind === "unknown" && (
          <label className="t-sub flex items-start gap-3">
            <input
              type="checkbox"
              className="mt-1 h-5 w-5 flex-none accent-primary"
              checked={manualAck}
              onChange={(e) => {
                setManualAck(e.target.checked);
                changed();
              }}
            />
            <span>Mình đã kiểm tra form vẫn đang nhận câu trả lời</span>
          </label>
        )}
        {longer && (
          <p role="status" className="t-sub rounded-2xl bg-warning-soft px-4 py-3">
            Form có vẻ dài hơn lúc duyệt. Nếu bạn đã thêm câu hỏi, nhóm Fillback sẽ mở thử lại.
          </p>
        )}
      </section>

      <p className="t-foot c2">
        Người đã gửi câu trả lời ở đợt trước sẽ không thấy form này nữa. Người đang chờ duyệt lượt vẫn được xử lý như cũ.
      </p>

      {problems.length > 0 && (
        <p role="alert" className="t-sub rounded-2xl bg-destructive/10 px-4 py-3 text-destructive">
          {problems.join(" · ")}
        </p>
      )}
      {error && !review && (
        <div role="alert" className="t-sub space-y-3 rounded-2xl bg-destructive/10 px-4 py-3 text-destructive">
          <p>{error.text}</p>
          {error.link && (
            <Link href={error.link.href} className={secondary}>
              {error.link.label}
            </Link>
          )}
        </div>
      )}

      <div className="flex flex-wrap items-center gap-2">
        <button
          type="button"
          disabled={busy || blocked}
          onClick={openReview}
          className="press h-12 w-full rounded-full bg-primary px-7 text-[15px] font-semibold text-primary-foreground disabled:opacity-50 sm:w-auto"
        >
          {actionLabel}
        </button>
        <Link href={`/poster/surveys/${s.id}`} className="t-foot px-3 font-semibold text-muted-foreground hover:text-foreground">
          Thôi
        </Link>
      </div>

      {review && (
        <SubmitReviewDialog
          rows={rows}
          busy={busy}
          title={closed ? "Kiểm tra lại trước khi gia hạn" : "Kiểm tra lại trước khi thêm lượt"}
          note={
            closed
              ? "Form mở lại ngay, không cần duyệt lại. Xu giữ trước mà chưa dùng hết sẽ về ví khi form đóng."
              : "Số lượt và hạn chót đổi ngay, không cần duyệt lại. Xu giữ trước mà chưa dùng hết sẽ về ví khi form đóng."
          }
          confirmLabel={error?.network ? "Thử lại" : actionLabel}
          busyLabel={closed ? "Đang gia hạn..." : "Đang thêm lượt..."}
          onEdit={(target) => {
            if (busy) return;
            setReview(false);
            if (target) setTimeout(() => document.getElementById(target)?.scrollIntoView({ behavior: "smooth", block: "start" }), 50);
          }}
          onConfirm={() => void confirm()}
        >
          {error && (
            <div role="alert" className="t-sub space-y-3 rounded-2xl bg-destructive/10 px-4 py-3 text-destructive">
              <p>{error.text}</p>
              {error.link && (
                <Link href={error.link.href} className={secondary}>
                  {error.link.label}
                </Link>
              )}
            </div>
          )}
        </SubmitReviewDialog>
      )}
    </div>
  );
}
