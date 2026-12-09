"use client";

// Batch A7: chuông thông báo trên thanh điều hướng, có số chưa đọc.
// Client component vì layout không vẽ lại khi chuyển trang: chuông tự đọc lại số chưa đọc mỗi lần đổi trang,
// khi quay lại tab, và khi trang /notifications báo vừa đánh dấu đã đọc (sự kiện NOTIFICATIONS_CHANGED).
// Batch AD1: thêm đọc lại mỗi 60 giây khi tab đang hiện, để người quản trị thấy form mới chờ duyệt trong 1 phút.
import Link from "next/link";
import { usePathname } from "next/navigation";
import { useEffect, useState } from "react";
import { Icon } from "@/components/brand/icons";
import { createClient } from "@/lib/supabase/client";
import { rpc } from "@/lib/cqcl";
import { cn } from "@/lib/utils";

export const NOTIFICATIONS_CHANGED = "fillback:notifications";

export function NotificationBell({ className }: { className?: string }) {
  const pathname = usePathname();
  const [unread, setUnread] = useState(0);

  useEffect(() => {
    let alive = true;
    const load = () => {
      rpc<number>(createClient(), "fn_notifications_unread")
        .then((n) => alive && setUnread(n ?? 0))
        .catch(() => alive && setUnread(0));
    };
    const onVisible = () => document.visibilityState === "visible" && load();
    load();
    const timer = window.setInterval(() => {
      if (document.visibilityState === "visible") load();
    }, 60_000);
    window.addEventListener(NOTIFICATIONS_CHANGED, load);
    document.addEventListener("visibilitychange", onVisible);
    return () => {
      alive = false;
      window.clearInterval(timer);
      window.removeEventListener(NOTIFICATIONS_CHANGED, load);
      document.removeEventListener("visibilitychange", onVisible);
    };
  }, [pathname]);

  const active = pathname === "/notifications";
  return (
    <Link
      href="/notifications"
      aria-label={unread ? `Thông báo, ${unread} chưa đọc` : "Thông báo"}
      aria-current={active ? "page" : undefined}
      data-tour="chuong"
      className={cn(
        "press shadow-soft relative flex h-9 w-9 flex-none items-center justify-center rounded-full bg-card outline-none focus-visible:ring-2 focus-visible:ring-ring",
        className,
      )}
    >
      <Icon name="bell" size={20} />
      {unread > 0 && (
        <span className="absolute -right-1 -top-1 h-[18px] min-w-[18px] rounded-full bg-destructive px-1 text-center text-[11px] font-bold leading-[18px] text-white">
          {unread > 99 ? "99+" : unread}
        </span>
      )}
    </Link>
  );
}
