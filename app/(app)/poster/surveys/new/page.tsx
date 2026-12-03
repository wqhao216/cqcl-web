import { Suspense } from "react";
import { SurveyForm } from "@/components/poster/survey-form";
import { loadCatalogs } from "@/lib/catalogs";

export const metadata = { title: "Đăng form" };

export default function NewSurveyPage() {
  return (
    <div className="mx-auto max-w-[760px] space-y-6">
      <div className="space-y-1">
        <h1 className="t-lt">Đăng form</h1>
        <p className="t-sub c2">Khoảng 2 phút. Robot Fillback lo phần đối soát cho bạn.</p>
      </div>
      <Suspense fallback={<div className="h-96 animate-pulse rounded-3xl bg-muted" aria-busy="true" />}>
        <Body />
      </Suspense>
    </div>
  );
}

async function Body() {
  const { schools, majorGroups } = await loadCatalogs();
  return <SurveyForm schools={schools} majorGroups={majorGroups} />;
}
