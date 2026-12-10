// M6-04: trang Ví xu. Màn hình làm việc: số dư trên nền bơ nhạt, không quầng màu.
// Mỗi loại giao dịch có icon và màu riêng để nhìn lướt là phân biệt được.
import Link from "next/link";
import { Suspense } from "react";
import { Icon, type IconName } from "@/components/brand/icons";
import { Button } from "@/components/ui/button";
import { formatDate, rpc } from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Ví xu" };

type Wallet = {
  available: number;
  locked: number;
  in_funds: number;
  batches: { source: string; remaining: number; amount_original: number; is_locked: boolean; expires_at: string | null }[];
  transactions: { type: string; amount: number; reference_code: string; created_at: string }[];
};

type Kind = { label: string; icon: IconName; tint: string; amount: string };

// tint: nền vòng tròn icon · amount: màu số xu
const LEDGER: Record<string, Kind> = {
  earn: { label: "Lượt điền được duyệt", icon: "check", tint: "bg-success-soft text-success", amount: "text-success" },
  starter_grant: { label: "Nhận xu khởi đầu", icon: "gift", tint: "bg-butter-soft", amount: "text-foreground" },
  starter_unlock: { label: "Mở khóa xu khởi đầu", icon: "unlock", tint: "bg-peri-soft text-peri", amount: "text-foreground" },
  hold: { label: "Giữ xu cho form của bạn", icon: "forms", tint: "bg-peach-soft", amount: "text-foreground" },
  release: { label: "Hoàn xu thừa từ form", icon: "return", tint: "bg-success-soft text-success", amount: "text-success" },
  purchase: { label: "Gói Tăng tốc cho form", icon: "coin", tint: "bg-butter", amount: "text-success" },
  admin_adjust: { label: "Điều chỉnh từ Fillback", icon: "spark", tint: "bg-muted", amount: "text-foreground" },
  expire: { label: "Xu hết hạn", icon: "clock", tint: "bg-muted text-muted-foreground", amount: "text-muted-foreground" },
  refund_out: { label: "Đã hoàn tiền lượt chưa dùng", icon: "return", tint: "bg-muted", amount: "text-foreground" },
  // Batch B1a: lượt Tăng tốc được chấp nhận, hệ thống cấp 2 dòng: xu cơ bản (paid:<lượt>:base) và xu thưởng (paid:<lượt>:bonus)
  paid_grant: { label: "Lượt Tăng tốc được duyệt", icon: "check", tint: "bg-success-soft text-success", amount: "text-success" },
};
const PAID_BONUS: Kind = { label: "Thưởng ⚡ form Tăng tốc", icon: "spark", tint: "bg-butter text-foreground", amount: "text-success" };

const SOURCE: Record<string, { label: string; icon: IconName; tint: string }> = {
  starter: { label: "Xu khởi đầu", icon: "gift", tint: "bg-butter-soft" },
  earned: { label: "Xu kiếm được", icon: "check", tint: "bg-success-soft text-success" },
  purchased: { label: "Lượt trả trước (Gói Tăng tốc)", icon: "coin", tint: "bg-butter" },
  refund_extension: { label: "Xu hoàn khi gia hạn", icon: "return", tint: "bg-peri-soft text-peri" },
  admin: { label: "Điều chỉnh", icon: "spark", tint: "bg-muted" },
};

const dayKey = (iso: string) =>
  new Intl.DateTimeFormat("vi-VN", { timeZone: "Asia/Ho_Chi_Minh", weekday: "long", day: "2-digit", month: "2-digit" }).format(new Date(iso));
const timeOf = (iso: string) =>
  new Intl.DateTimeFormat("vi-VN", { timeZone: "Asia/Ho_Chi_Minh", hour: "2-digit", minute: "2-digit" }).format(new Date(iso));

export default function WalletPage() {
  return (
    <div className="space-y-6">
      <div className="space-y-1">
        <h1 className="t-lt">Ví xu</h1>
        <p className="t-sub c2">Xu kiếm được khi điền form, dùng để đăng form của bạn.</p>
      </div>
      <Suspense fallback={<div className="h-48 animate-pulse rounded-3xl bg-muted" aria-busy="true" />}>
        <Body />
      </Suspense>
    </div>
  );
}

async function Body() {
  const supabase = await createClient();
  const w = await rpc<Wallet | null>(supabase, "fn_my_wallet");
  if (!w) return <p className="t-sub c2">Cần đăng nhập để xem ví.</p>;

  const today = dayKey(new Date().toISOString());
  const groups: { day: string; items: Wallet["transactions"] }[] = [];
  for (const t of w.transactions) {
    const d = dayKey(t.created_at);
    const last = groups[groups.length - 1];
    if (last && last.day === d) last.items.push(t);
    else groups.push({ day: d, items: [t] });
  }

  return (
    <div className="space-y-4">
      <section className="shadow-soft space-y-5 rounded-3xl bg-butter-soft p-6">
        <div className="flex flex-wrap items-end justify-between gap-4">
          <div>
            <p className="t-cap c2">Xu dùng được</p>
            <p className="flex items-baseline gap-2">
              <span className="text-[56px] font-extrabold leading-none tracking-[-0.03em]">{w.available}</span>
              <span className="t-hl">xu</span>
            </p>
          </div>
          <div className="flex flex-wrap gap-2">
            <Button asChild variant="outline">
              <Link href="/surveys">Kiếm thêm xu</Link>
            </Button>
          </div>
        </div>
        <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
          <MiniStat icon="forms" tint="bg-peach-soft" value={w.in_funds} label="Đang giữ cho form của bạn" note="Trả lại ví nếu form đóng còn dư" />
          <MiniStat icon="lock" tint="bg-peri-soft text-peri" value={w.locked} label="Xu đang khóa" note="Chưa dùng được cho form" />
        </div>
      </section>

      <div className="grid grid-cols-1 gap-4 lg:grid-cols-[3fr,2fr]">
        <section className="shadow-soft rounded-3xl bg-card p-6">
          <h2 className="t-hl">Lịch sử giao dịch</h2>
          {groups.length ? (
            <div className="mt-2 space-y-4">
              {groups.map((g) => (
                <div key={g.day}>
                  <p className="t-cap c2 py-2 first-letter:uppercase">{g.day === today ? "Hôm nay" : g.day}</p>
                  <ul className="space-y-1">
                    {g.items.map((t, i) => {
                      const k =
                        (t.type === "earn" && t.reference_code.startsWith("bonus:")) ||
                        (t.type === "paid_grant" && t.reference_code.endsWith(":bonus"))
                          ? PAID_BONUS
                          : (LEDGER[t.type] ?? { label: t.type, icon: "spark" as IconName, tint: "bg-muted", amount: "text-foreground" });
                      return (
                        <li key={i} className="flex items-center gap-3 rounded-2xl px-2 py-2.5 hover:bg-muted/50">
                          <span className={`flex h-10 w-10 flex-none items-center justify-center rounded-full ${k.tint}`}>
                            <Icon name={k.icon} size={20} />
                          </span>
                          <span className="min-w-0 flex-1">
                            <span className="block text-[15px] font-semibold">{k.label}</span>
                            <span className="t-foot c2 block">{timeOf(t.created_at)}</span>
                          </span>
                          {t.amount === 0 ? (
                            <span className="t-cap rounded-full bg-peri-soft px-2.5 py-1">Đã mở khóa</span>
                          ) : (
                            <span className={`text-base font-extrabold tabular-nums ${k.amount}`}>
                              {t.amount > 0 ? "+" : "−"}
                              {Math.abs(t.amount)}
                            </span>
                          )}
                        </li>
                      );
                    })}
                  </ul>
                </div>
              ))}
            </div>
          ) : (
            <p className="t-sub c2 mt-2">Chưa có giao dịch nào. Hãy điền form đầu tiên để nhận xu.</p>
          )}
        </section>

        <section className="shadow-soft h-fit rounded-3xl bg-card p-6">
          <h2 className="t-hl">Các lô xu</h2>
          <p className="t-foot c2 mt-1">Fillback dùng lô sắp hết hạn trước.</p>
          {w.batches.length ? (
            <ul className="mt-3 space-y-2">
              {w.batches.map((b, i) => {
                const src = SOURCE[b.source] ?? { label: b.source, icon: "spark" as IconName, tint: "bg-muted" };
                const expired = b.expires_at ? new Date(b.expires_at).getTime() < Date.now() : false;
                const soon = !expired && b.expires_at ? new Date(b.expires_at).getTime() - Date.now() < 7 * 864e5 : false;
                const pct = b.amount_original ? Math.round((b.remaining / b.amount_original) * 100) : 0;
                return (
                  <li key={i} className="space-y-2 rounded-2xl bg-muted/50 p-3">
                    <div className="flex items-center gap-3">
                      <span className={`flex h-9 w-9 flex-none items-center justify-center rounded-full ${src.tint}`}>
                        <Icon name={src.icon} size={18} />
                      </span>
                      <span className="min-w-0 flex-1">
                        <span className="block text-sm font-semibold">
                          {src.label}
                          {b.is_locked && (
                            <span className="t-cap ml-1.5 rounded-full bg-peri-soft px-2 py-0.5">{b.source === "purchased" ? "Chờ hoàn tiền" : "Đang khóa"}</span>
                          )}
                        </span>
                        <span className={`t-cap block ${expired ? "text-destructive" : soon ? "text-warning" : "c2"}`}>
                          {expired ? "Đã hết hạn" : b.expires_at ? `Hết hạn ${formatDate(b.expires_at)}` : "Không hết hạn"}
                        </span>
                      </span>
                      <span className="text-base font-extrabold tabular-nums">
                        {b.remaining}
                        <span className="t-cap c2">/{b.amount_original}</span>
                      </span>
                    </div>
                    <div className="h-1.5 overflow-hidden rounded-full bg-white">
                      <div className="h-full rounded-full bg-butter" style={{ width: `${pct}%` }} />
                    </div>
                  </li>
                );
              })}
            </ul>
          ) : (
            <p className="t-sub c2 mt-2">Chưa có xu.</p>
          )}
        </section>
      </div>
    </div>
  );
}

function MiniStat({ icon, tint, value, label, note }: { icon: IconName; tint: string; value: number; label: string; note: string }) {
  return (
    <div className="flex items-center gap-3 rounded-2xl bg-white/80 p-3.5">
      <span className={`flex h-11 w-11 flex-none items-center justify-center rounded-full ${tint}`}>
        <Icon name={icon} size={20} />
      </span>
      <span className="min-w-0">
        <span className="block text-sm font-semibold">
          <b className="text-lg font-extrabold">{value}</b> · {label}
        </span>
        <span className="t-cap c2 block">{note}</span>
      </span>
    </div>
  );
}
