import { Suspense } from "react";
import { Wordmark } from "@/components/brand-logo";
import { LoginForm } from "@/components/login-form";

export const metadata = { title: "Đăng nhập" };

export default function Page() {
  return (
    <main className="bg-mesh flex min-h-svh w-full items-center justify-center p-6">
      <div className="flex w-full max-w-[420px] flex-col gap-6">
        <div className="flex flex-col items-center gap-2">
          <Wordmark height={40} />
          <p className="t-foot c2">Có đi, có form.</p>
        </div>
        <Suspense
          fallback={
            <div className="h-[260px] animate-pulse rounded-2xl bg-card" aria-hidden />
          }
        >
          <LoginForm />
        </Suspense>
      </div>
    </main>
  );
}
