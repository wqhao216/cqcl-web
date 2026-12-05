"use client";

// M3-01, M3-02: màn hình đăng form.
// Bước 1: dán link form, Fillback tự nhận cách điền:
//   - Google Form đọc được → điền ngay trên Fillback, gửi hộ về form gốc, tự duyệt
//   - Google Form không gửi hộ được (bắt đăng nhập, có câu tải tệp) → kết nối robot
//   - Nền tảng khác (MS Forms, Tally…) → người điền dán mã vào câu "Mã Fillback", người đăng dán cột mã để duyệt
// Rồi thông tin, đối tượng, kiểm soát chất lượng (câu bẫy), gửi duyệt.
import Link from "next/link";
import { useEffect, useMemo, useState } from "react";
import { Formi } from "@/components/brand/formi";
import { Icon } from "@/components/brand/icons";
import { BoostComingSoon } from "@/components/poster/boost-coming-soon";
import { RobotConnect, type ConnectResult } from "@/components/poster/robot-connect";
import { RelayForm } from "@/components/participant/relay-form";
import { TrapPicker } from "@/components/poster/trap-picker";
import { countWrong, isGoogleFormUrl, type Answers, type FormItem, type Trap } from "@/lib/form-schema";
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
  activeSurveyOf,
  lengthTier,
  pointsFor,
  rpc,
  type MySurvey,
  type Option,
} from "@/lib/cqcl";

type Question = { id: string; text: string; pass_answer: boolean };
type SubmitResult =
  | { result: "pending_review" }
  | { result: "insufficient_points"; needed: number; available: number; shortfall: number };

const PREFILL_RE = /^https:\/\/docs\.google\.com\/forms\//i;

type Inspect =
  | { kind: "idle" | "checking" }
  | { kind: "relay"; formId: string; items: FormItem[]; questionCount: number; sections: number }
  | { kind: "blocked"; reasonText: string; reason?: string }
  | { kind: "other" }
  | { kind: "legacy" }
  | { kind: "error"; text: string };
const WORKER_RE = /(đi làm|người đi làm|nhân viên văn phòng|phụ huynh|bố mẹ|cha mẹ)/i;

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

const ONE_FORM_RULE = "Mỗi tài khoản chỉ có 1 form chờ duyệt, đang mở hoặc tạm dừng.";

export function SurveyForm({
  initial,
  schools,
  majorGroups,
  activeForm: activeAtLoad = null,
}: {
  initial?: MySurvey | null;
  schools: Option[];
  majorGroups: Option[];
  /** Form khác đang chiếm suất 1 form của tài khoản (đọc lúc mở trang). */
  activeForm?: ActiveForm | null;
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
  const [inspect, setInspect] = useState<Inspect>(() => {
    if (!initial?.form_url) return { kind: "idle" };
    if (initial.fill_mode === "relay") return { kind: "checking" };
    if (!isGoogleFormUrl(initial.form_url)) return { kind: "other" };
    if (initial.form_connected) return { kind: "blocked", reasonText: "" };
    if (initial.prefill_url) return { kind: "legacy" };
    return { kind: "idle" };
  });
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<{ kind: "ok" | "error"; text: string } | null>(null);
  const [shortage, setShortage] = useState<{ needed: number; available: number; shortfall: number } | null>(null);
  const [submitted, setSubmitted] = useState(false);
  const [activeForm, setActiveForm] = useState<ActiveForm | null>(activeAtLoad);

  const points = pointsFor(minutes);
  const needed = points * (turns || 0);
  const workerWarning = WORKER_RE.test([title, objective, ...questions.map((q) => q.text)].join(" "));
  const deadlineTooLate = !!deadline && new Date(deadline) > new Date(MAX_DEADLINE);
  // Câu bẫy chỉ dùng khi Fillback đọc được câu trả lời: điền trên Fillback hoặc robot đã kết nối
  const trapItems = inspect.kind === "relay" ? inspect.items : robotOn ? robotItems : null;
  const trapsOn = inspect.kind === "relay" || robotOn;
  const attentionOn = trapsOn ? traps.length > 0 : attention;

  // Sửa form cũ: đọc lại câu bẫy đã lưu và kiểm tra lại link (form điền trên Fillback)
  useEffect(() => {
    if (!initial?.id) return;
    rpc<Trap[]>(createClient(), "fn_get_survey_traps", { p_survey_id: initial.id })
      .then((t) => setTraps(t ?? []))
      .catch(() => undefined);
    if (initial.fill_mode === "relay" && initial.form_url) void check(initial.form_url);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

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

  const problems = useMemo(() => {
    const p: string[] = [];
    if (activeForm) p.push(`Bạn đang có form “${activeForm.title || "Chưa đặt tên"}”. ${ONE_FORM_RULE} Form này chỉ lưu nháp được`);
    if (!/^https:\/\/\S+$/i.test(formUrl.trim())) p.push("Chưa có link form");
    else if (inspect.kind === "idle" || inspect.kind === "checking") p.push("Bấm Kiểm tra link form ở bước 1");
    else if (inspect.kind === "error") p.push("Link form chưa kiểm tra được");
    else if (inspect.kind === "blocked" && robotOn && !PREFILL_RE.test(prefillUrl.trim()))
      p.push("Robot chưa tạo được link điền sẵn");
    if (!title.trim()) p.push("Thiếu tiêu đề");
    if (!(turns >= 1 && turns <= 500)) p.push("Số lượt cần từ 1 đến 500");
    if (!deadline || new Date(deadline) <= new Date()) p.push("Hạn chót phải sau hiện tại");
    else if (deadlineTooLate) p.push(`Hạn chót muộn nhất là ${MAX_DEADLINE_LABEL}`);
    if (!ack) p.push("Chưa xác nhận cam kết xem lượt trong 72 giờ");
    return p;
  }, [activeForm, formUrl, prefillUrl, title, turns, deadline, deadlineTooLate, ack, robotOn, inspect]);

  function fields() {
    return {
      title,
      objective,
      form_url: formUrl.trim(),
      prefill_url: inspect.kind === "blocked" || inspect.kind === "legacy" ? prefillUrl.trim() : "",
      declared_minutes: minutes,
      turns_needed: turns,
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

  async function save(): Promise<string> {
    const supabase = createClient();
    const id = await rpc<string>(supabase, "fn_save_survey_draft", { p_survey_id: surveyId, p_fields: fields() });
    setSurveyId(id);
    await rpc(supabase, "fn_set_survey_fill", {
      p_survey_id: id,
      p_mode: inspect.kind === "relay" ? "relay" : "link",
      p_relay_form_id: inspect.kind === "relay" ? inspect.formId : null,
      p_traps: trapsOn && (inspect.kind === "relay" || robotOn) ? traps : [],
    });
    return id;
  }

  async function onSaveDraft() {
    setBusy(true);
    setMessage(null);
    try {
      await save();
      setMessage({ kind: "ok", text: "Đã lưu nháp." });
    } catch (e) {
      setMessage({ kind: "error", text: (e as Error).message });
    } finally {
      setBusy(false);
    }
  }

  async function onSubmit() {
    if (problems.length) {
      setMessage({ kind: "error", text: problems.join(" · ") });
      return;
    }
    setBusy(true);
    setMessage(null);
    setShortage(null);
    try {
      const id = await save();
      const supabase = createClient();
      // Kiểm tra lại giới hạn 1 form ngay lúc gửi (trang có thể đã mở từ lâu hoặc mở ở tab khác).
      // Database vẫn chặn bằng FB005; kiểm tra trước ở đây để báo sớm, không phải chờ lỗi từ database.
      const other = activeSurveyOf(await rpc<MySurvey[]>(supabase, "fn_my_surveys"), id);
      if (other) {
        setActiveForm({ id: other.id, title: other.title, status: other.status });
        setMessage({ kind: "error", text: `Đã lưu nháp. ${ONE_FORM_RULE} Khi form “${other.title || "Chưa đặt tên"}” đóng, bạn quay lại gửi duyệt form này.` });
        return;
      }
      const r = await rpc<SubmitResult>(supabase, "fn_submit_survey", { p_survey_id: id });
      if (r.result === "insufficient_points") {
        setShortage({ needed: r.needed, available: r.available, shortfall: r.shortfall });
        setMessage({ kind: "error", text: "Chưa đủ xu để gửi duyệt. Form vẫn được giữ ở Nháp." });
      } else {
        setSubmitted(true);
      }
    } catch (e) {
      setMessage({ kind: "error", text: (e as Error).message });
    } finally {
      setBusy(false);
    }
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
          Nhóm Fillback mở thử form và duyệt, thường trong vài giờ. Khi form được mở, {needed} xu được giữ trước cho các lượt điền.
        </p>
        <Link href="/poster/surveys" className="press inline-flex h-12 items-center rounded-full bg-primary px-7 text-[15px] font-semibold text-primary-foreground">
          Xem form của tôi
        </Link>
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
      <section className={box}>
        <Head n={1} title="Link form" note="Dán link form gửi cho người điền: Google Form, MS Forms, Tally, Typeform… Fillback tự chọn cách điền phù hợp." />
        <div className="flex flex-col gap-2 sm:flex-row">
          <input
            className={input}
            value={formUrl}
            onChange={(e) => {
              setFormUrl(e.target.value);
              if (inspect.kind !== "idle") setInspect({ kind: "idle" });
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

        {inspect.kind === "relay" && (
          <div className="space-y-3">
          <div className="flex items-start gap-3 rounded-2xl bg-success-soft px-4 py-3.5">
            <Icon name="check" size={22} className="mt-0.5 flex-none text-success" />
            <div className="space-y-1">
              <p className="text-[15px] font-bold">Người điền làm ngay trên Fillback</p>
              <ul className="t-foot list-disc space-y-0.5 pl-4">
                <li>Không phải rời app, không phải chép mã.</li>
                <li>Câu trả lời về thẳng Google Form và Sheet của bạn như bình thường.</li>
                <li>Gửi xong là lượt được duyệt tự động, bạn không phải đối soát.</li>
              </ul>
              <p className="t-cap c2">
                Fillback đọc được {inspect.questionCount} câu hỏi{inspect.sections > 1 ? `, ${inspect.sections} phần` : ""}. Bạn sửa form thì Fillback cập nhật theo.
              </p>
              <button
                type="button"
                onClick={() => setInspect({ kind: "blocked", reasonText: "Bạn chọn để người điền làm trên form gốc.", reason: "manual" })}
                className="t-cap c2 underline underline-offset-2"
              >
                Muốn người điền làm trên form gốc? Dùng mã lượt
              </button>
            </div>
          </div>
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

        {inspect.kind === "blocked" && (
          <div className="space-y-4">
            {!robotOn && (
              <>
                <div className="rounded-2xl bg-warning-soft px-4 py-3.5">
                  <p className="text-[15px] font-bold">
                    {inspect.reason === "manual" ? "Đối soát bằng mã lượt" : "Form này chưa điền ngay trên Fillback được"}
                  </p>
                  <p className="t-foot">
                    {inspect.reasonText || "Fillback chưa đọc được form."} {blockedHint(inspect.reason)}
                  </p>
                </div>
                <CodeSteps google />
              </>
            )}
            {ROBOT_ENABLED && <RobotConnect ensureSurveyId={async () => surveyId ?? (await save())} connected={robotOn} onConnected={onConnected} />}
          </div>
        )}

        {inspect.kind === "other" && <CodeSteps />}

        {inspect.kind === "legacy" && (
          <p className="t-foot rounded-2xl bg-muted/60 px-4 py-3">Form đang dùng link điền sẵn có mã. Bấm Kiểm tra để chuyển sang điền ngay trên Fillback.</p>
        )}

        {inspect.kind === "error" && (
          <div className="space-y-2">
            <p role="alert" className="t-sub rounded-2xl bg-destructive/10 px-4 py-3 text-destructive">
              {inspect.text}
            </p>
            <button
              type="button"
              onClick={() => setInspect({ kind: "blocked", reasonText: "Fillback chưa kiểm tra được link này.", reason: "manual" })}
              className="t-foot font-semibold text-primary underline underline-offset-2"
            >
              Đăng bằng mã lượt, không cần kiểm tra
            </button>
          </div>
        )}
      </section>

      <section className={box}>
        <Head n={2} title="Thông tin form" note={estimate ? "Fillback đã điền sẵn từ form, bạn sửa lại nếu muốn." : undefined} />
        <label className="block space-y-1.5">
          <span className="text-[15px] font-bold">Tiêu đề</span>
          <input className={input} value={title} onChange={(e) => setTitle(e.target.value)} maxLength={120} placeholder="Ví dụ: Thói quen dùng ví điện tử của sinh viên" />
        </label>
        <label className="block space-y-1.5">
          <span className="text-[15px] font-bold">Mục tiêu ngắn</span>
          <textarea className={cn(input, "h-auto py-3")} rows={2} value={objective} onChange={(e) => setObjective(e.target.value)} maxLength={300} placeholder="Khảo sát phục vụ khóa luận ngành Tài chính…" />
        </label>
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
        <div className="flex items-center justify-between gap-3 rounded-2xl bg-butter-soft px-4 py-3">
          <span className="t-sub">
            Mỗi lượt <b>{points} xu</b> cho người điền
          </span>
          <span className="t-sub">
            Cần giữ trước <b>{needed} xu</b>
          </span>
        </div>
      </section>

      <section className={box}>
        <Head n={3} title="Ai được điền" note="Không chọn gì nghĩa là mọi sinh viên đều điền được." />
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

      <section className={box}>
        <Head n={4} title="Kiểm soát chất lượng" note="Người điền thấy trước các điều kiện này trước khi bắt đầu." />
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
            .filter(([code]) => inspect.kind !== "relay" || code !== "code_not_found")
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
        <label className="t-sub flex items-start gap-3 rounded-2xl bg-muted/60 p-4">
          <input type="checkbox" className="mt-0.5 h-5 w-5 accent-[hsl(var(--primary))]" checked={ack} onChange={(e) => setAck(e.target.checked)} />
          <span>
            Tôi cam kết xem các lượt Fillback đánh dấu cần kiểm tra (ví dụ điền quá nhanh) trong vòng <b>72 giờ</b>. Quá 72 giờ, lượt được tự duyệt.
            Lượt bình thường được duyệt ngay.
          </span>
        </label>
      </section>

      {message && (
        <p role={message.kind === "error" ? "alert" : "status"} className={cn("t-sub rounded-2xl px-4 py-3", message.kind === "ok" ? "bg-success-soft" : "bg-destructive/10 text-destructive")}>
          {message.text}
        </p>
      )}
      {shortage && (() => {
        const missingTurns = Math.ceil(shortage.shortfall / Math.max(1, points));
        const affordable = Math.floor(shortage.available / Math.max(1, points));
        return (
          <div className="card-soft space-y-4 p-5">
            <div className="space-y-1">
              <p className="t-hl">Bạn còn thiếu {shortage.shortfall} xu (khoảng {missingTurns} lượt)</p>
              <p className="t-sub c2">
                Cần {shortage.needed} xu cho {turns} lượt, bạn đang có {shortage.available}. Chọn một trong hai cách:
              </p>
            </div>
            <div className="grid gap-3 sm:grid-cols-2">
              <Link href="/surveys" className="press rounded-2xl border border-border bg-card p-4">
                <span className="block text-[15px] font-bold">Điền thêm form</span>
                <span className="t-foot c2 block">Khoảng {shortage.shortfall} form Ngắn, mỗi form 3–5 phút. Miễn phí.</span>
              </Link>
              {affordable >= 1 && (
                <button
                  type="button"
                  onClick={() => {
                    setTurns(affordable);
                    setShortage(null);
                  }}
                  className="press rounded-2xl bg-butter-soft p-4 text-left ring-2 ring-foreground"
                >
                  <span className="block text-[15px] font-bold">Gửi duyệt với {affordable} lượt</span>
                  <span className="t-foot c2 block">
                    Vừa đủ xu bạn đang có.
                    {PAID_ENABLED ? " Khi form được duyệt và mở, bạn có thể mua Gói Tăng tốc cho phần còn lại." : " Điền thêm form để tăng số lượt sau."}
                  </span>
                </button>
              )}
            </div>
            {/* Thời điểm (a): thiếu xu khi gửi duyệt. Chưa mở thu tiền thì hiện thẻ "Gói Tăng tốc sắp mở" (Batch A6). */}
            {!PAID_ENABLED && surveyId && <BoostComingSoon surveyId={surveyId} moment="a" />}
          </div>
        );
      })()}

      <div className="glass fixed inset-x-0 bottom-[86px] z-30 flex gap-2 px-4 py-3 lg:static lg:bg-transparent lg:p-0 lg:backdrop-blur-none">
        <button type="button" disabled={busy} onClick={onSaveDraft} className="press h-12 flex-1 rounded-full border border-border bg-card text-[15px] font-semibold disabled:opacity-50 lg:flex-none lg:px-7">
          Lưu nháp
        </button>
        <button type="button" disabled={busy} onClick={onSubmit} className="press h-12 flex-[2] rounded-full bg-primary text-[15px] font-semibold text-primary-foreground disabled:opacity-50 lg:flex-none lg:px-8">
          {busy ? "Đang xử lý..." : "Gửi duyệt"}
        </button>
      </div>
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

/** Hướng dẫn dùng mã lượt: form ngoài Google, hoặc Google Form chưa điền trong app được. */
function CodeSteps({ google }: { google?: boolean }) {
  return (
    <div className="space-y-3 rounded-2xl bg-peri-soft px-4 py-3.5">
      <p className="text-[15px] font-bold">{google ? "Dùng mã lượt" : "Form ngoài Google: dùng mã lượt"}</p>
      <ol className="t-foot list-decimal space-y-1 pl-4">
        <li>
          Thêm 1 câu hỏi <b>Mã Fillback</b> (trả lời ngắn, bắt buộc) vào cuối form.
        </li>
        <li>Người điền thấy mã của họ trên Fillback và dán vào câu đó.</li>
        <li>
          {google
            ? "Khi có câu trả lời, mở Sheet câu trả lời, chép cột Mã Fillback dán vào trang Quản lý lượt để duyệt."
            : "Khi có câu trả lời, bạn tải file kết quả (Excel/CSV), chép cột Mã Fillback dán vào trang Quản lý lượt để duyệt."}
        </li>
      </ol>
    </div>
  );
}

/** Gợi ý cách gỡ, theo lý do Fillback chưa đọc được form. */
function blockedHint(reason?: string): string {
  if (reason === "manual")
    return "Người điền mở form gốc, dán mã của mình vào câu “Mã Fillback”; bạn dán cột mã để đối soát. Bấm Kiểm tra lại nếu muốn quay về điền ngay trên Fillback.";
  if (reason === "shortlink") return "Bạn dán link đầy đủ rồi bấm Kiểm tra lại để người điền làm ngay trong app, hoặc dùng mã lượt như bên dưới.";
  if (reason === "closed") return "Bạn mở lại nhận câu trả lời rồi bấm Kiểm tra lại, hoặc dùng mã lượt như bên dưới.";
  if (reason === "login" || reason === "upload")
    return "Bạn tắt cài đặt đó rồi bấm Kiểm tra lại để người điền làm ngay trong app, hoặc dùng mã lượt như bên dưới.";
  return "Bạn có thể bấm Kiểm tra lại sau ít phút, hoặc dùng mã lượt như bên dưới.";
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
            {traps.length === 0 ? " Bạn chưa chọn câu bẫy ở bước 4." : ""}
          </p>
        </div>
      </div>
      <button type="button" onClick={onAgain} className="t-foot font-semibold underline underline-offset-2">
        Xem thử lại từ đầu
      </button>
    </div>
  );
}
