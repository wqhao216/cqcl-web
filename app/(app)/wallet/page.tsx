// M6-04: trang Ví.
import { Suspense } from "react";
import { formatDate, rpc } from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Ví" };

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
    <div className="space-y-5">
      <h1 className="t-lt">Ví</h1>
      <Suspense fallback={<p className="t-sub text-muted-foreground">Đang tải...</p>}>
        <Body />
      </Suspense>
    </div>
  );
}

async function Body() {
  const supabase = await createClient();
  const w = await rpc<Wallet | null>(supabase, "fn_my_wallet");
  if (!w) return <p className="t-sub text-muted-foreground">Cần đăng nhập để xem ví.</p>;

  return (
    <div className="space-y-4">
      <div className="grid gap-3 sm:grid-cols-3">
        <Stat label="Dùng được" value={w.available} strong />
        <Stat label="Đang giữ trong bài đăng" value={w.in_funds} />
        <Stat label="Điểm khởi đầu đang khóa" value={w.locked} hint="Mở khóa khi lượt điền đầu tiên được chấp nhận" />
      </div>

      <div className="c2 space-y-2 p-5">
        <p className="t-hl">Các lô điểm</p>
        {w.batches.length ? (
          <ul className="divide-y divide-border text-sm">
            {w.batches.map((b, i) => (
              <li key={i} className="flex flex-wrap justify-between gap-2 py-2">
                <span>
                  {SOURCE[b.source] ?? b.source}
                  {b.is_locked ? " · đang khóa" : ""}
                </span>
                <span className="text-muted-foreground">
                  <b className="text-foreground">{b.remaining}</b> điểm ·{" "}
                  {b.expires_at ? `hết hạn ${formatDate(b.expires_at)}` : "chưa có hạn"}
                </span>
              </li>
            ))}
          </ul>
        ) : (
          <p className="t-sub text-muted-foreground">Chưa có điểm.</p>
        )}
      </div>

      <div className="c2 space-y-2 p-5">
        <p className="t-hl">Lịch sử giao dịch</p>
        {w.transactions.length ? (
          <ul className="divide-y divide-border text-sm">
            {w.transactions.map((t, i) => (
              <li key={i} className="flex flex-wrap justify-between gap-2 py-2">
                <span>
                  {LEDGER[t.type] ?? t.type}
                  <span className="ml-2 font-mono text-xs text-muted-foreground">{t.reference_code}</span>
                </span>
                <span className="text-muted-foreground">
                  <b className={t.amount >= 0 ? "text-primary" : "text-red-700"}>
                    {t.amount > 0 ? "+" : ""}
                    {t.amount}
                  </b>{" "}
                  · {formatDate(t.created_at)}
                </span>
              </li>
            ))}
          </ul>
        ) : (
          <p className="t-sub text-muted-foreground">Chưa có giao dịch.</p>
        )}
      </div>
    </div>
  );
}

function Stat({ label, value, strong, hint }: { label: string; value: number; strong?: boolean; hint?: string }) {
  return (
    <div className="c2 space-y-1 p-5">
      <p className="t-foot text-muted-foreground">{label}</p>
      <p className={`text-3xl font-semibold ${strong ? "text-primary" : "text-foreground"}`}>{value}</p>
      {hint && <p className="t-cap text-muted-foreground">{hint}</p>}
    </div>
  );
}
