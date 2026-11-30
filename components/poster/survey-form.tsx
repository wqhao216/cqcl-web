"use client";

// M3-01, M3-02: màn hình tạo bài, hướng dẫn 30 giây, lưu nháp, gửi duyệt.
import Link from "next/link";
import { useMemo, useState } from "react";
import { createClient } from "@/lib/supabase/client";
import { REJECT_REASON, pointsFor, rpc, type MySurvey, type Option } from "@/lib/cqcl";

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
  const [showGuide, setShowGuide] = useState(!initial);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<{ kind: "ok" | "error"; text: string } | null>(null);
  const [shortage, setShortage] = useState<{ needed: number; available: number; shortfall: number } | null>(null);
  const [submitted, setSubmitted] = useState(false);

  const points = pointsFor(minutes);
  const needed = points * (turns || 0);
  const workerWarning = WORKER_RE.test([title, objective, ...questions.map((q) => q.text)].join(" "));

  const problems = useMemo(() => {
    const p: string[] = [];
    if (!FORM_RE.test(formUrl.trim())) p.push("Link form phải là docs.google.com/forms hoặc forms.gle");
    if (!PREFILL_RE.test(prefillUrl.trim()) || !prefillUrl.includes("CQCLCODE"))
      p.push("Link điền sẵn phải là docs.google.com/forms và có chữ CQCLCODE");
    if (!title.trim()) p.push("Thiếu tiêu đề");
    if (!(turns >= 1 && turns <= 500)) p.push("Số lượt cần từ 1 đến 500");
    if (!deadline || new Date(deadline) <= new Date()) p.push("Hạn chót phải sau hiện tại");
    if (questions.some((q) => !q.text.trim())) p.push("Câu sàng lọc chưa có nội dung");
    if (!ack) p.push("Chưa xác nhận quy tắc 72 giờ");
    return p;
  }, [formUrl, prefillUrl, title, turns, deadline, questions, ack]);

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
        setMessage({ kind: "error", text: "Chưa đủ điểm để gửi duyệt. Bài vẫn được giữ ở Nháp." });
      } else {
        setSubmitted(true);
      }
    } catch (e) {
      setMessage({ kind: "error", text: (e as Error).message });
    } finally {
      setBusy(false);
    }
  }

  if (submitted) {
    return (
      <div className="c2 space-y-3 p-6">
        <p className="t-t2">Đã gửi duyệt</p>
        <p className="t-sub text-muted-foreground">
          Nhóm vận hành sẽ mở thử link điền sẵn và duyệt bài. Khi bài được mở, {needed} điểm được giữ trước trong quỹ bài.
        </p>
        <Link href="/poster/surveys" className="press inline-block rounded-lg bg-primary px-4 py-2 text-primary-foreground">
          Xem bài của tôi
        </Link>
      </div>
    );
  }

  const input = "w-full rounded-lg border border-border bg-background px-3 py-2 text-sm";
  const box = "c2 space-y-4 p-5";

  return (
    <div className="space-y-5">
      <div className={box}>
        <button type="button" onClick={() => setShowGuide(!showGuide)} className="t-hl flex w-full justify-between">
          <span>Hướng dẫn 30 giây: chuẩn bị Google Form</span>
          <span>{showGuide ? "−" : "+"}</span>
        </button>
        {showGuide && (
          <ol className="t-sub list-decimal space-y-2 pl-5 text-muted-foreground">
            <li>
              Thêm câu <b>Mã CQCL</b> dạng trả lời ngắn, không bắt buộc, mô tả: &quot;Đến từ CQCL thì mã đã được điền
              sẵn, không thì để trống&quot;.
            </li>
            <li>
              Bấm ⋮ → <b>Lấy đường liên kết điền sẵn</b>, gõ chữ <code>CQCLCODE</code> vào câu Mã CQCL, bấm Lấy đường
              liên kết và dán vào ô Link điền sẵn bên dưới.
            </li>
            <li>Trong Cài đặt → Bản trình bày, đặt tin nhắn xác nhận kèm link quay lại CQCL.</li>
            <li>Bật Sheet nhận câu trả lời để sau này copy cột Mã CQCL vào trang Đối soát.</li>
          </ol>
        )}
      </div>

      <div className={box}>
        <p className="t-hl">Form của bạn</p>
        <label className="block space-y-1">
          <span className="t-foot">Link Google Form</span>
          <input className={input} value={formUrl} onChange={(e) => setFormUrl(e.target.value)} placeholder="https://forms.gle/..." />
        </label>
        <label className="block space-y-1">
          <span className="t-foot">Link điền sẵn (có chữ CQCLCODE)</span>
          <input
            className={input}
            value={prefillUrl}
            onChange={(e) => setPrefillUrl(e.target.value)}
            placeholder="https://docs.google.com/forms/d/e/.../viewform?entry.123=CQCLCODE"
          />
        </label>
        <label className="block space-y-1">
          <span className="t-foot">Tiêu đề</span>
          <input className={input} value={title} onChange={(e) => setTitle(e.target.value)} maxLength={120} />
        </label>
        <label className="block space-y-1">
          <span className="t-foot">Mục tiêu ngắn</span>
          <textarea className={input} rows={2} value={objective} onChange={(e) => setObjective(e.target.value)} maxLength={300} />
        </label>
      </div>

      <div className={box}>
        <p className="t-hl">Thời lượng và số lượt</p>
        <div className="grid gap-4 sm:grid-cols-3">
          <label className="block space-y-1">
            <span className="t-foot">Thời lượng (phút)</span>
            <select className={input} value={minutes} onChange={(e) => setMinutes(Number(e.target.value))}>
              {[3, 4, 5, 6, 7, 8].map((m) => (
                <option key={m} value={m}>
                  {m} phút
                </option>
              ))}
            </select>
          </label>
          <label className="block space-y-1">
            <span className="t-foot">Số lượt cần</span>
            <input type="number" min={1} max={500} className={input} value={turns} onChange={(e) => setTurns(Number(e.target.value))} />
          </label>
          <label className="block space-y-1">
            <span className="t-foot">Hạn chót</span>
            <input type="datetime-local" className={input} value={deadline} onChange={(e) => setDeadline(e.target.value)} />
          </label>
        </div>
        <p className="t-sub rounded-lg bg-secondary px-3 py-2 text-secondary-foreground">
          Mỗi lượt {points} điểm · cần giữ trước {needed} điểm khi bài được mở
        </p>
      </div>

      <div className={box}>
        <p className="t-hl">Tiêu chí đối tượng</p>
        <p className="t-foot text-muted-foreground">Không chọn gì nghĩa là không giới hạn.</p>
        <Chips title="Trường" options={schools} value={selSchools} onToggle={(v) => setSelSchools(toggle(selSchools, v))} />
        <Chips
          title="Năm học"
          options={[1, 2, 3, 4, 5].map((y) => ({ code: String(y), label: y === 5 ? "Năm 5+" : `Năm ${y}` }))}
          value={years.map(String)}
          onToggle={(v) => setYears(toggle(years, Number(v)))}
        />
        <Chips title="Nhóm ngành" options={majorGroups} value={selMajors} onToggle={(v) => setSelMajors(toggle(selMajors, v))} />
        {workerWarning && (
          <p className="t-sub rounded-lg bg-amber-50 px-3 py-2 text-amber-800">
            Bài nhắm người đi làm hoặc phụ huynh: người dùng CQCL chủ yếu là sinh viên nên có thể khó đủ lượt.
          </p>
        )}
      </div>

      <div className={box}>
        <p className="t-hl">Câu sàng lọc (1–2 câu Có/Không)</p>
        {questions.map((q, i) => (
          <div key={i} className="space-y-2 rounded-lg border border-border p-3">
            <input
              className={input}
              placeholder={`Câu ${i + 1}, ví dụ: Bạn đang đi làm thêm?`}
              value={q.text}
              onChange={(e) => setQuestions(questions.map((x, j) => (j === i ? { ...x, text: e.target.value } : x)))}
            />
            <div className="t-sub flex items-center gap-4">
              <span>Đáp án đạt:</span>
              {[true, false].map((v) => (
                <label key={String(v)} className="flex items-center gap-1">
                  <input
                    type="radio"
                    checked={q.pass_answer === v}
                    onChange={() => setQuestions(questions.map((x, j) => (j === i ? { ...x, pass_answer: v } : x)))}
                  />
                  {v ? "Có" : "Không"}
                </label>
              ))}
              {questions.length > 1 && (
                <button type="button" className="ml-auto text-muted-foreground" onClick={() => setQuestions(questions.filter((_, j) => j !== i))}>
                  Xóa
                </button>
              )}
            </div>
          </div>
        ))}
        {questions.length < 2 && (
          <button type="button" className="t-sub text-primary" onClick={() => setQuestions([...questions, { id: "q2", text: "", pass_answer: true }])}>
            + Thêm câu thứ 2
          </button>
        )}
      </div>

      <div className={box}>
        <p className="t-hl">Tiêu chí từ chối lượt</p>
        <label className="t-sub flex items-center gap-2">
          <input type="checkbox" checked={attention} onChange={(e) => setAttention(e.target.checked)} />
          Form có câu kiểm tra chú ý
        </label>
        {Object.entries(REJECT_REASON).map(([code, label]) => {
          const locked = code === "code_not_found";
          const disabled = locked || (code === "attention_check_failed" && !attention);
          return (
            <label key={code} className={`t-sub flex items-center gap-2 ${disabled && !locked ? "opacity-50" : ""}`}>
              <input
                type="checkbox"
                disabled={disabled}
                checked={locked || (reasons.includes(code) && !disabled)}
                onChange={() => setReasons(toggle(reasons, code))}
              />
              {label}
              {locked && <span className="t-cap text-muted-foreground">(luôn áp dụng)</span>}
            </label>
          );
        })}
      </div>

      <div className={box}>
        <label className="t-sub flex items-start gap-2">
          <input type="checkbox" className="mt-1" checked={ack} onChange={(e) => setAck(e.target.checked)} />
          Tôi hiểu quy tắc 72 giờ: tôi cần đối soát và chấp nhận hoặc từ chối mỗi lượt trong 72 giờ kể từ khi người điền
          báo đã gửi.
        </label>
        {message && (
          <p className={`t-sub rounded-lg px-3 py-2 ${message.kind === "ok" ? "bg-secondary text-secondary-foreground" : "bg-red-50 text-red-700"}`}>
            {message.text}
          </p>
        )}
        {shortage && (
          <div className="space-y-2 rounded-lg border border-border p-3">
            <p className="t-sub">
              Cần {shortage.needed} điểm, bạn đang có {shortage.available} điểm, thiếu <b>{shortage.shortfall}</b> điểm.
            </p>
            <div className="flex flex-wrap gap-2">
              <Link href="/surveys" className="press rounded-lg bg-primary px-3 py-2 text-sm text-primary-foreground">
                Điền bài khác để kiếm điểm
              </Link>
              <button type="button" disabled className="rounded-lg border border-border px-3 py-2 text-sm opacity-60">
                Mua Gói Tăng tốc (sắp có)
              </button>
            </div>
          </div>
        )}
        <div className="flex flex-wrap gap-2">
          <button type="button" disabled={busy} onClick={onSaveDraft} className="press rounded-lg border border-border px-4 py-2 text-sm">
            Lưu nháp
          </button>
          <button type="button" disabled={busy} onClick={onSubmit} className="press rounded-lg bg-primary px-4 py-2 text-sm text-primary-foreground">
            {busy ? "Đang xử lý..." : "Gửi duyệt"}
          </button>
        </div>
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
      <p className="t-foot">{title}</p>
      <div className="flex flex-wrap gap-2">
        {options.map((o) => {
          const on = value.includes(o.code);
          return (
            <button
              key={o.code}
              type="button"
              onClick={() => onToggle(o.code)}
              className={`press rounded-full border px-3 py-1 text-sm ${on ? "border-primary bg-secondary text-secondary-foreground" : "border-border"}`}
            >
              {o.label}
            </button>
          );
        })}
      </div>
    </div>
  );
}
