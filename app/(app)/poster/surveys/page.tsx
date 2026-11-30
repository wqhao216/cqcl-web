import Link from "next/link";
import { Suspense } from "react";
import { CloseSurveyButton } from "@/components/poster/close-survey-button";
import { CopyLinkButton } from "@/components/poster/copy-link-button";
import { CLOSE_REASON, PAUSE_REASON, SURVEY_STATUS, formatDate, rpc, type MySurvey } from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Bài của tôi" };

const STATUS_STYLE: Record<string, string> = {
  draft: "bg-muted text-muted-foreground",
  pending_review: "bg-amber-50 text-amber-800",
  returned: "bg-amber-50 text-amber-800",
  rejected: "bg-red-50 text-red-700",
  open: "bg-secondary text-secondary-foreground",
  paused: "bg-amber-50 text-amber-800",
  closed: "bg-muted text-muted-foreground",
};

// Một dòng hướng dẫn: bài đang ở đâu và người đăng nên làm gì tiếp.
function hint(s: MySurvey): string {
  switch (s.status) {
    case "draft":
      return "Bài còn ở Nháp. Bấm Sửa và gửi duyệt khi đã điền đủ thông tin.";
    case "pending_review":
      return "Nhóm vận hành đang duyệt bài, thường trong vài giờ. Chưa cần làm gì.";
    case "returned":
      return "Bài bị trả về. Đọc lý do bên trên, sửa lại rồi gửi duyệt lần nữa.";
    case "rejected":
      return "Bài không được duyệt. Đọc lý do bên trên.";
    case "open":
    case "paused":
      if (s.pending > 0)
        return `Có ${s.pending} lượt đang chờ bạn đối soát. Mở Google Sheet, copy cột Mã CQCL rồi bấm Đối soát mã. Hạn 72 giờ.`;
      if (s.accepted === 0)
        return "Chưa có ai điền. Bấm Sao chép link rồi gửi cho bạn bè hoặc đăng lên nhóm để có người điền.";
      return "Chưa có lượt mới cần đối soát. Tiếp tục chia sẻ link để đủ lượt.";
    case "closed":
      return s.pending > 0
        ? `Bài đã đóng nhưng còn ${s.pending} lượt chờ đối soát. Bấm Đối soát mã để xử lý nốt.`
        : "Bài đã đóng. Điểm còn thừa trong quỹ đã trả về ví của bạn.";
    default:
      return "";
  }
}

export default function MySurveysPage() {
  return (
    <div className="space-y-5">
      <div className="flex items-center justify-between gap-3">
        <h1 className="t-lt">Bài của tôi</h1>
        <Link href="/poster/surveys/new" className="press rounded-lg bg-primary px-4 py-2 text-sm text-primary-foreground">
          + Đăng bài
        </Link>
      </div>
      <Suspense fallback={<p className="t-sub text-muted-foreground">Đang tải...</p>}>
        <List />
      </Suspense>
    </div>
  );
}

async function List() {
  const supabase = await createClient();
  const surveys = await rpc<MySurvey[]>(supabase, "fn_my_surveys");

  if (!surveys.length) {
    return (
      <div className="c2 space-y-2 p-6 text-center">
        <p className="t-sub text-muted-foreground">Bạn chưa có bài nào.</p>
        <Link href="/poster/surveys/new" className="t-sub text-primary">
          Đăng bài đầu tiên
        </Link>
      </div>
    );
  }

  return (
    <div className="space-y-3">
      {surveys.map((s) => {
        const live = ["open", "paused", "closed"].includes(s.status);
        const editable = ["draft", "returned"].includes(s.status);
        const needed = s.turns_needed ?? 0;
        const pct = needed ? Math.min(100, Math.round((s.accepted / needed) * 100)) : 0;
        return (
          <div key={s.id} className="c2 space-y-3 p-5 text-foreground">
            <div className="flex flex-wrap items-start justify-between gap-2">
              <p className="text-base font-semibold text-foreground">{s.title || "(chưa có tiêu đề)"}</p>
              <span className={`t-cap rounded-full px-2.5 py-1 ${STATUS_STYLE[s.status] ?? "bg-muted"}`}>
                {SURVEY_STATUS[s.status] ?? s.status}
              </span>
            </div>

            {s.status === "returned" && s.review_note && <p className="t-sub text-amber-700">Lý do trả về: {s.review_note}</p>}
            {s.status === "rejected" && s.review_note && <p className="t-sub text-red-700">Lý do từ chối: {s.review_note}</p>}
            {s.status === "paused" && s.paused_reason && (
              <p className="t-sub text-amber-700">Tạm dừng vì {PAUSE_REASON[s.paused_reason]}</p>
            )}
            {s.status === "closed" && s.close_reason && (
              <p className="t-sub text-muted-foreground">Đã đóng vì {CLOSE_REASON[s.close_reason]}</p>
            )}

            {live ? (
              <div className="space-y-1.5">
                <div className="flex justify-between text-sm">
                  <span>
                    <b>{s.accepted}</b>/{needed} lượt được chấp nhận
                  </span>
                  <span className="text-muted-foreground">Quỹ còn {s.fund} điểm · Hạn {formatDate(s.deadline)}</span>
                </div>
                <div className="h-2 overflow-hidden rounded-full bg-muted">
                  <div className="h-full rounded-full bg-primary" style={{ width: `${pct}%` }} />
                </div>
              </div>
            ) : (
              <p className="text-sm text-muted-foreground">
                {s.declared_minutes ?? "?"} phút · {s.turns_needed ?? "?"} lượt · Hạn {formatDate(s.deadline)}
              </p>
            )}

            <p className="rounded-lg bg-muted/60 px-3 py-2 text-sm text-muted-foreground">{hint(s)}</p>

            <div className="flex flex-wrap items-center gap-2">
              {editable && (
                <Link href={`/poster/surveys/${s.id}`} className="press rounded-lg bg-primary px-3 py-1.5 text-sm text-primary-foreground">
                  Sửa và gửi duyệt
                </Link>
              )}
              {live && (
                <Link
                  href={`/poster/surveys/${s.id}/reconcile`}
                  className="press rounded-lg bg-primary px-3 py-1.5 text-sm text-primary-foreground"
                >
                  Đối soát mã{s.pending ? ` (${s.pending} chờ)` : ""}
                </Link>
              )}
              {s.share_slug && s.status !== "closed" && (
                <>
                  <CopyLinkButton slug={s.share_slug} />
                  <Link href={`/s/${s.share_slug}`} className="text-sm text-primary underline-offset-2 hover:underline">
                    Xem trang chia sẻ
                  </Link>
                </>
              )}
              {(s.status === "open" || s.status === "paused") && (
                <span className="ml-auto">
                  <CloseSurveyButton surveyId={s.id} />
                </span>
              )}
            </div>
          </div>
        );
      })}
    </div>
  );
}
