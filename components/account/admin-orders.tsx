"use client";

// Batch B1b: hàng chờ đơn Gói Tăng tốc trên /admin (máy tính). Dữ liệu trang server đọc sẵn bằng fn_admin_list_orders.
// 5 tab: Kiểm tra cung · Chờ xác nhận tiền · Đang giao · Cần hoàn tiền · Đã xong.
// Mọi thao tác đều gọi hàm database; hàm tự chặn bấm trùng (duplicate, already_decided, already_refunded),
// sai trạng thái (FB002), đơn của chính mình (FB016) và ghi audit_log. Giao diện chỉ khóa nút và hỏi lại trước khi gửi.
// Batch QR1: đơn chưa báo chuyển khoản (supply_check, awaiting_payment) có nút "Hủy đơn" kèm lý do (fn_admin_cancel_order).
// Hủy không phải duyệt nên làm được cả với đơn của chính mình. Đơn đã hủy nằm ở tab "Đã xong".
import { useRouter } from "next/navigation";
import { useState } from "react";
import { createClient } from "@/lib/supabase/client";
import { criteriaText, formatDate, rpc, vnd, type Criteria } from "@/lib/cqcl";
import { ORDER_STATUS, type AdminBoostOrder, type OrderStatus } from "@/lib/boost";
import { cn } from "@/lib/utils";

const TABS: { key: string; label: string; match: (o: AdminBoostOrder) => boolean; empty: string }[] = [
  { key: "supply", label: "Kiểm tra cung", match: (o) => o.status === "supply_check", empty: "Không có đơn chờ kiểm tra cung." },
  {
    key: "payment",
    label: "Chờ xác nhận tiền",
    match: (o) => o.status === "awaiting_confirm" || o.status === "awaiting_payment",
    empty: "Không có đơn chờ xác nhận chuyển khoản.",
  },
  {
    key: "delivering",
    label: "Đang giao",
    match: (o) => o.status === "delivering" || o.status === "awaiting_settlement",
    empty: "Không có đơn đang giao.",
  },
  {
    key: "refund",
    label: "Cần hoàn tiền",
    match: (o) => o.status === "refund_due" || (o.status === "payment_mismatch" && !o.refunded_at && (o.refund_vnd ?? 0) > 0),
    empty: "Không có khoản cần hoàn.",
  },
  {
    key: "done",
    label: "Đã xong",
    match: (o) =>
      ["completed", "supply_failed", "payment_expired", "cancelled"].includes(o.status) ||
      (o.status === "payment_mismatch" && (!!o.refunded_at || !(o.refund_vnd ?? 0))),
    empty: "Chưa có đơn nào xong.",
  },
];

// Đơn chờ xác nhận lên trước đơn chưa bấm "Tôi đã chuyển khoản"; trong mỗi nhóm, đơn cũ lên trước.
const ORDER_RANK: Partial<Record<OrderStatus, number>> = { awaiting_confirm: 0, awaiting_payment: 1 };

export function AdminOrders({ orders, demo, initialTab }: { orders: AdminBoostOrder[]; demo?: boolean; initialTab?: string }) {
  const counts = TABS.map((t) => orders.filter(t.match).length);
  const [tab, setTab] = useState(() => initialTab ?? TABS[Math.max(0, counts.findIndex((n, i) => n > 0 && i < 4))].key);
  const current = TABS.find((t) => t.key === tab) ?? TABS[0];
  const list = orders
    .filter(current.match)
    .sort(
      (a, b) =>
        (ORDER_RANK[a.status] ?? 0) - (ORDER_RANK[b.status] ?? 0) ||
        (current.key === "done" ? b.created_at.localeCompare(a.created_at) : a.created_at.localeCompare(b.created_at)),
    );
  const waiting = counts.slice(0, 2).reduce((a, b) => a + b, 0) + counts[3];

  return (
    <section className="space-y-4">
      <div className="flex flex-wrap items-baseline justify-between gap-2">
        <h2 className="t-t2">
          Đơn Gói Tăng tốc <span className="c2 font-semibold">· {waiting} cần xử lý</span>
        </h2>
        <p className="t-cap c2">Đối chiếu sao kê theo mã chuyển khoản. Không xử lý đơn của chính bạn.</p>
      </div>
      <div role="tablist" aria-label="Đơn Gói Tăng tốc" className="flex flex-wrap gap-2">
        {TABS.map((t, i) => (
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
                tab === t.key ? "bg-primary-foreground/20" : counts[i] && i !== 2 && i !== 4 ? "bg-butter" : "bg-muted",
              )}
            >
              {counts[i]}
            </span>
          </button>
        ))}
      </div>
      <div role="tabpanel">
        {list.length ? (
          <ul className="card-soft divide-y divide-border px-6">
            {list.map((o) => (
              <OrderRow key={o.id} o={o} demo={demo} />
            ))}
          </ul>
        ) : (
          <p className="card-soft t-sub c2 px-6 py-5">{current.empty}</p>
        )}
      </div>
    </section>
  );
}

function OrderRow({ o, demo }: { o: AdminBoostOrder; demo?: boolean }) {
  const st = ORDER_STATUS[o.status] ?? { label: o.status, chip: "bg-muted" };
  const code = o.transfer_code_admin;
  const supply = o.supply ?? {};
  return (
    <li className="grid gap-4 py-5 lg:grid-cols-[1.3fr_1fr]">
      <div className="min-w-0 space-y-1.5">
        <p className="flex flex-wrap items-center gap-2">
          {code && <span className="rounded-lg bg-muted px-2 py-0.5 font-mono text-[17px] font-bold tracking-wide">{code}</span>}
          <b className="text-[17px]">{vnd(o.amount_vnd)}</b>
          <span className={`t-cap rounded-full px-2.5 py-1 ${st.chip}`}>{st.label}</span>
        </p>
        <p className="text-[15px] font-semibold">
          {o.packs} gói · {o.turns} lượt · {vnd(o.unit_price_vnd)}/lượt · “{o.survey_title ?? "Form"}”
          {o.survey_status !== "open" ? ` (form ${o.survey_status === "paused" ? "tạm dừng" : o.survey_status === "closed" ? "đã đóng" : o.survey_status})` : ""}
        </p>
        <p className="t-foot c2">
          Người mua {o.buyer_email} · tạo {formatDate(o.created_at)} · hạn chót form {formatDate(o.deadline)}
          {o.share_slug ? (
            <>
              {" · "}
              <a href={`/s/${o.share_slug}`} target="_blank" rel="noreferrer" className="font-semibold text-foreground underline underline-offset-2">
                xem form
              </a>
            </>
          ) : null}
        </p>
        <p className="t-foot c2">
          {o.status === "awaiting_payment" && `QR hết hạn ${formatDate(o.qr_expires_at)} · người mua chưa bấm “Tôi đã chuyển khoản”`}
          {o.status === "awaiting_confirm" && `Người mua báo đã chuyển lúc ${formatDate(o.paid_marked_at)} · QR hết hạn ${formatDate(o.qr_expires_at)}`}
          {(o.status === "delivering" || o.status === "awaiting_settlement") &&
            `Đã chấp nhận ${o.accepted_turns}/${o.turns} lượt${o.slots_left != null ? ` · còn ${o.slots_left} suất` : ""} · giao tới ${formatDate(o.delivery_ends_at)} · sao kê ${o.bank_ref ?? "–"}`}
          {(o.status === "refund_due" || o.status === "completed") &&
            `Giao ${o.delivered_turns ?? o.accepted_turns}/${o.turns} lượt · hoàn ${vnd(o.refund_vnd ?? 0)}${o.refund_ref ? ` · chứng từ hoàn ${o.refund_ref}` : ""}`}
          {o.status === "payment_mismatch" &&
            `Đã nhận ${vnd(o.received_vnd ?? 0)} · cần hoàn ${vnd(o.refund_vnd ?? 0)}${o.mismatch_note ? ` · ${o.mismatch_note}` : ""}${o.refund_ref ? ` · chứng từ hoàn ${o.refund_ref}` : ""}`}
          {o.status === "supply_failed" && `Không đạt cung${o.supply_note ? `: ${o.supply_note}` : ""}`}
          {o.status === "payment_expired" && `QR hết hạn ${formatDate(o.qr_expires_at)}, chưa có chuyển khoản được ghi nhận`}
          {o.status === "cancelled" && `Đã hủy ${formatDate(o.cancelled_at)}`}
        </p>
        {(o.status === "supply_check" || o.status === "supply_failed") && (
          <div className="t-foot space-y-1 rounded-2xl bg-muted/60 px-4 py-3">
            <p>
              <b>Cung lúc tạo đơn:</b> {supply.eligible ?? "?"} người phù hợp / cần {supply.required ?? "?"} (gấp 2 lần số lượt
              {o.status === "supply_check" ? " cộng suất Paid còn trống" : ""})
              {supply.upper_bound ? ". Đây là cận trên: chưa trừ người trượt câu sàng lọc." : "."}
            </p>
            <p>
              <b>Tiêu chí:</b> {criteriaText(o.target_criteria as Criteria) || "không giới hạn"}
            </p>
            {o.screening_questions.length > 0 && (
              <div>
                <b>Câu sàng lọc:</b>
                <ul className="list-disc pl-5">
                  {o.screening_questions.map((q) => (
                    <li key={q.id}>
                      {q.text} <span className="c2">(đạt khi trả lời “{q.pass_answer ? "Có" : "Không"}”)</span>
                    </li>
                  ))}
                </ul>
              </div>
            )}
          </div>
        )}
      </div>
      <div className="space-y-3">
        {o.is_self ? (
          ["supply_check", "awaiting_payment", "awaiting_confirm", "refund_due", "payment_mismatch"].includes(o.status) && (
            <p className="t-cap c2">
              {o.status === "supply_check" || o.status === "awaiting_payment"
                ? "Đơn của chính bạn: bạn chỉ hủy được, việc khác nhờ quản trị khác xử lý."
                : "Đơn của chính bạn, nhờ quản trị khác xử lý."}
            </p>
          )
        ) : o.status === "supply_check" ? (
          <SupplyActions o={o} demo={demo} />
        ) : o.status === "awaiting_payment" || o.status === "awaiting_confirm" ? (
          <PaymentActions o={o} demo={demo} />
        ) : o.status === "refund_due" || (o.status === "payment_mismatch" && !o.refunded_at && (o.refund_vnd ?? 0) > 0) ? (
          <RefundActions o={o} demo={demo} />
        ) : null}
        {(o.status === "supply_check" || o.status === "awaiting_payment") && <CancelActions o={o} demo={demo} />}
      </div>
    </li>
  );
}

/** Gọi một hàm quản trị: hỏi lại, khóa nút, hiện kết quả, rồi đọc lại trang. */
function useAdminCall(demo?: boolean) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [info, setInfo] = useState<string | null>(null);
  async function call(fn: string, args: Record<string, unknown>, ask: string, done: (r: Record<string, unknown>) => string) {
    if (busy || !window.confirm(ask)) return;
    setBusy(true);
    setError(null);
    setInfo(null);
    try {
      const r = demo ? {} : await rpc<Record<string, unknown>>(createClient(), fn, args);
      setInfo(done(r));
      if (!demo) router.refresh();
    } catch (e) {
      setError((e as Error).message);
      if (!demo) router.refresh();
    } finally {
      setBusy(false);
    }
  }
  return { busy, error, info, call };
}

const INPUT = "h-10 w-full rounded-full border border-input bg-card px-4 text-sm outline-none focus-visible:ring-2 focus-visible:ring-ring";
const BTN_PRIMARY = "press h-9 rounded-full bg-primary px-4 text-[13px] font-semibold text-primary-foreground disabled:opacity-50";
const BTN_OUTLINE = "press h-9 rounded-full border border-border bg-card px-4 text-[13px] font-semibold disabled:opacity-50";

function Feedback({ error, info }: { error: string | null; info: string | null }) {
  if (error) return <p role="alert" className="text-sm text-destructive">{error}</p>;
  if (info) return <p role="status" className="t-cap rounded-full bg-success-soft px-3 py-1">{info}</p>;
  return null;
}

function SupplyActions({ o, demo }: { o: AdminBoostOrder; demo?: boolean }) {
  const [note, setNote] = useState("");
  const { busy, error, info, call } = useAdminCall(demo);
  const ok = note.trim().length >= 5;
  const decide = (pass: boolean) =>
    call(
      "fn_admin_review_supply",
      { p_order_id: o.id, p_pass: pass, p_note: note.trim() },
      pass
        ? `Đạt cung cho đơn ${o.turns} lượt “${o.survey_title ?? "Form"}”? Hệ thống cấp mã QR 25 phút nếu còn suất trong trần 5 gói.`
        : `Không đạt cung? Đơn kết thúc, người mua không phải chuyển khoản.`,
      (r) => (r.result === "already_decided" ? "Đơn đã được xử lý trước đó." : pass ? "Đã cấp mã QR cho người mua." : "Đã ghi không đạt cung."),
    );
  return (
    <div className="space-y-2">
      <input value={note} onChange={(e) => setNote(e.target.value)} maxLength={500} placeholder="Ghi chú căn cứ (bắt buộc, từ 5 ký tự)" className={INPUT} />
      <span className="flex flex-wrap items-center gap-2">
        <button type="button" disabled={busy || !ok} onClick={() => decide(true)} className={BTN_PRIMARY}>
          Đạt
        </button>
        <button type="button" disabled={busy || !ok} onClick={() => decide(false)} className={BTN_OUTLINE}>
          Không đạt
        </button>
      </span>
      <Feedback error={error} info={info} />
    </div>
  );
}

function PaymentActions({ o, demo }: { o: AdminBoostOrder; demo?: boolean }) {
  const [ref, setRef] = useState("");
  const [mode, setMode] = useState<"confirm" | "mismatch">("confirm");
  const [received, setReceived] = useState("");
  const [note, setNote] = useState("");
  const { busy, error, info, call } = useAdminCall(demo);
  const refOk = ref.trim().length >= 3 && ref.trim().length <= 100;
  const amount = Number(received);
  const mismatchOk = received.trim() !== "" && Number.isInteger(amount) && amount >= 0 && note.trim().length >= 5;

  if (mode === "mismatch") {
    return (
      <div className="space-y-2">
        <p className="t-cap c2">Sai số tiền hoặc sai nội dung: không mở lượt, hoàn đủ số đã nhận.</p>
        <input
          value={received}
          onChange={(e) => setReceived(e.target.value.replace(/[^\d]/g, ""))}
          inputMode="numeric"
          placeholder="Số tiền thực nhận trên sao kê (đ)"
          className={INPUT}
        />
        <input value={note} onChange={(e) => setNote(e.target.value)} maxLength={500} placeholder="Ghi chú (bắt buộc, từ 5 ký tự)" className={INPUT} />
        <span className="flex flex-wrap items-center gap-2">
          <button
            type="button"
            disabled={busy || !mismatchOk}
            onClick={() =>
              call(
                "fn_admin_payment_mismatch",
                { p_order_id: o.id, p_received_vnd: amount, p_note: note.trim() },
                `Ghi sai lệch cho đơn ${o.transfer_code_admin}? Đã nhận ${vnd(amount)}, sẽ phải hoàn ${vnd(amount)} cho ${o.buyer_email}.`,
                (r) => (r.result === "already_decided" ? "Đơn đã được ghi sai lệch trước đó." : "Đã ghi sai lệch, đơn chuyển sang Cần hoàn tiền."),
              )
            }
            className={BTN_PRIMARY}
          >
            Ghi sai lệch
          </button>
          <button type="button" disabled={busy} onClick={() => setMode("confirm")} className={BTN_OUTLINE}>
            Quay lại
          </button>
        </span>
        <Feedback error={error} info={info} />
      </div>
    );
  }

  return (
    <div className="space-y-2">
      <input value={ref} onChange={(e) => setRef(e.target.value)} maxLength={100} placeholder="Mã giao dịch trên sao kê (bắt buộc)" className={INPUT} />
      <span className="flex flex-wrap items-center gap-2">
        <button
          type="button"
          disabled={busy || !refOk}
          onClick={() =>
            call(
              "fn_admin_confirm_order",
              { p_order_id: o.id, p_bank_ref: ref.trim() },
              `Xác nhận đã nhận ĐÚNG ${vnd(o.amount_vnd)} với nội dung ${o.transfer_code_admin}? Form “${o.survey_title ?? "Form"}” được mở thêm ${o.turns} lượt ngay.`,
              (r) => (r.duplicate ? "Đơn đã được xác nhận trước đó, không cộng thêm lượt." : `Đã mở ${o.turns} lượt cho form.`),
            )
          }
          className={BTN_PRIMARY}
        >
          Xác nhận đã nhận tiền
        </button>
        <button type="button" disabled={busy} onClick={() => setMode("mismatch")} className={BTN_OUTLINE}>
          Sai số tiền hoặc nội dung
        </button>
      </span>
      <Feedback error={error} info={info} />
    </div>
  );
}

/** QR1: hủy đơn chưa báo chuyển khoản, ví dụ đơn treo giữ chỗ trong trần 5 gói. Không đụng tiền, không cần đơn của người khác. */
function CancelActions({ o, demo }: { o: AdminBoostOrder; demo?: boolean }) {
  const [openForm, setOpenForm] = useState(false);
  const [reason, setReason] = useState("");
  const { busy, error, info, call } = useAdminCall(demo);
  const ok = reason.trim().length >= 5 && reason.trim().length <= 500;
  if (!openForm) {
    return (
      <button type="button" onClick={() => setOpenForm(true)} className="text-[13px] font-semibold text-muted-foreground underline underline-offset-2">
        Hủy đơn
      </button>
    );
  }
  return (
    <div className="space-y-2 rounded-2xl bg-muted/60 p-3">
      <p className="t-cap c2">Hủy đơn chưa báo chuyển khoản. Người mua không mất tiền; lỡ chuyển khoản thì ghi sai lệch để hoàn.</p>
      <input
        value={reason}
        onChange={(e) => setReason(e.target.value)}
        maxLength={500}
        placeholder="Lý do hủy (bắt buộc, từ 5 ký tự)"
        className={INPUT}
      />
      <span className="flex flex-wrap items-center gap-2">
        <button
          type="button"
          disabled={busy || !ok}
          onClick={() =>
            call(
              "fn_admin_cancel_order",
              { p_order_id: o.id, p_reason: reason.trim() },
              `Hủy đơn ${o.packs} gói của ${o.buyer_email} cho form “${o.survey_title ?? "Form"}”? Mã QR của đơn hết hiệu lực.`,
              (r) => (r.result === "already_cancelled" ? "Đơn đã được hủy trước đó." : "Đã hủy đơn."),
            )
          }
          className={BTN_PRIMARY}
        >
          Hủy đơn
        </button>
        <button type="button" disabled={busy} onClick={() => setOpenForm(false)} className={BTN_OUTLINE}>
          Thôi
        </button>
      </span>
      <Feedback error={error} info={info} />
    </div>
  );
}

function RefundActions({ o, demo }: { o: AdminBoostOrder; demo?: boolean }) {
  const [ref, setRef] = useState("");
  const { busy, error, info, call } = useAdminCall(demo);
  const ok = ref.trim().length >= 3 && ref.trim().length <= 100;
  return (
    <div className="space-y-2">
      <p className="t-sub">
        Hoàn <b>{vnd(o.refund_vnd ?? 0)}</b> cho {o.buyer_email}, vào tài khoản đã chuyển.
      </p>
      <input value={ref} onChange={(e) => setRef(e.target.value)} maxLength={100} placeholder="Mã giao dịch hoàn tiền (bắt buộc)" className={INPUT} />
      <button
        type="button"
        disabled={busy || !ok}
        onClick={() =>
          call(
            "fn_admin_mark_refunded",
            { p_order_id: o.id, p_refund_ref: ref.trim() },
            `Xác nhận đã chuyển hoàn ${vnd(o.refund_vnd ?? 0)} cho ${o.buyer_email}?`,
            (r) => (r.result === "already_refunded" ? "Đơn đã được đánh dấu hoàn trước đó." : "Đã ghi hoàn tiền."),
          )
        }
        className={BTN_PRIMARY}
      >
        Đã hoàn tiền
      </button>
      <Feedback error={error} info={info} />
    </div>
  );
}
