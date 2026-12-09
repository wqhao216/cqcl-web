"use client";

// Batch AD1: phần client của mục "Quản trị" (xem admin-nav-link.tsx). Layout không vẽ lại khi chuyển trang,
// nên số form chờ duyệt tự đọc lại mỗi lần đổi trang và mỗi 60 giây khi tab đang hiện. Lỗi thì giữ số cũ.
import Link from "next/link";
import { usePathname } from "next/navigation";
import { useEffect, useState } from "react";
import { Icon } from "@/components/brand/icons";
import { createClient } from "@/lib/supabase/client";
import { rpc } from "@/lib/cqcl";
import { cn } from "@/lib/utils";

export function AdminNavLinkClient({ initial }: { initial: number | null }) {
  const pathname = usePathname();
  const [count, setCount] = useState(initial);

  useEffect(() => {
    let alive = true;
    const load = () => {
      rpc<number>(createClient(), "fn_admin_pending_count")
        .then((n) => alive && setCount(n ?? 0))
        .catch(() => undefined);
    };
    load();
    const timer = window.setInterval(() => {
      if (document.visibilityState === "visible") load();
    }, 60_000);
    return () => {
      alive = false;
      window.clearInterval(timer);
    };
  }, [pathname]);

  const active = pathname === "/admin" || pathname.startsWith("/admin/");
  return (
    <div className="px-3">
      <Link
        href="/admin"
        aria-current={active ? "page" : undefined}
        aria-label={count ? `Quản trị, ${count} form chờ duyệt` : "Quản trị"}
        className={cn(
          "press flex min-h-[38px] items-center gap-3 rounded-full px-4 text-[14px] outline-none transition-colors focus-visible:ring-2 focus-visible:ring-ring",
          active ? "font-semibold text-foreground" : "text-muted-foreground hover:bg-black/[0.04]",
        )}
      >
        <Icon name="chart" size={18} />
        <span className="flex-1">Quản trị</span>
        {count ? (
          <span className="h-[20px] min-w-[20px] rounded-full bg-destructive px-1.5 text-center text-[11px] font-bold leading-[20px] text-white">
            {count > 99 ? "99+" : count}
          </span>
        ) : null}
      </Link>
    </div>
  );
}
