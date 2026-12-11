"use client";

// Batch B1b: mua Gói Tăng tốc cho MỘT form (Product Document 4.4, bước E1 đến E4).
// E1 chọn form và số gói, xem trước số lượt, giá, mức xu, thời gian giao, chính sách hoàn tiền.
// "Tiếp tục" gọi fn_create_boost_order: database tính cung, kiểm trần 5 gói, cấp mã QR hoặc chờ quản trị kiểm tra cung.
// Bấm lại khi còn đơn dở của cùng form thì database trả lại đơn đó (existing), không tạo đơn mới.
// Thiếu tài khoản nhận tiền (4 biến NEXT_PUBLIC_BANK_*) thì khóa nút mua. Cờ NEXT_PUBLIC_PAID_ENABLED tắt thì không hiện bảng mua.
// Batch QR1: lớp phủ có nút X luôn thấy ở đầu bảng, đóng bằng Esc hoặc bấm nền, khóa cuộn trang khi mở. Đóng KHÔNG hủy đơn.
// Hủy đơn (CancelOrderButton) xong thì quay về bước chọn gói. Đơn trả lại (existing) có dòng giải thích, chọn số gói khác
// thì gợi ý hủy để chọn lại.
import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useRef, useState } from "react";
import { Formi } from "@/components/brand/formi";
import { CancelOrderButton, ORDER_CANCELLED_EVENT, ORDER_OPEN_EVENT } from "@/components/boost/cancel-order";
import { OrderPay, PolicyNote } from "@/components/boost/order-pay";
import { createClient } from "@/lib/supabase/client";
import { LENGTH_TIERS, MAX_PACKS, PACK_PRICE, PAID_ENABLED, errorCode, formatDate, packTurns, rpc, vnd } from "@/lib/cqcl";
import {
  BANK,
  COURSE_PROJECT_NOTE,
  ORDER_STATUS,
  REFUND_POLICY_HREF,
  BOOST_SUPPORT_EMAIL,
  bankReady,
  boostErrorText,
  buyerNote,
  canCancel,
  isComingSoonError,
  type Bank,
  type BoostOrder,
} from "@/lib/boost";
import { cn } from "@/lib/utils";

export type BuyForm = { id: string; title: string | null; points: number; status: string; deadline: string | null };

const BTN = "press inline-flex h-12 w-full items-center justify-center rounded-full px-6 text-[15px] font-semibold disabled:opacity-50";

export function BuySheet({
  loggedIn,
  forms,
  defaultFormId,
  defaultPacks = 1,
  defaultOpen = false,
  initialOrder = null,
  bank = BANK,
  paidEnabled = PAID_ENABLED,
  inline,
  demo,
  now,
}: {
  loggedIn: boolean;
  forms: BuyForm[];
  defaultFormId?: string;
  defaultPacks?: number;
  defaultOpen?: boolean;
  initialOrder?: BoostOrder | null;
  bank?: Bank;
  paidEnabled?: boolean;
  /** Trang /dev/b1b: hiện nội dung tại chỗ, không mở lớp phủ. */
  inline?: boolean;
  /** Trang /dev/b1b: không gọi database. */
  demo?: { create?: () => BoostOrder | Error; state?: "cap" | "soon" | "error"; error?: string };
  now?: number;
}) {
  const [open, setOpen] = useState(defaultOpen || !!initialOrder || !!inline);
  const [formId, setFormId] = useState(
    defaultFormId && forms.some((f) => f.id === defaultFormId) ? defaultFormId : (forms[0]?.id ?? ""),
  );
  const [packs, setPacks] = useState(Math.min(MAX_PACKS, Math.max(1, defaultPacks)));
  const [order, setOrder] = useState<BoostOrder | null>(initialOrder);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(demo?.state === "error" ? (demo.error ?? null) : null);
  const [cap, setCap] = useState(demo?.state === "cap");
  const [soon, setSoon] = useState(demo?.state === "soon");
  // QR1: mã chuyển khoản của đơn vừa hủy, để người lỡ chuyển khoản biết gửi mã nào khi xin hoàn
  const [cancelledCode, setCancelledCode] = useState<string | null>(null);
  const router = useRouter();
  const overlay = open && !inline;
  const panel = useRef<HTMLDivElement>(null);
  const step = order ? `${order.id}:${order.status}` : "pick";

  // QR1: đổi bước (hủy đơn, tạo đơn mới, mở lại mã QR) thì cuộn bảng lên đầu để thấy dòng báo mới
  useEffect(() => {
    panel.current?.scrollTo({ top: 0 });
  }, [step]);

  // QR1: Esc đóng bảng, khóa cuộn trang phía sau khi bảng mở
  useEffect(() => {
    if (!overlay) return;
    const prev = document.body.style.overflow;
    document.body.style.overflow = "hidden";
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") setOpen(false);
    };
    window.addEventListener("keydown", onKey);
    return () => {
      document.body.style.overflow = prev;
      window.removeEventListener("keydown", onKey);
    };
  }, [overlay]);

  // QR1: "Mở lại mã QR" ở danh sách đơn cùng trang mở lại bảng này; đơn bị hủy ở chỗ khác thì bỏ khỏi bảng
  useEffect(() => {
    if (inline) return;
    const onOpen = (e: Event) => {
      const o = (e as CustomEvent<BoostOrder>).detail;
      if (!o) return;
      setOrder(o);
      setCancelledCode(null);
      setOpen(true);
    };
    const onCancel = (e: Event) => {
      const id = (e as CustomEvent<string>).detail;
      setOrder((cur) => (cur && cur.id === id ? null : cur));
    };
    window.addEventListener(ORDER_OPEN_EVENT, onOpen);
    window.addEventListener(ORDER_CANCELLED_EVENT, onCancel);
    return () => {
      window.removeEventListener(ORDER_OPEN_EVENT, onOpen);
      window.removeEventListener(ORDER_CANCELLED_EVENT, onCancel);
    };
  }, [inline]);

  if (!paidEnabled) return null;

  if (!loggedIn) {
    return (
      <Link href="/login?next=/pricing" className={cn(BTN, "bg-primary text-primary-foreground")}>
        Đăng nhập để mua
      </Link>
    );
  }

  const ready = bankReady(bank);
  if (!ready && !order) {
    return (
      <div className="space-y-1.5">
        <button type="button" disabled aria-disabled="true" className={cn(BTN, "cursor-not-allowed bg-primary text-primary-foreground")}>
          Mua Gói Tăng tốc
        </button>
        <p className="t-cap c2 text-center">Chưa có tài khoản nhận tiền nên chưa mở bán. Fillback sẽ mở nút này khi cập nhật xong.</p>
      </div>
    );
  }

  const form = forms.find((f) => f.id === formId);
  const tier = LENGTH_TIERS[Math.max(0, (form?.points ?? 1) - 1)];
  const perPack = packTurns(form?.points);
  const unit = PACK_PRICE / perPack;

  async function create() {
    if (busy || !formId) return;
    setBusy(true);
    setError(null);
    setCap(false);
    try {
      if (demo?.create) {
        const r = demo.create();
        if (r instanceof Error) throw r;
        setOrder(r);
        return;
      }
      setCancelledCode(null);
      setOrder(await rpc<BoostOrder>(createClient(), "fn_create_boost_order", { p_survey_id: formId, p_packs: packs }));
    } catch (e) {
      if (isComingSoonError(e)) setSoon(true);
      else if (errorCode(e) === "FB023") setCap(true);
      else setError(boostErrorText(e, "create"));
    } finally {
      setBusy(false);
    }
  }

  function close() {
    if (inline) return;
    setOpen(false);
  }

  /** Đơn đổi sau khi báo chuyển khoản hoặc hủy. Hủy xong quay về bước chọn gói (giữ số gói người dùng vừa chọn). */
  function changeOrder(o: BoostOrder) {
    if (o.status === "cancelled") {
      setCancelledCode(order?.transfer_code ?? null);
      setOrder(null);
      setError(null);
      if (!demo) router.refresh();
      return;
    }
    setOrder(o);
  }

  /** QR hết hạn: về bước chọn gói để tạo đơn mới (đơn cũ tác vụ định kỳ tự chuyển Hết hạn). */
  function startOver() {
    setOrder(null);
    setCancelledCode(null);
    setError(null);
    if (!demo) router.refresh();
  }

  const body = soon ? (
    <div className="flex flex-col items-center gap-3 py-2 text-center">
      <Formi state="wait" size={96} />
      <p className="t-hl">Gói Tăng tốc sắp mở</p>
      <p className="t-sub c2">Fillback chưa nhận đơn lúc này. Bạn quay lại sau nhé.</p>
    </div>
  ) : order ? (
    order.status === "awaiting_payment" ? (
      <OrderPay
        order={order}
        onChange={changeOrder}
        bank={bank}
        demo={!!demo}
        now={now}
        existing={order.existing}
        chosenPacks={order.existing ? packs : undefined}
        onClose={inline ? undefined : close}
        onNew={startOver}
      />
    ) : (
      <div className="space-y-4">
        <div className="flex flex-col items-center gap-3 pt-2 text-center">
          <Formi state={order.status === "supply_failed" ? "idle" : "wait"} size={88} />
          <span className={`t-cap rounded-full px-2.5 py-1 ${ORDER_STATUS[order.status].chip}`}>{ORDER_STATUS[order.status].label}</span>
          <p className="t-hl">
            {order.packs} gói · {order.turns} lượt · {vnd(order.amount_vnd)}
          </p>
          <p className="t-sub c2">{buyerNote(order)}</p>
          {order.existing && <p className="t-cap c2">Form này đang có một đơn chưa xong, Fillback mở lại đơn đó.</p>}
          {order.existing && order.status === "supply_check" && order.packs !== packs && (
            <p className="t-cap c2">
              Bạn chọn {packs} gói nhưng đơn đang mở là {order.packs} gói. Hủy đơn này để chọn lại số gói.
            </p>
          )}
          {order.status === "awaiting_confirm" && order.transfer_code && (
            <p className="t-cap c2">
              Mã chuyển khoản <b className="font-mono text-foreground">{order.transfer_code}</b>
            </p>
          )}
        </div>
        <div className="flex gap-2">
          {order.status === "supply_failed" && (
            <button
              type="button"
              onClick={() => {
                setPacks(Math.max(1, Math.min(packs, order.packs) - 1));
                setOrder(null);
              }}
              className={cn(BTN, "border border-border bg-card")}
            >
              Chọn lại số gói
            </button>
          )}
          {!inline && (
            <button type="button" onClick={close} className={cn(BTN, "bg-primary text-primary-foreground")}>
              Đóng
            </button>
          )}
        </div>
        {canCancel(order) && (
          <div className="flex justify-center">
            <CancelOrderButton order={order} onCancelled={changeOrder} label="Hủy đơn này" demo={!!demo} className="items-center" />
          </div>
        )}
      </div>
    )
  ) : forms.length === 0 ? (
    <div className="flex flex-col items-center gap-3 py-2 text-center">
      <Formi state="idle" size={96} />
      <p className="t-hl">Chưa có form để mua gói</p>
      <p className="t-sub c2">Gói Tăng tốc mua lượt cho form đang mở hoặc tạm dừng, còn hạn chót. Đăng form và chờ duyệt trước rồi quay lại.</p>
      <Link href="/poster/surveys/new" className="press inline-flex h-11 items-center rounded-full bg-primary px-6 text-[15px] font-semibold text-primary-foreground">
        Đăng form
      </Link>
    </div>
  ) : (
    <>
      <p className="t-t2">Mua Gói Tăng tốc</p>
      {cancelledCode !== null && (
        <p role="status" className="t-foot rounded-2xl bg-muted px-4 py-3">
          Đã hủy đơn{cancelledCode ? <> có mã chuyển khoản <b className="font-mono">{cancelledCode}</b></> : null}, bạn không mất tiền. Nếu lỡ
          chuyển khoản, gửi mã đó tới {BOOST_SUPPORT_EMAIL} để được hoàn. Chọn lại số gói bên dưới.
        </p>
      )}
      <label className="block space-y-1.5">
        <span className="text-[15px] font-bold">Cho form nào?</span>
        <select
          value={formId}
          onChange={(e) => setFormId(e.target.value)}
          className="h-12 w-full rounded-2xl border border-input bg-card px-4 text-[15px]"
        >
          {forms.map((f) => (
            <option key={f.id} value={f.id}>
              {f.title ?? "Form chưa đặt tên"}
            </option>
          ))}
        </select>
        <span className="t-cap c2 block">
          Form {tier.name} ({tier.range}) · mỗi gói <b>{perPack} lượt</b> · hạn chót {formatDate(form?.deadline)}
        </span>
      </label>
      <div className="space-y-1.5">
        <span className="text-[15px] font-bold">Số gói</span>
        <div className="flex items-center gap-3">
          <button
            type="button"
            aria-label="Bớt một gói"
            disabled={packs <= 1}
            onClick={() => setPacks(packs - 1)}
            className="press h-11 w-11 rounded-full border border-border bg-card text-xl font-bold disabled:opacity-40"
          >
            −
          </button>
          <span className="w-10 text-center text-2xl font-extrabold tabular-nums">{packs}</span>
          <button
            type="button"
            aria-label="Thêm một gói"
            disabled={packs >= MAX_PACKS}
            onClick={() => setPacks(packs + 1)}
            className="press h-11 w-11 rounded-full border border-border bg-card text-xl font-bold disabled:opacity-40"
          >
            +
          </button>
        </div>
      </div>
      <div className="space-y-2 rounded-2xl bg-butter-soft px-4 py-3">
        <p className="flex items-baseline justify-between gap-3">
          <span className="text-[15px]">
            <b className="text-xl font-extrabold">{packs * perPack} lượt</b> đã xác minh
          </span>
          <b className="text-xl font-extrabold">{vnd(packs * PACK_PRICE)}</b>
        </p>
        <ul className="t-cap c2 list-disc space-y-1 pl-4">
          <li>
            Người điền nhận {tier.points * 2} xu mỗi lượt (gấp đôi mức {tier.name}), form được xếp xen kẽ với form khác trong danh sách Khám phá.
          </li>
          <li>Giao lượt tối đa 7 ngày kể từ khi Fillback xác nhận chuyển khoản, không quá hạn chót của form.</li>
          <li>Lượt không giao được hoàn tiền theo đơn giá {vnd(unit)} mỗi lượt, vào tài khoản bạn đã chuyển.</li>
          <li>Fillback chỉ bán khi đủ người phù hợp; số tiền chính thức hiện ở bước sau.</li>
        </ul>
      </div>
      {cap && (
        <p role="alert" className="t-sub rounded-2xl bg-warning-soft px-4 py-3">
          Hệ thống đang giao đủ số gói Tăng tốc cho phép, chưa nhận thêm đơn. Bạn thử lại sau nhé.
        </p>
      )}
      {error && (
        <p role="alert" className="t-sub rounded-2xl bg-destructive/10 px-4 py-3 text-destructive">
          {error}
        </p>
      )}
      {/* Batch PG: nói rõ dự án môn học ngay chỗ tạo đơn (điều kiện giảng viên, Bảng 16) */}
      <p className="t-cap c2">
        {COURSE_PROJECT_NOTE}{" "}
        <a href={REFUND_POLICY_HREF} target="_blank" rel="noopener" className="font-semibold text-foreground underline underline-offset-2">
          Chính sách hoàn tiền
        </a>
      </p>
      <div className="flex gap-2">
        {!inline && (
          <button type="button" onClick={close} className={cn(BTN, "border border-border bg-card")}>
            Để sau
          </button>
        )}
        <button
          type="button"
          disabled={busy || !formId}
          onClick={create}
          className={cn(BTN, "bg-primary text-primary-foreground")}
        >
          {busy ? "Đang kiểm tra..." : "Tiếp tục"}
        </button>
      </div>
      <PolicyNote />
    </>
  );

  if (inline) return <div className="card-soft w-full max-w-[460px] space-y-4 p-6">{body}</div>;

  return (
    <>
      <button type="button" className={cn(BTN, "bg-primary text-primary-foreground")} onClick={() => setOpen(true)}>
        Mua Gói Tăng tốc
      </button>
      {open && (
        <div
          className="fixed inset-0 z-50 flex items-end justify-center bg-black/30 p-3 sm:items-center"
          role="dialog"
          aria-modal="true"
          aria-label="Mua Gói Tăng tốc"
          onClick={close}
        >
          <div
            ref={panel}
            className="card-soft max-h-[92vh] w-full max-w-[460px] space-y-4 overflow-y-auto overscroll-contain px-6 pb-6"
            onClick={(e) => e.stopPropagation()}
          >
            {/* QR1: nút X luôn thấy khi cuộn trên điện thoại. Chỉ đóng bảng, không hủy đơn. */}
            <div className="sticky top-0 z-10 -mx-6 flex justify-end bg-card/95 px-2 pt-2 backdrop-blur">
              <button
                type="button"
                aria-label="Đóng"
                onClick={close}
                className="press flex h-11 w-11 items-center justify-center rounded-full text-muted-foreground hover:bg-muted hover:text-foreground"
              >
                <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" aria-hidden="true">
                  <path d="M6 6l12 12M18 6L6 18" />
                </svg>
              </button>
            </div>
            <div className="!mt-0 space-y-4">{body}</div>
          </div>
        </div>
      )}
    </>
  );
}
