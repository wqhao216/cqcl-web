"use client";

// Dữ liệu mẫu cho trang /dev/b1b (chỉ máy dev). Đồng hồ cố định để ảnh chụp ổn định.
// ?view= chọn một nhóm để chụp: buy, sheet, qr, qr-existing, qr-expired, states, no-bank, orders, strip, card, admin-supply, admin-payment,
// admin-delivering, admin-refund, admin-done, admin-empty. Không có view thì hiện tất cả.
import { AdminOrders } from "@/components/account/admin-orders";
import { useState } from "react";
import { BuySheet, type BuyForm } from "@/components/boost/buy-sheet";
import { ORDER_OPEN_EVENT } from "@/components/boost/cancel-order";
import { OrderList, OrderStrip } from "@/components/boost/order-list";
import { OrderPay } from "@/components/boost/order-pay";
import { BOOST_LABEL, type AdminBoostOrder, type Bank, type BoostOrder } from "@/lib/boost";

const NOW = Date.parse("2026-12-10T09:30:00+07:00");
const iso = (hours: number) => new Date(NOW + hours * 3600_000).toISOString();
// Batch QR1: mã QR hiệu lực 25 phút kể từ lúc cấp
const QR_H = 25 / 60;

// Giá trị giữ chỗ: KB-06 chưa chốt tài khoản nhận tiền
const DEMO_BANK: Bank = { id: "DEMO-KB06", name: "Ngân hàng (chờ KB-06)", account: "DEMO-KB06", holder: "CHUA CHOT KB06" };
const NO_BANK: Bank = { id: "", name: "", account: "", holder: "" };

const FORMS: BuyForm[] = [
  { id: "f1", title: "Thói quen dùng ví điện tử của sinh viên", points: 1, status: "open", deadline: iso(96) },
  { id: "f2", title: "Áp lực học tập năm 3", points: 2, status: "paused", deadline: iso(60) },
];

function order(p: Partial<BoostOrder> & Pick<BoostOrder, "status">): BoostOrder {
  return {
    id: `demo-${p.status}`,
    survey_id: "f1",
    survey_title: "Thói quen dùng ví điện tử của sinh viên",
    packs: 1,
    points_per_turn: 1,
    turns: 30,
    unit_price_vnd: 1500,
    amount_vnd: 45000,
    transfer_code: null,
    qr_expires_at: null,
    supply: { eligible: 84, required: 60, upper_bound: false },
    supply_note: null,
    activated_at: null,
    delivery_ends_at: null,
    delivered_turns: null,
    refund_vnd: null,
    refunded_at: null,
    slots_left: null,
    accepted_turns: 0,
    created_at: iso(-30),
    ...p,
  };
}

const O = {
  supply_check: order({ status: "supply_check", supply: { eligible: 72, required: 60, upper_bound: true }, created_at: iso(-0.5) }),
  supply_failed: order({ status: "supply_failed", packs: 3, turns: 90, amount_vnd: 135000, supply: { eligible: 84, required: 180 }, created_at: iso(-50) }),
  awaiting_payment: order({ status: "awaiting_payment", transfer_code: "FB7K2QXM", qr_expires_at: iso(-0.1 + QR_H), created_at: iso(-0.1) }),
  payment_expired: order({ status: "payment_expired", transfer_code: null, qr_expires_at: iso(-26 + QR_H), created_at: iso(-26) }),
  awaiting_confirm: order({ status: "awaiting_confirm", transfer_code: "FB7K2QXM", qr_expires_at: iso(-2 + QR_H), created_at: iso(-2) }),
  cancelled: order({ status: "cancelled", transfer_code: null, qr_expires_at: iso(-5 + QR_H), created_at: iso(-5) }),
  payment_mismatch: order({ status: "payment_mismatch", refund_vnd: 40000, created_at: iso(-28) }),
  delivering: order({ status: "delivering", activated_at: iso(-48), delivery_ends_at: iso(86), accepted_turns: 12, slots_left: 14, created_at: iso(-49) }),
  awaiting_settlement: order({ status: "awaiting_settlement", activated_at: iso(-170), delivery_ends_at: iso(-2), accepted_turns: 23, created_at: iso(-171) }),
  refund_due: order({ status: "refund_due", delivered_turns: 23, accepted_turns: 23, refund_vnd: 10500, activated_at: iso(-200), created_at: iso(-201) }),
  completed: order({
    status: "completed",
    survey_title: "Áp lực học tập năm 3",
    points_per_turn: 2,
    turns: 15,
    unit_price_vnd: 3000,
    delivered_turns: 12,
    accepted_turns: 12,
    refund_vnd: 9000,
    refunded_at: iso(-10),
    created_at: iso(-260),
  }),
};

function admin(o: BoostOrder, p: Partial<AdminBoostOrder> = {}): AdminBoostOrder {
  return {
    ...o,
    buyer_email: "nguoidang.demo@st.ueh.edu.vn",
    is_self: false,
    paid_marked_at: o.status === "awaiting_confirm" ? iso(-1.5) : null,
    bank_ref: ["delivering", "awaiting_settlement", "refund_due", "completed"].includes(o.status) ? "FT26344812345" : null,
    received_vnd: o.status === "payment_mismatch" ? 40000 : null,
    mismatch_note: o.status === "payment_mismatch" ? "Chuyển 40.000đ, thiếu 5.000đ so với đơn" : null,
    refund_ref: o.refunded_at ? "FT26350099887" : null,
    transfer_code_admin: o.transfer_code ?? "FB3MPW8R",
    screening_questions: [],
    target_criteria: {},
    share_slug: "demo1234",
    survey_status: "open",
    deadline: iso(96),
    ...p,
  };
}

const ADMIN: AdminBoostOrder[] = [
  admin(O.supply_check, {
    screening_questions: [
      { id: "q1", text: "Bạn đang dùng ít nhất một ví điện tử?", pass_answer: true },
      { id: "q2", text: "Bạn đang đi làm toàn thời gian?", pass_answer: false },
    ],
    target_criteria: { schools: ["UEH", "UEL"], years: [2, 3] },
  }),
  admin(O.awaiting_confirm),
  admin(O.awaiting_payment, { buyer_email: "ban.cua.toi@gmail.com", is_self: true, transfer_code_admin: "FB9TQ4HN" }),
  admin(O.delivering, { transfer_code_admin: "FB5HJN2C" }),
  admin(O.awaiting_settlement, { transfer_code_admin: "FB8RXD4W" }),
  admin(O.refund_due, { transfer_code_admin: "FB4LKP7S" }),
  admin(O.payment_mismatch, { transfer_code_admin: "FB6QWE3T" }),
  admin(O.completed, { transfer_code_admin: "FB2NMB9V" }),
  admin(O.supply_failed, { transfer_code_admin: "FB7YCG5F" }),
  admin(O.payment_expired, { transfer_code_admin: "FB2VZ6KD" }),
  admin(O.cancelled, { transfer_code_admin: "FB5MRT8A", cancelled_at: iso(-4.9) }),
];

/** QR1: lớp phủ thật (không inline), đồng hồ chạy thật 18 phút. Nút dưới giả lập "Mở lại mã QR" của danh sách đơn ở /pricing. */
function LiveSheet() {
  const [o] = useState(() => {
    const now = Date.now();
    return { ...O.awaiting_payment, id: "demo-live", qr_expires_at: new Date(now + 18 * 60_000).toISOString(), created_at: new Date(now - 7 * 60_000).toISOString() };
  });
  return (
    <div className="card-soft space-y-3 p-6">
      <BuySheet loggedIn forms={FORMS} bank={DEMO_BANK} paidEnabled initialOrder={o} demo={{}} />
      <button
        type="button"
        onClick={() => window.dispatchEvent(new CustomEvent(ORDER_OPEN_EVENT, { detail: o }))}
        className="press inline-flex h-10 items-center rounded-full bg-primary px-4 text-sm font-semibold text-primary-foreground"
      >
        Mở lại mã QR
      </button>
    </div>
  );
}

function Frame({ id, view, title, wide, children }: { id: string; view: string; title: string; wide?: boolean; children: React.ReactNode }) {
  if (view !== "all" && view !== id) return null;
  return (
    <section className="space-y-3" data-view={id}>
      {view === "all" && <p className="t-cap c2 font-mono">?view={id} · {title}</p>}
      <div className={wide ? "w-full" : "mx-auto w-full max-w-[460px]"}>{children}</div>
    </section>
  );
}

export function B1bFixtures({ view }: { view: string }) {
  const noop = () => {};
  return (
    <main className="min-h-screen space-y-10 bg-background px-4 py-6 lg:px-10">
      {view === "all" && (
        <div className="space-y-1">
          <h1 className="t-lt">Minh họa giao diện B1b</h1>
          <p className="t-sub c2">Dữ liệu mẫu, không gọi database. Tài khoản nhận tiền là giá trị giữ chỗ DEMO-KB06.</p>
        </div>
      )}

      <Frame id="buy" view={view} title="Bước E1: chọn form và số gói">
        <BuySheet loggedIn forms={FORMS} defaultPacks={2} bank={DEMO_BANK} paidEnabled inline demo={{ create: () => O.awaiting_payment }} now={NOW} />
      </Frame>

      <Frame id="sheet" view={view} title="Lớp phủ thật: nút X, Esc, bấm nền, Để sau, Hủy đơn này">
        <LiveSheet />
      </Frame>

      <Frame id="qr" view={view} title="Bước E3: mã VietQR, đếm ngược 25 phút">
        <div className="card-soft p-6">
          <OrderPay order={O.awaiting_payment} onChange={noop} bank={DEMO_BANK} demo now={NOW} onClose={noop} onNew={noop} />
        </div>
      </Frame>

      <Frame id="qr-existing" view={view} title="Bấm Tăng tốc khi form đã có đơn 1 gói, lần này chọn 3 gói">
        <div className="card-soft p-6">
          <OrderPay order={O.awaiting_payment} onChange={noop} bank={DEMO_BANK} demo now={NOW} existing chosenPacks={3} onClose={noop} onNew={noop} />
        </div>
      </Frame>

      <Frame id="qr-expired" view={view} title="Mã QR đã hết hạn">
        <div className="card-soft p-6">
          <OrderPay order={{ ...O.awaiting_payment, qr_expires_at: iso(-0.01) }} onChange={noop} bank={DEMO_BANK} demo now={NOW} onClose={noop} onNew={noop} />
        </div>
      </Frame>

      <Frame id="states" view={view} title="Kết quả sau khi bấm Tiếp tục">
        <div className="space-y-4">
          <BuySheet loggedIn forms={FORMS} bank={DEMO_BANK} paidEnabled inline initialOrder={O.supply_check} demo={{}} />
          <BuySheet loggedIn forms={FORMS} bank={DEMO_BANK} paidEnabled inline initialOrder={O.supply_failed} demo={{}} />
          <BuySheet loggedIn forms={FORMS} bank={DEMO_BANK} paidEnabled inline initialOrder={O.awaiting_confirm} demo={{}} />
          <BuySheet loggedIn forms={FORMS} defaultPacks={3} bank={DEMO_BANK} paidEnabled inline demo={{ state: "cap" }} />
          <BuySheet loggedIn forms={FORMS} bank={DEMO_BANK} paidEnabled inline demo={{ state: "soon" }} />
        </div>
      </Frame>

      <Frame id="no-bank" view={view} title="Chưa cấu hình tài khoản nhận tiền (KB-06): khóa nút mua">
        <div className="card-soft space-y-3 p-6">
          <p className="t-hl">Gói Tăng tốc</p>
          <BuySheet loggedIn forms={FORMS} bank={NO_BANK} paidEnabled />
        </div>
      </Frame>

      <Frame id="orders" view={view} title="/pricing: Đơn Gói Tăng tốc của bạn">
        <OrderList
          now={NOW}
          orders={[O.awaiting_payment, O.supply_check, O.delivering, O.awaiting_settlement, O.refund_due, O.payment_mismatch, O.completed, O.supply_failed, O.payment_expired, O.cancelled]}
        />
      </Frame>

      <Frame id="strip" view={view} title="Trang Form của tôi: tiến độ giao lượt">
        <article className="card-soft flex flex-col gap-4 p-5">
          <p className="text-[16px] font-bold leading-snug">Thói quen dùng ví điện tử của sinh viên</p>
          <div className="space-y-2">
            <div className="flex items-baseline justify-between gap-2">
              <span className="text-sm">
                <b className="text-lg font-extrabold">22</b>
                <span className="c2">/40 lượt được duyệt</span>
              </span>
              <span className="t-cap c2">Hạn 14/12, 23:59</span>
            </div>
            <div className="h-2 overflow-hidden rounded-full bg-muted">
              <div className="h-full rounded-full bg-butter" style={{ width: "55%" }} />
            </div>
          </div>
          <OrderStrip orders={[O.delivering]} now={NOW} />
        </article>
        <div className="mt-4">
          <OrderStrip orders={[O.awaiting_payment]} now={NOW} />
        </div>
      </Frame>

      <Frame id="card" view={view} title="Thẻ form còn suất Tăng tốc ở Khám phá">
        <div className="shadow-soft flex items-center gap-3.5 rounded-3xl bg-card p-4">
          <span className="min-w-0 flex-1 space-y-0.5">
            <span className="line-clamp-2 block text-[15px] font-bold leading-snug">Thói quen dùng ví điện tử của sinh viên</span>
            <span className="t-foot c2 block truncate">Form ngắn · 4 phút · Trường: UEH, UEL</span>
            <span className="t-foot c2 block">Hạn 14/12, 23:59</span>
          </span>
          <span className="flex flex-none flex-col items-end gap-2">
            <span className="rounded-full bg-butter px-2.5 py-1 text-[13px] font-extrabold">+2 xu</span>
            <span className="t-cap whitespace-nowrap rounded-full bg-foreground px-2 py-0.5 text-white">⚡ {BOOST_LABEL}</span>
          </span>
        </div>
      </Frame>

      {(["supply", "payment", "delivering", "refund", "done"] as const).map((t) => (
        <Frame key={t} id={`admin-${t}`} view={view} title={`/admin: tab ${t}`} wide>
          <div className="mx-auto max-w-[1000px]">
            <AdminOrders orders={ADMIN} demo initialTab={t} />
          </div>
        </Frame>
      ))}
      <Frame id="admin-empty" view={view} title="/admin: chưa có đơn" wide>
        <div className="mx-auto max-w-[1000px]">
          <AdminOrders orders={[]} demo />
        </div>
      </Frame>
    </main>
  );
}
