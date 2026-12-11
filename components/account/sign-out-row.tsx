"use client";

import { useRouter } from "next/navigation";
import { Icon } from "@/components/brand/icons";
import { disablePush } from "@/lib/push";
import { createClient } from "@/lib/supabase/client";

export function SignOutRow({ className }: { className?: string }) {
  const router = useRouter();
  async function logout() {
    // Batch NT1: tắt thông báo đẩy trên máy này trước khi đăng xuất (người sau dùng máy không nhận tin của mình)
    await disablePush().catch(() => undefined);
    await createClient().auth.signOut();
    router.replace("/login");
    router.refresh();
  }
  return (
    <button type="button" onClick={logout} className={className}>
      <span className="flex h-11 w-11 flex-none items-center justify-center rounded-full bg-destructive/10 text-destructive">
        <Icon name="logout" size={20} />
      </span>
      <span className="flex-1 text-[15px] font-semibold text-destructive">Đăng xuất</span>
    </button>
  );
}
