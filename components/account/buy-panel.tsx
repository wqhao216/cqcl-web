"use client";

// Mua Gói Tăng tốc cho MỘT form: chọn form → chọn số gói → hiện mã QR và nội dung chuyển khoản → "Tôi đã chuyển khoản".
// Người mua chỉ thấy LƯỢT, không thấy xu. 1 gói = 45.000đ = 30 lượt Ngắn · 15 lượt Vừa · 10 lượt Dài. Tối đa 5 gói cho một form.
// Chỉ mua cho form đang chờ duyệt, đang chạy hoặc tạm dừng. NEXT_PUBLIC_PAID_ENABLED khác "true" thì hiện "Sắp mở".
// Thông tin ngân hàng đặt trong biến môi trường NEXT_PUBLIC_BANK_* (xem docs/design.md mục Premium).
import Link from "next/link";
import { useState } from "react";
import { Formi } from "@/components/brand/formi";
import { createClient } from "@/lib/supabase/client";
import { LENGTH_TIERS, MAX_PACKS, PACK_PRICE, PAID_ENABLED, packTurns, rpc, vnd } from "@/lib/cqcl";
import { cn } from "@/lib/utils";

export type BuyForm = { id: string; title: string | null; points: number; status: string };
type Request = { id: string; packs: number; turns: number; amount_vnd: number; transfer_code: string; status: string; survey_title: string | null };

const BANK = {
  id: process.env.NEXT_PUBLIC_BANK_ID ?? "",
  name: process.env.NEXT_PUBLIC_BANK_NAME ?? "",
  account: process.env.NEXT_PUBLIC_BANK_ACCOUNT ?? "",
  holder: process.env.NEXT_PUBLIC_BANK_HOLDER ?? "",
};

function CopyText({ value, label }: { value: string; label: string }) {
  const [ok, setOk] = useState(false);
  return (
    <div className="flex items-center justify-between gap-3 py-2.5">
      <span className="t-foot c2">{label}</span>
      <span className="flex min-w-0 items-center gap-2">
        <b className="truncate text-[15px]">{value || "Chưa cập nhật"}</b>
        {value && (
          <button
            type="button"
            className="t-cap rounded-full bg-muted px-2.5 py-1 font-semibold"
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

export function BuyPanel({
  loggedIn,
  forms,
  label = "Mua Gói Tăng tốc",
  primary,
  defaultFormId,
  defaultPacks = 1,
  defaultOpen = false,
}: {
  loggedIn: boolean;
  forms: BuyForm[];
  label?: string;
  primary?: boolean;
  defaultFormId?: string;
  defaultPacks?: number;
  defaultOpen?: boolean;
}) {
  const [open, setOpen] = useState(defaultOpen);
  const [formId, setFormId] = useState(defaultFormId && forms.some((f) => f.id === defaultFormId) ? defaultFormId : forms[0]?.id ?? "");
  const [packs, setPacks] = useState(Math.min(MAX_PACKS, Math.max(1, defaultPacks)));
  const [req, setReq] = useState<Request | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const btn = cn(
    "press inline-flex h-12 w-full items-center justify-center rounded-full px-6 text-[15px] font-semibold disabled:opacity-50",
    primary ? "bg-primary text-primary-foreground" : "border border-border bg-card",
  );

  // Pilot Free GO chưa thu tiền: chỉ hiện thẻ "Sắp mở"
  if (!PAID_ENABLED) {
    return (
      <div className="space-y-1.5">
        <button type="button" disabled className={cn(btn, "cursor-not-allowed")} aria-disabled="true">
          Sắp mở
        </button>
        <p className="t-cap c2 text-center">Gói Tăng tốc mở sau giai đoạn thử nghiệm miễn phí.</p>
      </div>
    );
  }

  if (!loggedIn) {
    return (
      <Link href="/login?next=/pricing" className={btn}>
        Đăng nhập để mua
      </Link>
    );
  }

  const form = forms.find((f) => f.id === formId);
  const tier = LENGTH_TIERS[Math.max(0, (form?.points ?? 1) - 1)];
  const perPack = packTurns(form?.points);

  async function create() {
    setBusy(true);
    setError(null);
    try {
      setReq(await rpc<Request>(createClient(), "fn_create_purchase_request", { p_survey_id: formId, p_packs: packs }));
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  async function markPaid() {
    if (!req) return;
    setBusy(true);
    setError(null);
    try {
      const r = await rpc<{ status: string }>(createClient(), "fn_mark_purchase_submitted", { p_id: req.id });
      setReq({ ...req, status: r.status });
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  const qr =
    req && BANK.id && BANK.account
      ? `https://img.vietqr.io/image/${BANK.id}-${BANK.account}-compact2.png?amount=${req.amount_vnd}&addInfo=${encodeURIComponent(req.transfer_code)}&accountName=${encodeURIComponent(BANK.holder)}`
      : null;

  return (
    <>
      <button type="button" className={btn} onClick={() => setOpen(true)}>
        {label}
      </button>
      {open && (
        <div className="fixed inset-0 z-50 flex items-end justify-center bg-black/30 p-3 sm:items-center" role="dialog" aria-modal="true" onClick={() => setOpen(false)}>
          <div className="card-soft max-h-[92vh] w-full max-w-[460px] space-y-4 overflow-y-auto p-6" onClick={(e) => e.stopPropagation()}>
            {!req ? (
              forms.length === 0 ? (
                <div className="flex flex-col items-center gap-3 py-2 text-center">
                  <Formi state="idle" size={96} />
                  <p className="t-hl">Chưa có form để mua gói</p>
                  <p className="t-sub c2">
                    Gói Tăng tốc mua lượt cho một form đang chờ duyệt, đang chạy hoặc tạm dừng. Vui lòng gửi duyệt form trước rồi quay lại mua.
                  </p>
                  <Link href="/poster/surveys/new" className="press inline-flex h-11 items-center rounded-full bg-primary px-6 text-[15px] font-semibold text-primary-foreground">
                    Đăng form
                  </Link>
                </div>
              ) : (
                <>
                  <p className="t-t2">Mua Gói Tăng tốc</p>
                  <label className="block space-y-1.5">
                    <span className="text-[15px] font-bold">Cho form nào?</span>
                    <select value={formId} onChange={(e) => setFormId(e.target.value)} className="h-12 w-full rounded-2xl border border-input bg-card px-4 text-[15px]">
                      {forms.map((f) => (
                        <option key={f.id} value={f.id}>
                          {f.title ?? "Form chưa đặt tên"}
                        </option>
                      ))}
                    </select>
                    <span className="t-cap c2 block">
                      Form {tier.name} ({tier.range}) · mỗi gói được <b>{perPack} lượt</b>
                    </span>
                  </label>
                  <div className="space-y-1.5">
                    <span className="text-[15px] font-bold">Số gói</span>
                    <div className="flex items-center gap-3">
                      <button type="button" aria-label="Bớt một gói" disabled={packs <= 1} onClick={() => setPacks(packs - 1)} className="press h-11 w-11 rounded-full border border-border bg-card text-xl font-bold disabled:opacity-40">
                        −
                      </button>
                      <span className="w-10 text-center text-2xl font-extrabold tabular-nums">{packs}</span>
                      <button type="button" aria-label="Thêm một gói" disabled={packs >= MAX_PACKS} onClick={() => setPacks(packs + 1)} className="press h-11 w-11 rounded-full border border-border bg-card text-xl font-bold disabled:opacity-40">
                        +
                      </button>
                    </div>
                  </div>
                  <div className="space-y-1 rounded-2xl bg-butter-soft px-4 py-3">
                    <p className="flex items-baseline justify-between">
                      <span className="text-[15px]">
                        <b className="text-xl font-extrabold">{packs * perPack} lượt</b> được duyệt
                      </span>
                      <b className="text-xl font-extrabold">{vnd(packs * PACK_PRICE)}</b>
                    </p>
                    <p className="t-cap c2">
                      Số lượt này được cộng thêm vào form và form được ưu tiên hiển thị.
                      Người điền nhận gấp đôi xu mỗi lượt nên form của bạn được điền nhanh hơn. Tối đa {MAX_PACKS} gói một form. Lượt nào
                      không có người, Fillback hoàn tiền phần đó.
                    </p>
                  </div>
                  {error && <p role="alert" className="t-sub rounded-2xl bg-destructive/10 px-4 py-3 text-destructive">{error}</p>}
                  <div className="flex gap-2">
                    <button type="button" onClick={() => setOpen(false)} className="press h-12 flex-1 rounded-full border border-border bg-card text-[15px] font-semibold">
                      Để sau
                    </button>
                    <button type="button" disabled={busy || !formId} onClick={create} className="press h-12 flex-1 rounded-full bg-primary text-[15px] font-semibold text-primary-foreground disabled:opacity-50">
                      {busy ? "Đang tạo..." : "Tiếp tục"}
                    </button>
                  </div>
                </>
              )
            ) : req.status === "submitted" ? (
              <div className="flex flex-col items-center gap-3 py-2 text-center">
                <Formi state="wait" size={96} />
                <p className="t-hl">Đã ghi nhận chuyển khoản</p>
                <p className="t-sub c2">
                  Nhóm Fillback kiểm tra tài khoản và mở {req.turns} lượt cho form “{req.survey_title ?? "của bạn"}” trong vòng 12 giờ. Mã đơn{" "}
                  <b className="font-mono text-foreground">{req.transfer_code}</b>.
                </p>
                <button type="button" onClick={() => setOpen(false)} className="press h-11 rounded-full bg-primary px-6 text-[15px] font-semibold text-primary-foreground">
                  Đóng
                </button>
              </div>
            ) : (
              <>
                <p className="t-t2">Chuyển khoản {vnd(req.amount_vnd)}</p>
                <p className="t-sub c2">
                  {req.packs} gói · {req.turns} lượt cho form “{req.survey_title ?? "của bạn"}”. Quét mã bằng app ngân hàng, số tiền và nội dung đã điền sẵn.
                </p>
                {qr ? (
                  // eslint-disable-next-line @next/next/no-img-element
                  <img src={qr} alt={`Mã QR chuyển ${vnd(req.amount_vnd)} nội dung ${req.transfer_code}`} className="mx-auto w-full max-w-[280px] rounded-2xl bg-white" />
                ) : (
                  <p className="t-foot rounded-2xl bg-warning-soft px-4 py-3">Chưa có thông tin tài khoản nhận tiền. Vui lòng liên hệ nhóm Fillback để được hướng dẫn chuyển khoản.</p>
                )}
                <div className="divide-y divide-border rounded-2xl bg-muted/50 px-4">
                  <CopyText label="Ngân hàng" value={BANK.name} />
                  <CopyText label="Số tài khoản" value={BANK.account} />
                  <CopyText label="Chủ tài khoản" value={BANK.holder} />
                  <CopyText label="Số tiền" value={String(req.amount_vnd)} />
                  <CopyText label="Nội dung" value={req.transfer_code} />
                </div>
                <p className="t-cap c2">Ghi đúng nội dung {req.transfer_code} để nhóm nhận ra đơn của bạn.</p>
                {error && <p role="alert" className="t-sub rounded-2xl bg-destructive/10 px-4 py-3 text-destructive">{error}</p>}
                <button type="button" disabled={busy} onClick={markPaid} className="press h-12 w-full rounded-full bg-primary text-[15px] font-semibold text-primary-foreground disabled:opacity-50">
                  {busy ? "Đang gửi..." : "Tôi đã chuyển khoản"}
                </button>
              </>
            )}
          </div>
        </div>
      )}
    </>
  );
}
