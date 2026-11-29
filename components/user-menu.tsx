import Link from "next/link";
import { createClient } from "@/lib/supabase/server";
import { LogoutButton } from "@/components/logout-button";

export async function UserMenu() {
  const supabase = await createClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) {
    return <Link href="/auth/login" className="t-sub font-semibold text-secondary-foreground">Đăng nhập</Link>;
  }
  return (
    <div className="flex flex-col gap-2">
      <span className="t-foot c2 truncate">{user.email}</span>
      <LogoutButton />
    </div>
  );
}
