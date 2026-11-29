"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { ClipboardList, FolderOpen, ListChecks, SquarePen, UserRound, Wallet } from "lucide-react";
import { cn } from "@/lib/utils";

const NAV_ITEMS = [
  { href: "/surveys", label: "Khảo sát cho bạn", short: "Khảo sát", icon: ClipboardList },
  { href: "/poster/surveys/new", label: "Đăng khảo sát", short: "Đăng bài", icon: SquarePen },
  { href: "/poster/surveys", label: "Bài của tôi", short: "Bài của tôi", icon: FolderOpen },
  { href: "/turns", label: "Lượt đã điền", short: "Lượt điền", icon: ListChecks },
  { href: "/wallet", label: "Ví", short: "Ví", icon: Wallet },
  { href: "/profile", label: "Hồ sơ", short: "Hồ sơ", icon: UserRound },
];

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
      <nav className="flex flex-col gap-1 px-3">
        {NAV_ITEMS.map((item) => {
          const Icon = item.icon;
          const active = isActive(pathname, item.href);
          return (
            <Link key={item.href} href={item.href}
              className={cn("press flex min-h-[44px] items-center gap-3 rounded-[10px] px-3 text-[15px] transition-colors",
                active ? "bg-secondary font-semibold text-secondary-foreground" : "text-foreground hover:bg-black/[0.04]")}>
              <Icon className="h-5 w-5" aria-hidden />
              {item.label}
            </Link>
          );
        })}
      </nav>
    );
  }

  return (
    <nav className="glass fixed inset-x-0 bottom-0 z-40 grid grid-cols-6 border-t border-border pb-[env(safe-area-inset-bottom)] lg:hidden">
      {NAV_ITEMS.map((item) => {
        const Icon = item.icon;
        const active = isActive(pathname, item.href);
        return (
          <Link key={item.href} href={item.href}
            className={cn("press flex flex-col items-center gap-0.5 pb-1.5 pt-2 text-[10px] font-medium leading-tight",
              active ? "text-primary" : "text-muted-foreground")}>
            <Icon className="h-6 w-6" aria-hidden />
            <span className="text-center">{item.short}</span>
          </Link>
        );
      })}
    </nav>
  );
}
