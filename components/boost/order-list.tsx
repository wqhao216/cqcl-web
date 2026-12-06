// Batch B1b: đơn Gói Tăng tốc của người mua (fn_my_boost_orders). Không có nút gọi database ở đây:
// đơn đang chờ chuyển khoản có link mở lại mã QR trên /pricing (bảng mua đọc lại đơn từ database).
import Link from "next/link";
import { formatDate, vnd } from "@/lib/cqcl";
import { ORDER_STATUS, buyerNote, type BoostOrder } from "@/lib/boost";

export function OrderProgress({ o }: { o: BoostOrder }) {
  const done = o.delivered_turns ?? o.accepted_turns;
  const pct = o.turns ? Math.min(100, Math.round((done / o.turns) * 100)) : 0;
  return (
    <div className="space-y-1">
      <div className="flex items-baseline justify-between gap-2 text-sm">
        <span>
          <b className="font-extrabold">{done}</b>
          <span className="c2">/{o.turns} lượt Tăng tốc được chấp nhận</span>
        </span>
        {o.status === "delivering" && o.slots_left != null && <span className="t-cap c2">còn {o.slots_left} suất</span>}
      </div>
      <div className="h-2 overflow-hidden rounded-full bg-muted">
        <div className="h-full rounded-full bg-butter" style={{ width: `${pct}%` }} />
      </div>
    </div>
  );
}

const SHOW_PROGRESS = ["delivering", "awaiting_settlement", "refund_due", "completed"];

export function OrderList({ orders, title = "Đơn Gói Tăng tốc của bạn" }: { orders: BoostOrder[]; title?: string }) {
  if (!orders.length) return null;
  return (
    <section id="orders" data-tour="goi-don" className="card-soft space-y-2 p-5 sm:p-6">
      <h2 className="t-hl">{title}</h2>
      <ul className="divide-y divide-border">
        {orders.map((o) => {
          const st = ORDER_STATUS[o.status] ?? { label: o.status, chip: "bg-muted" };
          return (
            <li key={o.id} className="space-y-2 py-3">
              <div className="flex flex-wrap items-start justify-between gap-2">
                <span className="min-w-0">
                  <span className="block text-[15px] font-semibold">
                    {o.packs} gói · {o.turns} lượt · {vnd(o.amount_vnd)}
                  </span>
                  <span className="t-foot c2 block">
                    {o.survey_title ?? "Form"} · tạo {formatDate(o.created_at)}
                  </span>
                </span>
                <span className={`t-cap flex-none rounded-full px-2.5 py-1 ${st.chip}`}>{st.label}</span>
              </div>
              {SHOW_PROGRESS.includes(o.status) && <OrderProgress o={o} />}
              <p className="t-foot c2">{buyerNote(o)}</p>
              {o.status === "awaiting_payment" && (
                <Link
                  href={`/pricing?order=${o.id}`}
                  className="press inline-flex h-10 items-center rounded-full bg-primary px-4 text-sm font-semibold text-primary-foreground"
                >
                  Mở lại mã QR
                </Link>
              )}
            </li>
          );
        })}
      </ul>
    </section>
  );
}

/** Dải trên thẻ form của người đăng (Product Document E5: theo dõi tiến độ ở trang Bài của tôi).
 *  Hiện đơn còn mở và đơn kết thúc gần nhất; form chưa có đơn thì không hiện gì. */
export function OrderStrip({ orders }: { orders: BoostOrder[] }) {
  if (!orders.length) return null;
  const open = orders.filter((o) => !["supply_failed", "payment_expired", "completed"].includes(o.status));
  const list = open.length ? open : orders.slice(0, 1);
  return (
    <div className="space-y-3 rounded-2xl bg-butter-soft p-4">
      {list.map((o) => {
        const st = ORDER_STATUS[o.status] ?? { label: o.status, chip: "bg-muted" };
        return (
          <div key={o.id} className="space-y-2">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <span className="text-sm font-bold">
                Gói Tăng tốc · {o.packs} gói · {o.turns} lượt
              </span>
              <span className={`t-cap rounded-full px-2.5 py-1 ${st.chip}`}>{st.label}</span>
            </div>
            {SHOW_PROGRESS.includes(o.status) && <OrderProgress o={o} />}
            <p className="t-foot c2">{buyerNote(o)}</p>
            {o.status === "awaiting_payment" && (
              <Link
                href={`/pricing?order=${o.id}`}
                className="press inline-flex h-9 items-center rounded-full bg-primary px-4 text-[13px] font-semibold text-primary-foreground"
              >
                Mở lại mã QR
              </Link>
            )}
          </div>
        );
      })}
    </div>
  );
}
