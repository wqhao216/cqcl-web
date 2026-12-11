import { Suspense } from "react";
import Link from "next/link";
import { AppNav, BoostNavButton, ReciprocityNavButton } from "@/components/app-nav";
import { AdminNavLink } from "@/components/admin-nav-link";
import { Wordmark } from "@/components/brand-logo";
import { HeaderPoints } from "@/components/account/header-points";
import { NotificationBell } from "@/components/notification-bell";
import { PwaBoot } from "@/components/pwa/pwa-boot";
import { ReciprocityBanner } from "@/components/reciprocity-banner";
import { TourLauncher } from "@/components/tour/tour-launcher";
import { UserMenu } from "@/components/user-menu";

// Khung app cho các màn hình làm việc: nền Mist trơn, không quầng màu (xem docs/design.md).
export default function AppLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className="min-h-screen bg-background">
      <aside className="fixed inset-y-0 left-0 z-40 hidden w-[256px] flex-col border-r border-border bg-white/70 backdrop-blur-xl lg:flex">
        <div className="flex h-20 items-center justify-between px-6">
          <Link href="/surveys" aria-label="Fillback, về trang khám phá">
            <Wordmark height={28} />
          </Link>
          <Suspense fallback={null}><NotificationBell /></Suspense>
        </div>
        <Suspense fallback={null}><AppNav variant="side" /></Suspense>
        {/* Batch AD1: chỉ người quản trị thấy, kèm số form chờ duyệt */}
        <Suspense fallback={null}><AdminNavLink /></Suspense>
        <div className="mt-auto border-t border-border p-3">
          <Suspense fallback={null}><UserMenu /></Suspense>
        </div>
      </aside>
      <header className="glass sticky top-0 z-30 lg:hidden">
        <div className="flex h-16 items-center justify-between px-4">
          <Link href="/surveys" aria-label="Fillback, về trang khám phá">
            <Wordmark height={24} />
          </Link>
          <div className="flex items-center gap-2">
            {/* Batch UX3: chỉ hiện khi đã mở thu tiền (ngoại lệ hướng C, CLAUDE.md) */}
            <Suspense fallback={null}><BoostNavButton /></Suspense>
            {/* Batch MB3: lối vào Có qua có lại ở điện thoại (máy tính đã có ở thanh bên) */}
            <Suspense fallback={null}><ReciprocityNavButton /></Suspense>
            <Suspense fallback={null}><NotificationBell /></Suspense>
            <Suspense fallback={<span className="h-9 w-16 animate-pulse rounded-full bg-muted" />}>
              <HeaderPoints />
            </Suspense>
          </div>
        </div>
      </header>
      <main className="px-4 pb-32 pt-4 lg:ml-[256px] lg:px-10 lg:pb-12 lg:pt-10">
        <div className="mx-auto w-full max-w-[1000px]">
          {/* Batch NT1: banner điền lại (thay dải Có qua có lại ở 3 trang) */}
          <Suspense fallback={null}><ReciprocityBanner /></Suspense>
          {children}
        </div>
      </main>
      <Suspense fallback={null}><AppNav variant="bottom" /></Suspense>
      {/* Hướng dẫn sử dụng (Batch UX1). /s/[slug] nằm ngoài nhóm (app) nên gắn launcher riêng (Batch UX4). */}
      <Suspense fallback={null}><TourLauncher /></Suspense>
      {/* Batch NT1: đăng ký service worker, bắt nút cài app, đếm người mở dạng app */}
      <PwaBoot />
    </div>
  );
}
