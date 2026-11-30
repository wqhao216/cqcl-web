import Link from "next/link";
import { notFound } from "next/navigation";
import { Suspense } from "react";
import { SurveyForm } from "@/components/poster/survey-form";
import { loadCatalogs } from "@/lib/catalogs";
import { SURVEY_STATUS, rpc, type MySurvey } from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Sửa bài" };

export default function EditSurveyPage({ params }: { params: Promise<{ id: string }> }) {
  return (
    <div className="space-y-5">
      <h1 className="t-lt">Sửa bài</h1>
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
  const survey = list.find((s) => s.id === id);
  if (!survey) notFound();

  if (!["draft", "returned"].includes(survey.status)) {
    return (
      <div className="c2 space-y-3 p-5">
        <p className="t-sub">
          Bài đang ở trạng thái <b>{SURVEY_STATUS[survey.status]}</b> nên chưa sửa được ở đây.
        </p>
        <Link href="/poster/surveys" className="t-sub text-primary">
          ← Về Bài của tôi
        </Link>
      </div>
    );
  }

  const { schools, majorGroups } = await loadCatalogs();
  return (
    <div className="space-y-4">
      {survey.status === "returned" && survey.review_note && (
        <p className="t-sub rounded-lg bg-amber-50 px-3 py-2 text-amber-800">Lý do trả về: {survey.review_note}</p>
      )}
      <SurveyForm initial={survey} schools={schools} majorGroups={majorGroups} />
    </div>
  );
}
