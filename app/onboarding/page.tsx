import { Suspense } from "react";
import { redirect } from "next/navigation";
import { BrandLogo } from "@/components/brand-logo";
import { ConsentStep } from "@/components/onboarding/consent-step";
import { ProfileStep, type Option } from "@/components/onboarding/profile-step";
import { createClient } from "@/lib/supabase/server";
import {
  ONBOARDING_FLAG_COLUMNS,
  loginUrl,
  onboardingStep,
  safeNext,
  ONBOARDING_PATH,
} from "@/lib/onboarding";

export const metadata = { title: "Bắt đầu" };

async function OnboardingFlow({
  searchParams,
}: {
  searchParams: Promise<{ next?: string }>;
}) {
  const { next: rawNext } = await searchParams;
  const next = safeNext(rawNext ?? null);

  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) redirect(loginUrl(ONBOARDING_PATH));

  const { data: profile } = await supabase
    .from("profiles")
    .select(ONBOARDING_FLAG_COLUMNS)
    .eq("id", user.id)
    .maybeSingle();

  const step = onboardingStep(profile);
  if (step === "done") redirect(next);
  if (step === "consent") return <ConsentStep email={user.email ?? ""} />;

  const [{ data: schools }, { data: majorGroups }] = await Promise.all([
    supabase
      .from("schools")
      .select("code, label")
      .eq("is_active", true)
      .order("sort_order"),
    supabase
      .from("major_groups")
      .select("code, label")
      .eq("is_active", true)
      .order("sort_order"),
  ]);

  return (
    <ProfileStep
      userId={user.id}
      next={next}
      schools={(schools ?? []) as Option[]}
      majorGroups={(majorGroups ?? []) as Option[]}
    />
  );
}

export default function Page({
  searchParams,
}: {
  searchParams: Promise<{ next?: string }>;
}) {
  return (
    <main className="min-h-svh bg-background px-4 py-6">
      <div className="mx-auto flex w-full max-w-[520px] flex-col gap-6">
        <div className="flex items-center justify-center gap-2">
          <BrandLogo />
          <span className="t-hl">Có Qua Có Lại</span>
        </div>
        <Suspense
          fallback={<div className="h-[320px] animate-pulse rounded-2xl bg-card" aria-hidden />}
        >
          <OnboardingFlow searchParams={searchParams} />
        </Suspense>
      </div>
    </main>
  );
}
