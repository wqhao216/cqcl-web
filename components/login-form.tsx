"use client";

import { useState } from "react";
import { useSearchParams } from "next/navigation";
import { createClient } from "@/lib/supabase/client";
import { safeNext } from "@/lib/onboarding";
import { cn } from "@/lib/utils";

function GoogleMark() {
  return (
    <svg viewBox="0 0 48 48" className="h-5 w-5" aria-hidden focusable="false">
      <path
        fill="#4285F4"
        d="M45.12 24.5c0-1.56-.14-3.06-.4-4.5H24v8.51h11.84c-.51 2.75-2.06 5.08-4.39 6.64v5.52h7.11c4.16-3.83 6.56-9.47 6.56-16.17z"
      />
      <path
        fill="#34A853"
        d="M24 46c5.94 0 10.92-1.97 14.56-5.33l-7.11-5.52c-1.97 1.32-4.49 2.1-7.45 2.1-5.73 0-10.58-3.87-12.31-9.07H4.34v5.73C7.96 41.07 15.4 46 24 46z"
      />
      <path
        fill="#FBBC05"
        d="M11.69 28.18c-.44-1.32-.69-2.73-.69-4.18s.25-2.86.69-4.18v-5.73H4.34A21.99 21.99 0 0 0 2 24c0 3.55.85 6.91 2.34 9.91l7.35-5.73z"
      />
      <path
        fill="#EA4335"
        d="M24 10.75c3.23 0 6.13 1.11 8.41 3.29l6.31-6.31C34.91 4.18 29.93 2 24 2 15.4 2 7.96 6.93 4.34 14.09l7.35 5.73c1.73-5.2 6.58-9.07 12.31-9.07z"
      />
    </svg>
  );
}

export function LoginForm({ className, ...props }: React.ComponentPropsWithoutRef<"div">) {
  const [isLoading, setIsLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const searchParams = useSearchParams();
  const next = safeNext(searchParams.get("next"));

  const signInWithGoogle = async () => {
    setIsLoading(true);
    setError(null);
    try {
      const supabase = createClient();
      const callback = `${window.location.origin}/auth/callback?next=${encodeURIComponent(next)}`;
      const { error } = await supabase.auth.signInWithOAuth({
        provider: "google",
        options: { redirectTo: callback, queryParams: { prompt: "select_account" } },
      });
      if (error) throw error;
      // Thành công thì trình duyệt đã rời trang, không cần tắt trạng thái chờ.
    } catch (err: unknown) {
      setError(
        err instanceof Error
          ? err.message
          : "Không mở được trang đăng nhập Google, mời bạn thử lại.",
      );
      setIsLoading(false);
    }
  };

  return (
    <div className={cn("flex flex-col gap-6", className)} {...props}>
      <div className="flex flex-col gap-5 rounded-2xl bg-card p-6">
        <div className="flex flex-col gap-1.5">
          <h1 className="t-t2">Đăng nhập</h1>
          <p className="t-sub c2">
            Dùng tài khoản Google của bạn. Chúng tôi chỉ lấy email để nhận ra bạn khi quay lại.
          </p>
        </div>

        <button
          type="button"
          onClick={signInWithGoogle}
          disabled={isLoading}
          className="press flex min-h-[50px] w-full items-center justify-center gap-3 rounded-xl border border-input bg-card px-5 text-[17px] font-semibold text-foreground transition-colors hover:bg-black/[0.03] disabled:opacity-60"
        >
          <GoogleMark />
          {isLoading ? "Đang mở Google…" : "Đăng nhập bằng Google"}
        </button>

        {error && (
          <p role="alert" className="t-foot text-destructive">
            {error}
          </p>
        )}

        <p className="t-foot c2">
          Nền tảng chỉ dành cho người từ 18 tuổi. Bước tiếp theo sẽ hỏi bạn xác nhận tuổi và
          đồng ý Điều khoản sử dụng cùng Thông báo xử lý dữ liệu cá nhân.
        </p>
      </div>
    </div>
  );
}
