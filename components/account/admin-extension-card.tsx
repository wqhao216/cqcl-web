"use client";

// Batch GH2: duyệt 1 yêu cầu gia hạn kèm sửa nội dung (fn_admin_queue_extensions → fn_admin_review_extension).
// Dựa trên thẻ duyệt form (admin-review-card.tsx): cùng checklist 6 bước, ô thời lượng chốt, lý do, 3 nút.
// Khác: mỗi trường người đăng sửa hiện "trước → sau" trên nền vàng; kèm số lượt thêm, hạn chót mới, ví người đăng.
// Thời lượng chốt điền sẵn: thời lượng mới nếu người đăng sửa, không thì thời lượng đã chốt lần trước.
// Database kiểm tra lại toàn bộ (form còn Đã đóng, luật 1 form, lượt chờ, ví đủ xu), giao diện chỉ để báo sớm.
import { useRouter } from "next/navigation";
import { useState } from "react";
import { waitedText } from "@/components/account/admin-review-card";
import {
  EXTENSION_FIELD_LABEL,
  extensionValueText,
  formatDate,
  lengthTier,
  pointsFor,
  rpc,
  type Criteria,
  type ExtensionChanges,
  type RpcError,
} from "@/lib/cqcl";
import { FILL_MODE_LABEL } from "@/lib/fill-mode";
import { reviewSteps } from "@/lib/review-checklist";
import { createClient } from "@/lib/supabase/client";
import { cn } from "@/lib/utils";

export type QueueExtension = {
  id: string;
  survey_id: string;
  created_at: string;
  add_turns: number;
  new_deadline: string;
  new_turns_needed: number | null;
  changes: ExtensionChanges;
  before: ExtensionChanges;
  objective_changed: boolean;
  new_objective: string | null;
  waited_minutes: number;
  title: string | null;
  objective: string | null;
  form_url: string | null;
  fill_mode: "link" | "relay";
  robot_connected: boolean;
  current_declared_minutes: number | null;
  approved_minutes: number | null;
  points_per_turn: number | null;
  turns_needed: number | null;
  target_criteria: Criteria | null;
  has_attention_check: boolean;
  traps: unknown[];
  deadline: string | null;
  closed_at: string | null;
  is_test: boolean;
  is_seed: boolean;
  accepted: number;
  undecided_turns: number;
  poster_email: string;
  poster_available: number;
  is_self: boolean;
};

export function AdminExtensionCard({ e }: { e: QueueExtension }) {
  const router = useRouter();
  const [checks, setChecks] = useState<boolean[]>(() => Array(6).fill(false));
  const [minutes, setMinutes] = useState<string>(String(e.changes.declared_minutes ?? e.approved_minutes ?? e.current_declared_minutes ?? ""));
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [done, setDone] = useState<string | null>(null);

  const t = Number(minutes);
  const tValid = Number.isInteger(t) && t >= 3 && t <= 15;
  const pts = tValid ? pointsFor(t) : 0;
  const hold = pts * e.add_turns;
  const allChecked = checks.every(Boolean);
  const reasonOk = reason.trim().length >= 5;
  const stepLabels = reviewSteps(e.fill_mode);
  const keys = (Object.keys(EXTENSION_FIELD_LABEL) as (keyof ExtensionChanges)[]).filter((k) => k in (e.changes ?? {}));
  // Mục tiêu mới lúc duyệt = lượt đã duyệt + lượt đang giữ suất + lượt thêm (database tính lại lúc duyệt)
  const target = e.new_turns_needed;

  async function decide(decision: "approve" | "return" | "reject") {
    if (decision === "reject" && !window.confirm("Từ chối yêu cầu gia hạn này? Form cũ giữ nguyên trạng thái Đã đóng.")) return;
    setBusy(true);
    setError(null);
    try {
      const r = await rpc<{ result: string; reason?: string; shortfall?: number }>(createClient(), "fn_admin_review_extension", {
        p_extension_id: e.id,
        p_decision: decision,
        p_approved_minutes: decision === "approve" ? t : null,
        p_reason: reason.trim() || null,
        p_checklist: checks,
      });
      setDone(
        r.reason === "insufficient_points"
          ? `Người đăng thiếu ${r.shortfall ?? ""} xu nên yêu cầu được trả về.`
          : r.result === "open" || r.result === "paused"
            ? `Đã duyệt, form ${r.result === "open" ? "đang mở" : "đã mở lại nhưng đang tạm dừng"}.`
            : r.result === "returned"
              ? "Đã trả về cho người đăng."
              : "Đã từ chối yêu cầu.",
      );
      router.refresh();
    } catch (err) {
      if ((err as RpcError).code === "FB002" && /Yêu cầu gia hạn đang ở trạng thái/.test((err as Error).message)) {
        // Người đăng vừa rút yêu cầu hoặc quản trị khác vừa xử lý
        setError(
          /cancelled$/.test((err as Error).message)
            ? "Người đăng vừa rút yêu cầu này."
            : "Yêu cầu không còn chờ duyệt, có thể người khác vừa xử lý.",
        );
        setTimeout(() => router.refresh(), 4000);
      } else {
        setError((err as Error).message);
      }
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="card-soft grid gap-6 p-6 lg:grid-cols-[1.1fr_1fr]">
      <div className="min-w-0 space-y-3">
        <div className="space-y-1">
          <p className="flex flex-wrap items-center gap-2 text-[17px] font-bold leading-snug">
            {e.title || "Form không có tiêu đề"}
            <span className="t-cap rounded-full bg-peri-soft px-2 py-0.5">Gia hạn kèm sửa</span>
            {(e.is_test || e.is_seed) && (
              <span className="t-cap rounded-full bg-muted px-2 py-0.5">{e.is_test ? "Form test" : "Form seed"}</span>
            )}
          </p>
          <p className="t-foot c2">
            {e.poster_email} · gửi {formatDate(e.created_at)} · đã chờ {waitedText(e.waited_minutes)}
          </p>
        </div>
        {e.form_url && (
          <a
            href={e.form_url}
            target="_blank"
            rel="noopener noreferrer"
            className="press inline-flex h-10 items-center rounded-full bg-primary px-4 text-sm font-semibold text-primary-foreground"
          >
            Mở form để chạy thử
          </a>
        )}

        <div className="space-y-2">
          <p className="t-hl">Người đăng sửa</p>
          {keys.map((k) => (
            <div key={k} className="t-sub space-y-1 rounded-2xl bg-warning-soft px-4 py-3">
              <p className="font-semibold">{EXTENSION_FIELD_LABEL[k]}</p>
              <p>
                <span className="c2 line-through decoration-1">{extensionValueText(k, e.before?.[k])}</span>
                <span aria-hidden> → </span>
                <span className="sr-only"> đổi thành </span>
                <b>{extensionValueText(k, e.changes[k])}</b>
              </p>
            </div>
          ))}
          {e.objective_changed && (
            <div className="t-sub space-y-1 rounded-2xl bg-muted/60 px-4 py-3">
              <p className="font-semibold">Mô tả (không cần duyệt)</p>
              <p>{e.new_objective || "Bỏ mô tả"}</p>
            </div>
          )}
        </div>

        <dl className="t-sub grid grid-cols-[150px_1fr] gap-x-3 gap-y-1.5">
          <dt className="c2">Chế độ</dt>
          <dd>
            {FILL_MODE_LABEL[e.fill_mode]}
            {e.fill_mode === "link" && e.robot_connected ? " · robot đã kết nối" : ""}
            <span className="c2"> · không đổi</span>
          </dd>
          <dt className="c2">Thời lượng đã chốt</dt>
          <dd>
            {e.approved_minutes ?? "?"} phút ({e.points_per_turn ?? "?"} xu mỗi lượt)
          </dd>
          <dt className="c2">Thêm lượt</dt>
          <dd>
            {e.add_turns} lượt{target ? ` · mục tiêu mới khoảng ${target} lượt` : ""} ({e.accepted} đã duyệt)
          </dd>
          <dt className="c2">Hạn chót mới</dt>
          <dd>
            {formatDate(e.new_deadline)} <span className="c2">(hạn cũ {formatDate(e.deadline)})</span>
          </dd>
          <dt className="c2">Đóng lúc</dt>
          <dd>{formatDate(e.closed_at)}</dd>
          <dt className="c2">Lượt chưa quyết</dt>
          <dd className={cn(e.undecided_turns > 0 && "text-destructive")}>{e.undecided_turns}</dd>
          <dt className="c2">Ví người đăng</dt>
          <dd>{e.poster_available} xu dùng được</dd>
        </dl>
      </div>

      <div className="space-y-4">
        {done ? (
          <p className="t-sub rounded-2xl bg-success-soft px-4 py-3">{done}</p>
        ) : e.is_self ? (
          <p className="t-sub rounded-2xl bg-muted px-4 py-3">Đây là yêu cầu của bạn, nhờ thành viên khác trong nhóm duyệt.</p>
        ) : (
          <>
            <fieldset className="space-y-2">
              <legend className="t-hl mb-1">Checklist duyệt</legend>
              {stepLabels.map((label, i) => (
                <label key={i} className="flex cursor-pointer items-start gap-3 rounded-2xl px-2 py-1.5 hover:bg-muted/60">
                  <input
                    type="checkbox"
                    checked={checks[i]}
                    onChange={(ev) => setChecks((c) => c.map((v, j) => (j === i ? ev.target.checked : v)))}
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
                  onChange={(ev) => setMinutes(ev.target.value)}
                  className="h-10 w-24 rounded-full border border-input bg-card px-4 text-[15px] outline-none focus-visible:ring-2 focus-visible:ring-ring"
                />
                <span className={cn("t-sub", !tValid && "text-destructive")}>
                  {tValid
                    ? `${lengthTier(t).name} · ${pts} xu mỗi lượt · giữ trước ${hold} xu cho ${e.add_turns} lượt thêm`
                    : "Chỉ nhận từ 3 đến 15 phút. Dưới 3 hoặc trên 15 phút thì trả về."}
                </span>
              </span>
              {tValid && hold > e.poster_available && (
                <span className="t-cap block text-destructive">
                  Người đăng chỉ có {e.poster_available} xu: duyệt thì yêu cầu tự trả về với lý do thiếu xu.
                </span>
              )}
            </label>

            <label className="block space-y-1.5">
              <span className="t-hl block">Lý do hoặc ghi chú</span>
              <textarea
                value={reason}
                onChange={(ev) => setReason(ev.target.value)}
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
