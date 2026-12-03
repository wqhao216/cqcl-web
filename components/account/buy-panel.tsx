"use client";

// Mua gói bằng chuyển khoản: tạo đơn → hiện mã QR và nội dung chuyển khoản → "Tôi đã chuyển khoản".
// Thông tin ngân hàng đặt trong biến môi trường NEXT_PUBLIC_BANK_* (xem docs/design.md mục Premium).
import Link from "next/link";
import { useState } from "react";
import { Formi } from "@/components/brand/formi";
import { createClient } from "@/lib/supabase/client";
import { rpc, vnd } from "@/lib/cqcl";
import { cn } from "@/lib/utils";

type Request = { id: string; kind: string; turns: number | null; amount_vnd: number; transfer_code: string; status: string };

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
  kind,
  loggedIn,
  label,
  primary,
  surveys,
}: {
  kind: "boost100" | "recruit";
  loggedIn: boolean;
  label: string;
  primary?: boolean;
  surveys?: { id: string; title: string | null }[];
}) {
  const [open, setOpen] = useState(false);
  const [turns, setTurns] = useState(20);
  const [surveyId, setSurveyId] = useState(surveys?.[0]?.id ?? "");
  const [req, setReq] = useState<Request | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const btn = cn(
    "press inline-flex h-12 w-full items-center justify-center rounded-full px-6 text-[15px] font-semibold disabled:opacity-50",
    primary ? "bg-primary text-primary-foreground" : "border border-border bg-card",
  );

  if (!loggedIn) {
    return (
      <Link href="/login?next=/pricing" className={btn}>
        Đăng nhập để mua
      </Link>
    );
  }

  async function create() {
    setBusy(true);
    setError(null);
    try {
      const r = await rpc<Request>(createClient(), "fn_create_purchase_request", {
        p_kind: kind,
        p_turns: kind === "recruit" ? turns : null,
        p_survey_id: kind === "recruit" && surveyId ? surveyId : null,
      });
      setReq(r);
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
              <>
                <p className="t-t2">{kind === "boost100" ? "Mua Gói Tăng tốc" : "Đặt tuyển bổ sung"}</p>
                {kind === "boost100" ? (
                  <p className="t-sub c2">100 điểm, dùng trong 12 tháng. Giá {vnd(45000)}.</p>
                ) : (
                  <div className="space-y-4">
                    <p className="t-sub c2">Fillback tìm thêm người đúng đối tượng cho form của bạn. {vnd(2000)} mỗi lượt được duyệt.</p>
                    {surveys && surveys.length > 0 && (
                      <label className="block space-y-1.5">
                        <span className="text-[15px] font-bold">Form cần thêm người</span>
                        <select value={surveyId} onChange={(e) => setSurveyId(e.target.value)} className="h-12 w-full rounded-2xl border border-input bg-card px-4 text-[15px]">
                          {surveys.map((s) => (
                            <option key={s.id} value={s.id}>
                              {s.title ?? "Form chưa đặt tên"}
                            </option>
                          ))}
                        </select>
                      </label>
                    )}
                    <label className="block space-y-1.5">
                      <span className="text-[15px] font-bold">Số lượt cần thêm</span>
                      <input
                        type="number"
                        min={5}
                        max={500}
                        value={turns}
                        onChange={(e) => setTurns(Number(e.target.value))}
                        className="h-12 w-full rounded-2xl border border-input bg-card px-4 text-[15px]"
                      />
                    </label>
                    <p className="rounded-2xl bg-butter-soft px-4 py-3 text-[15px]">
                      Tạm tính <b>{vnd(2000 * (turns || 0))}</b>. Lượt nào không tuyển được, Fillback hoàn tiền phần đó.
                    </p>
                  </div>
                )}
                {error && <p role="alert" className="t-sub rounded-2xl bg-destructive/10 px-4 py-3 text-destructive">{error}</p>}
                <div className="flex gap-2">
                  <button type="button" onClick={() => setOpen(false)} className="press h-12 flex-1 rounded-full border border-border bg-card text-[15px] font-semibold">
                    Để sau
                  </button>
                  <button
                    type="button"
                    disabled={busy || (kind === "recruit" && !(turns >= 5 && turns <= 500))}
                    onClick={create}
                    className="press h-12 flex-1 rounded-full bg-primary text-[15px] font-semibold text-primary-foreground disabled:opacity-50"
                  >
                    {busy ? "Đang tạo..." : "Tiếp tục"}
                  </button>
                </div>
              </>
            ) : req.status === "submitted" ? (
              <div className="flex flex-col items-center gap-3 py-2 text-center">
                <Formi state="wait" size={96} />
                <p className="t-hl">Đã ghi nhận chuyển khoản</p>
                <p className="t-sub c2">
                  Nhóm Fillback kiểm tra tài khoản và {kind === "boost100" ? "cộng 100 điểm vào ví" : "liên hệ bạn để bắt đầu tuyển"} trong vòng 12 giờ. Mã đơn{" "}
                  <b className="font-mono text-foreground">{req.transfer_code}</b>.
                </p>
                <button type="button" onClick={() => setOpen(false)} className="press h-11 rounded-full bg-primary px-6 text-[15px] font-semibold text-primary-foreground">
                  Đóng
                </button>
              </div>
            ) : (
              <>
                <p className="t-t2">Chuyển khoản {vnd(req.amount_vnd)}</p>
                <p className="t-sub c2">Quét mã bằng app ngân hàng. Số tiền và nội dung đã điền sẵn.</p>
                {qr ? (
                  // eslint-disable-next-line @next/next/no-img-element
                  <img src={qr} alt={`Mã QR chuyển ${vnd(req.amount_vnd)} nội dung ${req.transfer_code}`} className="mx-auto w-full max-w-[280px] rounded-2xl bg-white" />
                ) : (
                  <p className="t-foot rounded-2xl bg-warning-soft px-4 py-3">Nhóm chưa nhập thông tin ngân hàng. Bạn liên hệ nhóm Fillback để chuyển khoản nhé.</p>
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
