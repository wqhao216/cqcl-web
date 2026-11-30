import { createServerClient } from "@supabase/ssr";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "../database.types";
import { NextResponse, type NextRequest } from "next/server";
import { hasEnvVars } from "../utils";
import {
  ONBOARDING_FLAG_COLUMNS,
  destinationFor,
  isLoginPath,
  isOnboardingPath,
  isPublicPath,
  loginUrl,
  onboardingStep,
  safeNext,
  type OnboardingStep,
} from "../onboarding";

/**
 * Điều hướng bắt buộc (M1-03):
 * - chưa đăng nhập, trang riêng  → /login?next=<trang đang mở>
 * - đã đăng nhập, còn bước dở    → /onboarding?next=<trang đang mở>
 * - đã xong, đang ở /login hoặc /onboarding → về đúng trang trong next
 * - /s/..., /legal/..., /auth/..., /login luôn công khai
 */
export async function updateSession(request: NextRequest) {
  let supabaseResponse = NextResponse.next({ request });

  // If the env vars are not set, skip proxy check. You can remove this
  // once you setup the project.
  if (!hasEnvVars) {
    return supabaseResponse;
  }

  // With Fluid compute, don't put this client in a global environment
  // variable. Always create a new one on each request.
  const supabase = createServerClient<Database>(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!,
    {
      cookies: {
        getAll() {
          return request.cookies.getAll();
        },
        setAll(cookiesToSet) {
          cookiesToSet.forEach(({ name, value }) =>
            request.cookies.set(name, value),
          );
          supabaseResponse = NextResponse.next({
            request,
          });
          cookiesToSet.forEach(({ name, value, options }) =>
            supabaseResponse.cookies.set(name, value, options),
          );
        },
      },
    },
  );

  // Do not run code between createServerClient and
  // supabase.auth.getClaims(). A simple mistake could make it very hard to debug
  // issues with users being randomly logged out.

  // IMPORTANT: If you remove getClaims() and you use server-side rendering
  // with the Supabase client, your users may be randomly logged out.
  const { data } = await supabase.auth.getClaims();
  const user = data?.claims;
  }

  // Còn bước dở: /onboarding và các trang công khai đi tiếp, còn lại bị chặn.
  if (isOnboardingPath(pathname) || publicPath) return supabaseResponse;
  const next = safeNext(here);
  return redirectTo(request, supabaseResponse, destinationFor(step, next));
}

async function loadStep(
  supabase: SupabaseClient<Database>,
  userId: string,
): Promise<OnboardingStep | null> {
  const { data, error } = await supabase
    .from("profiles")
    .select(ONBOARDING_FLAG_COLUMNS)
    .eq("id", userId)
    .maybeSingle();
  if (error) return null;
  return onboardingStep(data);
}

/**
 * Chuyển hướng mà vẫn mang theo cookie phiên vừa được làm mới ở trên,
 * nếu không người dùng có thể bị đăng xuất ngẫu nhiên.
 */
function redirectTo(
  request: NextRequest,
  supabaseResponse: NextResponse,
  target: string,
) {
  const url = request.nextUrl.clone();
  const [pathname, query = ""] = target.split("?");
  url.pathname = pathname;
  url.search = query ? `?${query}` : "";
  url.hash = "";
  const response = NextResponse.redirect(url);
  supabaseResponse.cookies.getAll().forEach((cookie) => {
    response.cookies.set(cookie);
  });
  return response;
}
