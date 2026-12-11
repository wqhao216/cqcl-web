import Link from "next/link";
import { InstallAppLink } from "@/components/pwa/install-hint";
import { createClient } from "@/lib/supabase/server";

// Thẻ người dùng ở chân cột trái (máy tính). Bấm vào mở trang Tài khoản.
export async function UserMenu() {
  const supabase = await createClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) {
    return (
      <Link href="/login" className="press flex h-11 items-center justify-center rounded-full bg-primary text-[15px] font-semibold text-primary-foreground">
        Đăng nhập
      </Link>
    );
  }
  const email = user.email ?? "";
  return (
    <>
      {/* Batch NT1: lối vào /cai-app, tự ẩn khi đã mở dạng app và đã bật thông báo trên máy này */}
      <InstallAppLink
        note={false}
        className="press mb-1 flex items-center gap-2 rounded-2xl px-3 py-2 text-left text-muted-foreground hover:bg-black/[0.04] hover:text-foreground"
      />
      <Link href="/account" className="press flex items-center gap-3 rounded-2xl p-2 hover:bg-black/[0.04]">
        <span className="flex h-10 w-10 flex-none items-center justify-center rounded-full bg-[linear-gradient(135deg,#FFE08A,#FFC4A3)] font-extrabold uppercase">
          {email.charAt(0) || "?"}
        </span>
        <span className="min-w-0">
          <span className="block truncate text-sm font-semibold">{email}</span>
          <span className="t-cap c2 block">Xem tài khoản</span>
        </span>
      </Link>
    </>
  );
}
