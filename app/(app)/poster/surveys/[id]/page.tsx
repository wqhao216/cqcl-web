// Trang một form của người đăng.
// - Nháp, Trả về: sửa và gửi duyệt (SurveyForm).
// - Batch PO1: các trạng thái khác hiện trang tình trạng form thay cho câu "chưa sửa được ở đây".
//   Đang mở, Tạm dừng: thẻ chia sẻ (link, lời mời), nút Đối soát khi có lượt chờ. Thông báo "Form đã được duyệt"
//   dẫn tới đây. Chờ duyệt: báo thời gian duyệt. Từ chối: lý do và gợi ý tạo form mới. Đã đóng: lý do (GH1: và nút Gia hạn).
// - Batch ED1: Chờ duyệt có nút "Rút lại để sửa" (fn_withdraw_survey): form về Nháp, trang này thành bộ sửa.
//   Form đã được duyệt thì không sửa được thời lượng, số lượt hay tiêu chí.
// - Batch FD1: Nháp, Trả về có nút phụ "Bỏ form này" (fn_discard_survey). Đang mở, Tạm dừng có nút "Đóng form"
//   (trước chỉ có ở danh sách), vì nút "Đóng form cũ" khi gửi duyệt bị chặn vì trùng link dẫn tới trang này.
// - Batch CQ1: trang tình trạng form có dải "Có qua có lại". Batch NT1: thay bằng ReciprocityBanner ở khung app.
// - Batch GH1: Đã đóng có nút chính "Gia hạn form" thay cho "+ Đăng form mới"; Đang mở, Tạm dừng có nút phụ
//   "Thêm lượt" cạnh "Đóng form". Cả hai tới /poster/surveys/{id}/extend, ẩn khi đã qua hạn chót muộn nhất của pilot.
// - Batch GH2: form đã đóng có yêu cầu gia hạn chờ duyệt: nhãn "Đang chờ duyệt gia hạn", nút "Rút yêu cầu", ẩn nút
//   Gia hạn form. Yêu cầu bị trả về: lý do và nút "Sửa yêu cầu" (components/poster/extension-notice.tsx).
// - Batch TT3: form ở mốc chào D, E1, E2 (fn_my_boost_offers, sau công tắc boost_offer_cards) có OfferCard ở đầu trang.
import Link from "next/link";
import { notFound } from "next/navigation";
import { Suspense } from "react";
import { CloseSurveyButton } from "@/components/poster/close-survey-button";
import { DiscardSurveyButton } from "@/components/poster/discard-survey-button";
import { OfferCard } from "@/components/poster/offer-card";
import { EXTENSION_PENDING_LABEL, ExtensionNotice, extensionOutcome } from "@/components/poster/extension-notice";
import { ShareSurveyCard } from "@/components/poster/share-survey-card";
import { SurveyForm } from "@/components/poster/survey-form";
import { WithdrawSurveyButton } from "@/components/poster/withdraw-survey-button";
import { loadCatalogs } from "@/lib/catalogs";
import {
  CLOSE_REASON,
  SURVEY_STATUS,
  activeSurveyOf,
  beforeMaxDeadline,
  formatDate,
  pauseText,
  rpc,
  slotHold,
  type MySurvey,
} from "@/lib/cqcl";
import type { BoostOffer } from "@/lib/boost";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Form của tôi" };

export default function EditSurveyPage({ params }: { params: Promise<{ id: string }> }) {
  return (
    <div className="mx-auto max-w-[760px] space-y-6">
      <Suspense fallback={<div className="h-96 animate-pulse rounded-3xl bg-muted" aria-busy="true" />}>
        <Body params={params} />
      </Suspense>
    </div>
  );
}

function PageHead({ title }: { title: string }) {
  return (
    <div className="space-y-1">
      <Link href="/poster/surveys" className="t-foot font-semibold text-muted-foreground hover:text-foreground">
        ‹ Form của tôi
      </Link>
      <h1 className="t-lt">{title}</h1>
    </div>
  );
}

const HEAD_BY_STATUS: Record<string, string> = {
  pending_review: "Form đang chờ duyệt",
  open: "Form đang mở",
  paused: "Form đang tạm dừng",
  rejected: "Form không được duyệt",
  closed: "Form đã đóng",
};

async function Body({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await createClient();
  // Batch TT3: thẻ chào đúng lúc của form này (đọc lỗi thì coi như không có thẻ)
  const [list, offers] = await Promise.all([
    rpc<MySurvey[]>(supabase, "fn_my_surveys"),
    rpc<BoostOffer[]>(supabase, "fn_my_boost_offers").catch(() => [] as BoostOffer[]),
  ]);
  const survey = list.find((s) => s.id === id);
  if (!survey) notFound();

  if (!["draft", "returned"].includes(survey.status)) {
    const offer = offers.find((o) => o.survey_id === survey.id);
    return (
      <>
        <PageHead title={HEAD_BY_STATUS[survey.status] ?? "Form của tôi"} />
        {offer && <OfferCard offer={offer} />}
        {/* Đọc giờ sau khi đã đọc dữ liệu (trang động) */}
        <SurveyStatus s={survey} canExtend={beforeMaxDeadline()} />
      </>
    );
  }

  const [{ schools, majorGroups }, wallet] = await Promise.all([
    loadCatalogs(),
    // Số xu để báo sớm khi thiếu. Cùng wallet_available mà fn_submit_survey so. Lỗi thì không hiện.
    rpc<{ available: number } | null>(supabase, "fn_my_wallet").catch(() => null),
  ]);
  return (
    <>
      <PageHead title="Sửa form" />
      <div className="space-y-4">
        {survey.status === "returned" && survey.review_note && (
          <p className="t-sub rounded-2xl bg-warning-soft px-4 py-3">Lý do trả về: {survey.review_note}</p>
        )}
        {survey.status === "returned" && <p className="t-sub font-semibold">Sửa form này rồi gửi duyệt lại, không cần tạo form mới.</p>}
        <SurveyForm
          initial={survey}
          schools={schools}
          majorGroups={majorGroups}
          activeForm={activeSurveyOf(list, survey.id)}
          availablePoints={wallet?.available ?? null}
        />
        <div className="flex justify-end">
          <DiscardSurveyButton surveyId={survey.id} title={survey.title} />
        </div>
      </div>
    </>
  );
}

function SurveyStatus({ s, canExtend }: { s: MySurvey; canExtend: boolean }) {
  const live = s.status === "open" || s.status === "paused";
  const needed = s.turns_needed ?? 0;
  const pct = needed ? Math.min(100, Math.round((s.accepted / needed) * 100)) : 0;
  const hasProgress = live || s.status === "closed";
  // Batch GH2: yêu cầu gia hạn đang chờ duyệt (form vẫn Đã đóng)
  const extPending = s.status === "closed" && !!s.extension_pending;
  const returnedReq = extensionOutcome(s)?.status === "returned";

  return (
    <div className="space-y-4">
      <section className="card-soft space-y-4 p-5">
        <div className="flex items-start justify-between gap-3">
          <p className="line-clamp-2 text-[17px] font-bold leading-snug">{s.title || "Form chưa có tiêu đề"}</p>
          <span className={`t-cap flex-none rounded-full px-2.5 py-1 ${extPending ? "bg-peri-soft" : "bg-muted"}`}>
            {extPending ? EXTENSION_PENDING_LABEL : (SURVEY_STATUS[s.status] ?? s.status)}
          </span>
        </div>
        {hasProgress ? (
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
            {s.declared_minutes ?? "?"} phút · {needed || "?"} lượt · hạn {formatDate(s.deadline)}
          </p>
        )}
        {s.status === "paused" && s.paused_reason && (
          <p className="t-sub rounded-2xl bg-warning-soft px-4 py-2.5">
            Tạm dừng vì {pauseText(s)}.
            {/* Batch TT1: nói việc cần làm; nút Đối soát nằm ngay bên dưới */}
            {(slotHold(s)?.pending ?? 0) > 0 && " Đối soát để form chạy lại."}
          </p>
        )}
        {(live || (s.status === "closed" && s.pending > 0)) && (
          <div className="flex flex-wrap items-center gap-2">
            {s.pending > 0 && (
              <Link
                href={`/poster/surveys/${s.id}/reconcile`}
                className="press inline-flex h-10 items-center rounded-full bg-primary px-4 text-sm font-semibold text-primary-foreground"
              >
                Đối soát ({s.pending} lượt chờ)
              </Link>
            )}
            {live && s.pending === 0 && (
              <Link
                href={`/poster/surveys/${s.id}/reconcile`}
                className="press inline-flex h-10 items-center rounded-full border border-border bg-card px-4 text-sm font-semibold"
              >
                Quản lý lượt
              </Link>
            )}
            {live && s.share_slug && (
              <Link href={`/s/${s.share_slug}`} className="t-foot font-semibold underline-offset-4 hover:underline">
                Xem trang chia sẻ
              </Link>
            )}
            {live && canExtend && (
              <Link
                href={`/poster/surveys/${s.id}/extend`}
                className="press inline-flex h-10 items-center rounded-full border border-border bg-card px-4 text-sm font-semibold"
              >
                Thêm lượt
              </Link>
            )}
            {live && <CloseSurveyButton surveyId={s.id} />}
          </div>
        )}
      </section>

      {live && s.share_slug && (
        <ShareSurveyCard
          slug={s.share_slug}
          title={s.title}
          minutes={s.approved_minutes}
          points={s.points}
          criteria={s.target_criteria}
          status={s.status}
          pausedReason={s.paused_reason}
        />
      )}

      {s.status === "pending_review" && (
        <div className="card-soft space-y-3 p-5">
          <p className="t-sub">
            Form đang chờ duyệt. Nhóm Fillback duyệt trong 12 giờ (08:00–22:00). Link chia sẻ sẽ hiện ở đây ngay khi form được duyệt, bạn cũng
            nhận thông báo.
          </p>
          <div className="space-y-2 rounded-2xl bg-muted/60 p-4">
            <p className="t-sub">
              Thấy sai thời lượng, số lượt, hạn chót hay người điền? Rút form về Nháp để sửa rồi gửi duyệt lại. Form đã được duyệt thì thêm lượt
              và lùi hạn chót bằng nút Thêm lượt.
            </p>
            <WithdrawSurveyButton surveyId={s.id} />
          </div>
        </div>
      )}

      {s.status === "rejected" && (
        <div className="card-soft space-y-3 p-5">
          <p className="t-sub rounded-2xl bg-destructive/10 px-4 py-2.5 text-destructive">Lý do: {s.review_note || "không ghi"}</p>
          <p className="t-sub c2">Form bị từ chối không gửi duyệt lại được. Bạn sửa theo lý do trên rồi tạo form mới.</p>
          <NewFormButton />
        </div>
      )}

      {s.status === "closed" && (
        <div className="card-soft space-y-3 p-5">
          <p className="t-sub">
            Form đã đóng vì {s.close_reason ? (CLOSE_REASON[s.close_reason] ?? s.close_reason) : "không rõ lý do"}.
            {s.pending > 0 ? ` Còn ${s.pending} lượt chờ bạn xem.` : " Xu còn thừa đã trả về ví của bạn."}
          </p>
          <ExtensionNotice s={s} canExtend={canExtend} />
          {canExtend && !extPending && !returnedReq && (
            <>
              <p className="t-sub c2">Cần thêm câu trả lời? Gia hạn form này: người đã điền không thấy lại form, link chia sẻ giữ nguyên.</p>
              <Link
                href={`/poster/surveys/${s.id}/extend`}
                className="press inline-flex h-10 items-center rounded-full bg-primary px-4 text-sm font-semibold text-primary-foreground"
              >
                Gia hạn form
              </Link>
            </>
          )}
        </div>
      )}
    </div>
  );
}

function NewFormButton() {
  return (
    <Link
      href="/poster/surveys/new"
      className="press inline-flex h-10 items-center rounded-full border border-border bg-card px-4 text-sm font-semibold"
    >
      + Đăng form mới
    </Link>
  );
}
