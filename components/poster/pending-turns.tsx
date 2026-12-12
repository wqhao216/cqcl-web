"use client";

// Lượt đang chờ người đăng xem: duyệt hoặc từ chối (chỉ với lý do đã khai báo khi đăng form).
// Mốc tự duyệt (auto_accept_hours, 24 giờ): chỉ lượt đã khớp mã, không cờ, đủ điều kiện mới được tự duyệt. Lượt có cờ
// không tự duyệt; quá mốc vận hành (ops_hours, 48 giờ) chưa có quyết định thì nhóm vận hành Fillback quyết định
// (CLAUDE.md, Lượt và đối soát). Số giờ hiển thị lấy từ lib/moc-doi-soat.ts.
// Batch MG1: due_at của fn_survey_pending_turns là mốc tự duyệt. Lượt có cờ không tự duyệt nên hạn hiện cho người đăng
// là lúc gửi + mốc vận hành (fn_run_deadlines khối d cũng tính từ submitted_at).
import { useRouter } from "next/navigation";
import { useCallback, useEffect, useState } from "react";
import { Formi } from "@/components/brand/formi";
import { createClient } from "@/lib/supabase/client";
import { FLAG_LABEL, REJECT_REASON, SKIP_REASON, formatDate, rpc } from "@/lib/cqcl";
import { MOC_TU_DUYET_GIO, MOC_VAN_HANH_GIO } from "@/lib/moc-doi-soat";
import { cn } from "@/lib/utils";

type Pending = { turn_id: string; code: string; points: number; submitted_at: string; elapsed_seconds: number | null; flags: string[]; due_at: string };
type Decision = { accepted?: string[]; rejected?: string[]; skipped: { turn_id: string; reason: string }[] };

const opsDueAt = (submittedAt: string) => new Date(new Date(submittedAt).getTime() + MOC_VAN_HANH_GIO * 3_600_000).toISOString();

export function PendingTurns({ surveyId, allowedReasons }: { surveyId: string; allowedReasons: string[] }) {
  const router = useRouter();
  const [list, setList] = useState<Pending[] | null>(null);
  const [selected, setSelected] = useState<string[]>([]);
  const [rejecting, setRejecting] = useState(false);
  const [reason, setReason] = useState(allowedReasons.find((r) => r !== "code_not_found") ?? allowedReasons[0] ?? "");
  const [note, setNote] = useState("");
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ kind: "ok" | "error"; text: string } | null>(null);

  const load = useCallback(async () => {
    try {
      setList(await rpc<Pending[]>(createClient(), "fn_survey_pending_turns", { p_survey_id: surveyId }));
    } catch (e) {
      setMsg({ kind: "error", text: (e as Error).message });
      setList([]);
    }
  }, [surveyId]);

  useEffect(() => {
    void load();
  }, [load]);

  async function decide(kind: "accept" | "reject") {
    if (!selected.length) return;
    setBusy(true);
    setMsg(null);
    try {
      const client = createClient();
      const r =
        kind === "accept"
          ? await rpc<Decision>(client, "fn_accept_turns", { p_turn_ids: selected })
          : await rpc<Decision>(client, "fn_reject_turns", { p_turn_ids: selected, p_reason: reason, p_note: note || null });
      const done = (kind === "accept" ? r.accepted : r.rejected)?.length ?? 0;
      const skipped = r.skipped.map((x) => SKIP_REASON[x.reason] ?? x.reason);
      setMsg({
        kind: "ok",
        text: `${kind === "accept" ? "Đã duyệt" : "Đã từ chối"} ${done} lượt.${skipped.length ? ` Bỏ qua ${skipped.length}: ${[...new Set(skipped)].join(", ")}.` : ""}`,
      });
      setSelected([]);
      setRejecting(false);
      setNote("");
      await load();
      router.refresh();
    } catch (e) {
      setMsg({ kind: "error", text: (e as Error).message });
    } finally {
      setBusy(false);
    }
  }

  if (list === null) return <div className="h-28 animate-pulse rounded-3xl bg-muted" aria-busy="true" />;

  const all = list.map((t) => t.turn_id);
  const toggle = (id: string) => setSelected((s) => (s.includes(id) ? s.filter((x) => x !== id) : [...s, id]));

  return (
    <div data-tour="ds-cho-xem" className="card-soft space-y-4 p-5">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          <p className="t-hl">Lượt chờ bạn xem ({list.length})</p>
          <p className="t-foot c2">Mở Sheet câu trả lời để xem nội dung. Sau {MOC_TU_DUYET_GIO} giờ, lượt đã khớp mã và không có cờ được tự duyệt. Lượt có cờ không tự duyệt: hãy xem trong {MOC_VAN_HANH_GIO} giờ, quá {MOC_VAN_HANH_GIO} giờ nhóm Fillback sẽ quyết định.</p>
        </div>
        {list.length > 0 && (
          <button type="button" onClick={() => setSelected(selected.length === all.length ? [] : all)} className="t-foot font-semibold underline underline-offset-4">
            {selected.length === all.length ? "Bỏ chọn" : "Chọn tất cả"}
          </button>
        )}
      </div>

      {list.length === 0 ? (
        <div className="flex items-center gap-3">
          <Formi state="happy" size={56} className="flex-none" />
          <p className="t-sub c2">Không có lượt nào cần xem.</p>
        </div>
      ) : (
        <ul className="divide-y divide-border">
          {list.map((t) => (
            <li key={t.turn_id}>
              <label className="flex cursor-pointer flex-wrap items-center gap-3 py-2.5">
                <input type="checkbox" className="h-5 w-5 accent-[hsl(var(--primary))]" checked={selected.includes(t.turn_id)} onChange={() => toggle(t.turn_id)} />
                <span className="font-mono text-[15px] font-bold tracking-wider">{t.code}</span>
                <span className="t-foot c2">gửi {formatDate(t.submitted_at)}</span>
                {t.elapsed_seconds !== null && <span className="t-foot c2">· {Math.max(1, Math.round(t.elapsed_seconds / 60))} phút</span>}
                {t.flags.map((f) => (
                  <span key={f} className="t-cap rounded-full bg-warning-soft px-2 py-0.5 font-semibold">
                    {FLAG_LABEL[f] ?? f}
                  </span>
                ))}
                {/* Batch UX3: lượt có cờ không bao giờ tự duyệt ở mốc tự duyệt (fn_auto_accept_due).
                    Batch MG1: hạn của lượt có cờ là mốc vận hành, không phải due_at (mốc tự duyệt). */}
                <span className="t-cap c2 ml-auto">
                  {t.flags.length > 0 ? `có cờ, cần bạn xem trước ${formatDate(opsDueAt(t.submitted_at))}` : `tự duyệt từ ${formatDate(t.due_at)} nếu đủ điều kiện`}
                </span>
              </label>
            </li>
          ))}
        </ul>
      )}

      {list.length > 0 && (
        <div className="space-y-3">
          <div className="flex flex-wrap gap-2">
            <button
              type="button"
              disabled={busy || !selected.length}
              onClick={() => decide("accept")}
              className="press h-11 rounded-full bg-primary px-5 text-[15px] font-semibold text-primary-foreground disabled:opacity-50"
            >
              Duyệt ({selected.length})
            </button>
            <button
              type="button"
              disabled={busy || !selected.length}
              onClick={() => setRejecting((v) => !v)}
              className={cn("press h-11 rounded-full border px-5 text-[15px] font-semibold disabled:opacity-50", rejecting ? "border-destructive text-destructive" : "border-border bg-card")}
            >
              Từ chối ({selected.length})
            </button>
          </div>
          {rejecting && (
            <div className="space-y-3 rounded-2xl bg-muted/60 p-4">
              <p className="t-foot font-bold">Lý do (chỉ các lý do bạn đã khai báo khi đăng form)</p>
              <div className="space-y-2">
                {allowedReasons.map((r) => (
                  <label key={r} className="t-sub flex items-start gap-3">
                    <input type="radio" name="reject-reason" className="mt-0.5 h-5 w-5 accent-[hsl(var(--primary))]" checked={reason === r} onChange={() => setReason(r)} />
                    {REJECT_REASON[r] ?? r}
                  </label>
                ))}
              </div>
              <input
                value={note}
                onChange={(e) => setNote(e.target.value)}
                maxLength={300}
                placeholder="Ghi chú cho người điền (không bắt buộc), ví dụ: sai câu 7"
                className="h-11 w-full rounded-2xl border border-input bg-card px-4 text-[15px]"
              />
              <button
                type="button"
                disabled={busy || !reason}
                onClick={() => decide("reject")}
                className="press h-11 rounded-full bg-destructive px-5 text-[15px] font-semibold text-destructive-foreground disabled:opacity-50"
              >
                Xác nhận từ chối {selected.length} lượt
              </button>
            </div>
          )}
        </div>
      )}

      {msg && (
        <p role={msg.kind === "error" ? "alert" : "status"} className={cn("t-sub rounded-2xl px-4 py-3", msg.kind === "ok" ? "bg-success-soft" : "bg-destructive/10 text-destructive")}>
          {msg.text}
        </p>
      )}
    </div>
  );
}
