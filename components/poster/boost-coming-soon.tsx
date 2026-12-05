"use client";

// Batch A6: thẻ "Gói Tăng tốc sắp mở" khi chưa thu tiền (NEXT_PUBLIC_PAID_ENABLED tắt).
// Chỉ hiện ở 3 thời điểm (CLAUDE.md): a = thiếu xu khi gửi duyệt, b = dưới 72 giờ tới hạn chót mà chưa đạt 70%,
// c = form tạm dừng vì hết suất. Không giá, không mã QR, không hứa số lượt.
// Thẻ hiện thì ghi offer_view (database chống ghi trùng trong 1 giờ); bấm nút thì ghi offer_interest (1 lần mỗi form).
import { useEffect, useState } from "react";
import { createClient } from "@/lib/supabase/client";
import { rpc } from "@/lib/cqcl";

export type OfferMoment = "a" | "b" | "c";
type TrackResult = { recorded: boolean; interested: boolean };

export function BoostComingSoon({
  surveyId,
  moment,
  title,
  note,
}: {
  surveyId: string;
  moment: OfferMoment;
  title?: string;
  note?: string;
}) {
  const [interested, setInterested] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    let alive = true;
    // Ghi lỗi thì bỏ qua: đo lường không được làm hỏng trang của người đăng
    rpc<TrackResult>(createClient(), "fn_track", { p_name: "offer_view", p_survey_id: surveyId, p_props: { moment } })
      .then((r) => alive && r.interested && setInterested(true))
      .catch(() => {});
    return () => {
      alive = false;
    };
  }, [surveyId, moment]);

  async function notify() {
    setBusy(true);
    setError(null);
    try {
      await rpc<TrackResult>(createClient(), "fn_track", { p_name: "offer_interest", p_survey_id: surveyId, p_props: { moment } });
      setInterested(true);
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="flex flex-wrap items-center justify-between gap-3 rounded-2xl bg-butter-soft p-4">
      <div className="min-w-0 flex-1 space-y-0.5">
        {title && <p className="text-[15px] font-bold">{title}</p>}
        {note && <p className="t-foot c2">{note}</p>}
        <p className="t-foot">
          <b>Gói Tăng tốc sắp mở.</b> Gói giúp form có thêm người điền đúng đối tượng khi bạn cần đủ mẫu gấp.
        </p>
        {error && (
          <p role="alert" className="t-cap text-destructive">
            {error}
          </p>
        )}
      </div>
      {interested ? (
        <span role="status" className="t-sub inline-flex h-10 flex-none items-center rounded-full bg-card px-4 font-semibold">
          Đã ghi nhận, Fillback sẽ báo bạn
        </span>
      ) : (
        <button
          type="button"
          disabled={busy}
          onClick={notify}
          className="press inline-flex h-10 flex-none items-center rounded-full bg-primary px-4 text-sm font-semibold text-primary-foreground disabled:opacity-50"
        >
          {busy ? "Đang gửi..." : "Báo tôi khi mở bán"}
        </button>
      )}
    </div>
  );
}
