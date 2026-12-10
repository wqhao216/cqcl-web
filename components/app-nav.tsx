"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { Icon, type IconName } from "@/components/brand/icons";
import { PAID_ENABLED } from "@/lib/cqcl";
import { cn } from "@/lib/utils";

// 4 mục chính. "Đăng form" là nút riêng (nút tròn trên điện thoại, nút lớn trên máy tính).
// tour: điểm neo data-tour của hướng dẫn sử dụng (lib/tour.ts); cả thanh bên và thanh dưới cùng mang.
type NavItem = { href: string; label: string; short: string; icon: IconName; match: string[]; tour?: string };

// Batch UX3 (ngoại lệ Hạo chốt 06/12, hướng C, xem CLAUDE.md): đã mở thu tiền thì có mục "Gói Tăng tốc" riêng.
// Máy tính: mục thứ 5 ở thanh bên. Điện thoại: thanh dưới không đủ chỗ cho 5 mục (màn 360px), nên là nút
// <BoostNavButton /> trên thanh đầu trang. Chưa mở thu tiền thì không có mục này, /pricing vẫn thuộc Tài khoản.
const BOOST: NavItem = { href: "/pricing", label: "Gói Tăng tốc", short: "Gói", icon: "spark", match: ["/pricing"], tour: "nav-goi" };

const ACCOUNT_MATCH = ["/account", "/wallet", "/profile", "/settings", "/admin", ...(PAID_ENABLED ? [] : ["/pricing"])];

const MAIN: NavItem[] = [
  { href: "/surveys", label: "Khám phá", short: "Khám phá", icon: "explore", match: ["/surveys"] },
  { href: "/poster/surveys", label: "Form của tôi", short: "Form", icon: "forms", match: ["/poster"], tour: "nav-form" },
  { href: "/turns", label: "Lượt điền", short: "Lượt điền", icon: "turns", match: ["/turns"], tour: "nav-luot" },
  { href: "/account", label: "Tài khoản", short: "Tài khoản", icon: "profile", match: ACCOUNT_MATCH, tour: "nav-tai-khoan" },
];

const SIDE: NavItem[] = PAID_ENABLED ? [...MAIN.slice(0, 3), BOOST, MAIN[3]] : MAIN;

// Lối tắt phụ trong cột trái trên máy tính.
const SUB: { href: string; label: string; icon: IconName }[] = [
  { href: "/wallet", label: "Ví xu", icon: "wallet" },
  // Batch CQ1: chỉ lối tắt thanh bên máy tính, không vào MAIN hay thanh dưới điện thoại
  { href: "/co-qua-co-lai", label: "Có qua có lại", icon: "gift" },
  { href: "/settings", label: "Cài đặt", icon: "gear" },
];

function under(pathname: string, base: string) {
  return pathname === base || pathname.startsWith(base + "/");
}

function isActive(pathname: string, item: NavItem) {
  if (item.href === "/poster/surveys" && under(pathname, "/poster/surveys/new")) return false;
  return item.match.some((m) => under(pathname, m));
}

const PLUS = (
  <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" aria-hidden>
    <path d="M12 5v14M5 12h14" />
  </svg>
);

/**
 * Batch UX3: nút "Gói Tăng tốc" trên thanh đầu trang ở điện thoại (thanh dưới đã đủ 4 mục + nút Đăng form).
 * Màn hẹp hơn 460px chỉ hiện biểu tượng (đo 06/12: iPhone 390px kèm 3 chữ số xu thì tràn 8px; Batch MB3 thêm nút
 * Có qua có lại nên nâng mốc từ 400px lên 460px), aria-label vẫn đọc đủ tên. Chưa mở thu tiền thì không hiện.
 */
export function BoostNavButton() {
  const pathname = usePathname();
  if (!PAID_ENABLED) return null;
  const active = under(pathname, BOOST.href);
  return (
    <Link
      href={BOOST.href}
      aria-label={BOOST.label}
      aria-current={active ? "page" : undefined}
      data-tour={BOOST.tour}
      className={cn(
        "press shadow-soft flex h-9 min-w-9 flex-none items-center justify-center gap-1 rounded-full px-2 text-[13px] font-bold outline-none focus-visible:ring-2 focus-visible:ring-ring min-[460px]:pl-2 min-[460px]:pr-2.5",
        active ? "bg-butter" : "bg-butter-soft",
      )}
    >
      <Icon name={BOOST.icon} size={18} />
      <span className="hidden min-[460px]:inline">{BOOST.label}</span>
    </Link>
  );
}

/**
 * Batch MB3: lối vào "Có qua có lại" trên thanh đầu trang ở điện thoại. Thanh dưới không đủ chỗ cho mục thứ 5 (ghi chú UX3).
 * Chỉ biểu tượng, aria-label đọc đủ tên. Màn hẹp hơn 360px thì ẩn, khi đó vào từ trang Tài khoản.
 * Máy tính không đổi: vẫn là lối tắt ở thanh bên (SUB). Không đếm số form để không gọi thêm RPC mỗi lần đổi trang.
 */
export function ReciprocityNavButton() {
  const pathname = usePathname();
  const active = under(pathname, "/co-qua-co-lai");
  return (
    <Link
      href="/co-qua-co-lai"
      aria-label="Có qua có lại"
      aria-current={active ? "page" : undefined}
      className={cn(
        "press shadow-soft hidden h-9 w-9 flex-none items-center justify-center rounded-full outline-none focus-visible:ring-2 focus-visible:ring-ring min-[360px]:flex",
        active ? "bg-peach-soft" : "bg-card",
      )}
    >
      <Icon name="gift" size={20} />
    </Link>
  );
}

export function AppNav({ variant }: { variant: "side" | "bottom" }) {
  const pathname = usePathname();
  const postActive = under(pathname, "/poster/surveys/new");

  if (variant === "side") {
    return (
      <nav className="flex flex-col gap-1 px-3" aria-label="Điều hướng chính">
        <Link
          href="/poster/surveys/new"
          aria-current={postActive ? "page" : undefined}
          data-tour="dang-form"
          className="press bg-fab mb-3 flex h-12 items-center justify-center gap-2 rounded-full text-[15px] font-bold shadow-[0_8px_18px_rgba(111,143,232,0.28)]"
        >
          {PLUS}
          Đăng form
        </Link>
        {SIDE.map((item) => {
          const active = isActive(pathname, item);
          return (
            <Link
              key={item.href}
              href={item.href}
              aria-current={active ? "page" : undefined}
              data-tour={item.tour}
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
        <div className="my-3 h-px bg-border" />
        {SUB.map((s) => {
          const active = under(pathname, s.href);
          return (
            <Link
              key={s.href}
              href={s.href}
              className={cn(
                "press flex min-h-[38px] items-center gap-3 rounded-full px-4 text-[14px] outline-none transition-colors focus-visible:ring-2 focus-visible:ring-ring",
                active ? "font-semibold text-foreground" : "text-muted-foreground hover:bg-black/[0.04]",
              )}
            >
              <Icon name={s.icon} size={18} />
              {s.label}
            </Link>
          );
        })}
      </nav>
    );
  }

  return (
    <nav
      className="fixed inset-x-0 bottom-0 z-40 flex items-center gap-2.5 px-3.5 pb-[calc(env(safe-area-inset-bottom)+14px)] lg:hidden"
      aria-label="Điều hướng chính"
    >
      <div className="glass shadow-soft flex flex-1 items-center justify-between rounded-full p-1.5 ring-1 ring-white/70">
        {MAIN.map((item) => {
          const active = isActive(pathname, item);
          return (
            <Link
              key={item.href}
              href={item.href}
              aria-current={active ? "page" : undefined}
              aria-label={item.label}
              data-tour={item.tour}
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
        data-tour="dang-form"
        className="press bg-fab flex h-14 w-14 flex-none items-center justify-center rounded-full text-foreground shadow-[0_10px_22px_rgba(111,143,232,0.35),inset_0_1px_0_rgba(255,255,255,0.6)]"
      >
        {PLUS}
      </Link>
    </nav>
  );
}
