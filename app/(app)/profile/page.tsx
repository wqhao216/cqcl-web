// Hồ sơ: sửa thông tin dùng để ghép form (M2-03).
import Link from "next/link";
import { Suspense } from "react";
import { ProfileForm, type ProfileValues } from "@/components/account/profile-form";
import { loadCatalogs } from "@/lib/catalogs";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Hồ sơ" };

export default function ProfilePage() {
  return (
    <div className="space-y-6">
      <div className="space-y-1">
        <Link href="/account" className="t-foot font-semibold text-muted-foreground hover:text-foreground">
          ‹ Tài khoản
        </Link>
        <h1 className="t-lt">Hồ sơ của bạn</h1>
        <p className="t-sub c2">Chỉ dùng để ghép bạn với form đúng đối tượng. Người đăng form không thấy email của bạn.</p>
      </div>
      <Suspense fallback={<div className="h-96 animate-pulse rounded-3xl bg-muted" aria-busy="true" />}>
        <Body />
      </Suspense>
    </div>
  );
}

async function Body() {
  const supabase = await createClient();
  const { data: auth } = await supabase.auth.getUser();
  if (!auth.user) return <p className="t-sub c2">Bạn cần đăng nhập.</p>;
  const db = supabase as unknown as {
    from: (t: string) => { select: (c: string) => { eq: (k: string, v: string) => { maybeSingle: () => PromiseLike<{ data: ProfileValues | null }> } } };
  };
  const [{ data }, catalogs] = await Promise.all([
    db
      .from("profiles")
      .select("school,school_other,year_of_study,major_group,gender,age_range,employment_status,intent,accepts_invites")
      .eq("id", auth.user.id)
      .maybeSingle(),
    loadCatalogs(),
  ]);
  const initial: ProfileValues = data ?? {
    school: null, school_other: null, year_of_study: null, major_group: null, gender: null,
    age_range: null, employment_status: null, intent: null, accepts_invites: false,
  };
  return <ProfileForm userId={auth.user.id} initial={initial} schools={catalogs.schools} majorGroups={catalogs.majorGroups} />;
}
