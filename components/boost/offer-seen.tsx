"use client";

// Batch TT1: ghi offer_view khi người đăng THẤY lời chào Gói Tăng tốc bản trả phí (đã mở thu tiền).
// Trước TT1 chỉ thẻ "Gói Tăng tốc sắp mở" (chưa mở thu tiền) ghi sự kiện này, nên từ 06/12 KPI H8 gần như không có mẫu số.
// Đặt ở: thẻ chào bán thời điểm (b), (c) (BoostNudge), link bảng giá thời điểm (a) (survey-form), hộp mua ở /pricing.
// Không hiện gì. Database chống ghi trùng trong 1 giờ; H8 đếm số người khác nhau nên mỗi người chỉ tính 1 lần.
// Ghi lỗi thì bỏ qua: đo lường không được làm hỏng trang của người đăng.
import { useEffect } from "react";
import { createClient } from "@/lib/supabase/client";
import { rpc } from "@/lib/cqcl";

/** a, b, c: 3 thời điểm chào bán (CLAUDE.md). pricing: trang /pricing có hộp mua, có thể chưa chọn form.
 *  d, e1: thẻ TT3 (sắp hết suất, hết suất thật), chỉ ghi khi thẻ hiện nút mua gói. */
export type OfferSeenMoment = "a" | "b" | "c" | "d" | "e1" | "pricing";

export function OfferSeen({ surveyId, moment }: { surveyId: string | null; moment: OfferSeenMoment }) {
  useEffect(() => {
    // a, b, c luôn gắn form; chỉ /pricing được ghi khi chưa có form
    if (!surveyId && moment !== "pricing") return;
    rpc(createClient(), "fn_track", { p_name: "offer_view", p_survey_id: surveyId, p_props: { moment } }).catch(() => {});
  }, [surveyId, moment]);
  return null;
}
