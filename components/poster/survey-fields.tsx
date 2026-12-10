"use client";

// Batch GH2: các khối nhập dùng chung giữa bộ đăng form (survey-form.tsx) và trang Gia hạn kèm sửa nội dung
// (extend-survey-form.tsx). Tách nguyên văn từ survey-form.tsx, không đổi logic hay chữ:
// - MinutesStepper: 3 mức Ngắn / Vừa / Dài và nút − / + phút (3 đến 15 phút)
// - AudienceFields: chọn Trường, Năm học, Nhóm ngành
// - ScreeningEditor: tối đa 2 câu sàng lọc Có/Không
// - RejectReasonsField: "Lượt bị từ chối nếu"
import { LENGTH_TIERS, REJECT_REASON, pointsFor, type Option } from "@/lib/cqcl";
import { cn } from "@/lib/utils";

export type ScreeningQuestion = { id: string; text: string; pass_answer: boolean };

export function toggle<T>(list: T[], v: T): T[] {
  return list.includes(v) ? list.filter((x) => x !== v) : [...list, v];
}

export function Chips({
  title,
  options,
  value,
  onToggle,
  disabled = false,
}: {
  title: string;
  options: Option[];
  value: string[];
  onToggle: (code: string) => void;
  disabled?: boolean;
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
              disabled={disabled}
              onClick={() => onToggle(o.code)}
              className={cn(
                "press h-9 rounded-full border px-4 text-sm font-semibold transition-colors disabled:opacity-50",
                on ? "border-primary bg-primary text-primary-foreground" : "border-border bg-card",
              )}
            >
              {o.label}
            </button>
          );
        })}
      </div>
    </div>
  );
}

/** 3 mức thời lượng và nút − / + phút. */
export function MinutesStepper({ minutes, onChange }: { minutes: number; onChange: (m: number) => void }) {
  return (
    <>
      <div className="grid grid-cols-3 gap-2">
        {LENGTH_TIERS.map((t) => {
          const active = pointsFor(minutes) === t.points;
          return (
            <button
              key={t.name}
              type="button"
              aria-pressed={active}
              onClick={() => onChange(t.points === 1 ? 5 : t.points === 2 ? 8 : 12)}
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
        <button type="button" aria-label="Bớt 1 phút" disabled={minutes <= 3} onClick={() => onChange(minutes - 1)} className="press h-10 w-10 rounded-full border border-border bg-card text-lg font-bold disabled:opacity-40">
          −
        </button>
        <span className="min-w-[72px] text-center text-lg font-extrabold">{minutes} phút</span>
        <button type="button" aria-label="Thêm 1 phút" disabled={minutes >= 15} onClick={() => onChange(minutes + 1)} className="press h-10 w-10 rounded-full border border-border bg-card text-lg font-bold disabled:opacity-40">
          +
        </button>
      </div>
    </>
  );
}

/** Chọn Trường, Năm học, Nhóm ngành. */
export function AudienceFields({
  schools,
  majorGroups,
  selSchools,
  onSchools,
  years,
  onYears,
  selMajors,
  onMajors,
  disabled = false,
}: {
  schools: Option[];
  majorGroups: Option[];
  selSchools: string[];
  onSchools: (v: string[]) => void;
  years: number[];
  onYears: (v: number[]) => void;
  selMajors: string[];
  onMajors: (v: string[]) => void;
  disabled?: boolean;
}) {
  return (
    <>
      <Chips title="Trường" options={schools} value={selSchools} disabled={disabled} onToggle={(v) => onSchools(toggle(selSchools, v))} />
      <Chips
        title="Năm học"
        options={[1, 2, 3, 4, 5].map((y) => ({ code: String(y), label: y === 5 ? "Năm 5+" : `Năm ${y}` }))}
        value={years.map(String)}
        disabled={disabled}
        onToggle={(v) => onYears(toggle(years, Number(v)))}
      />
      <Chips title="Nhóm ngành" options={majorGroups} value={selMajors} disabled={disabled} onToggle={(v) => onMajors(toggle(selMajors, v))} />
    </>
  );
}

/** Tối đa 2 câu sàng lọc Có/Không. */
export function ScreeningEditor({
  questions,
  onChange,
  inputClass,
  disabled = false,
}: {
  questions: ScreeningQuestion[];
  onChange: (q: ScreeningQuestion[]) => void;
  inputClass: string;
  disabled?: boolean;
}) {
  return (
    <div className="space-y-3">
      <div>
        <p className="text-[15px] font-bold">Câu hỏi sàng lọc (không bắt buộc)</p>
        <p className="t-foot c2">Tối đa 2 câu Có/Không hỏi trước khi bắt đầu. Ai trả lời khác đáp án đạt sẽ không vào được form. Bỏ trống nếu form không cần sàng lọc.</p>
      </div>
      {questions.map((q, i) => (
        <div key={i} className="space-y-3 rounded-2xl bg-muted/60 p-4">
          <input
            className={inputClass}
            placeholder={`Câu ${i + 1}, ví dụ: Bạn đang đi làm thêm?`}
            value={q.text}
            disabled={disabled}
            onChange={(e) => onChange(questions.map((x, j) => (j === i ? { ...x, text: e.target.value } : x)))}
          />
          <div className="flex flex-wrap items-center gap-2">
            <span className="t-foot c2">Đáp án đạt:</span>
            {[true, false].map((v) => (
              <button
                key={String(v)}
                type="button"
                aria-pressed={q.pass_answer === v}
                disabled={disabled}
                onClick={() => onChange(questions.map((x, j) => (j === i ? { ...x, pass_answer: v } : x)))}
                className={cn("press h-9 rounded-full border px-4 text-sm font-semibold disabled:opacity-50", q.pass_answer === v ? "border-primary bg-primary text-primary-foreground" : "border-border bg-card")}
              >
                {v ? "Có" : "Không"}
              </button>
            ))}
            {questions.length > 0 && !disabled && (
              <button type="button" className="t-foot ml-auto font-semibold text-destructive" onClick={() => onChange(questions.filter((_, j) => j !== i))}>
                Xóa câu
              </button>
            )}
          </div>
        </div>
      ))}
      {questions.length < 2 && !disabled && (
        <button
          type="button"
          className="t-sub font-semibold"
          onClick={() => onChange([...questions, { id: `q${questions.length + 1}`, text: "", pass_answer: true }])}
        >
          {questions.length === 0 ? "+ Thêm câu sàng lọc" : "+ Thêm câu thứ 2"}
        </button>
      )}
    </div>
  );
}

/** "Lượt bị từ chối nếu". relayChosen: điền trên Fillback (ẩn lý do mã không có). trapsOn: có câu bẫy (khóa lý do 3). */
export function RejectReasonsField({
  reasons,
  onChange,
  relayChosen,
  trapsOn,
  attentionOn,
  disabled = false,
}: {
  reasons: string[];
  onChange: (r: string[]) => void;
  relayChosen: boolean;
  trapsOn: boolean;
  attentionOn: boolean;
  disabled?: boolean;
}) {
  return (
    <div className="space-y-2">
      <p className="text-[15px] font-bold">Lượt bị từ chối nếu</p>
      {Object.entries(REJECT_REASON)
        .filter(([code]) => !relayChosen || code !== "code_not_found")
        .map(([code, label]) => {
          const locked = code === "code_not_found" || (code === "attention_check_failed" && trapsOn);
          const on = code === "code_not_found" || (code === "attention_check_failed" ? attentionOn : reasons.includes(code));
          const off = disabled || locked || (code === "attention_check_failed" && !attentionOn);
          return (
            <label key={code} className={cn("t-sub flex items-start gap-3", off && !on && "opacity-50")}>
              <input
                type="checkbox"
                className="mt-0.5 h-5 w-5 accent-[hsl(var(--primary))]"
                disabled={off}
                checked={on}
                onChange={() => onChange(toggle(reasons, code))}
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
  );
}
