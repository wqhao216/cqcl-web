"use client";

// Batch A5: duyệt 1 form chờ duyệt trên trang Quản trị theo checklist 6 bước (CLAUDE.md).
// Duyệt chỉ bật khi tick đủ 6 ô và thời lượng chốt 3 đến 15 phút. Trả về và Từ chối bắt buộc ghi lý do.
// Database kiểm tra lại toàn bộ (fn_admin_review_survey), giao diện chỉ để báo sớm.
import { useRouter } from "next/navigation";
import { useState } from "react";
import { createClient } from "@/lib/supabase/client";
import { REJECT_REASON, criteriaText, formatDate, lengthTier, pointsFor, rpc, type Criteria, type RpcError } from "@/lib/cqcl";
// Batch PO1: checklist 6 bước tách ra file dùng chung với phần tự kiểm tra của người đăng, chữ giữ nguyên
import { reviewSteps } from "@/lib/review-checklist";
import { trapLooksInstructed } from "@/lib/form-schema";
// Batch FD1: nhãn trùng link ở đầu thẻ (dữ liệu từ fn_admin_list_surveys, trang /admin truyền vào)
import { DuplicateBadge } from "@/components/account/duplicate-badge";
// Batch FM1: gợi ý cách điền của Fillback so với cách người đăng chọn
import { FillAdviceCheck } from "@/components/account/fill-advice-check";
import type { AdminDuplicate } from "@/lib/admin-surveys";
import { cn } from "@/lib/utils";

export type QueueSurvey = {
  id: string;
  title: string | null;
  objective: string | null;
  form_url: string | null;
  fill_mode: "link" | "relay";
  robot_connected: boolean;
  declared_minutes: number | null;
  turns_needed: number | null;
  target_criteria: Criteria | null;
  screening_questions: { id: string; text: string; pass_answer: boolean }[];
  has_attention_check: boolean;
  allowed_reject_reasons: string[];
  traps: { entry: string; title?: string; kind: string; answers: string[] }[];
  deadline: string | null;
  submitted_at: string | null;
  is_test: boolean;
  is_seed: boolean;
  waited_minutes: number;
  poster_email: string;
  poster_available: number;
  is_self: boolean;
};

export function waitedText(minutes: number): string {
  const d = Math.floor(minutes / 1440);
  const h = Math.floor((minutes % 1440) / 60);
  const m = minutes % 60;
  if (d) return `${d} ngày ${h} giờ`;
  if (h) return `${h} giờ ${m} phút`;
  return `${m} phút`;
}

export function AdminReviewCard({ s, duplicates = [] }: { s: QueueSurvey; duplicates?: AdminDuplicate[] }) {
  const router = useRouter();
  const [checks, setChecks] = useState<boolean[]>(() => Array(6).fill(false));
  const [minutes, setMinutes] = useState<string>(String(s.declared_minutes ?? ""));
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [done, setDone] = useState<string | null>(null);

  const t = Number(minutes);
  const tValid = Number.isInteger(t) && t >= 3 && t <= 15;
  const pts = tValid ? pointsFor(t) : 0;
  const hold = pts * (s.turns_needed ?? 0);
  const allChecked = checks.every(Boolean);
  const reasonOk = reason.trim().length >= 5;
  const stepLabels = reviewSteps(s.fill_mode);

  async function decide(decision: "approve" | "return" | "reject") {
    if (decision === "reject" && !window.confirm("Từ chối hẳn form này? Người đăng sẽ phải tạo form mới.")) return;
    setBusy(true);
    setError(null);
    try {
      const r = await rpc<{ result: string; shortfall?: number }>(createClient(), "fn_admin_review_survey", {
        p_survey_id: s.id,
        p_decision: decision,
        p_approved_minutes: decision === "approve" ? t : null,
        p_reason: reason.trim() || null,
        p_checklist: checks,
      });
      setDone(
        r.result === "open"
          ? "Đã duyệt, form đang mở."
          : r.result === "returned" && decision === "approve"
            ? `Người đăng thiếu ${r.shortfall ?? ""} xu nên form được trả về.`
            : r.result === "returned"
              ? "Đã trả về cho người đăng."
              : "Đã từ chối form.",
      );
      router.refresh();
    } catch (e) {
      // Batch ED1: form không còn chờ duyệt (fn_review_survey khóa dòng, báo FB002 "bài đang ở trạng thái <status>").
      // Ở Nháp: người đăng vừa rút form (fn_withdraw_survey). Trạng thái khác: quản trị khác vừa xử lý.
      if ((e as RpcError).code === "FB002") {
        setError(
          /trạng thái draft$/.test((e as Error).message)
            ? "Người đăng vừa rút form về Nháp để sửa. Form sẽ quay lại hàng chờ khi họ gửi lại."
            : "Form không còn chờ duyệt, có thể người khác vừa xử lý.",
        );
        // Tải lại danh sách sau 4 giây (thẻ này biến mất khi tải lại, nên chờ cho người duyệt kịp đọc)
        setTimeout(() => router.refresh(), 4000);
      } else {
        setError((e as Error).message);
      }
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="card-soft grid gap-6 p-6 lg:grid-cols-[1.1fr_1fr]">
      <div className="min-w-0 space-y-3">
        {duplicates.length > 0 && (
          <div className="space-y-1">
            <DuplicateBadge id={`review-${s.id}`} items={duplicates} />
            <p className="t-foot c2">Duyệt form trùng link với form đang chờ duyệt, đang mở hoặc tạm dừng sẽ bị chặn. Trả về và ghi lý do trùng link.</p>
          </div>
        )}
        <div className="space-y-1">
          <p className="flex flex-wrap items-center gap-2 text-[17px] font-bold leading-snug">
            {s.title || "Form không có tiêu đề"}
            {(s.is_test || s.is_seed) && (
              <span className="t-cap rounded-full bg-muted px-2 py-0.5">{s.is_test ? "Form test" : "Form seed"}</span>
            )}
          </p>
          <p className="t-foot c2">
            {s.poster_email} · gửi {formatDate(s.submitted_at)} · đã chờ {waitedText(s.waited_minutes)}
          </p>
        </div>
        {s.objective && <p className="t-sub">{s.objective}</p>}
        {s.form_url && (
          <a
            href={s.form_url}
            target="_blank"
            rel="noopener noreferrer"
            className="press inline-flex h-10 items-center rounded-full bg-primary px-4 text-sm font-semibold text-primary-foreground"
          >
            Mở form để chạy thử
          </a>
        )}
        <dl className="t-sub grid grid-cols-[150px_1fr] gap-x-3 gap-y-1.5">
          <dt className="c2">Chế độ</dt>
          <dd>
            {s.fill_mode === "relay" ? "Điền ngay trên Fillback" : "Điền trên form gốc, dùng Mã Fillback"}
            {s.fill_mode === "link" && s.robot_connected ? " · robot đã kết nối" : ""}
          </dd>
          <dt className="c2">Người đăng khai</dt>
          <dd>
            {s.declared_minutes ?? "?"} phút ({lengthTier(s.declared_minutes).name})
          </dd>
          <dt className="c2">Số lượt</dt>
          <dd>{s.turns_needed ?? "?"}</dd>
          <dt className="c2">Tiêu chí</dt>
          <dd>{criteriaText(s.target_criteria)}</dd>
          <dt className="c2">Câu sàng lọc</dt>
          <dd>
            {s.screening_questions.length
              ? s.screening_questions.map((q) => (
                  <span key={q.id} className="block">
                    {q.text} <span className="c2">(đạt khi trả lời {q.pass_answer ? "Có" : "Không"})</span>
                  </span>
                ))
              : "Không có"}
          </dd>
          <dt className="c2">Câu bẫy, kiểm tra chú ý</dt>
          <dd>
            {s.traps.length
              ? s.traps.map((q) => (
                  <span key={q.entry} className="block">
                    {q.title || `Câu ${q.entry}`} <span className="c2">→ {q.answers.join(" / ")}</span>
                    {/* Batch TRAP2: không thấy chỉ dẫn chọn đúng đáp án trong tiêu đề (phỏng đoán theo từ khóa, chỉ để người duyệt xem kỹ) */}
                    {!trapLooksInstructed(q.title ?? "", q.answers, q.kind === "many" ? "many" : "one") && (
                      <span className="t-cap ml-1.5 inline-block rounded-full bg-warning-soft px-2 py-0.5">
                        Có thể là câu ý kiến: tiêu đề không chỉ dẫn chọn đáp án này
                      </span>
                    )}
                  </span>
                ))
              : s.has_attention_check
                ? "Có câu kiểm tra chú ý (người đăng tự chấm)"
                : "Không có"}
          </dd>
          <dt className="c2">Lý do từ chối được dùng</dt>
          <dd>{s.allowed_reject_reasons.map((r) => REJECT_REASON[r] ?? r).join("; ")}</dd>
          <dt className="c2">Hạn chót</dt>
          <dd>{formatDate(s.deadline)}</dd>
          <dt className="c2">Ví người đăng</dt>
          <dd>{s.poster_available} xu dùng được</dd>
        </dl>
        {s.form_url && <FillAdviceCheck formUrl={s.form_url} chosen={s.fill_mode} />}
      </div>

      <div className="space-y-4">
        {done ? (
          <p className="t-sub rounded-2xl bg-success-soft px-4 py-3">{done}</p>
        ) : s.is_self ? (
          <p className="t-sub rounded-2xl bg-muted px-4 py-3">Đây là form của bạn, nhờ thành viên khác trong nhóm duyệt.</p>
        ) : (
          <>
            <fieldset className="space-y-2">
              <legend className="t-hl mb-1">Checklist duyệt</legend>
              {stepLabels.map((label, i) => (
                <label key={i} className="flex cursor-pointer items-start gap-3 rounded-2xl px-2 py-1.5 hover:bg-muted/60">
                  <input
                    type="checkbox"
                    checked={checks[i]}
                    onChange={(e) => setChecks((c) => c.map((v, j) => (j === i ? e.target.checked : v)))}
                    className="mt-1 h-4 w-4 flex-none accent-primary"
                  />
                  <span className="t-sub">
                    <b>({i + 1})</b> {label}
                  </span>
                </label>
              ))}
            </fieldset>

            <label className="block space-y-1.5">
              <span className="t-hl block">Thời lượng chốt sau khi chạy thử (phút)</span>
              <span className="flex flex-wrap items-center gap-3">
                <input
                  type="number"
                  min={3}
                  max={15}
                  value={minutes}
                  onChange={(e) => setMinutes(e.target.value)}
                  className="h-10 w-24 rounded-full border border-input bg-card px-4 text-[15px] outline-none focus-visible:ring-2 focus-visible:ring-ring"
                />
                <span className={cn("t-sub", !tValid && "text-destructive")}>
                  {tValid
                    ? `${lengthTier(t).name} · ${pts} xu mỗi lượt · giữ trước ${hold} xu`
                    : "Chỉ nhận từ 3 đến 15 phút. Dưới 3 hoặc trên 15 phút thì trả về."}
                </span>
              </span>
              {tValid && hold > s.poster_available && (
                <span className="t-cap block text-destructive">
                  Người đăng chỉ có {s.poster_available} xu: duyệt thì form tự trả về với lý do thiếu xu.
                </span>
              )}
            </label>

            <label className="block space-y-1.5">
              <span className="t-hl block">Lý do hoặc ghi chú</span>
              <textarea
                value={reason}
                onChange={(e) => setReason(e.target.value)}
                maxLength={500}
                rows={3}
                placeholder="Bắt buộc khi trả về hoặc từ chối. Người đăng sẽ đọc lý do này."
                className="w-full rounded-2xl border border-input bg-card px-4 py-3 text-[15px] outline-none focus-visible:ring-2 focus-visible:ring-ring"
              />
            </label>

            {error && (
              <p role="alert" className="t-sub rounded-2xl bg-destructive/10 px-4 py-3 text-destructive">
                {error}
              </p>
            )}
            <div className="flex flex-wrap items-center gap-2">
              <button
                type="button"
                disabled={busy || !allChecked || !tValid}
                onClick={() => decide("approve")}
                className="press h-10 rounded-full bg-primary px-5 text-sm font-semibold text-primary-foreground disabled:opacity-50"
              >
                Duyệt
              </button>
              <button
                type="button"
                disabled={busy || !reasonOk}
                onClick={() => decide("return")}
                className="press h-10 rounded-full border border-border bg-card px-5 text-sm font-semibold disabled:opacity-50"
              >
                Trả về
              </button>
              <button
                type="button"
                disabled={busy || !reasonOk}
                onClick={() => decide("reject")}
                className="press h-10 rounded-full px-5 text-sm font-semibold text-destructive disabled:opacity-50"
              >
                Từ chối
              </button>
              {!allChecked && <span className="t-cap c2">Tick đủ 6 ô mới duyệt được.</span>}
            </div>
          </>
        )}
      </div>
    </div>
  );
}
