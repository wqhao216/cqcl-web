import { Suspense } from "react";
import Link from "next/link";
import { AppNav } from "@/components/app-nav";
import { BrandLogo } from "@/components/brand-logo";
import { UserMenu } from "@/components/user-menu";

export default function AppLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className="min-h-screen bg-background">
      <aside className="fixed inset-y-0 left-0 z-40 hidden w-[248px] flex-col border-r border-border bg-[rgba(246,246,248,0.8)] backdrop-blur-xl lg:flex">
        <Link href="/surveys" className="flex h-16 items-center gap-2 px-5">
          <BrandLogo />
          <span className="t-hl">Có Qua Có Lại</span>
        </Link>
        <Suspense fallback={null}><AppNav variant="side" /></Suspense>
        <div className="mt-auto border-t border-border p-4">
          <Suspense fallback={null}><UserMenu /></Suspense>
        </div>
      </aside>
      <header className="glass sticky top-0 z-30 border-b border-border lg:hidden">
        <div className="flex h-14 items-center gap-2 px-4">
          <BrandLogo />
          <span className="t-hl">Có Qua Có Lại</span>
        </div>
      </header>
      <main className="px-4 pb-28 pt-4 lg:ml-[248px] lg:px-8 lg:pb-10 lg:pt-8">
        <div className="mx-auto w-full max-w-[1000px]">{children}</div>
      </main>
      <Suspense fallback={null}><AppNav variant="bottom" /></Suspense>
    </div>
  );
}
