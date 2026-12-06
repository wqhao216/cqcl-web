import Link from "next/link";
import { notFound } from "next/navigation";
import { Suspense } from "react";
import { SurveyForm } from "@/components/poster/survey-form";
import { loadCatalogs } from "@/lib/catalogs";
import { SURVEY_STATUS, activeSurveyOf, rpc, type MySurvey } from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Sửa form" };

export default function EditSurveyPage({ params }: { params: Promise<{ id: string }> }) {
  return (
    <div className="mx-auto max-w-[760px] space-y-6">
      <div className="space-y-1">
        <Link href="/poster/surveys" className="t-foot font-semibold text-muted-foreground hover:text-foreground">
          ‹ Form của tôi
        </Link>
        <h1 className="t-lt">Sửa form</h1>
      </div>
      <Suspense fallback={<div className="h-96 animate-pulse rounded-3xl bg-muted" aria-busy="true" />}>
        <Body params={params} />
      </Suspense>
    </div>
  );
}

async function Body({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await createClient();
  const list = await rpc<MySurvey[]>(supabase, "fn_my_surveys");
  const survey = list.find((s) => s.id === id);
  if (!survey) notFound();

  if (!["draft", "returned"].includes(survey.status)) {
    return (
      <div className="c2 space-y-3 p-5">
        <p className="t-sub">
          Form đang ở trạng thái <b>{SURVEY_STATUS[survey.status]}</b> nên chưa sửa được ở đây.
        </p>
        <Link href="/poster/surveys" className="t-sub text-primary">
          ‹ Về Form của tôi
        </Link>
      </div>
    );
  }

  const [{ schools, majorGroups }, wallet] = await Promise.all([
    loadCatalogs(),
    // Số xu để báo sớm khi thiếu. Cùng wallet_available mà fn_submit_survey so. Lỗi thì không hiện.
    rpc<{ available: number } | null>(supabase, "fn_my_wallet").catch(() => null),
  ]);
  return (
    <div className="space-y-4">
      {survey.status === "returned" && survey.review_note && (
        <p className="t-sub rounded-2xl bg-warning-soft px-4 py-3">Lý do trả về: {survey.review_note}</p>
      )}
      <SurveyForm
        initial={survey}
        schools={schools}
        majorGroups={majorGroups}
        activeForm={activeSurveyOf(list, survey.id)}
        availablePoints={wallet?.available ?? null}
      />
    </div>
  );
}
