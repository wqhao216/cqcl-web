import Link from "next/link";
import { notFound } from "next/navigation";
import { Suspense } from "react";
import { ReconcilePanel } from "@/components/poster/reconcile-panel";
import { SURVEY_STATUS, rpc, type MySurvey } from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Đối soát" };

export default function ReconcilePage({ params }: { params: Promise<{ id: string }> }) {
  return (
    <div className="space-y-5">
      <Link href="/poster/surveys" className="t-sub text-primary">
        ← Bài của tôi
      </Link>
      <Suspense fallback={<p className="t-sub text-muted-foreground">Đang tải...</p>}>
        <Body params={params} />
      </Suspense>
    </div>
  );
}

async function Body({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await createClient();
  const list = await rpc<MySurvey[]>(supabase, "fn_my_surveys");
  const s = list.find((x) => x.id === id);
  if (!s) notFound();

  return (
    <div className="space-y-5">
      <div className="space-y-1">
        <h1 className="t-lt">Đối soát</h1>
        <p className="t-sub text-muted-foreground">
          {s.title} · {SURVEY_STATUS[s.status]} · Được chấp nhận {s.accepted}/{s.turns_needed} · Chờ đối soát {s.pending}
        </p>
      </div>
      <ReconcilePanel surveyId={s.id} />
    </div>
  );
}
