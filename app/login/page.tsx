import { Suspense } from "react";
import { BrandLogo } from "@/components/brand-logo";
import { LoginForm } from "@/components/login-form";

export const metadata = { title: "Đăng nhập" };

export default function Page() {
  return (
    <main className="flex min-h-svh w-full items-center justify-center bg-background p-6">
      <div className="flex w-full max-w-[420px] flex-col gap-6">
        <div className="flex items-center justify-center gap-2">
          <BrandLogo />
          <span className="t-hl">Có Qua Có Lại</span>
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
