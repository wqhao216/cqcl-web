// Điểm chạm bán hàng: chỉ hiện khi người đăng THẬT SỰ cần (sắp tới hạn mà thiếu lượt, hoặc form dừng vì hết suất).
// Thời điểm b và c trong CLAUDE.md (thời điểm a ở bước gửi duyệt, trong survey-form.tsx).
// Đã mở thu tiền (PAID_ENABLED): nút mua dẫn tới /pricing (Batch B1b: /pricing chỉ đến được từ 3 thẻ chào bán).
// Chưa mở (Batch A6): thẻ "Gói Tăng tốc sắp mở".
//
// Batch TT1:
// - Form tạm dừng vì không còn suất trống mà các suất còn lại đang có lượt giữ (chờ đối soát, đang khiếu nại…):
//   quỹ đã đủ xu cho cả mục tiêu, người đăng không thiếu xu. Thẻ nói đúng lý do, kèm số lượt chờ và nút vào thẳng
//   trang đối soát; KHÔNG chào bán, không khuyên "điền thêm form để có xu". Chỉ chào bán (thời điểm c) khi không còn
//   lượt nào giữ suất mà form vẫn chưa đủ mục tiêu.
// - Thẻ chào bán bản trả phí ghi offer_view (OfferSeen) để KPI H8 có mẫu số.
import Link from "next/link";
import { OfferSeen } from "@/components/boost/offer-seen";
import { BoostComingSoon } from "@/components/poster/boost-coming-soon";
import { MAX_PACKS, PACK_PRICE, PAID_ENABLED, packTurns, slotHold, vnd, type MySurvey } from "@/lib/cqcl";

export type BoostNeed = { moment: "b" | "c"; title: string; missing: number; packs: number };

export function boostNeed(s: MySurvey, now: number = Date.now()): BoostNeed | null {
  if (s.status !== "open" && s.status !== "paused") return null;
  const needed = s.turns_needed ?? 0;
  const missing = Math.max(0, needed - s.accepted);
  if (!missing) return null;
  const packs = Math.min(MAX_PACKS, Math.max(1, Math.ceil(missing / packTurns(s.points))));
  // (c) Form tạm dừng vì hết suất. TT1: các suất còn lại đang có lượt giữ thì không chào bán (SlotHoldCard lo).
  if (s.status === "paused" && s.paused_reason === "insufficient_fund") {
    if (slotHold(s)) return null;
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

/**
 * @param onReconcilePage thẻ đang nằm trong trang đối soát: không cần nút "Đối soát" dẫn về chính trang đó.
 */
export function BoostNudge({ s, onReconcilePage = false }: { s: MySurvey; onReconcilePage?: boolean }) {
  const hold = slotHold(s);
  if (hold) return <SlotHoldCard surveyId={s.id} hold={hold} onReconcilePage={onReconcilePage} />;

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
      <OfferSeen surveyId={s.id} moment={need.moment} />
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

/** Batch TT1: form dừng vì các suất còn lại đang có lượt giữ. Không chào bán: việc cần làm là đối soát (hoặc chờ). */
function SlotHoldCard({
  surveyId,
  hold,
  onReconcilePage,
}: {
  surveyId: string;
  hold: { pending: number; other: number };
  onReconcilePage: boolean;
}) {
  const waiting = hold.pending > 0;
  const others =
    hold.other > 0
      ? `${hold.other} lượt ${waiting ? "khác " : ""}đang điền dở, chờ nhóm vận hành hoặc còn trong 48 giờ khiếu nại sau khi bị từ chối.`
      : null;
  return (
    <div className="flex flex-wrap items-center justify-between gap-3 rounded-2xl bg-warning-soft p-4">
      <div className="min-w-0 flex-1 space-y-1">
        <p className="text-[15px] font-bold">
          {waiting
            ? "Form tạm dừng vì các suất còn lại đang chờ bạn đối soát"
            : "Form tạm dừng vì các suất còn lại đang có người giữ"}
        </p>
        {waiting ? (
          <p className="t-foot">
            <b>{hold.pending} lượt</b> đang chờ bạn đối soát. Đối soát để form chạy lại: lượt được chấp nhận tính vào mục tiêu,
            lượt bị từ chối trả lại suất sau 48 giờ khiếu nại.
          </p>
        ) : (
          <p className="t-foot">Form tự chạy lại khi có suất trống, bạn chưa cần làm gì.</p>
        )}
        {others && <p className="t-foot c2">{others}</p>}
      </div>
      {waiting && !onReconcilePage && (
        <Link
          href={`/poster/surveys/${surveyId}/reconcile`}
          className="press inline-flex h-10 flex-none items-center rounded-full bg-primary px-4 text-sm font-semibold text-primary-foreground"
        >
          Đối soát {hold.pending} lượt
        </Link>
      )}
    </div>
  );
}
