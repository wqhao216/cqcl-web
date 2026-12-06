import { Suspense } from "react";
import { SurveyForm } from "@/components/poster/survey-form";
import { loadCatalogs } from "@/lib/catalogs";
import { activeSurveyOf, rpc, type MySurvey } from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Đăng form" };

export default function NewSurveyPage() {
  return (
    <div className="mx-auto max-w-[760px] space-y-6">
      <div className="space-y-1">
        <h1 className="t-lt">Đăng form</h1>
        <p className="t-sub c2">Mất khoảng 2 phút. Fillback tự động đọc form và đối soát lượt điền.</p>
      </div>
      <Suspense fallback={<div className="h-96 animate-pulse rounded-3xl bg-muted" aria-busy="true" />}>
        <Body />
      </Suspense>
    </div>
  );
}

async function Body() {
  const supabase = await createClient();
  const [{ schools, majorGroups }, mine, wallet] = await Promise.all([
    loadCatalogs(),
    // Đọc lỗi thì bỏ qua: lúc bấm Gửi duyệt form vẫn kiểm tra lại.
    rpc<MySurvey[]>(supabase, "fn_my_surveys").catch(() => [] as MySurvey[]),
    // Số xu để báo sớm khi thiếu. Cùng wallet_available mà fn_submit_survey so. Lỗi thì không hiện.
    rpc<{ available: number } | null>(supabase, "fn_my_wallet").catch(() => null),
  ]);
  return (
    <SurveyForm
      schools={schools}
      majorGroups={majorGroups}
      activeForm={activeSurveyOf(mine)}
      availablePoints={wallet?.available ?? null}
    />
  );
}
