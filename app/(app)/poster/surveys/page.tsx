import Link from "next/link";
import { Suspense } from "react";
import { CloseSurveyButton } from "@/components/poster/close-survey-button";
import { CLOSE_REASON, PAUSE_REASON, SURVEY_STATUS, formatDate, rpc, type MySurvey } from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Bài của tôi" };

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
      <div className="c2 p-6 text-center">
        <p className="t-sub text-muted-foreground">Bạn chưa có bài nào.</p>
      </div>
    );
  }

  return (
    <div className="space-y-3">
      {surveys.map((s) => {
        const live = ["open", "paused", "closed"].includes(s.status);
        const editable = ["draft", "returned"].includes(s.status);
        return (
          <div key={s.id} className="c2 space-y-3 p-5">
            <div className="flex flex-wrap items-start justify-between gap-2">
              <p className="t-hl">{s.title || "(chưa có tiêu đề)"}</p>
              <span className="t-cap rounded-full bg-secondary px-2.5 py-1 text-secondary-foreground">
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
            <p className="t-foot text-muted-foreground">
              {live
                ? `Được chấp nhận ${s.accepted}/${s.turns_needed} · Chờ đối soát ${s.pending} · Quỹ còn ${s.fund} điểm · Hạn ${formatDate(s.deadline)}`
                : `${s.declared_minutes ?? "?"} phút · ${s.turns_needed ?? "?"} lượt · Hạn ${formatDate(s.deadline)}`}
            </p>
            <div className="flex flex-wrap items-center gap-2">
              {editable && (
                <Link href={`/poster/surveys/${s.id}`} className="press rounded-lg border border-border px-3 py-1.5 text-sm">
                  Sửa và gửi duyệt
                </Link>
              )}
              {live && (
                <Link
                  href={`/poster/surveys/${s.id}/reconcile`}
                  className="press rounded-lg bg-primary px-3 py-1.5 text-sm text-primary-foreground"
                >
                  Đối soát{s.pending ? ` (${s.pending})` : ""}
                </Link>
              )}
              {s.share_slug && s.status !== "closed" && (
                <Link href={`/s/${s.share_slug}`} className="press rounded-lg border border-border px-3 py-1.5 text-sm">
                  Link chia sẻ
                </Link>
              )}
              {(s.status === "open" || s.status === "paused") && <CloseSurveyButton surveyId={s.id} />}
            </div>
          </div>
        );
      })}
    </div>
  );
}
