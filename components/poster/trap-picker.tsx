"use client";

// Người đăng chọn câu bẫy (câu kiểm tra sự tập trung) ngay trên câu hỏi Fillback đọc được, kèm đáp án đúng.
// Chỉ nhận câu trắc nghiệm, hộp kiểm, danh sách, thang điểm, lưới: máy chấm chính xác 100%.
// Batch TRAP1: và phải là câu BẮT BUỘC (bỏ trống tính là sai, nên câu không bắt buộc sẽ loại oan người điền).
// Batch TRAP2: cảnh báo (không chặn) khi tiêu đề và mô tả câu không chỉ dẫn chọn đúng đáp án đã đặt (trapLooksInstructed):
// có thể là câu hỏi ý kiến, tuổi, thói quen, người điền trả lời thật vẫn bị loại (ca khiếu nại form ESG 12/12).
import { useMemo, useState } from "react";
import { invalidTraps, trapCandidates, trapLooksInstructed, type FormItem, type Trap } from "@/lib/form-schema";
import { cn } from "@/lib/utils";

export const MAX_TRAPS = 3;

/** Batch TRAP2: chữ cảnh báo câu bẫy không có chỉ dẫn chọn đáp án (dùng ở đây và thẻ duyệt của quản trị). */
export const OPINION_TRAP_WARNING =
  "Câu này không thấy chỉ dẫn chọn đúng đáp án bạn đặt (ví dụ “Ở câu này, hãy chọn …”). Nếu đây là câu hỏi ý kiến, tuổi hay thói quen, người điền trả lời thật vẫn bị tính sai và bị loại oan. Nên chọn câu có ghi rõ đáp án cần chọn, hoặc thêm câu chỉ dẫn đó vào tiêu đề câu trong Google Form rồi kiểm tra lại link.";

export function TrapPicker({
  items,
  traps,
  onChange,
  points,
}: {
  items: FormItem[] | null;
  traps: Trap[];
  onChange: (t: Trap[]) => void;
  points: number;
}) {
  const candidates = useMemo(() => (items ? trapCandidates(items) : []), [items]);
  const [adding, setAdding] = useState(false);
  const [entry, setEntry] = useState("");
  const [answers, setAnswers] = useState<string[]>([]);
  const cand = candidates.find((c) => c.entry === entry);
  const free = candidates.filter((c) => !traps.some((t) => t.entry === c.entry));
  const bad = useMemo(() => invalidTraps(items, traps), [items, traps]);
  const optionalCount = items ? items.filter((it) => !it.required && trapCandidates([{ ...it, required: true }]).length > 0).length : 0;
  const limit = points <= 1 ? 1 : 2;

  /** Câu bẫy có chỉ dẫn chọn đúng đáp án không. Dùng tiêu đề và mô tả của câu trong form đọc được (tiêu đề đã lưu bị cắt 300 ký tự). */
  function instructed(entryId: string, savedTitle: string, ans: string[], kind: "one" | "many"): boolean {
    const c = candidates.find((x) => x.entry === entryId);
    return trapLooksInstructed(`${c?.title ?? savedTitle} ${c?.description ?? ""}`, ans, kind);
  }

  function save() {
    if (!cand || !answers.length) return;
    onChange([...traps, { entry: cand.entry, title: cand.title.slice(0, 300), kind: cand.kind, answers }]);
    setAdding(false);
    setEntry("");
    setAnswers([]);
  }

  return (
    <div className="space-y-3">
      <div className="space-y-1">
        <p className="text-[15px] font-bold">Câu bẫy (tùy chọn)</p>
        <p className="t-foot c2">
          Chọn câu trong form có đáp án đúng ghi rõ ngay trong câu, ví dụ “Ở câu này, hãy chọn <i>Hoàn toàn không đồng ý</i>”. Fillback tự chấm,
          người điền không biết câu nào là câu bẫy.
        </p>
        <p className="t-foot c2">
          Chỉ chọn được câu <b>bắt buộc</b> trong Google Form (có dấu * đỏ). Câu không bắt buộc thì người điền được bỏ trống, mà bỏ trống bị tính là
          sai, nên sẽ loại oan người điền.
        </p>
        <p className="t-foot rounded-2xl bg-peri-soft px-4 py-2.5">
          {limit === 1
            ? "Form Ngắn: sai 1 câu bẫy là lượt bị loại. Lượt bị loại không gửi câu trả lời về form và bạn không mất xu."
            : "Form Vừa/Dài: phải sai từ 2 câu bẫy mới bị loại, nên chọn 2–3 câu. Lượt bị loại không gửi câu trả lời về form và bạn không mất xu."}
        </p>
      </div>

      {traps.map((t, i) => (
        <div key={t.entry} className="flex items-start justify-between gap-3 rounded-2xl bg-muted/60 p-4">
          <div className="min-w-0 space-y-1">
            <p className="t-cap c2">Câu bẫy {i + 1}</p>
            <p className="line-clamp-2 text-[15px] font-semibold">{t.title}</p>
            <p className="t-foot">
              Đáp án đúng: <b>{t.answers.join(t.kind === "many" ? " + " : " hoặc ")}</b>
            </p>
            {bad.some((b) => b.entry === t.entry) && (
              <p className="t-foot rounded-xl bg-warning-soft px-3 py-2">
                Câu này không bắt buộc (hoặc không còn trong form). Bấm Bỏ rồi chọn câu bắt buộc khác, hoặc đặt câu này thành bắt buộc trong Google Form rồi kiểm tra lại link.
              </p>
            )}
            {!bad.some((b) => b.entry === t.entry) && !instructed(t.entry, t.title, t.answers, t.kind) && (
              <p className="t-foot rounded-xl bg-warning-soft px-3 py-2">{OPINION_TRAP_WARNING}</p>
            )}
          </div>
          <button type="button" onClick={() => onChange(traps.filter((x) => x.entry !== t.entry))} className="t-foot flex-none font-semibold text-destructive">
            Bỏ
          </button>
        </div>
      ))}

      {limit === 2 && traps.length === 1 && (
        <p className="t-foot rounded-2xl bg-warning-soft px-4 py-2.5">Hiện có 1 câu bẫy, trong khi Fillback chỉ loại lượt sai từ 2 câu. Vui lòng chọn thêm 1 câu.</p>
      )}

      {!items && traps.length === 0 && <p className="t-foot c2">Kiểm tra link form ở bước 1 để chọn câu bẫy.</p>}
      {items && candidates.length === 0 && (
        <p className="t-foot c2">
          {optionalCount > 0
            ? "Form chưa có câu trắc nghiệm hoặc lưới BẮT BUỘC nào để làm câu bẫy. Đặt một câu trắc nghiệm thành bắt buộc trong Google Form rồi bấm Kiểm tra lại link."
            : "Form chưa có câu trắc nghiệm hoặc lưới nào để làm câu bẫy."}
        </p>
      )}

      {items && free.length > 0 && traps.length < MAX_TRAPS && !adding && (
        <button type="button" onClick={() => setAdding(true)} className="t-sub font-semibold">
          + Thêm câu bẫy
        </button>
      )}

      {adding && (
        <div className="space-y-3 rounded-2xl border border-border bg-card p-4">
          <label className="block space-y-1.5">
            <span className="t-foot font-bold">Câu nào là câu bẫy?</span>
            <select
              value={entry}
              onChange={(e) => {
                setEntry(e.target.value);
                setAnswers([]);
              }}
              className="h-12 w-full rounded-2xl border border-input bg-card px-3 text-[15px]"
            >
              <option value="">Chọn câu hỏi</option>
              {free.map((c) => (
                <option key={c.entry} value={c.entry}>
                  {c.title.slice(0, 90)}
                </option>
              ))}
            </select>
          </label>
          {cand && (
            <div className="space-y-1.5">
              <span className="t-foot font-bold">{cand.kind === "many" ? "Chọn đủ các đáp án đúng" : "Đáp án đúng (chọn 1, hoặc 2 nếu cả hai đều đúng)"}</span>
              <div className="flex flex-wrap gap-2">
                {cand.options.map((o) => {
                  const on = answers.includes(o);
                  return (
                    <button
                      key={o}
                      type="button"
                      aria-pressed={on}
                      onClick={() =>
                        setAnswers(on ? answers.filter((x) => x !== o) : cand.kind === "one" && answers.length >= 2 ? [answers[1], o] : [...answers, o])
                      }
                      className={cn("press min-h-9 rounded-full border px-4 py-1.5 text-sm font-semibold", on ? "border-primary bg-primary text-primary-foreground" : "border-border bg-card")}
                    >
                      {o}
                    </button>
                  );
                })}
              </div>
              {answers.length > 0 && !instructed(cand.entry, cand.title, answers, cand.kind) && (
                <p role="status" className="t-foot rounded-xl bg-warning-soft px-3 py-2">
                  {OPINION_TRAP_WARNING}
                </p>
              )}
            </div>
          )}
          <div className="flex gap-2">
            <button
              type="button"
              disabled={!cand || !answers.length}
              onClick={save}
              className="press h-10 rounded-full bg-primary px-5 text-sm font-semibold text-primary-foreground disabled:opacity-50"
            >
              Lưu câu bẫy
            </button>
            <button type="button" onClick={() => setAdding(false)} className="press h-10 rounded-full border border-border px-5 text-sm font-semibold">
              Hủy
            </button>
          </div>
        </div>
      )}
    </div>
  );
}
