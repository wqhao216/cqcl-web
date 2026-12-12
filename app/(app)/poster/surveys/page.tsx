// Form của tôi: danh sách form đã đăng, trạng thái, tiến độ và việc cần làm tiếp.
// Batch CQ1: dải "Có qua có lại" trên danh sách. Batch NT1: thay bằng ReciprocityBanner ở khung app (app/(app)/layout.tsx).
// Batch GH1: form đã đóng có nút chính "Gia hạn form", form đang mở hoặc tạm dừng có nút phụ "Thêm lượt", cùng dẫn tới
// /poster/surveys/{id}/extend. Qua hạn chót muộn nhất của pilot thì ẩn hai nút này.
// Batch TT3: form ở mốc chào D, E1, E2 (fn_my_boost_offers, sau công tắc boost_offer_cards) hiện OfferCard thay cho
// BoostNudge, mỗi form tối đa 1 thẻ. Công tắc tắt thì danh sách thẻ rỗng, trang như trước.
// Batch GH2: form đã đóng có yêu cầu gia hạn chờ duyệt: nhãn "Đang chờ duyệt gia hạn", nút "Rút yêu cầu", ẩn nút Gia hạn
// form. Yêu cầu bị trả về: lý do và nút "Sửa yêu cầu" (components/poster/extension-notice.tsx).
import Link from "next/link";
import { Suspense } from "react";
import { Formi } from "@/components/brand/formi";
import { Icon } from "@/components/brand/icons";
import { OrderStrip } from "@/components/boost/order-list";
import { BoostNudge } from "@/components/poster/boost-nudge";
import { CloseSurveyButton } from "@/components/poster/close-survey-button";
import { CopyLinkButton } from "@/components/poster/copy-link-button";
import { OfferCard } from "@/components/poster/offer-card";
import { WithdrawSurveyButton } from "@/components/poster/withdraw-survey-button";
import { DiscardSurveyButton } from "@/components/poster/discard-survey-button";
import { EXTENSION_PENDING_LABEL, ExtensionNotice, extensionOutcome } from "@/components/poster/extension-notice";
import { Button } from "@/components/ui/button";
import {
  CLOSE_REASON,
  SURVEY_STATUS,
  beforeMaxDeadline,
  formatDate,
  pauseText,
  rpc,
  slotHold,
  type MySurvey,
} from "@/lib/cqcl";
import type { BoostOffer, BoostOrder } from "@/lib/boost";
import { MOC_VAN_HANH_GIO } from "@/lib/moc-doi-soat";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Form của tôi" };

const STATUS_STYLE: Record<string, { chip: string; dot: string }> = {
  draft: { chip: "bg-muted text-muted-foreground", dot: "bg-muted-foreground" },
  pending_review: { chip: "bg-peri-soft", dot: "bg-peri" },
  returned: { chip: "bg-warning-soft", dot: "bg-warning" },
  rejected: { chip: "bg-destructive/10 text-destructive", dot: "bg-destructive" },
  open: { chip: "bg-success-soft", dot: "bg-success" },
  paused: { chip: "bg-warning-soft", dot: "bg-warning" },
  closed: { chip: "bg-muted text-muted-foreground", dot: "bg-muted-foreground" },
};

function hint(s: MySurvey, canExtend: boolean): string {
  switch (s.status) {
    case "draft":
      return s.form_connected ? "Robot đã kết nối form. Bấm Sửa để điền nốt thông tin rồi gửi duyệt." : "Form còn ở Nháp. Bấm Sửa để kết nối Google Form và gửi duyệt.";
    case "pending_review":
      return "Nhóm Fillback đang duyệt, thường trong vài giờ. Bạn chưa cần làm gì.";
    case "returned":
      return "Form bị trả về. Đọc lý do bên trên, sửa lại rồi gửi duyệt lần nữa.";
    case "rejected":
      return "Form không được duyệt. Đọc lý do bên trên.";
    case "open":
    case "paused":
      if (s.pending > 0)
        return s.form_connected
          ? `Có ${s.pending} lượt robot đánh dấu cần bạn xem (ví dụ điền quá nhanh). Bấm Quản lý lượt để duyệt.`
          : `Có ${s.pending} lượt chờ đối soát. Bấm Quản lý lượt, dán cột Mã Fillback từ Sheet. Sau ${MOC_VAN_HANH_GIO} giờ chưa quyết, nhóm Fillback sẽ quyết định thay bạn.`;
      if (s.accepted === 0) return "Chưa có ai điền. Bấm Sao chép link rồi gửi vào nhóm lớp, Zalo, Facebook.";
      return s.form_connected ? "Robot đang tự đối soát. Tiếp tục chia sẻ link để đủ lượt." : "Chưa có lượt mới. Kết nối robot để không phải đối soát tay.";
    case "closed":
      if (s.extension_pending) return "Yêu cầu gia hạn đang chờ nhóm Fillback duyệt. Bạn chưa cần làm gì.";
      if (s.pending > 0) return `Form đã đóng nhưng còn ${s.pending} lượt chờ xem. Bấm Quản lý lượt để xử lý nốt.`;
      return canExtend
        ? "Form đã đóng. Cần thêm câu trả lời? Bấm Gia hạn form, người đã điền sẽ không phải điền lại."
        : "Form đã đóng. Xu còn thừa đã trả về ví của bạn.";
    default:
      return "";
  }
}

export default function MySurveysPage() {
  return (
    <div className="space-y-6">
      <div className="flex items-end justify-between gap-3">
        <div className="space-y-1">
          <h1 className="t-lt">Form của tôi</h1>
          <p className="t-sub c2">Theo dõi tiến độ và lượt điền của các form bạn đăng.</p>
        </div>
        <Button asChild className="hidden sm:inline-flex">
          <Link href="/poster/surveys/new">+ Đăng form</Link>
        </Button>
      </div>
      <Suspense fallback={<div className="h-48 animate-pulse rounded-3xl bg-muted" aria-busy="true" />}>
        <List />
      </Suspense>
    </div>
  );
}

async function List() {
  const supabase = await createClient();
  // Batch B1b: đơn Gói Tăng tốc theo từng form (đọc lỗi thì coi như chưa có đơn, trang vẫn chạy)
  // Batch TT3: thẻ chào đúng lúc (đọc lỗi, ví dụ database chưa chạy migration TT3, thì coi như không có thẻ)
  const [surveys, orders, offers] = await Promise.all([
    rpc<MySurvey[]>(supabase, "fn_my_surveys"),
    rpc<BoostOrder[]>(supabase, "fn_my_boost_orders").catch(() => [] as BoostOrder[]),
    rpc<BoostOffer[]>(supabase, "fn_my_boost_offers").catch(() => [] as BoostOffer[]),
  ]);

  // Đọc giờ sau khi đã đọc dữ liệu (trang động). Batch GH1: qua hạn chót muộn nhất của pilot thì không gia hạn được nữa.
  const canExtend = beforeMaxDeadline();

  if (!surveys.length) {
    return (
      <div className="card-soft flex flex-col items-center gap-3 px-6 py-12 text-center">
        <Formi state="sleep" size={112} />
        <p className="t-hl">Bạn chưa đăng form nào</p>
        <p className="t-sub c2 max-w-[380px]">Dán link form, Fillback tự động xử lý các bước còn lại. Bạn có sẵn 10 xu khởi đầu, tương đương 10 lượt form Ngắn.</p>
        <Button asChild>
          <Link href="/poster/surveys/new">Đăng form đầu tiên</Link>
        </Button>
      </div>
    );
  }

  return (
    <div className="space-y-3">
    <div className="grid grid-cols-1 gap-3 lg:grid-cols-2">
      {surveys.map((s) => {
        const live = ["open", "paused", "closed"].includes(s.status);
        const editable = ["draft", "returned"].includes(s.status);
        const needed = s.turns_needed ?? 0;
        const pct = needed ? Math.min(100, Math.round((s.accepted / needed) * 100)) : 0;
        // Batch GH2: yêu cầu gia hạn chờ duyệt hiện như form chờ duyệt
        const extPending = s.status === "closed" && !!s.extension_pending;
        const st = extPending ? STATUS_STYLE.pending_review : (STATUS_STYLE[s.status] ?? STATUS_STYLE.draft);
        const running = s.status === "open" || s.status === "paused";
        const extendClosed = canExtend && s.status === "closed" && !extPending && extensionOutcome(s)?.status !== "returned";
        const offer = offers.find((o) => o.survey_id === s.id);
        return (
          <article key={s.id} className="card-soft flex flex-col gap-4 p-5">
            <div className="flex items-start justify-between gap-3">
              <p className="line-clamp-2 text-[16px] font-bold leading-snug">{s.title || "Form chưa có tiêu đề"}</p>
              <span className={`t-cap inline-flex flex-none items-center gap-1.5 rounded-full px-2.5 py-1 ${st.chip}`}>
                <span className={`h-1.5 w-1.5 rounded-full ${st.dot}`} />
                {extPending ? EXTENSION_PENDING_LABEL : (SURVEY_STATUS[s.status] ?? s.status)}
              </span>
            </div>

            {s.status === "returned" && s.review_note && <p className="t-sub rounded-2xl bg-warning-soft px-4 py-2.5">Lý do trả về: {s.review_note}</p>}
            {/* Batch FD1: tránh tạo form mới cùng link (sẽ bị chặn khi gửi duyệt) */}
            {s.status === "returned" && <p className="t-sub font-semibold">Sửa form này rồi gửi duyệt lại, không cần tạo form mới.</p>}
            {s.status === "rejected" && s.review_note && <p className="t-sub rounded-2xl bg-destructive/10 px-4 py-2.5 text-destructive">Lý do: {s.review_note}</p>}
            {/* Batch TT1: form dừng vì suất đang có lượt giữ thì thẻ BoostNudge bên dưới đã nói lý do, không lặp lại ở đây */}
            {s.status === "paused" && s.paused_reason && !slotHold(s) && (
              <p className="t-sub rounded-2xl bg-warning-soft px-4 py-2.5">Tạm dừng vì {pauseText(s)}</p>
            )}
            {s.status === "closed" && s.close_reason && <p className="t-foot c2">Đã đóng vì {CLOSE_REASON[s.close_reason]}</p>}
            <ExtensionNotice s={s} canExtend={canExtend} />

            {live ? (
              <div className="space-y-2">
                <div className="flex items-baseline justify-between gap-2">
                  <span className="text-sm">
                    <b className="text-lg font-extrabold">{s.accepted}</b>
                    <span className="c2">/{needed} lượt được duyệt</span>
                  </span>
                  <span className="t-cap c2">Hạn {formatDate(s.deadline)}</span>
                </div>
                <div className="h-2 overflow-hidden rounded-full bg-muted">
                  <div className="h-full rounded-full bg-butter" style={{ width: `${pct}%` }} />
                </div>
              </div>
            ) : (
              <p className="t-foot c2">
                {s.declared_minutes ?? "?"} phút · {s.turns_needed ?? "?"} lượt · hạn {formatDate(s.deadline)}
              </p>
            )}

            <OrderStrip orders={orders.filter((o) => o.survey_id === s.id)} />
            {/* Batch TT3: mốc E rồi D thay cho thẻ cũ (b), (c); mỗi form 1 thẻ */}
            {offer ? <OfferCard offer={offer} /> : <BoostNudge s={s} />}

            <div className="flex flex-wrap gap-2">
              <span className={`t-cap inline-flex items-center gap-1.5 rounded-full px-2.5 py-1 ${s.form_connected ? "bg-success-soft" : "bg-muted"}`}>
                <Icon name="robot" size={14} />
                {s.form_connected ? (s.form_sync_error ? `Robot lỗi: ${s.form_sync_error}` : "Robot tự đối soát") : "Đối soát thủ công"}
              </span>
              {live && <span className="t-cap rounded-full bg-muted px-2.5 py-1">Quỹ còn {s.fund} xu</span>}
            </div>

            <p className="t-foot c2">{hint(s, canExtend)}</p>

            <div className="mt-auto flex flex-wrap items-center gap-2">
              {editable && (
                <Link href={`/poster/surveys/${s.id}`} className="press inline-flex h-10 items-center rounded-full bg-primary px-4 text-sm font-semibold text-primary-foreground">
                  Sửa và gửi duyệt
                </Link>
              )}
              {/* Batch FD1: bỏ form Nháp hoặc Trả về (nút phụ) */}
              {editable && <DiscardSurveyButton surveyId={s.id} title={s.title} />}
              {/* Batch ED1: rút form chờ duyệt về Nháp để sửa. Form đã được duyệt thì không sửa được thời lượng, số lượt hay tiêu chí. */}
              {s.status === "pending_review" && <WithdrawSurveyButton surveyId={s.id} />}
              {/* Batch PO1: form đang mở hoặc tạm dừng có nút chính "Chia sẻ form" tới trang có thẻ chia sẻ đầy đủ */}
              {(s.status === "open" || s.status === "paused") && s.share_slug && (
                <Link href={`/poster/surveys/${s.id}`} className="press inline-flex h-10 items-center rounded-full bg-primary px-4 text-sm font-semibold text-primary-foreground">
                  Chia sẻ form
                </Link>
              )}
              {/* Batch GH1: form đã đóng gia hạn được (nút chính) */}
              {extendClosed && (
                <Link href={`/poster/surveys/${s.id}/extend`} className="press inline-flex h-10 items-center rounded-full bg-primary px-4 text-sm font-semibold text-primary-foreground">
                  Gia hạn form
                </Link>
              )}
              {live && (
                <Link
                  href={`/poster/surveys/${s.id}/reconcile`}
                  className={
                    (running && s.share_slug) || extendClosed
                      ? "press inline-flex h-10 items-center rounded-full border border-border bg-card px-4 text-sm font-semibold"
                      : "press inline-flex h-10 items-center rounded-full bg-primary px-4 text-sm font-semibold text-primary-foreground"
                  }
                >
                  Quản lý lượt{s.pending ? ` (${s.pending})` : ""}
                </Link>
              )}
              {s.share_slug && s.status !== "closed" && <CopyLinkButton slug={s.share_slug} className="h-10" />}
              {s.share_slug && s.status !== "closed" && (
                <Link href={`/s/${s.share_slug}`} className="t-foot font-semibold underline-offset-4 hover:underline">
                  Xem trang chia sẻ
                </Link>
              )}
              {/* Batch GH1: thêm lượt, lùi hạn chót cho form đang chạy (nút phụ) */}
              {running && canExtend && (
                <Link
                  href={`/poster/surveys/${s.id}/extend`}
                  className="press inline-flex h-10 items-center rounded-full border border-border bg-card px-4 text-sm font-semibold"
                >
                  Thêm lượt
                </Link>
              )}
              {running && (
                <span className="ml-auto">
                  <CloseSurveyButton surveyId={s.id} />
                </span>
              )}
            </div>
          </article>
        );
      })}
    </div>
    </div>
  );
}
