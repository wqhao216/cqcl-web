import { Suspense } from "react";
import { Wordmark } from "@/components/brand-logo";
import { LoginForm } from "@/components/login-form";
import { InAppBrowserBox } from "@/components/pwa/install-guide";

export const metadata = { title: "Đăng nhập" };

// Mức xu, 10 xu khởi đầu và hạn 30 ngày: khớp "Quy tắc sản phẩm" trong CLAUDE.md và lib/cqcl.ts (LENGTH_TIERS).
const STEPS: { title: string; body: string }[] = [
  {
    title: "Điền form của người khác.",
    body: "Form 3–5 phút được 1 xu, 6–10 phút được 2 xu, 11–15 phút được 3 xu.",
  },
  {
    title: "Nhận xu khi lượt được duyệt.",
    body: "Tài khoản mới có sẵn 10 xu, dùng được ngay trong 30 ngày.",
  },
  {
    title: "Dùng xu để đăng form của bạn.",
    body: "Fillback đưa form tới những người đúng đối tượng bạn chọn.",
  },
];

export default function Page() {
  return (
    // Điện thoại: xếp từ trên xuống để nút Google nằm trong màn hình đầu; máy tính: căn giữa.
    <main className="bg-mesh flex min-h-svh w-full items-start justify-center p-6 sm:items-center">
      <div className="flex w-full max-w-[420px] flex-col gap-6">
        <div className="flex flex-col items-center gap-2">
          <Wordmark height={40} />
          <p className="t-foot c2">Có đi, có form.</p>
        </div>
        {/* Batch NT1: Google không cho đăng nhập trong trình duyệt của Zalo, Messenger: hướng dẫn mở bằng Chrome/Safari */}
        <InAppBrowserBox compact />
        <Suspense
          fallback={
            <div className="h-[260px] animate-pulse rounded-2xl bg-card" aria-hidden />
          }
        >
          <LoginForm />
        </Suspense>

        <section aria-labelledby="how-it-works" className="flex flex-col gap-4 rounded-2xl bg-card p-6">
          <h2 id="how-it-works" className="t-hl">
            Fillback hoạt động thế nào
          </h2>
          <ol className="flex flex-col gap-4">
            {STEPS.map((s, i) => (
              <li key={s.title} className="flex gap-3">
                <span
                  className="flex h-8 w-8 flex-none items-center justify-center rounded-full bg-butter text-sm font-extrabold"
                  aria-hidden
                >
                  {i + 1}
                </span>
                <p className="t-sub">
                  <b>{s.title}</b> <span className="c2">{s.body}</span>
                </p>
              </li>
            ))}
          </ol>
        </section>
      </div>
    </main>
  );
}
