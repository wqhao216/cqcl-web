// Điểm chạm bán hàng: chỉ hiện khi người đăng THẬT SỰ cần (sắp tới hạn mà thiếu lượt, hoặc form dừng vì hết xu).
// Thời điểm b và c trong CLAUDE.md (thời điểm a ở bước gửi duyệt, trong survey-form.tsx).
// Đã mở thu tiền (PAID_ENABLED): nút mua dẫn tới /pricing (Batch B1b: /pricing chỉ đến được từ 3 thẻ chào bán).
// Chưa mở (Batch A6): thẻ "Gói Tăng tốc sắp mở".
import Link from "next/link";
import { BoostComingSoon } from "@/components/poster/boost-coming-soon";
import { MAX_PACKS, PACK_PRICE, PAID_ENABLED, packTurns, vnd, type MySurvey } from "@/lib/cqcl";

export type BoostNeed = { moment: "b" | "c"; title: string; missing: number; packs: number };

export function boostNeed(s: MySurvey, now: number = Date.now()): BoostNeed | null {
  if (s.status !== "open" && s.status !== "paused") return null;
  const needed = s.turns_needed ?? 0;
  const missing = Math.max(0, needed - s.accepted);
  if (!missing) return null;
  const packs = Math.min(MAX_PACKS, Math.max(1, Math.ceil(missing / packTurns(s.points))));
  // (c) Form tạm dừng vì hết suất
  if (s.status === "paused" && s.paused_reason === "insufficient_fund") {
    return { moment: "c", title: "Form tạm dừng vì hết xu", missing, packs };
  }
  // (b) Còn dưới 72 giờ tới hạn chót mà chưa đạt 70% mục tiêu
  if (!s.deadline) return null;
  const hoursLeft = (new Date(s.deadline).getTime() - now) / 36e5;
  const pct = needed ? s.accepted / needed : 1;
  if (hoursLeft > 0 && hoursLeft <= 72 && pct < 0.7) {
    const days = Math.max(1, Math.round(hoursLeft / 24));
    return { moment: "b", title: `Còn ${days} ngày, còn thiếu ${missing} lượt`, missing, packs };
  }
  return null;
}

export function BoostNudge({ s }: { s: MySurvey }) {
  const need = boostNeed(s);
  if (!need) return null;

  if (!PAID_ENABLED) {
    const note =
      need.moment === "c"
        ? `Còn thiếu ${need.missing} lượt. Điền thêm form để có xu cho form chạy tiếp.`
        : "Form đang chậm hơn hạn. Chia sẻ link form cho bạn bè, hoặc điền thêm form để có xu tăng lượt.";
    return <BoostComingSoon surveyId={s.id} moment={need.moment} title={need.title} note={note} />;
  }

  const note =
    need.moment === "c"
      ? `Còn thiếu ${need.missing} lượt. Điền thêm form để có xu, hoặc mua lượt để chạy tiếp ngay.`
      : "Form đang chậm hơn hạn. Gói Tăng tốc thêm lượt đã xác minh, form được xếp xen kẽ với form khác và người điền nhận gấp đôi xu.";
  return (
    <div className="flex flex-wrap items-center justify-between gap-3 rounded-2xl bg-butter-soft p-4">
      <div className="min-w-0 space-y-0.5">
        <p className="text-[15px] font-bold">{need.title}</p>
        <p className="t-foot c2">{note}</p>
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
