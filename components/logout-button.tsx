"use client";

import { createClient } from "@/lib/supabase/client";
import { disablePush } from "@/lib/push";
import { Button } from "@/components/ui/button";
import { useRouter } from "next/navigation";

export function LogoutButton() {
  const router = useRouter();

  const logout = async () => {
    const supabase = createClient();
    // Batch NT1: tắt thông báo đẩy trên máy này trước khi đăng xuất
    await disablePush().catch(() => undefined);
    await supabase.auth.signOut();
    router.replace("/login");
    router.refresh();
  };

  return (
    <Button onClick={logout} variant="secondary" className="w-full">
      Đăng xuất
    </Button>
  );
}
