"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { Icon, type IconName } from "@/components/brand/icons";
import { cn } from "@/lib/utils";

type NavItem = { href: string; label: string; short: string; icon: IconName };

const NAV_ITEMS: NavItem[] = [
  { href: "/surveys", label: "Khám phá form", short: "Khám phá", icon: "explore" },
  { href: "/poster/surveys/new", label: "Đăng form", short: "Đăng form", icon: "post" },
  { href: "/poster/surveys", label: "Form của tôi", short: "Form của tôi", icon: "forms" },
  { href: "/turns", label: "Lượt đã điền", short: "Lượt điền", icon: "turns" },
  { href: "/wallet", label: "Ví điểm", short: "Ví", icon: "wallet" },
  { href: "/profile", label: "Hồ sơ", short: "Hồ sơ", icon: "profile" },
];

// Thanh dưới trên điện thoại: 4 mục trong viên trắng, "Đăng form" là nút tròn riêng.
const BOTTOM = ["/surveys", "/poster/surveys", "/turns", "/wallet"];

function isActive(pathname: string, href: string) {
  if (href === "/poster/surveys") {
    return pathname === href || (pathname.startsWith(href + "/") && !pathname.startsWith("/poster/surveys/new"));
  }
  return pathname === href || pathname.startsWith(href + "/");
}

export function AppNav({ variant }: { variant: "side" | "bottom" }) {
  const pathname = usePathname();

  if (variant === "side") {
    return (
      <nav className="flex flex-col gap-1 px-3" aria-label="Điều hướng chính">
        {NAV_ITEMS.map((item) => {
          const active = isActive(pathname, item.href);
          return (
            <Link
              key={item.href}
              href={item.href}
              aria-current={active ? "page" : undefined}
              className={cn(
                "press flex min-h-[44px] items-center gap-3 rounded-full px-4 text-[15px] outline-none transition-colors focus-visible:ring-2 focus-visible:ring-ring",
                active ? "bg-secondary font-semibold text-foreground" : "text-foreground/80 hover:bg-black/[0.04]",
              )}
            >
              <Icon name={item.icon} solid={active} size={22} />
              {item.label}
            </Link>
          );
        })}
      </nav>
    );
  }

  const items = NAV_ITEMS.filter((i) => BOTTOM.includes(i.href));
  const postActive = isActive(pathname, "/poster/surveys/new");

  return (
    <nav
      className="fixed inset-x-0 bottom-0 z-40 flex items-center gap-2.5 px-3.5 pb-[calc(env(safe-area-inset-bottom)+14px)] lg:hidden"
      aria-label="Điều hướng chính"
    >
      <div className="glass shadow-soft flex flex-1 items-center justify-between rounded-full p-1.5 ring-1 ring-white/70">
        {items.map((item) => {
          const active = isActive(pathname, item.href);
          return (
            <Link
              key={item.href}
              href={item.href}
              aria-current={active ? "page" : undefined}
              aria-label={item.label}
              className={cn(
                "press flex h-11 items-center gap-1.5 rounded-full outline-none transition-colors focus-visible:ring-2 focus-visible:ring-ring",
                active ? "bg-secondary pl-3 pr-3.5" : "w-11 justify-center text-foreground/75",
              )}
            >
              <Icon name={item.icon} solid={active} size={22} />
              {active && <span className="text-[13px] font-bold">{item.short}</span>}
            </Link>
          );
        })}
      </div>
      <Link
        href="/poster/surveys/new"
        aria-label="Đăng form"
        aria-current={postActive ? "page" : undefined}
        className="press bg-fab flex h-14 w-14 flex-none items-center justify-center rounded-full text-foreground shadow-[0_10px_22px_rgba(111,143,232,0.35),inset_0_1px_0_rgba(255,255,255,0.6)]"
      >
        <svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" aria-hidden>
          <path d="M12 5v14M5 12h14" />
        </svg>
      </Link>
    </nav>
  );
}
