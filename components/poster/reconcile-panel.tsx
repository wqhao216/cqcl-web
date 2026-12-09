"use client";

// M5-05: trang Đối soát. Dán cột Mã Fillback -> fn_reconcile -> chấp nhận bằng fn_accept_turns.
import { useRouter } from "next/navigation";
import { useState } from "react";
import { createClient } from "@/lib/supabase/client";
import { FLAG_LABEL, SKIP_REASON, TURN_STATUS, formatDate, rpc } from "@/lib/cqcl";

type Turn = { turn_id: string; code: string; points?: number; submitted_at?: string; flags?: string[]; status?: string };
type ReconcileResult = {
  matched: Turn[];
  matched_flagged: Turn[];
  late_recorded: Turn[];
  late_unrecorded: { code: string }[];
  not_found: Turn[];
  duplicates: { code: string; rows: number }[];
  already_decided: Turn[];
  ignored: number;
};
type AcceptResult = { accepted: string[]; skipped: { turn_id: string; reason: string }[] };

function parseCodes(text: string): string[] {
  return text.split(/[\n,;\t]+/).map((c) => c.trim()).filter(Boolean);
}

export function ReconcilePanel({ surveyId }: { surveyId: string }) {
  const router = useRouter();
  const [text, setText] = useState("");
  const [result, setResult] = useState<ReconcileResult | null>(null);
  const [selected, setSelected] = useState<string[]>([]);
  const [accepted, setAccepted] = useState<AcceptResult | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function reconcile(keepAccepted = false) {
    setBusy(true);
    setError(null);
    if (!keepAccepted) setAccepted(null);
    try {
      const r = await rpc<ReconcileResult>(createClient(), "fn_reconcile", {
        p_survey_id: surveyId,
        p_codes: parseCodes(text),
      });
      setResult(r);
      setSelected([...r.matched, ...r.late_recorded].map((t) => t.turn_id));
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  async function accept(ids: string[]) {
    if (!ids.length) return;
    setBusy(true);
    setError(null);
    try {
      const r = await rpc<AcceptResult>(createClient(), "fn_accept_turns", { p_turn_ids: ids });
      setAccepted(r);
    } catch (e) {
      setError((e as Error).message);
      setBusy(false);
      return;
    }
    setBusy(false);
    await reconcile(true);
    router.refresh();
  }

  const toggle = (id: string) => setSelected((s) => (s.includes(id) ? s.filter((x) => x !== id) : [...s, id]));
  const autoIds = result ? [...result.matched, ...result.late_recorded].map((t) => t.turn_id) : [];

  return (
    <div className="space-y-5">
      {/* Batch UX4: neo của tour doi-soat (ô dán và nút Đối soát) */}
      <div data-tour="ds-dan-ma" className="c2 space-y-3 p-5">
        <p className="t-hl">Dán cột Mã Fillback từ Sheet hoặc file kết quả</p>
        <p className="t-foot text-muted-foreground">
          Bấm vào tiêu đề cột Mã Fillback để chọn cả cột, Cmd+C rồi dán vào đây. Chữ thường và khoảng trắng vẫn khớp.
        </p>
        <textarea
          className="w-full rounded-lg border border-border bg-background px-3 py-2 font-mono text-sm"
          rows={8}
          value={text}
          onChange={(e) => setText(e.target.value)}
          placeholder={"K7M2QX\nP2Q3R4\n..."}
        />
        <button
          type="button"
          disabled={busy}
          onClick={() => reconcile()}
          className="press rounded-lg bg-primary px-4 py-2 text-sm text-primary-foreground"
        >
          {busy ? "Đang xử lý..." : "Đối soát"}
        </button>
        {error && <p className="t-sub rounded-lg bg-red-50 px-3 py-2 text-red-700">{error}</p>}
      </div>

      {accepted && (
        <div className="c2 space-y-1 p-5">
          <p className="t-hl">Đã chấp nhận {accepted.accepted.length} lượt</p>
          {accepted.skipped.map((s) => (
            <p key={s.turn_id} className="t-foot text-muted-foreground">
              Bỏ qua 1 lượt: {SKIP_REASON[s.reason] ?? s.reason}
            </p>
          ))}
        </div>
      )}

      {result && (
        <div className="space-y-4">
          <div className="c2 flex flex-wrap items-center justify-between gap-3 p-5">
            <p className="t-sub">
              Khớp <b>{result.matched.length}</b> · Có cờ <b>{result.matched_flagged.length}</b> · Ghi nhận bổ sung{" "}
              <b>{result.late_recorded.length}</b> · Chưa thấy mã <b>{result.not_found.length}</b>
            </p>
            <div className="flex flex-wrap gap-2">
              <button
                type="button"
                disabled={busy || !autoIds.length}
                onClick={() => accept(autoIds)}
                className="press rounded-lg bg-primary px-4 py-2 text-sm text-primary-foreground disabled:opacity-50"
              >
                Chấp nhận tất cả mã khớp ({autoIds.length})
              </button>
              <button
                type="button"
                disabled={busy || !selected.length}
                onClick={() => accept(selected)}
                className="press rounded-lg border border-border px-4 py-2 text-sm disabled:opacity-50"
              >
                Chấp nhận các lượt đã chọn ({selected.length})
              </button>
            </div>
          </div>

          <Group title="Khớp" hint="Mã có trong Sheet và người điền đã báo gửi." turns={result.matched} selected={selected} onToggle={toggle} />
          <Group
            title="Khớp nhưng có cờ"
            hint="Xem kỹ câu trả lời trong Sheet trước khi chấp nhận. Không nằm trong nút chấp nhận tất cả."
            turns={result.matched_flagged}
            selected={selected}
            onToggle={toggle}
          />
          <Group
            title="Ghi nhận bổ sung"
            hint="Người điền quên bấm Tôi đã gửi form, mã có trong Sheet nên được ghi nhận lúc bạn dán."
            turns={result.late_recorded}
            selected={selected}
            onToggle={toggle}
          />
          <Group
            title="Chưa thấy mã trong Sheet"
            hint="Người điền báo đã gửi nhưng mã chưa có trong cột bạn dán. Kiểm tra lại Sheet."
            turns={result.not_found}
          />
          {result.already_decided.length > 0 && (
            <SimpleList
              title="Đã xử lý trước đó"
              items={result.already_decided.map((t) => `${t.code} · ${TURN_STATUS[t.status ?? ""] ?? t.status}`)}
            />
          )}
          {result.late_unrecorded.length > 0 && (
            <SimpleList title="Chưa thể ghi nhận (bài hết quỹ)" items={result.late_unrecorded.map((t) => t.code)} />
          )}
          {result.duplicates.length > 0 && (
            <SimpleList
              title="Mã lặp nhiều dòng: xóa dòng thừa trong Sheet"
              items={result.duplicates.map((d) => `${d.code} · ${d.rows} dòng`)}
            />
          )}
          {result.ignored > 0 && (
            <p className="t-foot text-muted-foreground">Bỏ qua {result.ignored} ô trống hoặc mã không thuộc bài này.</p>
          )}
        </div>
      )}
    </div>
  );
}

function Group({
  title,
  hint,
  turns,
  selected,
  onToggle,
}: {
  title: string;
  hint: string;
  turns: Turn[];
  selected?: string[];
  onToggle?: (id: string) => void;
}) {
  if (!turns.length) return null;
  return (
    <div className="c2 space-y-2 p-5">
      <p className="t-hl">
        {title} ({turns.length})
      </p>
      <p className="t-foot text-muted-foreground">{hint}</p>
      <ul className="divide-y divide-border">
        {turns.map((t) => (
          <li key={t.turn_id} className="t-sub flex flex-wrap items-center gap-3 py-2">
            {onToggle && (
              <input type="checkbox" checked={selected?.includes(t.turn_id) ?? false} onChange={() => onToggle(t.turn_id)} />
            )}
            <span className="font-mono">{t.code}</span>
            {t.points !== undefined && <span>{t.points} xu</span>}
            {t.submitted_at && <span className="text-muted-foreground">báo gửi {formatDate(t.submitted_at)}</span>}
            {t.flags?.map((f) => (
              <span key={f} className="t-cap rounded-full bg-amber-50 px-2 py-0.5 text-amber-800">
                {FLAG_LABEL[f] ?? f}
              </span>
            ))}
          </li>
        ))}
      </ul>
    </div>
  );
}

function SimpleList({ title, items }: { title: string; items: string[] }) {
  return (
    <div className="c2 space-y-2 p-5">
      <p className="t-hl">
        {title} ({items.length})
      </p>
      <ul className="t-sub space-y-1 font-mono">
        {items.map((x) => (
          <li key={x}>{x}</li>
        ))}
      </ul>
    </div>
  );
}
