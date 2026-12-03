"use client";

// M3-01, M3-02: màn hình đăng form. Bước 1 kết nối robot Google Form (hoặc làm tay), rồi thông tin, đối tượng, gửi duyệt.
import Link from "next/link";
import { useMemo, useState } from "react";
import { Formi } from "@/components/brand/formi";
import { RobotConnect, type ConnectResult } from "@/components/poster/robot-connect";
import { createClient } from "@/lib/supabase/client";
import { cn } from "@/lib/utils";
import { LENGTH_TIERS, PACK_PRICE, REJECT_REASON, packTurns, pointsFor, rpc, vnd, type MySurvey, type Option } from "@/lib/cqcl";

type Question = { id: string; text: string; pass_answer: boolean };
type SubmitResult =
  | { result: "pending_review" }
  | { result: "insufficient_points"; needed: number; available: number; shortfall: number };

const FORM_RE = /^https:\/\/(docs\.google\.com\/forms\/|forms\.gle\/)/i;
const PREFILL_RE = /^https:\/\/docs\.google\.com\/forms\//i;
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

export function SurveyForm({
  initial,
  schools,
  majorGroups,
}: {
  initial?: MySurvey | null;
  schools: Option[];
  majorGroups: Option[];
}) {
  const [surveyId, setSurveyId] = useState<string | null>(initial?.id ?? null);
  const [formUrl, setFormUrl] = useState(initial?.form_url ?? "");
  const [prefillUrl, setPrefillUrl] = useState(initial?.prefill_url ?? "");
  const [title, setTitle] = useState(initial?.title ?? "");
  const [objective, setObjective] = useState(initial?.objective ?? "");
  const [minutes, setMinutes] = useState<number>(initial?.declared_minutes ?? 5);
  const [estimate, setEstimate] = useState<{ minutes: number; questions: number } | null>(null);
  const [turns, setTurns] = useState<number>(initial?.turns_needed ?? 20);
  const [deadline, setDeadline] = useState(toLocalInput(initial?.deadline ?? null));
  const [selSchools, setSelSchools] = useState<string[]>(initial?.target_criteria?.schools ?? []);
  const [years, setYears] = useState<number[]>(initial?.target_criteria?.years ?? []);
  const [selMajors, setSelMajors] = useState<string[]>(initial?.target_criteria?.major_groups ?? []);
  const [questions, setQuestions] = useState<Question[]>(
    initial?.screening_questions?.length ? initial.screening_questions : [{ id: "q1", text: "", pass_answer: true }],
  );
  const [attention, setAttention] = useState(initial?.has_attention_check ?? false);
  const [reasons, setReasons] = useState<string[]>(
    initial?.allowed_reject_reasons?.length ? initial.allowed_reject_reasons : ["code_not_found"],
  );
  const [ack, setAck] = useState(initial?.ack_72h_rule ?? false);
  const [manual, setManual] = useState(!!initial?.prefill_url && !initial?.form_connected);
  const [robotOn, setRobotOn] = useState(!!initial?.form_connected);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<{ kind: "ok" | "error"; text: string } | null>(null);
  const [shortage, setShortage] = useState<{ needed: number; available: number; shortfall: number } | null>(null);
  const [submitted, setSubmitted] = useState(false);

  const points = pointsFor(minutes);
  const needed = points * (turns || 0);
  const workerWarning = WORKER_RE.test([title, objective, ...questions.map((q) => q.text)].join(" "));

  const problems = useMemo(() => {
    const p: string[] = [];
    if (!FORM_RE.test(formUrl.trim())) p.push("Chưa kết nối Google Form");
    if (!PREFILL_RE.test(prefillUrl.trim()) || !prefillUrl.includes("CQCLCODE"))
      p.push(robotOn ? "Robot chưa tạo được link điền sẵn" : "Link điền sẵn phải có chữ CQCLCODE");
    if (!title.trim()) p.push("Thiếu tiêu đề");
    if (!(turns >= 1 && turns <= 500)) p.push("Số lượt cần từ 1 đến 500");
    if (!deadline || new Date(deadline) <= new Date()) p.push("Hạn chót phải sau hiện tại");
    if (questions.some((q) => !q.text.trim())) p.push("Câu sàng lọc chưa có nội dung");
    if (!ack) p.push("Chưa xác nhận cam kết xem lượt trong 72 giờ");
    return p;
  }, [formUrl, prefillUrl, title, turns, deadline, questions, ack, robotOn]);

  function fields() {
    return {
      title,
      objective,
      form_url: formUrl.trim(),
      prefill_url: prefillUrl.trim(),
      declared_minutes: minutes,
      turns_needed: turns,
      deadline: deadline ? new Date(deadline).toISOString() : "",
      target_criteria: { schools: selSchools, years, major_groups: selMajors },
      screening_questions: questions.map((q, i) => ({ id: `q${i + 1}`, text: q.text.trim(), pass_answer: q.pass_answer })),
      has_attention_check: attention,
      allowed_reject_reasons: reasons.filter((r) => r !== "attention_check_failed" || attention),
      ack_72h_rule: ack,
    };
  }

  async function save(): Promise<string> {
    const supabase = createClient();
    const id = await rpc<string>(supabase, "fn_save_survey_draft", { p_survey_id: surveyId, p_fields: fields() });
    setSurveyId(id);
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
      const r = await rpc<SubmitResult>(supabase, "fn_submit_survey", { p_survey_id: id });
      if (r.result === "insufficient_points") {
        setShortage({ needed: r.needed, available: r.available, shortfall: r.shortfall });
        setMessage({ kind: "error", text: "Chưa đủ điểm để gửi duyệt. Form vẫn được giữ ở Nháp." });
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
        <p className="t-t2">Đã gửi duyệt!</p>
        <p className="t-sub c2 max-w-[440px]">
          Nhóm Fillback mở thử form và duyệt, thường trong vài giờ. Khi form được mở, {needed} điểm được giữ trước cho các lượt điền.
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
      <section className={box}>
        <Head n={1} title="Kết nối Google Form" note="Robot Fillback tự thêm câu Mã Fillback, tạo link điền sẵn và tự đối soát. Bạn chỉ cần chia sẻ form cho robot." />
        {!manual ? (
          <>
            <RobotConnect ensureSurveyId={async () => surveyId ?? (await save())} connected={robotOn} onConnected={onConnected} />
            {!robotOn && (
              <button type="button" onClick={() => setManual(true)} className="t-foot font-semibold text-muted-foreground underline underline-offset-4">
                Không muốn chia sẻ form? Tự làm thủ công
              </button>
            )}
          </>
        ) : (
          <div className="space-y-4">
            <ol className="t-sub list-decimal space-y-2 rounded-2xl bg-muted/60 p-4 pl-9 text-foreground/80">
              <li>Thêm câu <b>Mã Fillback</b> dạng trả lời ngắn, không bắt buộc.</li>
              <li>
                Bấm ⋮ → <b>Lấy đường liên kết điền sẵn</b>, gõ <code className="rounded bg-card px-1">CQCLCODE</code> vào câu Mã Fillback, bấm Lấy đường liên kết rồi dán vào ô thứ hai.
              </li>
              <li>Bật Sheet nhận câu trả lời. Khi có người điền, bạn chép cột Mã Fillback vào trang Đối soát.</li>
            </ol>
            <label className="block space-y-1.5">
              <span className="text-[15px] font-bold">Link Google Form</span>
              <input className={input} value={formUrl} onChange={(e) => setFormUrl(e.target.value)} placeholder="https://forms.gle/..." />
            </label>
            <label className="block space-y-1.5">
              <span className="text-[15px] font-bold">Link điền sẵn (có chữ CQCLCODE)</span>
              <input className={input} value={prefillUrl} onChange={(e) => setPrefillUrl(e.target.value)} placeholder="https://docs.google.com/forms/d/e/.../viewform?entry.123=CQCLCODE" />
            </label>
            <button type="button" onClick={() => setManual(false)} className="t-foot font-semibold underline underline-offset-4">
              Quay lại dùng robot (khuyên dùng)
            </button>
          </div>
        )}
      </section>

      <section className={box}>
        <Head n={2} title="Thông tin form" note={robotOn ? "Robot đã điền sẵn từ Google Form, bạn sửa lại nếu muốn." : undefined} />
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
          <p className="t-cap c2">Tính cả thời gian đọc câu hỏi. Nhóm Fillback duyệt lại trước khi mở form. Điểm tính theo độ dài, không theo thời gian người điền ngồi máy.</p>
          {estimate && (
            <p className="t-foot rounded-2xl bg-peri-soft px-4 py-2.5">
              Robot đếm được <b>{estimate.questions} câu hỏi</b>, ước tính khoảng <b>{estimate.minutes} phút</b>. Bạn chỉnh lại nếu form có câu khó hơn bình thường.
            </p>
          )}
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
                  <span className="t-cap block font-bold">{t.points} điểm / lượt</span>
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
        </div>
        <div className="grid gap-4 sm:grid-cols-2">
          <label className="block space-y-1.5">
            <span className="text-[15px] font-bold">Số lượt cần</span>
            <input type="number" min={1} max={500} className={input} value={turns} onChange={(e) => setTurns(Number(e.target.value))} />
          </label>
          <label className="block space-y-1.5">
            <span className="text-[15px] font-bold">Hạn chót</span>
            <input type="datetime-local" className={input} value={deadline} onChange={(e) => setDeadline(e.target.value)} />
          </label>
        </div>
        <div className="flex items-center justify-between gap-3 rounded-2xl bg-butter-soft px-4 py-3">
          <span className="t-sub">
            Mỗi lượt <b>{points} điểm</b> cho người điền
          </span>
          <span className="t-sub">
            Cần giữ trước <b>{needed} điểm</b>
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
            <p className="text-[15px] font-bold">Câu hỏi sàng lọc</p>
            <p className="t-foot c2">1–2 câu Có/Không hỏi trước khi bắt đầu. Ai trả lời khác đáp án đạt sẽ không vào được form.</p>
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
                {questions.length > 1 && (
                  <button type="button" className="t-foot ml-auto font-semibold text-destructive" onClick={() => setQuestions(questions.filter((_, j) => j !== i))}>
                    Xóa câu
                  </button>
                )}
              </div>
            </div>
          ))}
          {questions.length < 2 && (
            <button type="button" className="t-sub font-semibold" onClick={() => setQuestions([...questions, { id: "q2", text: "", pass_answer: true }])}>
              + Thêm câu thứ 2
            </button>
          )}
        </div>
      </section>

      <section className={box}>
        <Head n={4} title="Kiểm soát chất lượng" note="Lượt nào rơi vào các trường hợp dưới đây thì bạn được từ chối." />
        <label className="t-sub flex items-center gap-3">
          <input type="checkbox" className="h-5 w-5 accent-[hsl(var(--primary))]" checked={attention} onChange={(e) => setAttention(e.target.checked)} />
          Form có câu kiểm tra sự tập trung
        </label>
        <div className="space-y-2">
          {Object.entries(REJECT_REASON).map(([code, label]) => {
            const locked = code === "code_not_found";
            const disabled = locked || (code === "attention_check_failed" && !attention);
            return (
              <label key={code} className={cn("t-sub flex items-start gap-3", disabled && !locked && "opacity-50")}>
                <input
                  type="checkbox"
                  className="mt-0.5 h-5 w-5 accent-[hsl(var(--primary))]"
                  disabled={disabled}
                  checked={locked || (reasons.includes(code) && !disabled)}
                  onChange={() => setReasons(toggle(reasons, code))}
                />
                <span>
                  {label}
                  {locked && <span className="t-cap c2"> · luôn áp dụng</span>}
                </span>
              </label>
            );
          })}
        </div>
        <label className="t-sub flex items-start gap-3 rounded-2xl bg-muted/60 p-4">
          <input type="checkbox" className="mt-0.5 h-5 w-5 accent-[hsl(var(--primary))]" checked={ack} onChange={(e) => setAck(e.target.checked)} />
          <span>
            Tôi cam kết xem các lượt robot đánh dấu cần kiểm tra (ví dụ điền quá nhanh) trong vòng <b>72 giờ</b>. Lượt bình thường được duyệt tự động.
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
        const packs = Math.ceil(missingTurns / packTurns(points));
        return (
          <div className="card-soft space-y-4 p-5">
            <div className="space-y-1">
              <p className="t-hl">Bạn còn thiếu {shortage.shortfall} điểm (khoảng {missingTurns} lượt)</p>
              <p className="t-sub c2">
                Cần {shortage.needed} điểm cho {turns} lượt, bạn đang có {shortage.available}. Chọn một trong hai cách:
              </p>
            </div>
            <div className="grid gap-3 sm:grid-cols-2">
              <Link href="/surveys" className="press rounded-2xl border border-border bg-card p-4">
                <span className="block text-[15px] font-bold">Điền thêm form</span>
                <span className="t-foot c2 block">Khoảng {shortage.shortfall} form Ngắn, mỗi form 3–5 phút. Miễn phí.</span>
              </Link>
              <Link
                href={surveyId ? `/pricing?survey=${surveyId}&packs=${packs}` : "/pricing"}
                className="press rounded-2xl bg-butter-soft p-4 ring-2 ring-foreground"
              >
                <span className="block text-[15px] font-bold">Gói Tăng tốc · {vnd(packs * PACK_PRICE)}</span>
                <span className="t-foot c2 block">
                  {packs} gói = {packs * packTurns(points)} lượt, có người điền ngay hôm nay.
                </span>
              </Link>
            </div>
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
