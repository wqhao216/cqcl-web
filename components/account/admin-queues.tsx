"use client";

// Batch A5: khối "Việc cần làm" đầu trang Quản trị. 5 hàng chờ, mỗi tab có số đếm, chờ lâu nhất lên đầu.
// Dữ liệu do trang server đọc sẵn (fn_admin_queue_*), khối này chỉ chuyển tab và gọi hàm quyết định.
// Batch GH2: tab "Form chờ duyệt" có thêm khối "Yêu cầu gia hạn" ngay dưới các form chờ duyệt (fn_admin_queue_extensions);
// số trên tab gồm cả yêu cầu gia hạn.
// Batch MG1: số giờ trên nhãn lấy từ lib/moc-doi-soat.ts. Hàng "có cờ" và "chưa khớp mã" lọc theo auto_accept_hours,
// hàng vận hành theo ops_hours (fn_admin_queue_*, fn_run_deadlines).
import { useRouter } from "next/navigation";
import { useState } from "react";
import { AdminDisputeActions } from "@/components/account/admin-dispute-actions";
import { AdminExtensionCard, type QueueExtension } from "@/components/account/admin-extension-card";
import { AdminReviewCard, waitedText, type QueueSurvey } from "@/components/account/admin-review-card";
import { createClient } from "@/lib/supabase/client";
import { FLAG_LABEL, REJECT_REASON, formatDate, rpc } from "@/lib/cqcl";
import { MOC_TU_DUYET_GIO, MOC_VAN_HANH_GIO, VAN_HANH_QUYET_GIO } from "@/lib/moc-doi-soat";
import type { AdminDuplicate } from "@/lib/admin-surveys";
import { cn } from "@/lib/utils";

export type QueueTurn = {
  turn_id: string;
  code: string;
  points: number;
  status: string;
  submitted_at: string;
  matched_at: string | null;
  waited_hours: number;
  elapsed_seconds: number | null;
  approved_minutes: number | null;
  flags: string[];
  ops_reasons: string[];
  survey_title: string | null;
  survey_status: string;
  poster_email: string;
  filler_email: string;
  filler_restricted: boolean;
  poster_pasted_since: boolean;
  dispute_open: boolean;
  is_self: boolean;
  suggest?: "accept" | "reject" | "by_log";
};

export type QueueDispute = {
  id: number;
  message: string;
  created_at: string;
  due_at: string;
  code: string;
  points: number;
  reject_reason: string | null;
  reject_note: string | null;
  survey_title: string | null;
  survey_status: string;
  filler_email: string;
  poster_email: string;
  is_self: boolean;
};

const OPS_REASON: Record<string, string> = {
  unmatched: "chưa khớp mã",
  flagged: "có cờ tốc độ",
  over_daily: "lượt thứ 21 trở đi trong ngày",
  restricted: "người điền bị hạn chế",
  dispute_open: "form có khiếu nại đang mở",
};

const SUGGEST: Record<string, string> = {
  accept: "Gợi ý: chấp nhận. Người đăng chưa dán mã kể từ lúc lượt báo gửi (hoặc mã đã khớp), lượt không cờ.",
  reject: "Gợi ý: từ chối theo lý do 1. Người đăng đã dán mã sau lúc lượt báo gửi mà không có mã của lượt.",
  by_log: "Gợi ý: quyết định theo nhật ký (lượt có cờ, người điền bị hạn chế hoặc form có khiếu nại mở).",
};

type Props = {
  surveys: QueueSurvey[];
  flagged: QueueTurn[];
  unmatched: QueueTurn[];
  ops: QueueTurn[];
  disputes: QueueDispute[];
  /** Batch GH2: yêu cầu gia hạn kèm sửa nội dung chờ duyệt */
  extensions?: QueueExtension[];
  /** Batch FD1: form trùng link theo id form chờ duyệt (từ fn_admin_list_surveys). */
  duplicates?: Record<string, AdminDuplicate[]>;
};

export function AdminQueues({ surveys, flagged, unmatched, ops, disputes, extensions = [], duplicates = {} }: Props) {
  const tabs = [
    { key: "surveys", label: "Form chờ duyệt", count: surveys.length + extensions.length },
    { key: "ops", label: `Lượt mốc vận hành (${MOC_VAN_HANH_GIO} giờ)`, count: ops.length },
    { key: "disputes", label: "Khiếu nại", count: disputes.length },
    { key: "flagged", label: `Lượt có cờ quá ${MOC_TU_DUYET_GIO} giờ`, count: flagged.length },
    { key: "unmatched", label: `Chưa khớp mã quá ${MOC_TU_DUYET_GIO} giờ`, count: unmatched.length },
  ] as const;
  type Key = (typeof tabs)[number]["key"];
  const [tab, setTab] = useState<Key>(() => tabs.find((t) => t.count > 0)?.key ?? "surveys");
  const total = tabs.reduce((n, t) => n + t.count, 0);

  return (
    <section className="space-y-4">
      <div className="flex flex-wrap items-baseline justify-between gap-2">
        <h2 className="t-t2">
          Việc cần làm <span className="c2 font-semibold">· {total}</span>
        </h2>
        <p className="t-cap c2">Chờ lâu nhất ở trên cùng. Không xử lý việc liên quan đến chính bạn.</p>
      </div>
      <div role="tablist" aria-label="Hàng chờ" className="flex flex-wrap gap-2">
        {tabs.map((t) => (
          <button
            key={t.key}
            type="button"
            role="tab"
            aria-selected={tab === t.key}
            onClick={() => setTab(t.key)}
            className={cn(
              "press inline-flex h-10 items-center gap-2 rounded-full px-4 text-sm font-semibold",
              tab === t.key ? "bg-primary text-primary-foreground" : "border border-border bg-card",
            )}
          >
            {t.label}
            <span
              className={cn(
                "rounded-full px-2 py-0.5 text-[12px] font-bold",
                tab === t.key ? "bg-primary-foreground/20" : t.count ? "bg-butter" : "bg-muted",
              )}
            >
              {t.count}
            </span>
          </button>
        ))}
      </div>

      <div role="tabpanel" className="space-y-3">
        {tab === "surveys" &&
          (surveys.length ? surveys.map((s) => <AdminReviewCard key={s.id} s={s} duplicates={duplicates[s.id]} />) : <Empty text="Không có form chờ duyệt." />)}

        {/* Batch GH2: yêu cầu gia hạn kèm sửa nội dung, ngay dưới form chờ duyệt */}
        {tab === "surveys" && extensions.length > 0 && (
          <div className="space-y-3 pt-2">
            <div className="flex flex-wrap items-baseline justify-between gap-2">
              <h3 className="t-hl">
                Yêu cầu gia hạn <span className="c2 font-semibold">· {extensions.length}</span>
              </h3>
              <p className="t-cap c2">Form đã đóng, người đăng sửa nội dung kèm gia hạn. Form giữ Đã đóng tới khi duyệt.</p>
            </div>
            {extensions.map((e) => (
              <AdminExtensionCard key={e.id} e={e} />
            ))}
          </div>
        )}

        {tab === "ops" &&
          (ops.length ? (
            <TurnList
              list={ops}
              note={`Lượt chưa có quyết định sau ${MOC_VAN_HANH_GIO} giờ. Hệ thống không tự chấp nhận, người trực quyết định trong ${VAN_HANH_QUYET_GIO} giờ.`}
              render={(t) => <OpsTurnActions t={t} />}
            />
          ) : (
            <Empty text={`Không có lượt nào ở mốc ${MOC_VAN_HANH_GIO} giờ.`} />
          ))}

        {tab === "disputes" &&
          (disputes.length ? (
            <ul className="card-soft divide-y divide-border px-6">
              {disputes.map((d) => (
                <li key={d.id} className="space-y-2 py-4">
                  <p className="text-[15px] font-semibold">
                    <span className="font-mono">{d.code}</span> · {d.points} xu · {d.survey_title ?? "Form"}
                    {d.survey_status === "closed" ? " (đã đóng)" : ""}
                  </p>
                  <p className="t-foot c2">
                    Người điền {d.filler_email} · người đăng {d.poster_email} · gửi {formatDate(d.created_at)} · hạn trả lời{" "}
                    {formatDate(d.due_at)}
                  </p>
                  <p className="t-sub">
                    <b>Lý do từ chối:</b> {REJECT_REASON[d.reject_reason ?? ""] ?? d.reject_reason}
                    {d.reject_note ? ` (${d.reject_note})` : ""}
                  </p>
                  <p className="t-sub">
                    <b>Người điền khiếu nại:</b> {d.message}
                  </p>
                  {d.is_self ? (
                    <p className="t-cap c2">Khiếu nại liên quan đến bạn, nhờ thành viên khác trong nhóm quyết định.</p>
                  ) : (
                    <AdminDisputeActions id={d.id} points={d.points} />
                  )}
                </li>
              ))}
            </ul>
          ) : (
            <Empty text="Không có khiếu nại đang mở." />
          ))}

        {tab === "flagged" &&
          (flagged.length ? (
            <TurnList
              list={flagged}
              note={`Lượt có cờ không tự chấp nhận. Người đăng vẫn quyết định được; tới mốc ${MOC_VAN_HANH_GIO} giờ lượt chuyển sang hàng chờ vận hành.`}
            />
          ) : (
            <Empty text={`Không có lượt có cờ quá ${MOC_TU_DUYET_GIO} giờ.`} />
          ))}

        {tab === "unmatched" &&
          (unmatched.length ? (
            <TurnList
              list={unmatched}
              note={`Người đăng chưa dán mã khớp với các lượt này. Nhắc người đăng dán mã; tới mốc ${MOC_VAN_HANH_GIO} giờ lượt chuyển sang hàng chờ vận hành.`}
            />
          ) : (
            <Empty text={`Không có lượt chưa khớp mã quá ${MOC_TU_DUYET_GIO} giờ.`} />
          ))}
      </div>
    </section>
  );
}

function Empty({ text }: { text: string }) {
  return <p className="card-soft t-sub c2 px-6 py-5">{text}</p>;
}

function TurnList({ list, note, render }: { list: QueueTurn[]; note: string; render?: (t: QueueTurn) => React.ReactNode }) {
  return (
    <div className="card-soft space-y-1 px-6 py-4">
      <p className="t-foot c2">{note}</p>
      <ul className="divide-y divide-border">
        {list.map((t) => (
          <li key={t.turn_id} className="grid gap-3 py-4 lg:grid-cols-[1.2fr_1fr]">
            <div className="min-w-0 space-y-1">
              <p className="text-[15px] font-semibold">
                <span className="font-mono">{t.code}</span> · {t.points} xu · {t.survey_title ?? "Form"}
                {t.survey_status === "closed" ? " (đã đóng)" : ""}
              </p>
              <p className="t-foot c2">
                Người điền {t.filler_email}
                {t.filler_restricted ? " (bị hạn chế)" : ""} · người đăng {t.poster_email}
              </p>
              <p className="t-foot c2">
                Báo gửi {formatDate(t.submitted_at)} · đã chờ {waitedText(t.waited_hours * 60)}
                {t.elapsed_seconds != null && t.approved_minutes
                  ? ` · điền ${Math.round(t.elapsed_seconds / 60)}/${t.approved_minutes} phút`
                  : ""}
              </p>
              <p className="flex flex-wrap gap-1.5">
                {t.flags.map((f) => (
                  <span key={f} className="t-cap rounded-full bg-warning-soft px-2 py-0.5">
                    {FLAG_LABEL[f] ?? f}
                  </span>
                ))}
                {t.ops_reasons.map((r) => (
                  <span key={r} className="t-cap rounded-full bg-muted px-2 py-0.5">
                    {OPS_REASON[r] ?? r}
                  </span>
                ))}
                <span className="t-cap rounded-full bg-muted px-2 py-0.5">{t.matched_at ? "mã đã khớp" : "mã chưa khớp"}</span>
                <span className="t-cap rounded-full bg-muted px-2 py-0.5">
                  {t.poster_pasted_since ? "người đăng đã dán mã sau lúc báo gửi" : "người đăng chưa dán mã sau lúc báo gửi"}
                </span>
              </p>
            </div>
            {render && <div>{render(t)}</div>}
          </li>
        ))}
      </ul>
    </div>
  );
}

function OpsTurnActions({ t }: { t: QueueTurn }) {
  const router = useRouter();
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  if (t.is_self) return <p className="t-cap c2">Lượt liên quan đến bạn, nhờ thành viên khác trong nhóm quyết định.</p>;

  async function decide(accept: boolean) {
    const ask = accept
      ? `Chấp nhận lượt ${t.code}? Người điền được cộng ${t.points} xu.`
      : `Từ chối lượt ${t.code} theo lý do 1 (không có mã trong bảng phản hồi)? Người điền được khiếu nại trong 48 giờ.`;
    if (!window.confirm(ask)) return;
    setBusy(true);
    setError(null);
    try {
      await rpc(createClient(), "fn_ops_decide_turn", { p_turn_id: t.turn_id, p_accept: accept, p_reason: reason.trim() });
      router.refresh();
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  const ok = reason.trim().length >= 5;
  return (
    <div className="space-y-2">
      {t.suggest && <p className="t-cap c2">{SUGGEST[t.suggest]}</p>}
      <input
        value={reason}
        onChange={(e) => setReason(e.target.value)}
        maxLength={300}
        placeholder="Lý do quyết định (bắt buộc)"
        className="h-10 w-full rounded-full border border-input bg-card px-4 text-sm outline-none focus-visible:ring-2 focus-visible:ring-ring"
      />
      <span className="flex flex-wrap items-center gap-2">
        <button
          type="button"
          disabled={busy || !ok}
          onClick={() => decide(true)}
          className="press h-9 rounded-full bg-primary px-4 text-[13px] font-semibold text-primary-foreground disabled:opacity-50"
        >
          Chấp nhận
        </button>
        <button
          type="button"
          disabled={busy || !ok}
          onClick={() => decide(false)}
          className="press h-9 rounded-full border border-border bg-card px-4 text-[13px] font-semibold disabled:opacity-50"
        >
          Từ chối (không có mã)
        </button>
        {error && <span className="text-sm text-destructive">{error}</span>}
      </span>
    </div>
  );
}
