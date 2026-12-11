"use client";

// Batch TT3 (phần 1): thẻ chào Gói Tăng tốc đúng lúc. Hạo chốt 11/12, nhóm đang xác nhận.
// Dữ liệu từ fn_my_boost_offers (công tắc app_settings.boost_offer_cards; tắt thì danh sách rỗng và trang dùng BoostNudge cũ).
// Mỗi form tối đa 1 thẻ, thay cho BoostNudge của form đó:
//   D  sắp hết suất (form đang mở): (a) mua 1 gói đúng mức nếu đủ người điền, (b) tự kiếm xu / thêm lượt bằng xu.
//   E1 hết suất thật (tạm dừng, không còn lượt giữ suất): như D.
//   E2 vừa đủ lượt (đã đóng trong 48 giờ): CHỈ gia hạn bằng xu; bị chặn thì nói đúng lý do và dẫn tới chỗ gỡ chặn.
// Đo lường: thẻ hiện thì ghi offer_card_view (mốc, trạng thái phần mua gói). Có nút mua gói thì ghi thêm offer_view
// (OfferSeen, moment d hoặc e1) để KPI H8 chỉ đếm người thật sự mua được. Bấm "Báo tôi khi đủ người điền" ghi
// offer_supply_wait (chỉ ghi sự kiện, Fillback không tự báo lại trong pilot). Ghi lỗi thì bỏ qua.
import Link from "next/link";
import { useEffect, useState } from "react";
import { OfferSeen } from "@/components/boost/offer-seen";
import type { BoostOffer } from "@/lib/boost";
import { rpc, vnd } from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/client";

const BTN_MAIN =
  "press inline-flex h-10 flex-none items-center rounded-full bg-primary px-4 text-sm font-semibold text-primary-foreground";
const BTN_SUB = "press inline-flex h-10 flex-none items-center rounded-full border border-border bg-card px-4 text-sm font-semibold";

/** Giờ thử lại theo giờ Việt Nam: "HH:MM", thêm ngày khi khác ngày hôm nay. */
function retryText(iso: string, now: number = Date.now()): string {
  const d = new Date(iso);
  const tz = { timeZone: "Asia/Ho_Chi_Minh" } as const;
  const time = new Intl.DateTimeFormat("vi-VN", { ...tz, hour: "2-digit", minute: "2-digit", hour12: false }).format(d);
  const day = (x: Date) => new Intl.DateTimeFormat("vi-VN", { ...tz, day: "2-digit", month: "2-digit" }).format(x);
  return day(d) === day(new Date(now)) ? time : `${time} ngày ${day(d)}`;
}

function headline(o: BoostOffer): { title: string; note: string } {
  const missing = Math.max(0, (o.turns_needed ?? 0) - o.accepted);
  if (o.moment === "d") {
    const slots = o.free_slots ?? 0;
    return {
      title: slots > 0 ? `Form sắp hết suất: còn ${slots} suất trống` : "Form sắp hết suất trống",
      note: `Còn thiếu ${missing} lượt. Mua gói trước khi form đóng, vì đóng rồi chỉ gia hạn được bằng xu.`,
    };
  }
  if (o.moment === "e1") {
    return {
      title: `Form tạm dừng vì hết suất, còn thiếu ${missing} lượt`,
      note: "Không còn lượt nào đang giữ suất, nên form chỉ chạy lại khi có thêm lượt.",
    };
  }
  return {
    title: `Form vừa đủ ${o.accepted} lượt`,
    note: "Cần thêm câu trả lời? Gia hạn bằng xu: người đã điền không phải điền lại, link form giữ nguyên.",
  };
}

export function OfferCard({ offer }: { offer: BoostOffer }) {
  const o = offer;
  const pack = o.pack;
  const packStatus = pack?.status ?? "none";
  const [waiting, setWaiting] = useState(pack && "waiting" in pack ? pack.waiting : false);
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    rpc(createClient(), "fn_track", {
      p_name: "offer_card_view",
      p_survey_id: o.survey_id,
      p_props: { moment: o.moment, pack: packStatus },
    }).catch(() => {});
  }, [o.survey_id, o.moment, packStatus]);

  async function wait() {
    if (o.moment === "e2") return;
    setBusy(true);
    try {
      await rpc(createClient(), "fn_track", {
        p_name: "offer_supply_wait",
        p_survey_id: o.survey_id,
        p_props: { moment: o.moment, pack: packStatus },
      });
      setWaiting(true);
    } catch {
      // Đo lường: lỗi thì vẫn báo đã ghi nhận để không làm phiền người đăng
      setWaiting(true);
    } finally {
      setBusy(false);
    }
  }

  const { title, note } = headline(o);
  const extendHref = `/poster/surveys/${o.survey_id}/extend`;
  const s = o.self;

  return (
    <div className="space-y-3 rounded-2xl bg-butter-soft p-4">
      <div className="space-y-0.5">
        <p className="text-[15px] font-bold">{title}</p>
        <p className="t-foot c2">{note}</p>
      </div>

      {/* (a) Mua 1 gói đúng mức của form (chỉ D, E1) */}
      {pack?.status === "ok" && (
        <div className="flex flex-wrap items-center justify-between gap-3 rounded-2xl bg-white/80 p-3">
          <OfferSeen surveyId={o.survey_id} moment={o.moment === "d" ? "d" : "e1"} />
          <p className="t-foot min-w-0 flex-1">
            <b>Gói Tăng tốc:</b> thêm {pack.turns} lượt đã xác minh, form được xếp xen kẽ với form khác và người điền nhận gấp đôi xu.
          </p>
          <Link href={`/pricing?survey=${o.survey_id}&packs=1`} className={BTN_MAIN}>
            Mua 1 gói · {vnd(pack.price_vnd)}
          </Link>
        </div>
      )}
      {(pack?.status === "supply" || pack?.status === "cooldown") && (
        <div className="flex flex-wrap items-center justify-between gap-3 rounded-2xl bg-white/80 p-3">
          <p className="t-foot min-w-0 flex-1">
            {pack.status === "cooldown"
              ? `Chưa đủ người điền, thử lại sau ${retryText(pack.retry_at)}.`
              : "Hiện chưa đủ người điền phù hợp để mở Gói Tăng tốc cho form này."}
          </p>
          {waiting ? (
            <span className="t-foot font-semibold">Đã ghi nhận</span>
          ) : (
            <button type="button" onClick={wait} disabled={busy} className={BTN_SUB}>
              Báo tôi khi đủ người điền
            </button>
          )}
        </div>
      )}
      {pack?.status === "cap" && (
        <p className="t-foot rounded-2xl bg-white/80 p-3">Hệ thống đang giao đủ số Gói Tăng tốc cho phép. Bạn thử lại sau nhé.</p>
      )}

      {/* (b) Tự kiếm xu / thêm lượt bằng xu. E2 bị chặn thì nói lý do và dẫn tới chỗ gỡ chặn. */}
      {o.extend.ok ? (
        <div className="flex flex-wrap items-center justify-between gap-3">
          <p className="t-foot min-w-0 flex-1">
            {o.moment !== "e2" && <b>Hoặc dùng xu: </b>}
            {s.x === 0
              ? `Bạn đủ xu để gia hạn thêm ${s.k} lượt ngay.`
              : `Bạn có ${s.wallet} xu, cần thêm ${s.x} xu để thêm ${s.k} lượt${
                  s.n ? `, khoảng ${s.n} lượt điền form của người khác` : ""
                }.`}
          </p>
          {s.x === 0 ? (
            <Link href={extendHref} className={o.moment === "e2" ? BTN_MAIN : BTN_SUB}>
              {o.moment === "e2" ? "Gia hạn form" : "Thêm lượt bằng xu"}
            </Link>
          ) : (
            <Link href="/surveys" className={BTN_SUB}>
              Điền form kiếm xu
            </Link>
          )}
        </div>
      ) : o.extend.reason === "one_form" ? (
        <div className="flex flex-wrap items-center justify-between gap-3">
          <p className="t-foot min-w-0 flex-1">
            {o.extend.other_status === "closed"
              ? `Form “${o.extend.other_title}” đang chờ duyệt gia hạn. Mỗi tài khoản 1 form một lúc: rút yêu cầu đó rồi gia hạn form này.`
              : o.extend.other_status === "pending_review"
                ? `Form “${o.extend.other_title}” đang chờ duyệt. Mỗi tài khoản 1 form một lúc: rút form đó về Nháp rồi gia hạn form này.`
                : `Bạn còn form “${o.extend.other_title}” đang mở hoặc tạm dừng. Mỗi tài khoản 1 form một lúc: đóng form đó rồi gia hạn form này.`}
          </p>
          <Link href={`/poster/surveys/${o.extend.other_id}`} className={BTN_SUB}>
            Xem form kia
          </Link>
        </div>
      ) : (
        <div className="flex flex-wrap items-center justify-between gap-3">
          <p className="t-foot min-w-0 flex-1">
            Form còn {o.extend.stale} lượt chờ quá {o.extend.pause_hours} giờ chưa đối soát. Đối soát trước rồi gia hạn.
          </p>
          <Link href={`/poster/surveys/${o.survey_id}/reconcile`} className={BTN_MAIN}>
            Đối soát
          </Link>
        </div>
      )}
    </div>
  );
}
