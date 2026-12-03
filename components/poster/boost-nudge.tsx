// Điểm chạm bán hàng: chỉ hiện khi người đăng THẬT SỰ cần (sắp tới hạn mà thiếu lượt, hoặc form dừng vì hết xu).
import Link from "next/link";
import { MAX_PACKS, PACK_PRICE, PAID_ENABLED, packTurns, vnd, type MySurvey } from "@/lib/cqcl";

export function boostNeed(s: MySurvey): { title: string; note: string; packs: number } | null {
  if (!PAID_ENABLED) return null;
  if (s.status !== "open" && s.status !== "paused") return null;
  const needed = s.turns_needed ?? 0;
  const missing = Math.max(0, needed - s.accepted);
  if (!missing) return null;
  const packs = Math.min(MAX_PACKS, Math.max(1, Math.ceil(missing / packTurns(s.points))));
  if (s.status === "paused" && s.paused_reason === "insufficient_fund") {
    return { title: "Form tạm dừng vì hết xu", note: `Còn thiếu ${missing} lượt. Điền thêm form để có xu, hoặc mua lượt để chạy tiếp ngay.`, packs };
  }
  if (!s.deadline) return null;
  const hoursLeft = (new Date(s.deadline).getTime() - Date.now()) / 36e5;
  const pct = needed ? s.accepted / needed : 1;
  if (hoursLeft > 0 && hoursLeft <= 72 && pct < 0.7) {
    const days = Math.max(1, Math.round(hoursLeft / 24));
    return { title: `Còn ${days} ngày, còn thiếu ${missing} lượt`, note: "Form đang chậm hơn hạn. Gói Tăng tốc đưa form lên đầu danh sách và mở thêm người điền.", packs };
  }
  return null;
}

export function BoostNudge({ s }: { s: MySurvey }) {
  const need = boostNeed(s);
  if (!need) return null;
  return (
    <div className="flex flex-wrap items-center justify-between gap-3 rounded-2xl bg-butter-soft p-4">
      <div className="min-w-0 space-y-0.5">
        <p className="text-[15px] font-bold">{need.title}</p>
        <p className="t-foot c2">{need.note}</p>
      </div>
      <Link
        href={`/pricing?survey=${s.id}&packs=${need.packs}`}
        className="press inline-flex h-10 flex-none items-center rounded-full bg-primary px-4 text-sm font-semibold text-primary-foreground"
      >
        Tăng tốc · {vnd(need.packs * PACK_PRICE)}
      </Link>
    </div>
  );
}
