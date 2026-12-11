"use client";

// Batch B1b, bước E3 (Product Document): mã VietQR của MỘT đơn, số tiền và nội dung lấy từ đơn database trả về.
// Mã hiệu lực 25 phút (Batch QR1, app_config.boost_qr_minutes): đếm ngược tới qr_expires_at, hết giờ thì ẩn nút chuyển
// khoản và hiện "Tạo đơn mới". Bấm "Tôi đã chuyển khoản" gọi fn_mark_order_paid; bấm lại không đổi gì (database giữ
// nguyên đơn đang chờ xác nhận). QR1: "Để sau" chỉ đóng bảng, đơn vẫn còn; "Hủy đơn này" có bước xác nhận tại chỗ.
// demo = trang /dev/b1b, không gọi database.
import { useEffect, useState } from "react";
import { CancelOrderButton } from "@/components/boost/cancel-order";
import { createClient } from "@/lib/supabase/client";
import { rpc, vnd } from "@/lib/cqcl";
import {
  BANK,
  BOOST_SUPPORT_EMAIL,
  REFUND_POLICY_HREF,
  boostErrorText,
  payeeNote,
  secondsLeft,
  vietqrUrl,
  type Bank,
  type BoostOrder,
} from "@/lib/boost";

export function CopyText({ value, label, mono }: { value: string; label: string; mono?: boolean }) {
  const [ok, setOk] = useState(false);
  return (
    <div className="flex items-center justify-between gap-3 py-2.5">
      <span className="t-foot c2 flex-none">{label}</span>
      <span className="flex min-w-0 items-center gap-2">
        <b className={`truncate text-[15px] ${mono ? "font-mono" : ""}`}>{value || "Chưa cập nhật"}</b>
        {value && (
          <button
            type="button"
            className="t-cap flex-none rounded-full bg-muted px-2.5 py-1 font-semibold"
            onClick={async () => {
              try {
                await navigator.clipboard.writeText(value);
                setOk(true);
                setTimeout(() => setOk(false), 1500);
              } catch {
                window.prompt("Sao chép:", value);
              }
            }}
          >
            {ok ? "Đã chép" : "Chép"}
          </button>
        )}
      </span>
    </div>
  );
}

/** Batch B2: link tới Chính sách thanh toán và hoàn tiền, đặt ngay dưới nút xác nhận đơn và nút đã chuyển khoản. */
export function PolicyNote() {
  return (
    <p className="t-cap c2 text-center">
      Trước khi chuyển khoản, xem{" "}
      <a href={REFUND_POLICY_HREF} target="_blank" rel="noopener" className="font-semibold text-foreground underline underline-offset-2">
        Chính sách thanh toán và hoàn tiền
      </a>
      .
    </p>
  );
}

/** Dưới 1 giờ: mm:ss (ví dụ 24:59). Từ 1 giờ trở lên (khi Hạo hoàn tác về 1440 phút): h:mm:ss. */
function clock(sec: number): string {
  const h = Math.floor(sec / 3600);
  const m = Math.floor((sec % 3600) / 60);
  const s = sec % 60;
  const mmss = `${String(m).padStart(2, "0")}:${String(s).padStart(2, "0")}`;
  return h > 0 ? `${h}:${mmss}` : mmss;
}

export function OrderPay({
  order,
  onChange,
  bank = BANK,
  demo,
  now: fixedNow,
  existing,
  chosenPacks,
  onClose,
  onNew,
}: {
  order: BoostOrder;
  /** Nhận đơn mới sau khi báo chuyển khoản hoặc hủy (đơn hủy có status "cancelled"). */
  onChange: (o: BoostOrder) => void;
  bank?: Bank;
  demo?: boolean;
  /** Chỉ dùng cho trang /dev/b1b: cố định đồng hồ để ảnh chụp ổn định. */
  now?: number;
  /** Database trả lại đơn đang chờ thay vì tạo đơn mới (fn_create_boost_order, cờ existing). */
  existing?: boolean;
  /** Số gói người dùng vừa chọn trước khi bấm Tiếp tục (so với order.packs khi existing). */
  chosenPacks?: number;
  /** "Để sau": chỉ đóng bảng, không hủy đơn. Không có thì không hiện nút (trang minh họa). */
  onClose?: () => void;
  /** QR hết hạn: quay về bước chọn gói để tạo đơn mới. */
  onNew?: () => void;
}) {
  const [now, setNow] = useState<number | null>(fixedNow ?? null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (fixedNow) return;
    setNow(Date.now());
    const t = setInterval(() => setNow(Date.now()), 1000);
    return () => clearInterval(t);
  }, [fixedNow]);

  const left = now === null ? null : secondsLeft(order.qr_expires_at, now);
  const expired = left !== null && left <= 0;
  const qr = vietqrUrl(order, bank);
  // Batch PG: thiếu biến BANK (kể cả trang minh họa) thì không hiện thẻ, để không có tên rỗng
  const payee = payeeNote(bank);

  async function markPaid() {
    if (busy || expired) return;
    setBusy(true);
    setError(null);
    try {
      if (demo) {
        onChange({ ...order, status: "awaiting_confirm" });
        return;
      }
      onChange(await rpc<BoostOrder>(createClient(), "fn_mark_order_paid", { p_order_id: order.id }));
    } catch (e) {
      setError(boostErrorText(e, "mark_paid"));
    } finally {
      setBusy(false);
    }
  }

  const packsDiffer = !!existing && chosenPacks !== undefined && chosenPacks !== order.packs;

  return (
    <div className="space-y-4">
      {existing && !expired && (
        <div className="t-foot space-y-3 rounded-2xl bg-peri-soft px-4 py-3">
          <p>Form này đang có một đơn chờ chuyển khoản, Fillback mở lại đơn đó.</p>
          {packsDiffer && (
            <>
              <p>
                Bạn chọn {chosenPacks} gói nhưng đơn đang mở là {order.packs} gói. Hủy đơn này để chọn lại số gói.
              </p>
              <CancelOrderButton order={order} onCancelled={onChange} label="Hủy đơn này" prominent demo={demo} />
            </>
          )}
        </div>
      )}
      <div className="space-y-1">
        <p className="t-t2">Chuyển khoản {vnd(order.amount_vnd)}</p>
        <p className="t-sub c2">
          {order.packs} gói · {order.turns} lượt cho form “{order.survey_title ?? "của bạn"}”. Quét mã bằng app ngân hàng, số tiền và
          nội dung đã điền sẵn.
        </p>
      </div>
      {qr && demo ? (
        <div className="mx-auto flex aspect-square w-full max-w-[260px] items-center justify-center rounded-2xl border-2 border-dashed border-border bg-white text-center">
          <span className="t-foot c2 px-6">Ảnh VietQR thật hiện ở đây (trang minh họa không tạo mã)</span>
        </div>
      ) : qr ? (
        // eslint-disable-next-line @next/next/no-img-element
        <img
          src={qr}
          alt={`Mã QR chuyển ${vnd(order.amount_vnd)}, nội dung ${order.transfer_code}`}
          className={`mx-auto aspect-square w-full max-w-[260px] rounded-2xl bg-white object-contain ${expired ? "opacity-30" : ""}`}
        />
      ) : (
        <p className="t-foot rounded-2xl bg-warning-soft px-4 py-3">
          Chưa có tài khoản nhận tiền nên chưa hiện được mã QR. Bạn đừng chuyển khoản, nhóm Fillback sẽ liên hệ.
        </p>
      )}
      <p role="timer" className={`t-sub text-center font-semibold ${expired ? "text-destructive" : ""}`}>
        {left === null ? " " : expired ? "Mã QR đã hết hạn" : `Mã còn hiệu lực ${clock(left)}`}
      </p>
      <div className="divide-y divide-border rounded-2xl bg-muted/50 px-4">
        <CopyText label="Ngân hàng" value={bank.name} />
        <CopyText label="Số tài khoản" value={bank.account} />
        <CopyText label="Chủ tài khoản" value={bank.holder} />
        <CopyText label="Số tiền" value={String(order.amount_vnd)} />
        <CopyText label="Nội dung" value={order.transfer_code ?? ""} mono />
      </div>
      {payee && (
        <div className="t-foot space-y-1 rounded-2xl bg-warning-soft px-4 py-3">
          <p>{payee}</p>
          <p>
            Tên chủ tài khoản trong app ngân hàng phải là <b>{bank.holder}</b>. Khác tên thì đừng chuyển và báo {BOOST_SUPPORT_EMAIL}.
          </p>
        </div>
      )}
      <p className="t-cap c2">
        Ghi đúng nội dung <b className="font-mono text-foreground">{order.transfer_code}</b> và đúng số tiền để Fillback nhận ra đơn. Mỗi đơn có một
        nội dung riêng, không dùng lại cho đơn khác.
      </p>
      {expired && (
        <p className="t-foot rounded-2xl bg-muted px-4 py-3">
          Nếu bạn đã chuyển khoản, gửi mã <b className="font-mono">{order.transfer_code}</b> tới {BOOST_SUPPORT_EMAIL} để được hoàn tiền. Nếu chưa,
          tạo đơn mới.
        </p>
      )}
      {error && (
        <p role="alert" className="t-sub rounded-2xl bg-destructive/10 px-4 py-3 text-destructive">
          {error}
        </p>
      )}
      {expired ? (
        onNew && (
          <button
            type="button"
            onClick={onNew}
            className="press h-12 w-full rounded-full bg-primary text-[15px] font-semibold text-primary-foreground"
          >
            Tạo đơn mới
          </button>
        )
      ) : (
        <>
          <button
            type="button"
            disabled={busy || !qr}
            onClick={markPaid}
            className="press h-12 w-full rounded-full bg-primary text-[15px] font-semibold text-primary-foreground disabled:opacity-50"
          >
            {busy ? "Đang gửi..." : "Tôi đã chuyển khoản"}
          </button>
          {onClose && (
            <button
              type="button"
              onClick={onClose}
              className="press h-12 w-full rounded-full border border-border bg-card text-[15px] font-semibold"
            >
              Để sau
            </button>
          )}
          {!packsDiffer && (
            <div className="flex justify-center">
              <CancelOrderButton order={order} onCancelled={onChange} label="Hủy đơn này" demo={demo} className="items-center" />
            </div>
          )}
        </>
      )}
      <PolicyNote />
    </div>
  );
}
