import { NextResponse, type NextRequest } from "next/server";
import { createClient } from "@/lib/supabase/server";
import {
  ONBOARDING_FLAG_COLUMNS,
  destinationFor,
  onboardingStep,
  safeNext,
} from "@/lib/onboarding";

/**
 * Nơi Google (và link xác nhận email của template) trả người dùng về.
 * Đổi code thành phiên đăng nhập rồi đẩy tới đúng bước còn thiếu.
 * Dòng profiles do trigger on_auth_user_created tạo, ở đây không tạo lại.
 */
export async function GET(request: NextRequest) {
  const { searchParams, origin } = new URL(request.url);
  const base = publicOrigin(request, origin);
  const code = searchParams.get("code");
  const next = safeNext(searchParams.get("next"));
  const oauthError = searchParams.get("error_description") ?? searchParams.get("error");

  if (oauthError) return errorRedirect(base, oauthError);
  if (!code) return errorRedirect(base, "Thiếu mã đăng nhập trong link quay về.");

  const supabase = await createClient();
  const { error } = await supabase.auth.exchangeCodeForSession(code);
  if (error) return errorRedirect(base, error.message);

  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) return errorRedirect(base, "Không đọc được tài khoản sau khi đăng nhập.");

  const { data: profile } = await supabase
    .from("profiles")
    .select(ONBOARDING_FLAG_COLUMNS)
    .eq("id", user.id)
    .maybeSingle();

  return NextResponse.redirect(`${base}${destinationFor(onboardingStep(profile), next)}`);
}

/** Sau proxy của Vercel, host thật nằm ở x-forwarded-host. */
function publicOrigin(request: NextRequest, origin: string) {
  if (process.env.NODE_ENV === "development") return origin;
  const forwardedHost = request.headers.get("x-forwarded-host");
  return forwardedHost ? `https://${forwardedHost}` : origin;
}

function errorRedirect(base: string, message: string) {
  return NextResponse.redirect(`${base}/auth/error?error=${encodeURIComponent(message)}`);
}
