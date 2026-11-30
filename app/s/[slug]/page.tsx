// M4-02: trang chia sẻ /s/[slug], xem được khi chưa đăng nhập.
import Link from "next/link";
import { notFound } from "next/navigation";
import { Suspense } from "react";
import { REJECT_REASON, criteriaText, formatDate, rpc, type Criteria } from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/server";

type PublicSurvey = {
  id: string;
  share_slug: string;
  status: "open" | "paused";
  title: string;
  objective: string | null;
  minutes: number;
  points: 1 | 2;
  target_criteria: Criteria;
  deadline: string | null;
  has_attention_check: boolean;
  allowed_reject_reasons: string[];
  screening_questions: { id: string; text: string }[];
  is_owner: boolean;
  has_slot: boolean;
};

export default function SharePage({ params }: { params: Promise<{ slug: string }> }) {
  return (
    <div className="min-h-screen bg-background">
      <header className="glass sticky top-0 z-10 border-b border-border px-4 py-3">
        <Link href="/surveys" className="t-hl text-primary">
          Có Qua Có Lại
        </Link>
      </header>
      <main className="mx-auto max-w-[720px] space-y-5 px-4 py-6">
        <Suspense fallback={<p className="t-sub text-muted-foreground">Đang tải...</p>}>
          <Body params={params} />
        </Suspense>
      </main>
    </div>
  );
}

async function Body({ params }: { params: Promise<{ slug: string }> }) {
  const { slug } = await params;
  const supabase = await createClient();
  const s = await rpc<PublicSurvey | null>(supabase, "fn_get_survey_by_slug", { p_slug: slug });
  if (!s) notFound();

  const {
    data: { user },
  } = await supabase.auth.getUser();
  const isLoggedIn = !!user;

  return (
    <>
      <div className="c2 space-y-4 p-6">
        <div className="flex items-start justify-between gap-3">
          <h1 className="t-t2">{s.title}</h1>
          <span className="t-cap shrink-0 rounded-full bg-secondary px-2.5 py-1 text-secondary-foreground">
            +{s.points} điểm
          </span>
        </div>
        {s.objective && <p className="t-sub">{s.objective}</p>}
        <dl className="t-sub grid grid-cols-[auto,1fr] gap-x-4 gap-y-2">
          <dt className="text-muted-foreground">Thời lượng</dt>
          <dd>{s.minutes} phút</dd>
          <dt className="text-muted-foreground">Đối tượng</dt>
          <dd>{criteriaText(s.target_criteria)}</dd>
          <dt className="text-muted-foreground">Hạn chót</dt>
          <dd>{formatDate(s.deadline)}</dd>
          <dt className="text-muted-foreground">Có thể bị từ chối khi</dt>
          <dd>
            <ul className="list-disc pl-4">
              {s.allowed_reject_reasons.map((r) => (
                <li key={r}>{REJECT_REASON[r] ?? r}</li>
              ))}
            </ul>
          </dd>
        </dl>
      </div>

      <div className="c2 space-y-3 p-6">
        {s.is_owner ? (
          <p className="t-sub">Đây là bài của bạn. Gửi link trang này cho bạn bè để nhận thêm lượt điền.</p>
        ) : s.status === "paused" ? (
          <p className="t-sub">Bài đang tạm dừng, bạn quay lại sau nhé.</p>
        ) : !s.has_slot ? (
          <p className="t-sub">Bài vừa hết lượt, bạn quay lại sau nhé.</p>
        ) : !isLoggedIn ? (
          <div className="space-y-3">
            <p className="t-sub">Đăng nhập để tham gia và nhận {s.points} điểm khi được chấp nhận.</p>
            <Link
              href={`/auth/login?next=${encodeURIComponent(`/s/${s.share_slug}`)}`}
              className="press inline-block rounded-lg bg-primary px-4 py-2 text-sm text-primary-foreground"
            >
              Tham gia
            </Link>
          </div>
        ) : (
          // Chỗ gắn StartTurnPanel của Hạo (contracts mục 8):
          // <StartTurnPanel surveyId={s.id} points={s.points} minutes={s.minutes}
          //   screeningQuestions={s.screening_questions} isLoggedIn={isLoggedIn} isOwner={s.is_owner} />
          <p className="t-sub rounded-lg border border-dashed border-border p-4 text-muted-foreground">
            Khu vực bắt đầu lượt (StartTurnPanel) · {s.screening_questions.length} câu sàng lọc
          </p>
        )}
      </div>
    </>
  );
}
