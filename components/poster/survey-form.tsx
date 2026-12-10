"use client";

// M3-01, M3-02: màn hình đăng form.
// Bước 1: dán link form, bấm Kiểm tra. Fillback đọc form và gợi ý cách điền (Batch FM1, lib/fill-mode.ts).
// Bước 2 "Cách người điền làm form" (Batch FM1): người đăng chọn 1 trong 2 cách, được chọn ngược gợi ý trừ khi
// điền trên Fillback không dùng được:
//   - relay: điền ngay trên Fillback, gửi hộ về Google Form, tự duyệt (có xem thử như người điền)
//   - link: điền trên form gốc, dùng Mã Fillback. Checklist "Chuẩn bị form gốc" kiểm tra hộ câu Mã Fillback; câu đúng
//     tên, trả lời ngắn thì Fillback tự tạo link điền sẵn mã (prefill_url). Gửi duyệt bị chặn khi chưa xác nhận câu mã
//     và tin nhắn xác nhận.
// Rồi thông tin (3), đối tượng (4), kiểm soát chất lượng (5, câu bẫy chỉ khi relay hoặc robot), gửi duyệt.
// Batch ED1: bấm Gửi duyệt thì mở hộp thoại "Kiểm tra lại trước khi gửi"; gửi xong có nút "Hoàn tác" 20 giây
// (fn_withdraw_survey, cùng hàm với nút "Rút lại để sửa"). Form đã được duyệt thì không sửa được thời lượng,
// số lượt hay tiêu chí.
// Batch FD1: bấm Kiểm tra thì cảnh báo sớm nếu tài khoản đã có form cùng link (fn_my_duplicate_form). Gửi duyệt bị
// chặn vì trùng link (FB025, FB026, FB027) thì hiện câu báo của database kèm nút tới form cũ. Chặn thật ở database.
// Batch GH1: form cùng link của chính mình đã đóng thì hướng sang Gia hạn form cũ (FB029): hiện thẻ "Gia hạn form cũ"
// dưới bước 1, chặn Gửi duyệt nhưng vẫn lưu nháp được. Lưu form thì ghi thêm mã công khai của Google Form
// (fn_set_survey_public_id) để link forms.gle và link dài của cùng một form nhận ra nhau.
import Link from "next/link";
import { useEffect, useState } from "react";
import { Formi } from "@/components/brand/formi";
import { Icon } from "@/components/brand/icons";
import { BoostComingSoon } from "@/components/poster/boost-coming-soon";
import { FillModeChooser } from "@/components/poster/fill-mode-chooser";
import { LinkModeChecklist } from "@/components/poster/link-mode-checklist";
import { RobotConnect, type ConnectResult } from "@/components/poster/robot-connect";
import { RelayForm } from "@/components/participant/relay-form";
import { SelfCheck } from "@/components/poster/self-check";
import { SubmitReviewDialog, type ReviewRow } from "@/components/poster/submit-review-dialog";
import { withdrawSurvey } from "@/components/poster/withdraw-survey-button";
import { TrapPicker } from "@/components/poster/trap-picker";
import {
  AUTO_PREFILL_RE,
  FILL_MODE_LABEL,
  UNCHECKED_ADVICE,
  buildPrefillUrl,
  codeQuestionStatus,
  codeStatusForTrack,
  type FillAdvice,
  type FillMode,
  type MediaSummary,
} from "@/lib/fill-mode";
import { countWrong, isGoogleFormUrl, type Answers, type CodeQuestion, type FormItem, type Trap } from "@/lib/form-schema";
import { requestTour } from "@/lib/tour";
import { createClient } from "@/lib/supabase/client";
import { cn } from "@/lib/utils";
import {
  LENGTH_TIERS,
  MAX_DEADLINE,
  MAX_DEADLINE_INPUT,
  MAX_DEADLINE_LABEL,
  PAID_ENABLED,
  REJECT_REASON,
  ROBOT_ENABLED,
  SURVEY_STATUS,
  timeLeftText,
  activeSurveyOf,
  formatDateFull,
  lengthTier,
  pointsFor,
  errorCode,
  rpc,
  type MySurvey,
  type Option,
  type RpcError,
} from "@/lib/cqcl";

type Question = { id: string; text: string; pass_answer: boolean };
type SubmitResult =
  | { result: "pending_review" }
  | { result: "insufficient_points"; needed: number; available: number; shortfall: number };

const PREFILL_RE = /^https:\/\/docs\.google\.com\/forms\//i;

/** Kết quả bấm Kiểm tra (đọc form). Cách điền người đăng chọn nằm riêng ở state mode (Batch FM1). */
type Inspect =
  | { kind: "idle" | "checking" }
  | { kind: "relay"; formId: string; items: FormItem[]; questionCount: number; sections: number }
  | { kind: "blocked"; reasonText: string; reason?: string }
  | { kind: "other" }
  | { kind: "legacy" }
  | { kind: "error"; text: string };
const WORKER_RE = /(đi làm|người đi làm|nhân viên văn phòng|phụ huynh|bố mẹ|cha mẹ)/i;

/** Lỗi chặn Gửi duyệt; target: id phần cần cuộn tới. */
type Problem = { text: string; target?: string };

/**
 * Trạng thái lúc mở bộ sửa. Link điền sẵn kiểu cũ do người đăng tự dán (legacy, không phải link Fillback tự tạo và
 * không phải robot): giữ cách cũ. Còn lại có link thì tự bấm Kiểm tra (để có gợi ý cách điền và trạng thái câu mã).
 */
function initialInspect(initial?: MySurvey | null): Inspect {
  if (!initial?.form_url) return { kind: "idle" };
  if (!initial.form_connected && initial.prefill_url && !AUTO_PREFILL_RE.test(initial.prefill_url)) return { kind: "legacy" };
  return { kind: "checking" };
}

function toLocalInput(iso: string | null): string {
  if (!iso) return "";
  const d = new Date(iso);
  const off = d.getTimezoneOffset() * 60000;
  return new Date(d.getTime() - off).toISOString().slice(0, 16);
}

function toggle<T>(list: T[], v: T): T[] {
  return list.includes(v) ? list.filter((x) => x !== v) : [...list, v];
}

type ActiveForm = { id: string; title: string | null; status: string };
/** Batch FD1: form cùng link của chính tài khoản (fn_my_duplicate_form). Batch GH1: có cả form đã đóng. */
type DupForm = { id: string; title: string | null; status: string; opened_at?: string | null; closed_at?: string | null };

/** Batch GH1: ngày theo giờ Việt Nam, ví dụ "08/12/2026". */
function vnDay(iso: string | null | undefined): string | null {
  if (!iso) return null;
  return new Intl.DateTimeFormat("vi-VN", { timeZone: "Asia/Ho_Chi_Minh", day: "2-digit", month: "2-digit", year: "numeric" }).format(new Date(iso));
}

const ONE_FORM_RULE = "Mỗi tài khoản chỉ có 1 form chờ duyệt, đang mở hoặc tạm dừng.";
/** Batch ED1: thời gian hoàn tác sau khi gửi duyệt (giây) */
const UNDO_SECONDS = 20;

export function SurveyForm({
  initial,
  schools,
  majorGroups,
  activeForm: activeAtLoad = null,
  availablePoints = null,
}: {
  initial?: MySurvey | null;
  schools: Option[];
  majorGroups: Option[];
  /** Form khác đang chiếm suất 1 form của tài khoản (đọc lúc mở trang). */
  activeForm?: ActiveForm | null;
  /** Xu dùng được (fn_my_wallet.available = wallet_available, cùng số fn_submit_survey so). null: không đọc được, không hiện. */
  availablePoints?: number | null;
}) {
  const [surveyId, setSurveyId] = useState<string | null>(initial?.id ?? null);
  const [formUrl, setFormUrl] = useState(initial?.form_url ?? "");
  const [prefillUrl, setPrefillUrl] = useState(initial?.prefill_url ?? "");
  const [title, setTitle] = useState(initial?.title ?? "");
  const [objective, setObjective] = useState(initial?.objective ?? "");
  const [minutes, setMinutes] = useState<number>(initial?.declared_minutes ?? 5);
  const [estimate, setEstimate] = useState<{ minutes: number; questions: number } | null>(null);
  const [editMinutes, setEditMinutes] = useState(false);
  const [turns, setTurns] = useState<number>(initial?.turns_needed ?? 20);
  const [deadline, setDeadline] = useState(toLocalInput(initial?.deadline ?? null));
  const [selSchools, setSelSchools] = useState<string[]>(initial?.target_criteria?.schools ?? []);
  const [years, setYears] = useState<number[]>(initial?.target_criteria?.years ?? []);
  const [selMajors, setSelMajors] = useState<string[]>(initial?.target_criteria?.major_groups ?? []);
  const [questions, setQuestions] = useState<Question[]>(
    initial?.screening_questions?.length ? initial.screening_questions : [],
  );
  const [attention, setAttention] = useState(initial?.has_attention_check ?? false);
  const [reasons, setReasons] = useState<string[]>(
    initial?.allowed_reject_reasons?.length ? initial.allowed_reject_reasons : ["code_not_found"],
  );
  const [ack, setAck] = useState(initial?.ack_72h_rule ?? false);
  const [robotOn, setRobotOn] = useState(!!initial?.form_connected);
  const [robotItems, setRobotItems] = useState<FormItem[] | null>(null);
  const [traps, setTraps] = useState<Trap[]>([]);
  // Xem thử như người điền: "off" | "on" | kết quả sau khi bấm Gửi thử
  const [preview, setPreview] = useState<"off" | "on" | { answers: Answers }>("off");
  const [previewKey, setPreviewKey] = useState(0);
  const [inspect, setInspect] = useState<Inspect>(() => initialInspect(initial));
  // Batch FM1: cách điền người đăng chọn (null: chưa chọn) và gợi ý của Fillback từ lần Kiểm tra gần nhất
  const [mode, setMode] = useState<FillMode | null>(() => (initialInspect(initial).kind === "checking" || !initial?.form_url ? null : "link"));
  const [advice, setAdvice] = useState<FillAdvice | null>(null);
  const [codeQ, setCodeQ] = useState<CodeQuestion | null>(null);
  // Fillback đọc được cấu trúc form (biết chắc có câu Mã Fillback hay chưa)
  const [formRead, setFormRead] = useState(false);
  const [formId, setFormId] = useState<string | null>(null);
  const [media, setMedia] = useState<MediaSummary | null>(null);
  // Dấu tick của checklist "Chuẩn bị form gốc" (không lưu vào database)
  const [codeAck, setCodeAck] = useState(false);
  const [confirmAck, setConfirmAck] = useState(false);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<{ kind: "ok" | "error"; text: string } | null>(null);
  // turns: số lượt của lần gửi bị thiếu xu, để tính đúng xu mỗi lượt mà database dùng (needed / turns)
  const [shortage, setShortage] = useState<{ needed: number; available: number; shortfall: number; turns: number } | null>(null);
  // Đang gửi duyệt từ thẻ "Gửi duyệt với N lượt" (hiện trạng thái trên chính thẻ đó)
  const [quickSubmitting, setQuickSubmitting] = useState(false);
  const [submitted, setSubmitted] = useState(false);
  // Số lượt đã gửi khi người đăng chọn gửi với ít lượt hơn (màn hình "Đã gửi duyệt" ghi rõ)
  const [reducedTo, setReducedTo] = useState<number | null>(null);
  const [activeForm, setActiveForm] = useState<ActiveForm | null>(activeAtLoad);
  // Số xu đang có: đọc lúc mở trang, cập nhật khi fn_submit_survey báo số mới
  const [available, setAvailable] = useState<number | null>(availablePoints);
  // Batch ED1: số lượt sẽ gửi khi hộp thoại "Kiểm tra lại trước khi gửi" đang mở (null = đóng)
  const [review, setReview] = useState<{ turns: number; quick: boolean } | null>(null);
  // Batch ED1: hoàn tác sau khi gửi duyệt
  const [submittedAt, setSubmittedAt] = useState<number | null>(null);
  const [undoLeft, setUndoLeft] = useState(0);
  const [undoBusy, setUndoBusy] = useState(false);
  const [undoError, setUndoError] = useState<string | null>(null);
  // Batch FD1: cảnh báo form cùng link lúc bấm Kiểm tra; nút tới form cũ khi gửi duyệt bị chặn vì trùng link
  const [dupWarn, setDupWarn] = useState<DupForm | null>(null);
  // Batch GH1: extend = form cũ đã đóng, nút dẫn tới trang Gia hạn
  const [dupBlock, setDupBlock] = useState<{ id: string; close: boolean; extend?: boolean } | null>(null);

  useEffect(() => {
    if (submittedAt === null) return;
    const tick = () => setUndoLeft(Math.max(0, UNDO_SECONDS - Math.floor((Date.now() - submittedAt) / 1000)));
    tick();
    const id = setInterval(tick, 1000);
    return () => clearInterval(id);
  }, [submittedAt]);

  const points = pointsFor(minutes);
  const needed = points * (turns || 0);
  const perTurn = Math.max(1, points);
  const affordableNow = available === null ? 0 : Math.floor(available / perTurn);
  const workerWarning = WORKER_RE.test([title, objective, ...questions.map((q) => q.text)].join(" "));
  const deadlineTooLate = !!deadline && new Date(deadline) > new Date(MAX_DEADLINE);
  // Câu bẫy chỉ dùng khi Fillback đọc được câu trả lời: chọn điền trên Fillback hoặc robot đã kết nối (Batch FM1)
  const relayChosen = mode === "relay" && inspect.kind === "relay";
  const trapItems = inspect.kind === "relay" && mode === "relay" ? inspect.items : robotOn ? robotItems : null;
  const trapsOn = relayChosen || robotOn;
  const attentionOn = trapsOn ? traps.length > 0 : attention;
  // Batch FM1: câu Mã Fillback của form gốc và link điền sẵn mã
  const codeStatus = codeQuestionStatus(formRead, codeQ);
  const canPrefill = !!(formId && codeQ?.exactName && codeQ.kind === "short" && codeQ.entry);
  const autoPrefill = mode === "link" && !robotOn && canPrefill ? buildPrefillUrl(formId!, codeQ!.entry!) : "";
  const linkCodeOk = robotOn || codeStatus === "ok" || codeAck;

  // Sửa form cũ: đọc lại câu bẫy đã lưu và kiểm tra lại link (để có gợi ý cách điền, Batch FM1)
  useEffect(() => {
    if (!initial?.id) return;
    rpc<Trap[]>(createClient(), "fn_get_survey_traps", { p_survey_id: initial.id })
      .then((t) => setTraps(t ?? []))
      .catch(() => undefined);
    if (initial.form_url && initialInspect(initial).kind === "checking") void check(initial.form_url);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  // Batch FM1: hướng dẫn "cach-dien" lần đầu bước 2 hiện ra (launcher tự bỏ qua nếu đã xem)
  const hasAdvice = advice !== null;
  useEffect(() => {
    if (hasAdvice) requestTour("cach-dien");
  }, [hasAdvice]);

  /** Đổi link: bỏ kết quả kiểm tra, gợi ý, lựa chọn và dấu tick cũ. */
  function resetFill() {
    setMode(null);
    setAdvice(null);
    setCodeQ(null);
    setFormRead(false);
    setFormId(null);
    setMedia(null);
    setCodeAck(false);
    setConfirmAck(false);
    setPreview("off");
  }

  async function check(url = formUrl) {
    const link = url.trim();
    if (!link) return;
    setInspect({ kind: "checking" });
    try {
      const res = await fetch("/api/form/inspect", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ url: link }),
      });
      const d = await res.json();
      if (!res.ok) return setInspect({ kind: "error", text: d.error ?? "Không kiểm tra được link." });
      // Batch FD1: chỉ cảnh báo, không chặn. Lỗi mạng thì bỏ qua cảnh báo.
      // Batch GH1: gửi mã Google Form cả khi không điền trên Fillback, để link forms.gle và link dài nhận ra nhau.
      void findDuplicate(link, d.formId ? String(d.formId) : null).then(setDupWarn);
      // Batch FM1: gợi ý cách điền. Giữ cách đang chọn (hoặc cách đã lưu của form đang sửa) nếu còn dùng được,
      // không thì theo gợi ý. Nhờ vậy bấm "Kiểm tra lại" sau khi sửa câu mã không đổi lựa chọn của người đăng.
      const adv: FillAdvice | null = d.advice ?? null;
      setAdvice(adv);
      setCodeQ(d.codeQuestion ?? null);
      setFormRead(!!d.formRead);
      setFormId(d.formId ? String(d.formId) : null);
      setMedia(d.media ?? null);
      if (adv) {
        const saved = initial?.fill_mode && link === (initial.form_url ?? "").trim() ? initial.fill_mode : null;
        setMode((cur) => {
          const keep = cur ?? saved;
          return keep && (keep === "link" || adv.relayAvailable) ? keep : adv.recommended;
        });
      }
      if (d.platform === "other") return setInspect({ kind: "other" });
      if (d.title && !title.trim()) setTitle(String(d.title).slice(0, 120));
      if (d.description && !objective.trim()) setObjective(String(d.description).slice(0, 300));
      if (d.estimatedMinutes) {
        setEstimate({ minutes: d.estimatedMinutes, questions: d.questionCount ?? 0 });
        if (!initial?.declared_minutes) setMinutes(d.estimatedMinutes);
      }
      if (d.relay) {
        setInspect({ kind: "relay", formId: d.formId, items: d.items ?? [], questionCount: d.questionCount ?? 0, sections: d.sections ?? 1 });
      } else {
        setInspect({ kind: "blocked", reasonText: d.reasonText ?? "", reason: d.reason });
      }
    } catch {
      setInspect({ kind: "error", text: "Kết nối mạng không ổn định. Vui lòng bấm Kiểm tra lại." });
    }
  }

  /** Batch FD1: form đầu tiên của chính mình cùng link (Nháp, Trả về, Chờ duyệt, Đang mở, Tạm dừng), trừ form đang sửa. */
  async function findDuplicate(link: string, relayFormId: string | null, exclude: string | null = surveyId): Promise<DupForm | null> {
    return rpc<DupForm | null>(createClient(), "fn_my_duplicate_form", {
      p_form_url: link,
      p_exclude: exclude,
      p_relay_form_id: relayFormId,
    }).catch(() => null);
  }

  /** Batch FD1: form cùng link đang chờ duyệt, đang mở hoặc tạm dừng (theo lần bấm Kiểm tra gần nhất). */
  function activeDup(): DupForm | null {
    return dupWarn && ["pending_review", "open", "paused"].includes(dupWarn.status) ? dupWarn : null;
  }

  /** Batch GH1: form cùng link của chính mình đã đóng. Gửi duyệt bị chặn (FB029), hướng sang Gia hạn form cũ. */
  function closedDup(): DupForm | null {
    return dupWarn?.status === "closed" ? dupWarn : null;
  }

  // Kiểm tra trước khi gửi duyệt. Nhận số lượt làm tham số vì nút "Gửi duyệt với N lượt"
  // gửi ngay với N, khi state turns chưa kịp đổi (xem onSubmit).
  function problemsFor(t: number): Problem[] {
    const p: Problem[] = [];
    const step2 = "buoc-cach-dien";
    // Batch FD1: form đang chiếm chỗ mà trùng link với form này thì báo lý do trùng link (giống database, FB025)
    const dup = activeDup();
    if (dup)
      p.push({
        text:
          dup.status === "pending_review"
            ? `Form này trùng link với form “${dup.title || "Chưa đặt tên"}” đang chờ duyệt. Bạn sửa form cũ thay vì gửi form này: rút form cũ về Nháp để sửa, hoặc bỏ form này`
            : `Form này trùng link với form “${dup.title || "Chưa đặt tên"}” đang ${dup.status === "open" ? "mở" : "tạm dừng"}. Bạn đóng form cũ trước rồi gửi duyệt form này`,
      });
    else if (closedDup())
      p.push({
        text: `Bạn đã đăng form này trước đây (“${closedDup()!.title || "Chưa đặt tên"}”, đã đóng). Gia hạn form cũ thay vì gửi form mới`,
        target: "buoc-link",
      });
    else if (activeForm) p.push({ text: `Bạn đang có form “${activeForm.title || "Chưa đặt tên"}”. ${ONE_FORM_RULE} Form này chỉ lưu nháp được` });
    if (!/^https:\/\/\S+$/i.test(formUrl.trim())) p.push({ text: "Chưa có link form", target: "buoc-link" });
    else if (inspect.kind === "idle" || inspect.kind === "checking") p.push({ text: "Bấm Kiểm tra link form ở bước 1", target: "buoc-link" });
    else if (inspect.kind === "error") p.push({ text: "Link form chưa kiểm tra được", target: "buoc-link" });
    else if (robotOn && mode !== "relay" && !PREFILL_RE.test(prefillUrl.trim()))
      p.push({ text: "Robot chưa tạo được link điền sẵn", target: step2 });
    // Batch FM1: cách điền ở bước 2 (form legacy hoặc robot chưa bấm Kiểm tra lại thì không có gợi ý, giữ như cũ)
    if (advice) {
      if (!mode) p.push({ text: "Chọn cách người điền làm form ở bước 2", target: step2 });
      else if (mode === "relay" && !advice.relayAvailable)
        p.push({ text: "Form này chưa điền trên Fillback được, chọn Điền trên form gốc", target: step2 });
      else if (mode === "link") {
        if (!linkCodeOk)
          p.push({ text: codeStatus === "manual" ? "Xác nhận đã thêm câu Mã Fillback" : "Form chưa có câu Mã Fillback", target: step2 });
        if (!confirmAck) p.push({ text: "Xác nhận đã thêm tin nhắn xác nhận có link quay lại Fillback", target: step2 });
      }
    }
    if (!title.trim()) p.push({ text: "Thiếu tiêu đề", target: "buoc-thong-tin" });
    if (!(t >= 1 && t <= 500)) p.push({ text: "Số lượt cần từ 1 đến 500", target: "buoc-thong-tin" });
    if (!deadline || new Date(deadline) <= new Date()) p.push({ text: "Hạn chót phải sau hiện tại", target: "buoc-thong-tin" });
    else if (deadlineTooLate) p.push({ text: `Hạn chót muộn nhất là ${MAX_DEADLINE_LABEL}`, target: "buoc-thong-tin" });
    if (!ack) p.push({ text: "Chưa xác nhận cam kết xem lượt trong 72 giờ", target: "buoc-chat-luong" });
    return p;
  }

  function fields(overrideTurns?: number) {
    return {
      title,
      objective,
      form_url: formUrl.trim(),
      // Batch FM1: link điền sẵn theo cách điền. Kiểu cũ (legacy) và robot giữ link đang có; chọn form gốc mà form có
      // câu Mã Fillback đúng tên, trả lời ngắn thì Fillback tự tạo; còn lại người điền tự dán mã.
      prefill_url: inspect.kind === "legacy" || robotOn ? prefillUrl.trim() : autoPrefill,
      declared_minutes: minutes,
      turns_needed: overrideTurns ?? turns,
      deadline: deadline ? new Date(deadline).toISOString() : "",
      target_criteria: { schools: selSchools, years, major_groups: selMajors },
      // Câu sàng lọc không bắt buộc: bỏ câu để trống
      screening_questions: questions
        .filter((q) => q.text.trim())
        .map((q, i) => ({ id: `q${i + 1}`, text: q.text.trim(), pass_answer: q.pass_answer })),
      has_attention_check: attentionOn,
      allowed_reject_reasons: reasons.filter((r) => r !== "attention_check_failed" || attentionOn),
      ack_72h_rule: ack,
    };
  }

  async function save(overrideTurns?: number): Promise<string> {
    const supabase = createClient();
    const id = await rpc<string>(supabase, "fn_save_survey_draft", { p_survey_id: surveyId, p_fields: fields(overrideTurns) });
    setSurveyId(id);
    await rpc(supabase, "fn_set_survey_fill", {
      p_survey_id: id,
      // Batch FM1: theo cách người đăng chọn, không theo kết quả đọc form
      p_mode: relayChosen ? "relay" : "link",
      p_relay_form_id: inspect.kind === "relay" && relayChosen ? inspect.formId : null,
      p_traps: trapsOn ? traps : [],
    });
    // Batch GH1: mã công khai của Google Form (từ lần Kiểm tra gần nhất, null nếu không có) để so trùng form.
    // Lỗi thì bỏ qua: không chặn lưu form.
    await rpc(supabase, "fn_set_survey_public_id", { p_survey_id: id, p_public_id: formId }).catch(() => undefined);
    return id;
  }

  async function onSaveDraft() {
    setBusy(true);
    setMessage(null);
    setDupBlock(null);
    try {
      await save();
      setMessage({ kind: "ok", text: "Đã lưu nháp." });
    } catch (e) {
      setMessage({ kind: "error", text: (e as Error).message });
    } finally {
      setBusy(false);
    }
  }

  /**
   * Bấm Gửi duyệt. overrideTurns: nút "Gửi duyệt với N lượt" gửi với N.
   * Không đọc state turns sau setTurns(N): trong lần chạy này hàm vẫn thấy giá trị cũ (closure),
   * nên N được truyền thẳng vào problemsFor, hộp thoại xem lại, save và fields.
   * Batch ED1: hợp lệ thì mở hộp thoại "Kiểm tra lại trước khi gửi"; bấm Gửi duyệt trong đó mới gửi (doSubmit).
   */
  function onSubmit(overrideTurns?: number) {
    const sendTurns = overrideTurns ?? turns;
    const quick = overrideTurns !== undefined;
    if (quick) setTurns(overrideTurns);
    const p = problemsFor(sendTurns);
    if (p.length) {
      setShortage(null);
      setMessage({ kind: "error", text: p.map((x) => x.text).join(" · ") });
      const dup = activeDup();
      const closed = closedDup();
      setDupBlock(
        dup ? { id: dup.id, close: dup.status !== "pending_review" } : closed ? { id: closed.id, close: false, extend: true } : null,
      );
      // Batch FM1: cuộn tới phần của lỗi đầu tiên có chỗ sửa (ví dụ bước 2 Cách điền)
      const target = p.find((x) => x.target)?.target;
      if (target) setTimeout(() => document.getElementById(target)?.scrollIntoView({ behavior: "smooth", block: "start" }), 50);
      return;
    }
    setMessage(null);
    setDupBlock(null);
    setReview({ turns: sendTurns, quick });
  }

  /** Gửi duyệt thật (luồng cũ), chạy sau khi người đăng xác nhận ở hộp thoại xem lại. */
  async function doSubmit(sendTurns: number, quick: boolean) {
    const overrideTurns = quick ? sendTurns : undefined;
    setBusy(true);
    setQuickSubmitting(quick);
    setMessage(null);
    // Gửi từ thẻ thiếu xu: giữ thẻ để hiện "Đang gửi duyệt..." trên chính nó tới khi có kết quả
    if (!quick) setShortage(null);
    // Batch GH1: id form vừa lưu, để nhánh FB029 bỏ chính form này khi tìm form cũ đã đóng
    let savedId: string | null = surveyId;
    try {
      const id = await save(overrideTurns);
      savedId = id;
      const supabase = createClient();
      // Kiểm tra lại giới hạn 1 form ngay lúc gửi (trang có thể đã mở từ lâu hoặc mở ở tab khác).
      // Database vẫn chặn bằng FB005; kiểm tra trước ở đây để báo sớm, không phải chờ lỗi từ database.
      // Batch FD1: có form cùng link thì để database báo đúng lý do trùng link (FB025, FB026), không báo luật 1 form.
      // Batch GH1: có form cùng link đã đóng thì database báo FB029 (hướng sang Gia hạn).
      const dup = await findDuplicate(formUrl.trim(), formId, id);
      const other = dup ? null : activeSurveyOf(await rpc<MySurvey[]>(supabase, "fn_my_surveys"), id);
      if (other) {
        setShortage(null);
        setActiveForm({ id: other.id, title: other.title, status: other.status });
        setMessage({ kind: "error", text: `Đã lưu nháp. ${ONE_FORM_RULE} Khi form “${other.title || "Chưa đặt tên"}” đóng, bạn quay lại gửi duyệt form này.` });
        return;
      }
      const r = await rpc<SubmitResult>(supabase, "fn_submit_survey", { p_survey_id: id });
      if (r.result === "insufficient_points") {
        // Số dư có thể vừa đổi: hiện lại thẻ với số mới. Chỉ chạy lại khi người dùng bấm, không tự lặp.
        setAvailable(r.available);
        setShortage({ needed: r.needed, available: r.available, shortfall: r.shortfall, turns: sendTurns });
        setMessage({ kind: "error", text: "Chưa đủ xu để gửi duyệt. Form vẫn được giữ ở Nháp." });
      } else {
        setShortage(null);
        setReducedTo(quick ? sendTurns : null);
        setUndoError(null);
        setSubmittedAt(Date.now());
        setSubmitted(true);
        // Batch FM1: ghi lựa chọn cách điền để đếm bao nhiêu người đăng làm theo gợi ý. Lỗi thì bỏ qua.
        void rpc(supabase, "fn_track", {
          p_name: "fill_mode_choice",
          p_survey_id: id,
          p_props: {
            recommended: advice?.recommended ?? null,
            chosen: relayChosen ? "relay" : "link",
            strength: advice?.strength ?? null,
            images: media?.images ?? 0,
            option_images: media?.optionImages ?? 0,
            videos: media?.videos ?? 0,
            code_question: relayChosen ? null : robotOn ? "ok" : codeStatusForTrack(codeStatus),
            prefilled: !relayChosen && (robotOn ? PREFILL_RE.test(prefillUrl.trim()) : !!autoPrefill),
          },
        }).catch(() => undefined);
      }
    } catch (e) {
      setShortage(null);
      const code = errorCode(e);
      if (code === "FB025" || code === "FB026" || code === "FB027") {
        // Lỗi đến từ fn_submit_survey, sau khi save() đã lưu nháp
        const text = (e as Error).message;
        const oldId = (e as RpcError).detail;
        // FB025 với form cũ đang mở hoặc tạm dừng: việc cần làm là đóng form cũ. Còn lại: mở form cũ để sửa hoặc rút lại.
        if (oldId && code !== "FB027") setDupBlock({ id: oldId, close: code === "FB025" && !/chờ duyệt/.test(text) });
        setMessage({ kind: "error", text: `Đã lưu nháp. ${text}` });
      } else if (code === "FB029") {
        // Batch GH1: form cùng link của chính mình đã đóng. Hiện thẻ "Gia hạn form cũ" theo id database trả về.
        const oldId = (e as RpcError).detail;
        setMessage({ kind: "error", text: `Đã lưu nháp. ${(e as Error).message}` });
        if (oldId) {
          setDupBlock({ id: oldId, close: false, extend: true });
          const found = await findDuplicate(formUrl.trim(), formId, savedId);
          setDupWarn(found?.id === oldId ? found : { id: oldId, title: null, status: "closed" });
        }
      } else {
        setMessage({ kind: "error", text: (e as Error).message });
      }
    } finally {
      setBusy(false);
      setQuickSubmitting(false);
      setReview(null);
    }
  }

  /** Batch ED1: hoàn tác trong 20 giây sau khi gửi duyệt. Form về Nháp, bộ sửa giữ nguyên mọi thứ vừa nhập. */
  async function undo() {
    if (!surveyId) return;
    setUndoBusy(true);
    setUndoError(null);
    try {
      await withdrawSurvey(surveyId);
      setSubmitted(false);
      setSubmittedAt(null);
      setMessage({ kind: "ok", text: "Đã hoàn tác. Form về Nháp, bạn sửa rồi gửi duyệt lại." });
      window.scrollTo({ top: 0, behavior: "smooth" });
    } catch (e) {
      setUndoError((e as Error).message);
    } finally {
      setUndoBusy(false);
    }
  }

  /** Đóng hộp thoại xem lại; có target thì cuộn tới phần đó của bộ sửa. */
  function closeReview(target?: string) {
    setReview(null);
    if (target) setTimeout(() => document.getElementById(target)?.scrollIntoView({ behavior: "smooth", block: "start" }), 50);
  }

  /** Các dòng của hộp thoại xem lại, theo đúng dữ liệu sẽ gửi. */
  function reviewRows(sendTurns: number): ReviewRow[] {
    const label = (list: Option[], code: string) => list.find((o) => o.code === code)?.label ?? code;
    const who: string[] = [];
    if (selSchools.length) who.push(`Trường: ${selSchools.map((c) => label(schools, c)).join(", ")}`);
    if (years.length) who.push(`Năm: ${[...years].sort().map((y) => (y === 5 ? "5+" : String(y))).join(", ")}`);
    if (selMajors.length) who.push(`Nhóm ngành: ${selMajors.map((c) => label(majorGroups, c)).join(", ")}`);
    const screening = questions.filter((q) => q.text.trim());
    const deadlineIso = deadline ? new Date(deadline).toISOString() : null;
    // Batch FM1: dòng riêng "Cách điền", ghi thêm gợi ý của Fillback khi người đăng chọn khác
    const chosen: FillMode = relayChosen ? "relay" : "link";
    const prefilled = robotOn ? PREFILL_RE.test(prefillUrl.trim()) : inspect.kind === "legacy" ? !!prefillUrl.trim() : !!autoPrefill;
    const way =
      chosen === "relay"
        ? "Điền ngay trên Fillback"
        : prefilled
          ? "Điền trên form gốc, Fillback điền sẵn mã"
          : "Điền trên form gốc, người điền tự dán mã";
    const other = advice && advice.recommended !== chosen ? advice : null;
    return [
      {
        label: "Link form",
        target: "buoc-link",
        value: <span className="block break-all font-semibold">{formUrl.trim()}</span>,
      },
      {
        label: "Cách điền",
        target: "buoc-cach-dien",
        value: (
          <>
            {way}
            {other && (
              <span className="t-foot c2 block">
                (Fillback đề xuất {FILL_MODE_LABEL[other.recommended].toLowerCase()}: {other.reasons[0]})
              </span>
            )}
          </>
        ),
      },
      {
        label: "Thời lượng",
        target: "buoc-thong-tin",
        value: `${minutes} phút · Form ${lengthTier(minutes).name} · ${points} xu mỗi lượt cho người điền`,
      },
      { label: "Số lượt", target: "buoc-thong-tin", value: `${sendTurns} lượt` },
      {
        label: "Số xu cần",
        target: "buoc-thong-tin",
        value: (
          <>
            <b>{points * sendTurns} xu</b> ({points} xu × {sendTurns} lượt), giữ vào quỹ form khi form được duyệt
            {available !== null ? `. Bạn đang có ${available} xu.` : "."}
          </>
        ),
      },
      {
        label: "Hạn chót",
        target: "buoc-thong-tin",
        value: (now: number) =>
          deadlineIso ? (
            <>
              {formatDateFull(deadlineIso)} <span className="c2">(giờ Việt Nam, {timeLeftText(deadlineIso, now)})</span>
            </>
          ) : (
            "chưa đặt"
          ),
      },
      { label: "Người điền", target: "buoc-doi-tuong", value: who.length ? who.join(" · ") : "Mọi sinh viên" },
      {
        label: "Câu sàng lọc",
        target: "buoc-doi-tuong",
        value: screening.length ? (
          <ul className="space-y-1">
            {screening.map((q, i) => (
              <li key={i}>
                {q.text.trim()} <span className="c2">(đạt: {q.pass_answer ? "Có" : "Không"})</span>
              </li>
            ))}
          </ul>
        ) : (
          "Không có"
        ),
      },
      {
        label: "Kiểm tra chú ý",
        target: "buoc-chat-luong",
        value: trapsOn
          ? traps.length
            ? `Có, ${traps.length} câu bẫy, Fillback tự chấm`
            : "Không có câu bẫy"
          : attention
            ? "Có, bạn tự xem câu trả lời và từ chối lượt sai"
            : "Không có",
      },
    ];
  }

  function onConnected(r: ConnectResult) {
    setRobotOn(true);
    setRobotItems(r.items ?? null);
    setFormUrl(r.formUrl);
    setPrefillUrl(r.prefillUrl);
    if (!title.trim() && r.title) setTitle(r.title.slice(0, 120));
    if (!objective.trim() && r.objective) setObjective(r.objective.slice(0, 300));
    if (r.estimatedMinutes) {
      setEstimate({ minutes: r.estimatedMinutes, questions: r.questionCount ?? 0 });
      setMinutes(r.estimatedMinutes);
    }
  }

  if (submitted) {
    return (
      <div className="card-soft flex flex-col items-center gap-3 p-8 text-center">
        <Formi state="happy" size={112} />
        <p className="t-t2">Đã gửi duyệt</p>
        <p className="t-sub c2 max-w-[440px]">
          Nhóm Fillback mở thử form và duyệt trong 12 giờ (08:00–22:00). Khi form được mở, {needed} xu được giữ trước cho các lượt điền.
          Khi form được duyệt, bạn nhận thông báo kèm link chia sẻ để gửi bạn bè.
        </p>
        {/* Form đã được duyệt thì thêm lượt ở trang Thêm lượt (Batch GH1); ở đây chỉ ghi số lượt đã gửi. */}
        {reducedTo !== null && <p className="t-sub max-w-[440px] font-semibold">Form được gửi với {reducedTo} lượt.</p>}
        <div className="flex flex-wrap items-center justify-center gap-2">
          {undoLeft > 0 && surveyId && (
            <button
              type="button"
              disabled={undoBusy}
              onClick={undo}
              className="press inline-flex h-12 items-center rounded-full border border-border bg-card px-6 text-[15px] font-semibold disabled:opacity-50"
            >
              {undoBusy ? "Đang hoàn tác..." : `Hoàn tác (${undoLeft})`}
            </button>
          )}
          <Link href="/poster/surveys" className="press inline-flex h-12 items-center rounded-full bg-primary px-7 text-[15px] font-semibold text-primary-foreground">
            Xem form của tôi
          </Link>
        </div>
        {undoError && (
          <p role="alert" className="t-sub max-w-[440px] rounded-2xl bg-destructive/10 px-4 py-3 text-destructive">
            {undoError}
          </p>
        )}
        {undoLeft === 0 && (
          <p className="t-foot c2 max-w-[440px]">Cần sửa? Bạn vẫn rút lại được ở Form của tôi khi form chưa được duyệt.</p>
        )}
      </div>
    );
  }

  const input = "h-12 w-full rounded-2xl border border-input bg-card px-4 text-[15px] outline-none focus-visible:ring-2 focus-visible:ring-ring";
  const box = "card-soft space-y-5 p-6";

  return (
    <div className="space-y-4 pb-28 lg:pb-0">
      {activeForm && (
        <div role="status" className="t-sub space-y-1 rounded-2xl bg-warning-soft px-4 py-3">
          <p>
            Bạn đang có form <b>“{activeForm.title || "Chưa đặt tên"}”</b> ở trạng thái{" "}
            {(SURVEY_STATUS[activeForm.status] ?? activeForm.status).toLowerCase()}. {ONE_FORM_RULE}
          </p>
          <p>
            Form này lưu nháp được, khi form kia đóng thì bạn gửi duyệt.{" "}
            <Link href="/poster/surveys" className="font-semibold underline underline-offset-2">
              Xem form của tôi
            </Link>
          </p>
        </div>
      )}
      <section id="buoc-link" className={cn(box, "scroll-mt-24")} data-tour="link-form">
        <Head n={1} title="Link form" note="Dán link form rồi bấm Kiểm tra. Fillback đọc form và gợi ý cách điền hợp nhất." />
        <div className="flex flex-col gap-2 sm:flex-row">
          <input
            className={input}
            value={formUrl}
            onChange={(e) => {
              setFormUrl(e.target.value);
              if (inspect.kind !== "idle") setInspect({ kind: "idle" });
              if (advice || mode) resetFill();
              if (dupWarn) setDupWarn(null);
              if (robotOn) setRobotOn(false);
            }}
            placeholder="https://forms.gle/… hoặc https://forms.office.com/…"
            inputMode="url"
          />
          <button
            type="button"
            disabled={!formUrl.trim() || inspect.kind === "checking"}
            onClick={() => check()}
            className="press h-12 flex-none rounded-full bg-primary px-6 text-[15px] font-semibold text-primary-foreground disabled:opacity-50"
          >
            {inspect.kind === "checking" ? "Đang đọc form..." : "Kiểm tra"}
          </button>
        </div>

        {inspect.kind === "legacy" && (
          <p className="t-foot rounded-2xl bg-muted/60 px-4 py-3">Form đang dùng link điền sẵn có mã bạn dán trước đây. Bấm Kiểm tra để Fillback gợi ý cách điền.</p>
        )}

        {inspect.kind === "error" && (
          <div className="space-y-2">
            <p role="alert" className="t-sub rounded-2xl bg-destructive/10 px-4 py-3 text-destructive">
              {inspect.text}
            </p>
            <button
              type="button"
              onClick={() => {
                // Batch FM1: không kiểm tra được thì chỉ còn cách điền trên form gốc, người đăng tự xác nhận câu mã
                setInspect({ kind: "blocked", reasonText: "Fillback chưa kiểm tra được link này.", reason: "unchecked" });
                resetFill();
                setAdvice(UNCHECKED_ADVICE);
                setMode("link");
              }}
              className="t-foot font-semibold text-primary underline underline-offset-2"
            >
              Đăng bằng mã lượt, không cần kiểm tra
            </button>
          </div>
        )}

        {dupWarn?.status === "closed" && (
          <div role="status" className="t-sub space-y-3 rounded-2xl bg-warning-soft px-4 py-3">
            <p>
              {vnDay(dupWarn.opened_at) ? `Bạn đã đăng form này ngày ${vnDay(dupWarn.opened_at)}.` : "Bạn đã đăng form này trước đây."} Gia hạn
              form cũ thay vì tạo form mới: người đã điền không phải điền lại, link chia sẻ giữ nguyên.
            </p>
            <Link
              href={`/poster/surveys/${dupWarn.id}/extend`}
              className="press inline-flex h-11 items-center rounded-full bg-primary px-5 text-[15px] font-semibold text-primary-foreground"
            >
              Gia hạn form cũ
            </Link>
          </div>
        )}
        {dupWarn && dupWarn.status !== "closed" && (
          <div role="status" className="t-sub space-y-1 rounded-2xl bg-warning-soft px-4 py-3">
            <p className="font-semibold">Bạn đã có form cùng link này. Sửa form cũ thay vì tạo form mới.</p>
            <p>
              Form <b>“{dupWarn.title || "Chưa đặt tên"}”</b> đang ở trạng thái{" "}
              {(SURVEY_STATUS[dupWarn.status] ?? dupWarn.status).toLowerCase()}.{" "}
              <Link href={`/poster/surveys/${dupWarn.id}`} className="font-semibold underline underline-offset-2">
                Mở form cũ
              </Link>
            </p>
          </div>
        )}
      </section>

      {/* Batch FM1: bước 2, chỉ hiện sau khi bấm Kiểm tra (có gợi ý của Fillback) */}
      {advice && (
        <section id="buoc-cach-dien" className={cn(box, "scroll-mt-24")} data-tour="cach-dien">
          <Head n={2} title="Cách người điền làm form" />
          <FillModeChooser
            advice={advice}
            mode={mode}
            onChange={setMode}
            onRecheck={() => check()}
            checking={inspect.kind === "checking"}
          />

          {mode === "relay" && inspect.kind === "relay" && (
            <div className="space-y-3">
              <p className="t-foot c2">
                Fillback đọc được {inspect.questionCount} câu hỏi{inspect.sections > 1 ? `, ${inspect.sections} phần` : ""}. Câu trả lời về thẳng Google Form và Sheet
                của bạn. Bạn sửa form thì Fillback cập nhật theo.
                {media && (media.images > 0 || media.optionImages > 0 || media.videos > 0) ? " Bấm Xem thử để kiểm tra hình có hiện đủ không." : ""}
              </p>
              {preview === "off" ? (
                <button
                  type="button"
                  onClick={() => setPreview("on")}
                  className="press flex h-11 w-full items-center justify-center gap-2 rounded-full border border-border bg-card text-[15px] font-semibold"
                >
                  <Icon name="forms" size={18} />
                  Xem thử như người điền
                </button>
              ) : (
                <div className="space-y-3 rounded-3xl border-2 border-dashed border-border p-4">
                  <div className="flex items-center justify-between gap-3">
                    <p className="t-cap c2">Bản xem thử: câu trả lời không được gửi về form.</p>
                    <button type="button" onClick={() => setPreview("off")} className="t-foot font-semibold">
                      Đóng
                    </button>
                  </div>
                  {preview === "on" ? (
                    <RelayForm key={previewKey} previewUrl={formUrl.trim()} onDone={(r) => setPreview({ answers: r.answers ?? {} })} />
                  ) : (
                    <PreviewResult
                      answers={preview.answers}
                      traps={traps}
                      limit={pointsFor(minutes) === 1 ? 1 : 2}
                      points={pointsFor(minutes)}
                      onAgain={() => {
                        setPreviewKey((k) => k + 1);
                        setPreview("on");
                      }}
                    />
                  )}
                </div>
              )}
            </div>
          )}

          {mode === "link" && (
            <div className="space-y-4">
              <LinkModeChecklist
                status={codeStatus}
                isGoogle={isGoogleFormUrl(formUrl)}
                robotOn={robotOn}
                codeAck={codeAck}
                onCodeAck={setCodeAck}
                confirmAck={confirmAck}
                onConfirmAck={setConfirmAck}
                onRecheck={() => check()}
                checking={inspect.kind === "checking"}
              />
              {ROBOT_ENABLED && (inspect.kind === "blocked" || robotOn) && (
                <RobotConnect ensureSurveyId={async () => surveyId ?? (await save())} connected={robotOn} onConnected={onConnected} />
              )}
            </div>
          )}
        </section>
      )}

      <section id="buoc-thong-tin" className={cn(box, "scroll-mt-24")}>
        <Head n={3} title="Thông tin form" note={estimate ? "Fillback đã điền sẵn từ form, bạn sửa lại nếu muốn." : undefined} />
        <label className="block space-y-1.5">
          <span className="text-[15px] font-bold">Tiêu đề</span>
          <input className={input} value={title} onChange={(e) => setTitle(e.target.value)} maxLength={120} placeholder="Ví dụ: Thói quen dùng ví điện tử của sinh viên" />
        </label>
        <label className="block space-y-1.5">
          <span className="text-[15px] font-bold">Mục tiêu ngắn</span>
          <textarea className={cn(input, "h-auto py-3")} rows={2} value={objective} onChange={(e) => setObjective(e.target.value)} maxLength={300} placeholder="Khảo sát phục vụ khóa luận ngành Tài chính…" />
        </label>
        <div data-tour="so-luot" className="space-y-5">
        <div className="space-y-2">
          <span className="text-[15px] font-bold">Thời lượng ước tính</span>
          {estimate && !editMinutes ? (
            <div className="flex flex-wrap items-center justify-between gap-3 rounded-2xl bg-peri-soft px-4 py-3">
              <p className="t-foot">
                Fillback đếm được <b>{estimate.questions} câu hỏi</b>, ước tính <b>{minutes} phút</b> → Form <b>{lengthTier(minutes).name}</b>, người điền nhận{" "}
                <b>{points} xu</b>. Nhóm Fillback duyệt lại trước khi mở form, bạn không cần nhập.
              </p>
              <button type="button" onClick={() => setEditMinutes(true)} className="t-foot flex-none font-semibold underline underline-offset-4">
                Chỉnh lại
              </button>
            </div>
          ) : (
            <>
              <p className="t-cap c2">
                {estimate
                  ? `Fillback ước tính ${estimate.minutes} phút từ ${estimate.questions} câu hỏi. Bạn chỉnh nếu form có câu khó hơn bình thường.`
                  : "Fillback chưa đọc được form ở nền tảng này, vui lòng chọn mức thời lượng. Tính cả thời gian đọc câu hỏi; nhóm Fillback duyệt lại trước khi mở form."}
              </p>
            <div className="grid grid-cols-3 gap-2">
              {LENGTH_TIERS.map((t) => {
                const active = pointsFor(minutes) === t.points;
                return (
                  <button
                    key={t.name}
                    type="button"
                    aria-pressed={active}
                    onClick={() => setMinutes(t.points === 1 ? 5 : t.points === 2 ? 8 : 12)}
                    className={cn("press rounded-2xl border p-3 text-left", active ? "border-primary bg-primary text-primary-foreground" : "border-border bg-card")}
                  >
                    <span className="block text-[15px] font-bold">{t.name}</span>
                    <span className={cn("t-cap block", active ? "text-primary-foreground/80" : "c2")}>{t.range}</span>
                    <span className="t-cap block font-bold">{t.points} xu / lượt</span>
                  </button>
                );
              })}
            </div>
            <div className="flex items-center gap-3 pt-1">
              <button type="button" aria-label="Bớt 1 phút" disabled={minutes <= 3} onClick={() => setMinutes(minutes - 1)} className="press h-10 w-10 rounded-full border border-border bg-card text-lg font-bold disabled:opacity-40">
                −
              </button>
              <span className="min-w-[72px] text-center text-lg font-extrabold">{minutes} phút</span>
              <button type="button" aria-label="Thêm 1 phút" disabled={minutes >= 15} onClick={() => setMinutes(minutes + 1)} className="press h-10 w-10 rounded-full border border-border bg-card text-lg font-bold disabled:opacity-40">
                +
              </button>
            </div>
            </>
          )}
        </div>
        <div className="grid gap-4 sm:grid-cols-2">
          <label className="block space-y-1.5">
            <span className="text-[15px] font-bold">Số lượt cần</span>
            <input type="number" min={1} max={500} className={input} value={turns} onChange={(e) => setTurns(Number(e.target.value))} />
          </label>
          <label className="block space-y-1.5">
            <span className="text-[15px] font-bold">Hạn chót</span>
            <input
              type="datetime-local"
              className={input}
              value={deadline}
              max={MAX_DEADLINE_INPUT}
              aria-invalid={deadlineTooLate}
              onChange={(e) => setDeadline(e.target.value)}
            />
            {deadlineTooLate ? (
              <span role="alert" className="t-cap block text-destructive">
                Đợt thử nghiệm kết thúc lúc {MAX_DEADLINE_LABEL}, nên hạn chót không được muộn hơn mốc này. Vui lòng chọn ngày sớm hơn.
              </span>
            ) : (
              <span className="t-cap c2 block">Muộn nhất {MAX_DEADLINE_LABEL} (giờ Việt Nam).</span>
            )}
          </label>
        </div>
        <div className="space-y-2">
          <div className="flex flex-wrap items-center justify-between gap-x-3 gap-y-1 rounded-2xl bg-butter-soft px-4 py-3">
            <span className="t-sub">
              Mỗi lượt <b>{points} xu</b> cho người điền
            </span>
            <span className="t-sub">
              Cần giữ trước <b>{needed} xu</b>
            </span>
            {available !== null && (
              <span className="t-sub">
                Bạn đang có <b>{available} xu</b>
              </span>
            )}
          </div>
          {/* Báo sớm, không chặn nút Gửi duyệt: database vẫn kiểm tra lần cuối. */}
          {available !== null && needed > available && (
            <div role="status" className="t-sub flex flex-wrap items-center justify-between gap-x-3 gap-y-2 rounded-2xl bg-warning-soft px-4 py-3">
              {affordableNow >= 1 ? (
                <>
                  <span>
                    Bạn còn thiếu <b>{needed - available} xu</b>. Với {available} xu, bạn đăng được tối đa {affordableNow} lượt.
                  </span>
                  <button
                    type="button"
                    onClick={() => setTurns(affordableNow)}
                    className="press h-9 flex-none rounded-full border border-border bg-card px-4 text-sm font-semibold"
                  >
                    Đổi thành {affordableNow} lượt
                  </button>
                </>
              ) : (
                <>
                  <span>Bạn chưa đủ xu cho lượt nào.</span>
                  <Link href="/surveys" className="flex-none font-semibold underline underline-offset-2">
                    Điền form để kiếm xu
                  </Link>
                </>
              )}
            </div>
          )}
        </div>
        </div>
      </section>

      <section id="buoc-doi-tuong" className={cn(box, "scroll-mt-24")} data-tour="doi-tuong">
        <Head n={4} title="Ai được điền" note="Không chọn gì nghĩa là mọi sinh viên đều điền được." />
        <Chips title="Trường" options={schools} value={selSchools} onToggle={(v) => setSelSchools(toggle(selSchools, v))} />
        <Chips
          title="Năm học"
          options={[1, 2, 3, 4, 5].map((y) => ({ code: String(y), label: y === 5 ? "Năm 5+" : `Năm ${y}` }))}
          value={years.map(String)}
          onToggle={(v) => setYears(toggle(years, Number(v)))}
        />
        <Chips title="Nhóm ngành" options={majorGroups} value={selMajors} onToggle={(v) => setSelMajors(toggle(selMajors, v))} />
        {workerWarning && (
          <p className="t-sub rounded-2xl bg-warning-soft px-4 py-3">
            Form nhắm người đi làm hoặc phụ huynh: người dùng Fillback chủ yếu là sinh viên nên có thể khó đủ lượt.
          </p>
        )}
        <div className="space-y-3">
          <div>
            <p className="text-[15px] font-bold">Câu hỏi sàng lọc (không bắt buộc)</p>
            <p className="t-foot c2">Tối đa 2 câu Có/Không hỏi trước khi bắt đầu. Ai trả lời khác đáp án đạt sẽ không vào được form. Bỏ trống nếu form không cần sàng lọc.</p>
          </div>
          {questions.map((q, i) => (
            <div key={i} className="space-y-3 rounded-2xl bg-muted/60 p-4">
              <input
                className={input}
                placeholder={`Câu ${i + 1}, ví dụ: Bạn đang đi làm thêm?`}
                value={q.text}
                onChange={(e) => setQuestions(questions.map((x, j) => (j === i ? { ...x, text: e.target.value } : x)))}
              />
              <div className="flex flex-wrap items-center gap-2">
                <span className="t-foot c2">Đáp án đạt:</span>
                {[true, false].map((v) => (
                  <button
                    key={String(v)}
                    type="button"
                    aria-pressed={q.pass_answer === v}
                    onClick={() => setQuestions(questions.map((x, j) => (j === i ? { ...x, pass_answer: v } : x)))}
                    className={cn("press h-9 rounded-full border px-4 text-sm font-semibold", q.pass_answer === v ? "border-primary bg-primary text-primary-foreground" : "border-border bg-card")}
                  >
                    {v ? "Có" : "Không"}
                  </button>
                ))}
                {questions.length > 0 && (
                  <button type="button" className="t-foot ml-auto font-semibold text-destructive" onClick={() => setQuestions(questions.filter((_, j) => j !== i))}>
                    Xóa câu
                  </button>
                )}
              </div>
            </div>
          ))}
          {questions.length < 2 && (
            <button
              type="button"
              className="t-sub font-semibold"
              onClick={() => setQuestions([...questions, { id: `q${questions.length + 1}`, text: "", pass_answer: true }])}
            >
              {questions.length === 0 ? "+ Thêm câu sàng lọc" : "+ Thêm câu thứ 2"}
            </button>
          )}
        </div>
      </section>

      <section id="buoc-chat-luong" className={cn(box, "scroll-mt-24")} data-tour="chat-luong">
        <Head n={5} title="Kiểm soát chất lượng" note="Người điền thấy trước các điều kiện này trước khi bắt đầu." />
        {trapsOn ? (
          <TrapPicker items={trapItems} traps={traps} onChange={setTraps} points={points} />
        ) : (
          <label className="t-sub flex items-center gap-3">
            <input type="checkbox" className="h-5 w-5 accent-[hsl(var(--primary))]" checked={attention} onChange={(e) => setAttention(e.target.checked)} />
            Form có câu kiểm tra sự tập trung (bạn tự xem câu trả lời và từ chối lượt sai)
          </label>
        )}
        <div className="space-y-2">
          <p className="text-[15px] font-bold">Lượt bị từ chối nếu</p>
          {Object.entries(REJECT_REASON)
            .filter(([code]) => !relayChosen || code !== "code_not_found")
            .map(([code, label]) => {
              const locked = code === "code_not_found" || (code === "attention_check_failed" && trapsOn);
              const on = code === "code_not_found" || (code === "attention_check_failed" ? attentionOn : reasons.includes(code));
              const disabled = locked || (code === "attention_check_failed" && !attentionOn);
              return (
                <label key={code} className={cn("t-sub flex items-start gap-3", disabled && !on && "opacity-50")}>
                  <input
                    type="checkbox"
                    className="mt-0.5 h-5 w-5 accent-[hsl(var(--primary))]"
                    disabled={disabled}
                    checked={on}
                    onChange={() => setReasons(toggle(reasons, code))}
                  />
                  <span>
                    {label}
                    {code === "code_not_found" && <span className="t-cap c2"> · luôn áp dụng</span>}
                    {code === "attention_check_failed" && trapsOn && <span className="t-cap c2"> · bật khi có câu bẫy</span>}
                  </span>
                </label>
              );
            })}
        </div>
        <label data-tour="cam-ket" className="t-sub flex items-start gap-3 rounded-2xl bg-muted/60 p-4">
          <input type="checkbox" className="mt-0.5 h-5 w-5 accent-[hsl(var(--primary))]" checked={ack} onChange={(e) => setAck(e.target.checked)} />
          <span>
            {/* Batch UX3: lượt có cờ KHÔNG tự duyệt ở mốc 72 giờ; quá 120 giờ nhóm vận hành quyết định (CLAUDE.md) */}
            Tôi cam kết xem các lượt Fillback đánh dấu cần kiểm tra (ví dụ điền quá nhanh) trong vòng <b>72 giờ</b>. Fillback không tự duyệt
            lượt có cờ; quá 120 giờ, nhóm Fillback sẽ quyết định. Lượt điền ngay trên Fillback, không có cờ, được duyệt ngay.
          </span>
        </label>
      </section>

      {/* Batch PO1: tự kiểm tra theo đúng 6 bước người duyệt dùng. Không chặn nút Gửi duyệt. */}
      <SelfCheck
        inspectKind={inspect.kind}
        blockedReason={inspect.kind === "blocked" ? inspect.reason : undefined}
        robotOn={robotOn}
        mode={relayChosen ? "relay" : mode === "link" ? "link" : null}
        codeCheck={
          robotOn || codeStatus === "ok" || codeAck
            ? "ok"
            : codeStatus === "manual"
              ? "confirm"
              : "warn"
        }
        confirmDone={confirmAck}
        declaredMinutes={minutes}
        estimateMinutes={estimate?.minutes ?? null}
        items={inspect.kind === "relay" ? inspect.items : robotOn ? robotItems : null}
        attentionWithoutTraps={trapsOn && (attention || reasons.includes("attention_check_failed")) && traps.length === 0}
        narrowCriteria={selSchools.length === 1 || selMajors.length === 1}
        deadline={deadline}
      />

      {message && (
        <p role={message.kind === "error" ? "alert" : "status"} className={cn("t-sub rounded-2xl px-4 py-3", message.kind === "ok" ? "bg-success-soft" : "bg-destructive/10 text-destructive")}>
          {message.text}
        </p>
      )}
      {dupBlock && (
        <Link
          href={dupBlock.extend ? `/poster/surveys/${dupBlock.id}/extend` : `/poster/surveys/${dupBlock.id}`}
          className={cn(
            "press inline-flex h-11 items-center rounded-full px-5 text-[15px] font-semibold",
            dupBlock.extend ? "bg-primary text-primary-foreground" : "border border-border bg-card",
          )}
        >
          {dupBlock.extend ? "Gia hạn form cũ" : dupBlock.close ? "Đóng form cũ" : "Mở form cũ"}
        </Link>
      )}
      {shortage && (() => {
        // Xu mỗi lượt theo đúng số database đã tính cho lần gửi này
        const unit = Math.max(1, Math.round(shortage.needed / Math.max(1, shortage.turns)));
        const missingTurns = Math.ceil(shortage.shortfall / unit);
        const affordable = Math.floor(shortage.available / unit);
        return (
          <div className="card-soft space-y-4 p-5">
            <div className="space-y-1">
              <p className="t-hl">Bạn còn thiếu {shortage.shortfall} xu (khoảng {missingTurns} lượt)</p>
              <p className="t-sub c2">
                Cần {shortage.needed} xu cho {shortage.turns} lượt, bạn đang có {shortage.available}. Bạn có thể:
              </p>
            </div>
            {/* Hai nút hành động ngang hàng, không cái nào trông như đã chọn sẵn */}
            <div className="grid gap-3 sm:grid-cols-2">
              <Link
                href="/surveys"
                aria-disabled={busy}
                className={cn("press flex flex-col rounded-2xl border border-border bg-card p-4", busy && "pointer-events-none opacity-50")}
              >
                <span className="block text-[15px] font-bold">Điền thêm form</span>
                <span className="t-foot c2 block">Khoảng {shortage.shortfall} form Ngắn, mỗi form 3–5 phút. Miễn phí.</span>
                <span className="t-foot mt-auto block pt-2 font-semibold">Đi tới Khám phá ›</span>
              </Link>
              {affordable >= 1 && (
                <button
                  type="button"
                  disabled={busy}
                  onClick={() => onSubmit(affordable)}
                  className="press flex flex-col rounded-2xl border border-border bg-butter-soft p-4 text-left disabled:opacity-70"
                >
                  <span className="block text-[15px] font-bold">Gửi duyệt với {affordable} lượt</span>
                  <span className="t-foot c2 block">
                    Vừa đủ xu bạn đang có.
                    {PAID_ENABLED ? " Khi form được duyệt và mở, bạn có thể mua Gói Tăng tốc cho phần còn lại." : ""}
                  </span>
                  <span className="t-foot mt-auto block pt-2 font-semibold" aria-live="polite">
                    {quickSubmitting ? "Đang gửi duyệt..." : "Bấm để gửi duyệt ngay ›"}
                  </span>
                </button>
              )}
            </div>
            {/* Thời điểm (a): thiếu xu khi gửi duyệt. Chưa mở thu tiền thì hiện thẻ "Gói Tăng tốc sắp mở" (Batch A6).
                Đã mở thu tiền (Batch UX3): link xem bảng giá, đặt ngoài nút "Gửi duyệt" để không lồng link trong button.
                Chỉ mua được khi form đã duyệt và đang mở, nên link dẫn tới bảng giá, không mở sẵn hộp mua. */}
            {!PAID_ENABLED && surveyId && <BoostComingSoon surveyId={surveyId} moment="a" />}
            {PAID_ENABLED && (
              <p className="t-foot c2">
                Cần đủ mẫu gấp?{" "}
                <Link href="/pricing" className="font-semibold text-foreground underline underline-offset-2">
                  Xem bảng giá Gói Tăng tốc
                </Link>
                . Gói mua được khi form đã duyệt và đang mở.
              </p>
            )}
          </div>
        );
      })()}

      <div data-tour="gui-duyet" className="glass fixed inset-x-0 bottom-[86px] z-30 flex gap-2 px-4 py-3 lg:static lg:bg-transparent lg:p-0 lg:backdrop-blur-none">
        <button type="button" disabled={busy} onClick={onSaveDraft} className="press h-12 flex-1 rounded-full border border-border bg-card text-[15px] font-semibold disabled:opacity-50 lg:flex-none lg:px-7">
          Lưu nháp
        </button>
        <button type="button" disabled={busy} onClick={() => onSubmit()} className="press h-12 flex-[2] rounded-full bg-primary text-[15px] font-semibold text-primary-foreground disabled:opacity-50 lg:flex-none lg:px-8">
          {busy ? "Đang xử lý..." : "Gửi duyệt"}
        </button>
      </div>

      {review && (
        <SubmitReviewDialog
          rows={reviewRows(review.turns)}
          busy={busy}
          onEdit={closeReview}
          onConfirm={() => void doSubmit(review.turns, review.quick)}
        />
      )}
    </div>
  );
}

function Head({ n, title, note }: { n: number; title: string; note?: string }) {
  return (
    <div className="flex gap-3">
      <span className="flex h-8 w-8 flex-none items-center justify-center rounded-full bg-butter text-sm font-extrabold">{n}</span>
      <div className="space-y-0.5">
        <p className="t-hl">{title}</p>
        {note && <p className="t-foot c2">{note}</p>}
      </div>
    </div>
  );
}

function Chips({
  title,
  options,
  value,
  onToggle,
}: {
  title: string;
  options: Option[];
  value: string[];
  onToggle: (code: string) => void;
}) {
  return (
    <div className="space-y-2">
      <p className="text-[15px] font-bold">{title}</p>
      <div className="flex flex-wrap gap-2">
        {options.map((o) => {
          const on = value.includes(o.code);
          return (
            <button
              key={o.code}
              type="button"
              aria-pressed={on}
              onClick={() => onToggle(o.code)}
              className={cn("press h-9 rounded-full border px-4 text-sm font-semibold transition-colors", on ? "border-primary bg-primary text-primary-foreground" : "border-border bg-card")}
            >
              {o.label}
            </button>
          );
        })}
      </div>
    </div>
  );
}

/** Kết quả của bản xem thử: người điền thật sẽ thấy gì, kèm chấm câu bẫy nếu người đăng đã chọn. */
function PreviewResult({
  answers,
  traps,
  limit,
  points,
  onAgain,
}: {
  answers: Answers;
  traps: Trap[];
  limit: number;
  points: number;
  onAgain: () => void;
}) {
  const wrong = traps.length ? countWrong(traps, answers) : 0;
  const failed = traps.length > 0 && wrong >= limit;
  return (
    <div className="space-y-3">
      <div className={cn("flex items-center gap-4 rounded-3xl p-4", failed ? "bg-destructive/10" : "bg-success-soft")}>
        <Formi state={failed ? "sleep" : "happy"} size={64} className="flex-none" />
        <div className="space-y-1">
          <p className="text-[15px] font-bold">{failed ? "Người điền sẽ thấy: lượt không được ghi nhận" : "Người điền sẽ thấy: đã gửi, lượt được duyệt"}</p>
          <p className="t-foot c2">
            {failed
              ? `Sai ${wrong}/${traps.length} câu bẫy. Câu trả lời này sẽ không được gửi về form và bạn không mất xu.`
              : `Câu trả lời được gửi thẳng về Google Form của bạn, người điền nhận ${points} xu.`}
            {traps.length > 0 && !failed ? ` Câu bẫy: sai ${wrong}/${traps.length}.` : ""}
            {traps.length === 0 ? " Bạn chưa chọn câu bẫy ở bước 5." : ""}
          </p>
        </div>
      </div>
      <button type="button" onClick={onAgain} className="t-foot font-semibold underline underline-offset-2">
        Xem thử lại từ đầu
      </button>
    </div>
  );
}
