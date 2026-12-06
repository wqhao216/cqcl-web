import Link from "next/link";
import { rpc } from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/server";

// Viên xu ở thanh trên cùng (điện thoại). Bấm vào mở Ví.
export async function HeaderPoints() {
  const supabase = await createClient();
  const w = await rpc<{ available: number } | null>(supabase, "fn_my_wallet").catch(() => null);
  if (!w) {
    return (
      <Link href="/login" className="press shadow-soft rounded-full bg-card px-4 py-2 text-[13px] font-bold">
        Đăng nhập
      </Link>
    );
  }
  return (
    <Link
      href="/wallet"
      aria-label={`Ví: ${w.available} xu`}
      data-tour="xu"
      className="press shadow-soft flex items-center gap-1.5 rounded-full bg-card py-1 pl-1 pr-3.5"
    >
      <span className="flex h-7 w-7 items-center justify-center rounded-full bg-butter text-xs font-extrabold">★</span>
      <span className="text-sm font-extrabold">{w.available}</span>
    </Link>
  );
}
