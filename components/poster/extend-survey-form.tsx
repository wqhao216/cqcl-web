"use client";

// Batch GH1: bộ nhập Gia hạn form / Thêm lượt (trang /poster/surveys/[id]/extend).
// - Tóm tắt form: lượt đã duyệt, lượt đang chờ, xu mỗi lượt, link chia sẻ giữ nguyên.
// - Chỗ chặn (chỉ khi mở lại form đã đóng): form khác đang chiếm suất 1 form, lượt chờ quá 48 giờ chưa đối soát,
//   form nháp cùng link. Database chặn lại lần nữa trong fn_extend_survey.
// - Số lượt thêm, hạn chót, mô tả, kiểm tra form Google còn nhận câu trả lời (/api/form/inspect).
// - Bấm nút thì mở hộp thoại xem lại (SubmitReviewDialog). Mã yêu cầu (p_request_id) tạo 1 lần khi mở hộp thoại và
//   giữ nguyên khi thử lại vì lỗi mạng, nên bấm lại không gia hạn 2 lần.
// Batch GH2: form đã đóng có khối mở rộng "Sửa nội dung form (cần duyệt lại)" dùng lại các khối nhập của bộ đăng form
// (components/poster/survey-fields.tsx): tiêu đề, thời lượng, ai được điền, câu sàng lọc, câu kiểm tra chú ý, lý do từ
// chối. Link form và cách điền chỉ để xem. Có thay đổi thì nút chính thành "Gửi duyệt gia hạn" và gọi
// fn_request_extension với ĐÚNG các trường đã đổi (p_changes); form giữ Đã đóng tới khi được duyệt. Không đổi gì thì
// vẫn "Gia hạn và mở lại" (fn_extend_survey) như GH1.
import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useRef, useState } from "react";
import { Icon } from "@/components/brand/icons";
import { DiscardSurveyButton } from "@/components/poster/discard-survey-button";
import { SubmitReviewDialog, type ReviewRow } from "@/components/poster/submit-review-dialog";
import {
  AudienceFields,
  MinutesStepper,
  RejectReasonsField,
  ScreeningEditor,
  type ScreeningQuestion,
} from "@/components/poster/survey-fields";
import {
  EXTENSION_FIELD_LABEL,
  MAX_DEADLINE,
  MAX_DEADLINE_INPUT,
  MAX_DEADLINE_LABEL,
  errorCode,
  extensionValueText,
  formatDateFull,
  pointsFor,
  rpc,
  timeLeftText,
  type Criteria,
  type ExtensionChanges,
  type Option,
  type RpcError,
} from "@/lib/cqcl";
import { FILL_MODE_LABEL, READ_REASON, blockedHint } from "@/lib/fill-mode";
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

/** Batch GH2: nội dung hiện tại của form đã đóng, để sửa kèm gia hạn. */
export type ExtendEdit = {
  title: string | null;
  declared_minutes: number | null;
  target_criteria: Criteria;
  screening_questions: ScreeningQuestion[];
  has_attention_check: boolean;
  allowed_reject_reasons: string[];
  fill_mode: "link" | "relay";
  /** Form có câu bẫy: câu kiểm tra chú ý và lý do trượt câu kiểm tra giữ nguyên. */
  has_traps: boolean;
  /** Lượt chưa có quyết định (đang điền, chờ đối soát, chờ vận hành). Còn lượt thì chưa sửa người điền và chất lượng (FB031). */
  undecided: number;
  schools: Option[];
  majorGroups: Option[];
  /** "Sửa yêu cầu": phần sửa của yêu cầu bị trả về */
  prefill: { changes: ExtensionChanges } | null;
};

/** Các trường cần không còn lượt chưa quyết mới sửa được (FB031). */
const LOCKED_KEYS: (keyof ExtensionChanges)[] = ["target_criteria", "screening_questions", "has_attention_check", "allowed_reject_reasons"];

/** Hai danh sách giống nhau, không kể thứ tự và phần tử trùng */
function sameSet(a: readonly (string | number)[] = [], b: readonly (string | number)[] = []): boolean {
  const x = [...new Set(a.map(String))].sort().join("\u0001");
  const y = [...new Set(b.map(String))].sort().join("\u0001");
  return x === y;
}

/** Lý do từ chối dạng chuẩn, cùng cách fn__extension_changes: luôn có mã không có, không có câu kiểm tra thì bỏ lý do 3. */
function normReasons(list: string[], attention: boolean): string[] {
  return [...new Set(["code_not_found", ...list])].filter((r) => r !== "attention_check_failed" || attention).sort();
}

/** Câu sàng lọc dạng gửi đi: bỏ câu trống, đánh lại id q1, q2 như bộ đăng form. */
function cleanQuestions(qs: ScreeningQuestion[]): ScreeningQuestion[] {
  return qs.filter((q) => q.text.trim()).map((q, i) => ({ id: `q${i + 1}`, text: q.text.trim(), pass_answer: q.pass_answer }));
}

type RequestResult =
  | { result: "insufficient_points"; needed: number; available: number; shortfall: number; max_add: number }
  | { result: "pending"; extension_id: string; survey_id: string; needed: number; points_per_turn: number; duplicate?: boolean };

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
  initialAdd,
  initialObjective,
  oldDeadlineInput,
  blockers,
  edit = null,
}: {
  survey: ExtendSurvey;
  /** Xu dùng được (fn_my_wallet.available). null: không đọc được, không báo thiếu xu trước. */
  available: number | null;
  /** Hạn chót mặc định, dạng ô datetime-local theo giờ Việt Nam */
  defaultDeadline: string;
  /** Batch GH2 "Sửa yêu cầu": số lượt thêm và mô tả của yêu cầu bị trả về */
  initialAdd?: number;
  initialObjective?: string;
  /** Hạn cũ của form đang chạy (dạng ô datetime-local). Hạn mới không được sớm hơn. */
  oldDeadlineInput: string | null;
  blockers: Blockers;
  /** Batch GH2: chỉ có với form đã đóng */
  edit?: ExtendEdit | null;
}) {
  const router = useRouter();
  const closed = s.status === "closed";
  const [add, setAdd] = useState<number>(initialAdd ?? DEFAULT_ADD);
  const [deadline, setDeadline] = useState(defaultDeadline);
  const [objective, setObjective] = useState(initialObjective ?? s.objective ?? "");

  // Batch GH2: phần sửa nội dung (bắt đầu từ giá trị hiện tại, hoặc từ yêu cầu bị trả về)
  const pre = edit?.prefill?.changes ?? {};
  const baseCrit = pre.target_criteria ?? edit?.target_criteria ?? {};
  const [editOpen, setEditOpen] = useState(Object.keys(pre).length > 0);
  const [eTitle, setETitle] = useState(pre.title ?? edit?.title ?? "");
  const [eMinutes, setEMinutes] = useState(pre.declared_minutes ?? edit?.declared_minutes ?? 5);
  const [eSchools, setESchools] = useState<string[]>(baseCrit.schools ?? []);
  const [eYears, setEYears] = useState<number[]>(baseCrit.years ?? []);
  const [eMajors, setEMajors] = useState<string[]>(baseCrit.major_groups ?? []);
  const [eQuestions, setEQuestions] = useState<ScreeningQuestion[]>(pre.screening_questions ?? edit?.screening_questions ?? []);
  const [eAttention, setEAttention] = useState(pre.has_attention_check ?? edit?.has_attention_check ?? false);
  const [eReasons, setEReasons] = useState<string[]>(pre.allowed_reject_reasons ?? edit?.allowed_reject_reasons ?? ["code_not_found"]);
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

  // Batch GH2: chỉ các trường khác giá trị hiện tại (so như fn__extension_changes, không kể thứ tự)
  const relay = edit?.fill_mode === "relay";
  // Điền trên Fillback (câu bẫy) hoặc có câu bẫy: câu kiểm tra chú ý giữ nguyên khi gia hạn
  const attentionLocked = !!edit && (relay || edit.has_traps);
  const changes: ExtensionChanges = {};
  if (edit && closed) {
    const t = eTitle.trim();
    if (t !== (edit.title ?? "").trim()) changes.title = t;
    if (eMinutes !== edit.declared_minutes) changes.declared_minutes = eMinutes;
    const c = edit.target_criteria;
    if (!sameSet(eSchools, c.schools) || !sameSet(eYears, c.years) || !sameSet(eMajors, c.major_groups)) {
      changes.target_criteria = { schools: eSchools, years: eYears, major_groups: eMajors };
    }
    const qs = cleanQuestions(eQuestions);
    const oldQs = edit.screening_questions.map((q) => ({ id: q.id.trim(), text: q.text.trim(), pass_answer: q.pass_answer }));
    if (JSON.stringify(qs) !== JSON.stringify(oldQs)) changes.screening_questions = qs;
    const att = attentionLocked ? edit.has_attention_check : eAttention;
    if (att !== edit.has_attention_check) changes.has_attention_check = att;
    const reasons = normReasons(eReasons, att);
    if (!sameSet(reasons, normReasons(edit.allowed_reject_reasons, edit.has_attention_check))) changes.allowed_reject_reasons = reasons;
  }
  const changedKeys = (Object.keys(EXTENSION_FIELD_LABEL) as (keyof ExtensionChanges)[]).filter((k) => k in changes);
  const needsReview = changedKeys.length > 0;
  const lockedChanged = !!edit && edit.undecided > 0 && changedKeys.some((k) => LOCKED_KEYS.includes(k));

  // Xu mỗi lượt: đổi thời lượng thì theo mức mới (người duyệt chốt lại số phút lúc duyệt)
  const points = Math.max(1, needsReview && changes.declared_minutes ? pointsFor(changes.declared_minutes) : s.points);
  const addOk = Number.isInteger(add) && add >= 1;
  const target = (closed ? s.accepted + s.inflight : s.turns_needed) + (addOk ? add : 0);
  const needed = (addOk ? add : 0) * points;
  const shortfall = available !== null ? needed - available : 0;
  const maxAdd = available !== null ? Math.floor(available / points) : null;
  const confirmAccepting = accepting.kind === "accepting" || (accepting.kind === "unknown" && manualAck);
  const blocked = closed && (!!blockers.other || blockers.stale > 0 || !!blockers.draftDup);
  const longer = estimate !== null && pointsFor(estimate) > Math.max(1, s.points);
  const actionLabel = needsReview ? "Gửi duyệt gia hạn" : closed ? "Gia hạn và mở lại" : "Thêm lượt";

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
    if (edit && closed) {
      if (!eTitle.trim()) p.push("Tiêu đề không được để trống");
      else if (eTitle.trim().length > 120) p.push("Tiêu đề tối đa 120 ký tự");
      if (lockedChanged) p.push(`Còn ${edit.undecided} lượt chưa có quyết định nên chưa sửa được người điền, câu sàng lọc hay kiểm soát chất lượng`);
    }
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
    // null = giữ mô tả cũ; chuỗi rỗng = xóa mô tả
    const pObjective = objTrim === (s.objective ?? "").trim() ? null : objTrim;
    try {
      const r = needsReview
        ? // Batch GH2: gửi duyệt, chỉ kèm các trường đã đổi. Form giữ Đã đóng tới khi được duyệt.
          await rpc<RequestResult>(createClient(), "fn_request_extension", {
            p_request_id: requestId.current,
            p_survey_id: s.id,
            p_add_turns: add,
            p_deadline: deadlineIso(),
            p_objective: pObjective,
            p_changes: changes,
            p_confirm_accepting: confirmAccepting,
          })
        : await rpc<ExtendResult>(createClient(), "fn_extend_survey", {
            p_request_id: requestId.current,
            p_survey_id: s.id,
            p_add_turns: add,
            p_deadline: deadlineIso(),
            p_objective: pObjective,
            p_confirm_accepting: confirmAccepting,
            p_estimated_minutes: estimate,
          });
      uncertain.current = false;
      if (r.result === "insufficient_points") {
        // Số dư vừa đổi: quay về phần số lượt với số mới, lần gửi sau là yêu cầu mới
        const short = r as { available: number };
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
          text: needsReview
            ? "Kết nối mạng không ổn định, chưa rõ đã gửi yêu cầu chưa. Bạn bấm Thử lại, yêu cầu không bị gửi 2 lần."
            : "Kết nối mạng không ổn định, chưa rõ đã gia hạn chưa. Bạn bấm Thử lại, form không bị gia hạn 2 lần.",
          network: true,
        });
      } else {
        // Database đã trả lời (từ chối): lần gửi sau là yêu cầu mới
        uncertain.current = false;
        requestId.current = null;
        const detail = (e as RpcError).detail;
        const link =
          code === "FB030" || code === "FB031"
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
    // Batch GH2: phần sửa cần duyệt, dạng trước → sau
    ...changedKeys.map((k) => ({
      label: EXTENSION_FIELD_LABEL[k],
      value: `${extensionValueText(k, beforeOf(k))} → ${extensionValueText(k, changes[k])}`,
      target: "buoc-sua",
    })),
  ];

  /** Giá trị hiện tại của một trường sửa được (để so trước → sau) */
  function beforeOf(k: keyof ExtensionChanges): unknown {
    if (!edit) return null;
    if (k === "allowed_reject_reasons") return normReasons(edit.allowed_reject_reasons, edit.has_attention_check);
    return edit[k];
  }

  /** Sửa một trường nội dung: lần gửi sau là yêu cầu mới */
  function editField<T>(set: (v: T) => void) {
    return (v: T) => {
      set(v);
      changed();
    };
  }

  const input = "h-12 w-full rounded-2xl border border-input bg-card px-4 text-[15px] outline-none focus-visible:ring-2 focus-visible:ring-ring";
  const box = "card-soft space-y-4 p-5 sm:p-6";
  const secondary = "press inline-flex h-10 items-center rounded-full border border-border bg-card px-4 text-sm font-semibold";

  return (
    <div className="space-y-4 pb-10">
      {/* Tóm tắt */}
      <section className={box}>
        <p className="line-clamp-2 text-[17px] font-bold leading-snug">{s.title || "Form chưa có tiêu đề"}</p>
        <p className="t-sub">
          <b>{s.accepted}</b> lượt đã duyệt · <b>{s.inflight}</b> lượt đang chờ · <b>{Math.max(1, s.points)}</b> xu mỗi lượt
        </p>
        <p className="t-foot c2">Link chia sẻ và cách điền giữ nguyên.</p>
        {!closed && <p className="t-foot c2">Muốn đổi thời lượng hoặc người điền? Đóng form trước, rồi bấm Gia hạn form.</p>}
      </section>

      {/* Chỗ chặn khi mở lại form đã đóng */}
      {blocked && (
        <section className="space-y-3">
          {blockers.other && (
            <div role="alert" className="t-sub space-y-3 rounded-2xl bg-warning-soft px-4 py-3">
              <p>
                Bạn đang có form <b>“{blockers.other.title || "Chưa đặt tên"}”</b> chờ duyệt, đang mở, tạm dừng hoặc chờ duyệt gia hạn. Mỗi tài khoản 1 form một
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

      {/* Batch GH2: sửa nội dung form đã đóng, cần duyệt lại */}
      {edit && closed && (
        <section id="buoc-sua" className={cn(box, "scroll-mt-24")}>
          {/* Cả phần đầu bấm được; nút tròn bên phải có mũi tên xoay khi mở */}
          <button
            type="button"
            aria-expanded={editOpen}
            aria-controls="sua-noi-dung"
            onClick={() => setEditOpen((v) => !v)}
            className="group flex w-full min-w-0 items-start justify-between gap-4 text-left"
          >
            <span className="min-w-0 space-y-1">
              <span className="t-hl block">Sửa nội dung form (cần duyệt lại)</span>
              {needsReview ? (
                <span className="t-cap inline-block rounded-full bg-warning-soft px-3 py-1 font-semibold">Cần duyệt lại</span>
              ) : (
                !editOpen && (
                  <span className="t-foot c2 block">
                    Tiêu đề, thời lượng, người điền, câu sàng lọc, kiểm soát chất lượng. Không sửa thì form mở lại ngay.
                  </span>
                )
              )}
            </span>
            <span
              className={cn(
                "press inline-flex h-10 flex-none items-center gap-1.5 rounded-full border px-4 text-sm font-semibold transition-colors",
                editOpen ? "border-border bg-card group-hover:bg-muted" : "border-primary bg-primary text-primary-foreground",
              )}
            >
              {editOpen ? "Thu gọn" : "Mở ra"}
              <Icon
                name="chevron"
                size={18}
                className={cn("transition-transform duration-200 motion-reduce:transition-none", editOpen ? "-rotate-90" : "rotate-90")}
              />
            </span>
          </button>
          {editOpen && (
            <div id="sua-noi-dung" className="min-w-0 space-y-5">
              {/* Nhãn trên, giá trị dưới; link dài cắt bằng dấu … trong khung (không đẩy khung rộng ra) */}
              <dl className="t-sub min-w-0 space-y-3 rounded-2xl bg-muted/60 p-4">
                <div className="min-w-0">
                  <dt className="c2">Link form</dt>
                  <dd className="truncate font-semibold" title={s.form_url ?? undefined}>
                    {s.form_url || "Chưa có"}
                  </dd>
                </div>
                <div className="min-w-0">
                  <dt className="c2">Cách điền</dt>
                  <dd className="font-semibold">{FILL_MODE_LABEL[edit.fill_mode]}</dd>
                </div>
                <p className="t-cap c2">Không đổi được khi gia hạn.</p>
              </dl>

              <label className="block space-y-1.5">
                <span className="text-[15px] font-bold">Tiêu đề</span>
                <input className={input} value={eTitle} maxLength={120} onChange={(e) => editField(setETitle)(e.target.value)} />
              </label>

              <div className="space-y-2">
                <p className="text-[15px] font-bold">Thời lượng</p>
                <MinutesStepper minutes={eMinutes} onChange={editField(setEMinutes)} />
                {changes.declared_minutes !== undefined && (
                  <p className="t-foot c2">Nhóm Fillback chạy thử lại và chốt số phút lúc duyệt. Xu mỗi lượt theo số phút được chốt.</p>
                )}
              </div>

              {edit.undecided > 0 && (
                <div role="status" className="t-sub space-y-3 rounded-2xl bg-warning-soft px-4 py-3">
                  <p>
                    Form còn {edit.undecided} lượt đang điền hoặc chờ đối soát. Những lượt này được xét theo điều kiện cũ, nên bạn xử lý xong rồi
                    mới sửa được người điền, câu sàng lọc và kiểm soát chất lượng.
                  </p>
                  <Link href={`/poster/surveys/${s.id}/reconcile`} className={secondary}>
                    Đối soát trước
                  </Link>
                </div>
              )}

              <AudienceFields
                schools={edit.schools}
                majorGroups={edit.majorGroups}
                selSchools={eSchools}
                onSchools={editField(setESchools)}
                years={eYears}
                onYears={editField(setEYears)}
                selMajors={eMajors}
                onMajors={editField(setEMajors)}
              />

              <ScreeningEditor questions={eQuestions} onChange={editField(setEQuestions)} inputClass={input} />
              {changes.screening_questions !== undefined && (
                <p className="t-foot c2">Người đã trả lời câu sàng lọc cũ mà chưa điền được trả lời lại câu mới.</p>
              )}

              <div className="space-y-3">
                <p className="text-[15px] font-bold">Kiểm soát chất lượng</p>
                {attentionLocked ? (
                  <p className="t-sub">
                    Câu kiểm tra sự tập trung: <b>{edit.has_attention_check ? "Có" : "Không"}</b>
                    <span className="t-cap c2 block">
                      {relay ? "Câu bẫy của form điền trên Fillback" : "Câu bẫy"} không đổi được khi gia hạn.
                    </span>
                  </p>
                ) : (
                  <label className="t-sub flex items-center gap-3">
                    <input
                      type="checkbox"
                      className="h-5 w-5 accent-[hsl(var(--primary))]"
                      checked={eAttention}
                      onChange={(e) => editField(setEAttention)(e.target.checked)}
                    />
                    Form có câu kiểm tra sự tập trung (bạn tự xem câu trả lời và từ chối lượt sai)
                  </label>
                )}
                <RejectReasonsField
                  reasons={eReasons}
                  onChange={editField(setEReasons)}
                  relayChosen={relay}
                  trapsOn={edit.has_traps}
                  attentionOn={attentionLocked ? edit.has_attention_check : eAttention}
                />
              </div>
            </div>
          )}
        </section>
      )}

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
            {edit && closed && " Bạn cũng có thể khai lại thời lượng ở phần Sửa nội dung form."}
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

      {needsReview && (
        <div role="status" className="t-sub space-y-1 rounded-2xl bg-warning-soft px-4 py-3">
          <p className="font-semibold">Cần duyệt lại</p>
          <p>Form giữ nguyên trạng thái Đã đóng tới khi nhóm Fillback duyệt, thường trong 12 giờ (08:00–22:00).</p>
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
          title={
            needsReview ? "Kiểm tra lại trước khi gửi duyệt" : closed ? "Kiểm tra lại trước khi gia hạn" : "Kiểm tra lại trước khi thêm lượt"
          }
          note={
            needsReview
              ? "Form giữ nguyên trạng thái Đã đóng tới khi nhóm Fillback duyệt, thường trong 12 giờ (08:00–22:00). Xu chỉ được giữ trước khi yêu cầu được duyệt; lúc đó ví cần đủ xu."
              : closed
                ? "Form mở lại ngay, không cần duyệt lại. Xu giữ trước mà chưa dùng hết sẽ về ví khi form đóng."
                : "Số lượt và hạn chót đổi ngay, không cần duyệt lại. Xu giữ trước mà chưa dùng hết sẽ về ví khi form đóng."
          }
          confirmLabel={error?.network ? "Thử lại" : actionLabel}
          busyLabel={needsReview ? "Đang gửi..." : closed ? "Đang gia hạn..." : "Đang thêm lượt..."}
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
