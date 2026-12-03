import { Suspense } from "react";
import Link from "next/link";
import { AppNav } from "@/components/app-nav";
import { Wordmark } from "@/components/brand-logo";
import { Icon } from "@/components/brand/icons";
import { UserMenu } from "@/components/user-menu";

// Khung app cho các màn hình làm việc: nền Mist trơn, không quầng màu (xem docs/design.md).
export default function AppLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className="min-h-screen bg-background">
      <aside className="fixed inset-y-0 left-0 z-40 hidden w-[256px] flex-col border-r border-border bg-white/70 backdrop-blur-xl lg:flex">
        <Link href="/surveys" className="flex h-20 items-center px-6" aria-label="Fillback, về trang khám phá">
          <Wordmark height={28} />
        </Link>
        <Suspense fallback={null}><AppNav variant="side" /></Suspense>
        <div className="mt-auto border-t border-border p-4">
          <Suspense fallback={null}><UserMenu /></Suspense>
        </div>
      </aside>
      <header className="glass sticky top-0 z-30 lg:hidden">
        <div className="flex h-16 items-center justify-between px-4">
          <Link href="/surveys" aria-label="Fillback, về trang khám phá">
            <Wordmark height={24} />
          </Link>
          <Link
            href="/profile"
            aria-label="Hồ sơ"
            className="press shadow-soft flex h-10 w-10 items-center justify-center rounded-full bg-card"
          >
            <Icon name="profile" size={20} />
          </Link>
        </div>
      </header>
      <main className="px-4 pb-32 pt-4 lg:ml-[256px] lg:px-10 lg:pb-12 lg:pt-10">
        <div className="mx-auto w-full max-w-[1000px]">{children}</div>
      </main>
      <Suspense fallback={null}><AppNav variant="bottom" /></Suspense>
    </div>
  );
}
