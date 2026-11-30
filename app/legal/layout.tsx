import Link from "next/link";
import { BrandLogo } from "@/components/brand-logo";

export default function LegalLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className="min-h-screen bg-background">
      <header className="glass sticky top-0 z-30 border-b border-border">
        <div className="mx-auto flex h-14 w-full max-w-[720px] items-center gap-2 px-4">
          <Link href="/surveys" className="flex items-center gap-2">
            <BrandLogo />
            <span className="t-hl">Có Qua Có Lại</span>
          </Link>
        </div>
      </header>
      <main className="mx-auto w-full max-w-[720px] px-4 py-6">
        <article className="flex flex-col gap-4 rounded-2xl bg-card p-6">{children}</article>
      </main>
    </div>
  );
}
