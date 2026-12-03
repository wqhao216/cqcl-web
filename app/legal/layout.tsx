import Link from "next/link";
import { Wordmark } from "@/components/brand-logo";

export default function LegalLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className="min-h-screen bg-background">
      <header className="glass sticky top-0 z-30 border-b border-border">
        <div className="mx-auto flex h-14 w-full max-w-[720px] items-center gap-2 px-4">
          <Link href="/surveys" aria-label="Fillback">
            <Wordmark height={24} />
          </Link>
        </div>
      </header>
      <main className="mx-auto w-full max-w-[720px] px-4 py-6">
        <article className="shadow-soft flex flex-col gap-4 rounded-3xl bg-card p-6 sm:p-8">{children}</article>
      </main>
    </div>
  );
}
