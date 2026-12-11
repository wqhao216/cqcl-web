"use client";

// Batch QR1: hủy đơn Gói Tăng tốc chưa báo chuyển khoản (supply_check, awaiting_payment), dùng chung cho màn QR,
// danh sách đơn ở /pricing và dải đơn ở trang Form của tôi. Bấm "Hủy đơn" đổi tại chỗ thành khối xác nhận
// (không dùng window.confirm). Database kiểm lại trạng thái ở fn_cancel_boost_order; hủy không đụng xu hay tiền.
// Đóng màn QR KHÔNG hủy đơn: hủy chỉ đi qua nút ở đây.
import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import { useEffect, useState } from "react";
import { createClient } from "@/lib/supabase/client";
import { rpc } from "@/lib/cqcl";
import { boostErrorText, effectiveStatus, type BoostOrder } from "@/lib/boost";
import { cn } from "@/lib/utils";

/** Sự kiện trình duyệt để bảng mua (BuySheet) trên cùng trang biết đơn vừa bị hủy hoặc cần mở lại mã QR. */
export const ORDER_CANCELLED_EVENT = "fillback:order-cancelled";
export const ORDER_OPEN_EVENT = "fillback:order-open";

export function CancelOrderButton({
  order,
  onCancelled,
  label = "Hủy đơn",
  prominent,
  demo,
  className,
}: {
  order: BoostOrder;
  /** Có thì gọi với đơn đã hủy; không có thì đọc lại trang (router.refresh). */
  onCancelled?: (o: BoostOrder) => void;
  label?: string;
  /** Nút viền nổi bật (khi người dùng chọn số gói khác đơn đang mở) thay cho nút chữ. */
  prominent?: boolean;
  demo?: boolean;
  className?: string;
}) {
  const router = useRouter();
  const [ask, setAsk] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function cancel() {
    if (busy) return;
    setBusy(true);
    setError(null);
    try {
      const o = demo ? { ...order, status: "cancelled" as const } : await rpc<BoostOrder>(createClient(), "fn_cancel_boost_order", { p_order_id: order.id });
      window.dispatchEvent(new CustomEvent(ORDER_CANCELLED_EVENT, { detail: o.id }));
      setAsk(false);
      if (onCancelled) onCancelled(o);
      if (!demo) router.refresh();
    } catch (e) {
      setError(boostErrorText(e, "cancel"));
      if (!demo) router.refresh();
    } finally {
      setBusy(false);
    }
  }

  if (!ask) {
    return (
      <span className={cn("inline-flex flex-col gap-1", className)}>
        <button
          type="button"
          onClick={() => setAsk(true)}
          className={
            prominent
              ? "press inline-flex h-11 w-full items-center justify-center rounded-full border-2 border-foreground bg-card px-5 text-[15px] font-semibold"
              : "inline-flex min-h-11 items-center px-1 text-sm font-semibold text-muted-foreground underline underline-offset-2"
          }
        >
          {label}
        </button>
        {error && (
          <span role="alert" className="t-foot text-destructive">
            {error}
          </span>
        )}
      </span>
    );
  }

  return (
    <div role="group" aria-label="Xác nhận hủy đơn" className={cn("w-full space-y-3 rounded-2xl bg-warning-soft px-4 py-3", className)}>
      <p className="t-sub">
        <b>Hủy đơn này?</b> Nếu bạn đã chuyển khoản rồi thì đừng hủy, hãy bấm Tôi đã chuyển khoản.
      </p>
      {error && (
        <p role="alert" className="t-foot text-destructive">
          {error}
        </p>
      )}
      <div className="flex gap-2">
        <button
          type="button"
          disabled={busy}
          onClick={() => {
            setAsk(false);
            setError(null);
          }}
          className="press h-11 flex-1 rounded-full border border-border bg-card text-[15px] font-semibold disabled:opacity-50"
        >
          Giữ đơn
        </button>
        <button
          type="button"
          disabled={busy}
          onClick={cancel}
          className="press h-11 flex-1 rounded-full bg-destructive text-[15px] font-semibold text-white disabled:opacity-50"
        >
          {busy ? "Đang hủy..." : "Hủy đơn"}
        </button>
      </div>
    </div>
  );
}

/**
 * Nút của một đơn trong danh sách (OrderList, OrderStrip): "Mở lại mã QR" khi QR còn hạn và "Hủy đơn" khi chưa báo
 * chuyển khoản. Đồng hồ chạy trong trình duyệt nên QR vừa hết hạn là nút biến mất, không chờ tác vụ định kỳ.
 * Đang ở /pricing thì "Mở lại mã QR" mở lại bảng mua tại chỗ (link cùng địa chỉ không mở lại được bảng đã đóng).
 */
export function OrderActions({ order, size = "md", now: fixedNow }: { order: BoostOrder; size?: "sm" | "md"; now?: number }) {
  const pathname = usePathname();
  const [now, setNow] = useState<number | null>(fixedNow ?? null);
  useEffect(() => {
    if (fixedNow) return;
    setNow(Date.now());
    const t = setInterval(() => setNow(Date.now()), 15_000);
    return () => clearInterval(t);
  }, [fixedNow]);

  // Trước khi có đồng hồ (lần vẽ đầu ở máy chủ) dùng trạng thái database; trang máy chủ đã lọc theo giờ lúc vẽ.
  const st = now === null ? order.status : effectiveStatus(order, now);
  if (st !== "awaiting_payment" && st !== "supply_check") return null;

  return (
    <div className="flex flex-wrap items-center gap-x-3 gap-y-2">
      {st === "awaiting_payment" && (
        <Link
          href={`/pricing?order=${order.id}`}
          onClick={(e) => {
            if (pathname !== "/pricing") return;
            e.preventDefault();
            window.dispatchEvent(new CustomEvent(ORDER_OPEN_EVENT, { detail: order }));
          }}
          className={cn(
            "press inline-flex items-center rounded-full bg-primary px-4 font-semibold text-primary-foreground",
            size === "sm" ? "h-9 text-[13px]" : "h-10 text-sm",
          )}
        >
          Mở lại mã QR
        </Link>
      )}
      <CancelOrderButton order={order} />
    </div>
  );
}
