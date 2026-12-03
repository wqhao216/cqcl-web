// M6-04: trang Ví. Màn hình làm việc: số dư trên nền bơ nhạt, không quầng màu.
import Link from "next/link";
import { Suspense } from "react";
import { Icon } from "@/components/brand/icons";
import { Button } from "@/components/ui/button";
import { formatDate, rpc } from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Ví điểm" };

type Wallet = {
  available: number;
  locked: number;
  in_funds: number;
  batches: { source: string; remaining: number; amount_original: number; is_locked: boolean; expires_at: string | null }[];
  transactions: { type: string; amount: number; reference_code: string; created_at: string }[];
};

const SOURCE: Record<string, string> = {
  starter: "Điểm khởi đầu",
  earned: "Điểm kiếm được",
  purchased: "Điểm đã mua",
  refund_extension: "Điểm hoàn (gia hạn)",
  admin: "Điều chỉnh",
};

const LEDGER: Record<string, string> = {
  starter_grant: "Nhận điểm khởi đầu (đang khóa)",
  starter_unlock: "Mở khóa điểm khởi đầu",
  earn: "Được chấp nhận lượt điền",
  hold: "Giữ trước cho bài đăng",
  release: "Hoàn điểm thừa từ bài",
  purchase: "Mua điểm",
  admin_adjust: "Điều chỉnh",
  expire: "Hết hạn",
  refund_out: "Hoàn tiền",
};

export default function WalletPage() {
  return (
    <div className="space-y-6">
      <div className="space-y-1">
        <h1 className="t-lt">Ví điểm</h1>
        <p className="t-sub c2">Điểm kiếm được khi điền form, dùng để đăng form của bạn.</p>
      </div>
      <Suspense fallback={<div className="h-48 animate-pulse rounded-3xl bg-muted" aria-busy="true" />}>
        <Body />
      </Suspense>
    </div>
  );
}

const PLUS_TYPES = new Set(["starter_grant", "starter_unlock", "earn", "release", "purchase"]);

async function Body() {
  const supabase = await createClient();
  const w = await rpc<Wallet | null>(supabase, "fn_my_wallet");
  if (!w) return <p className="t-sub c2">Cần đăng nhập để xem ví.</p>;

  return (
    <div className="space-y-4">
      <section className="shadow-soft grid gap-6 rounded-3xl bg-butter-soft p-6 sm:grid-cols-[1fr,auto] sm:items-end">
        <div className="space-y-1">
          <p className="t-cap c2">Dùng được</p>
          <p className="flex items-baseline gap-2">
            <span className="text-[52px] font-extrabold leading-none tracking-[-0.03em]">{w.available}</span>
            <span className="t-hl">điểm</span>
          </p>
          <div className="flex flex-wrap gap-x-6 gap-y-1 pt-3">
            <p className="t-foot">
              <b>{w.in_funds}</b> <span className="c2">đang giữ cho form của bạn</span>
            </p>
            <p className="t-foot">
              <b>{w.locked}</b> <span className="c2">điểm khởi đầu đang khóa</span>
            </p>
          </div>
          {w.locked > 0 && <p className="t-cap c2 pt-1">Điểm khởi đầu mở khóa khi lượt điền đầu tiên của bạn được duyệt.</p>}
        </div>
        <div className="flex flex-wrap gap-2">
          <Button asChild variant="outline">
            <Link href="/surveys">Kiếm thêm điểm</Link>
          </Button>
          <Button asChild>
            <Link href="/pricing">Mua điểm</Link>
          </Button>
        </div>
      </section>

      <div className="grid gap-4 lg:grid-cols-[2fr,1fr]">
        <section className="shadow-soft space-y-2 rounded-3xl bg-card p-6">
          <h2 className="t-hl">Lịch sử giao dịch</h2>
          {w.transactions.length ? (
            <ul className="divide-y divide-border">
              {w.transactions.map((t, i) => {
                const plus = t.amount > 0;
                return (
                  <li key={i} className="flex items-center gap-3 py-3">
                    <span className={`flex h-10 w-10 flex-none items-center justify-center rounded-full ${plus ? "bg-success-soft" : "bg-muted"}`}>
                      <Icon name={PLUS_TYPES.has(t.type) ? "wallet" : "post"} size={18} />
                    </span>
                    <span className="min-w-0 flex-1">
                      <span className="block text-[15px] font-semibold">{LEDGER[t.type] ?? t.type}</span>
                      <span className="t-foot c2 block truncate">
                        {formatDate(t.created_at)} · <span className="font-mono">{t.reference_code}</span>
                      </span>
                    </span>
                    <span className={`text-[15px] font-extrabold ${plus ? "text-success" : ""}`}>
                      {plus ? "+" : ""}
                      {t.amount}
                    </span>
                  </li>
                );
              })}
            </ul>
          ) : (
            <p className="t-sub c2">Chưa có giao dịch.</p>
          )}
        </section>

        <section className="shadow-soft space-y-2 rounded-3xl bg-card p-6">
          <h2 className="t-hl">Các lô điểm</h2>
          {w.batches.length ? (
            <ul className="divide-y divide-border">
              {w.batches.map((b, i) => (
                <li key={i} className="flex items-center justify-between gap-2 py-3">
                  <span className="min-w-0">
                    <span className="block text-sm font-semibold">
                      {SOURCE[b.source] ?? b.source}
                      {b.is_locked ? " · đang khóa" : ""}
                    </span>
                    <span className="t-cap c2 block">{b.expires_at ? `Hết hạn ${formatDate(b.expires_at)}` : "Chưa có hạn"}</span>
                  </span>
                  <span className="text-[15px] font-extrabold">{b.remaining}</span>
                </li>
              ))}
            </ul>
          ) : (
            <p className="t-sub c2">Chưa có điểm.</p>
          )}
        </section>
      </div>
    </div>
  );
}
