import { Suspense } from "react";
import { SurveyForm } from "@/components/poster/survey-form";
import { loadCatalogs } from "@/lib/catalogs";

export const metadata = { title: "Đăng bài" };

export default function NewSurveyPage() {
  return (
    <div className="space-y-5">
      <h1 className="t-lt">Đăng bài khảo sát</h1>
      <Suspense fallback={<p className="t-sub text-muted-foreground">Đang tải...</p>}>
        <Body />
      </Suspense>
    </div>
  );
}

async function Body() {
  const { schools, majorGroups } = await loadCatalogs();
  return <SurveyForm schools={schools} majorGroups={majorGroups} />;
}
