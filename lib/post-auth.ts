import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/lib/database.types";
import {
  ONBOARDING_FLAG_COLUMNS,
  destinationFor,
  onboardingStep,
  safeNext,
} from "@/lib/onboarding";

/**
 * Sau khi có phiên đăng nhập: trả về trang cần tới.
 * Còn thiếu bước đồng ý hoặc hồ sơ bắt buộc thì về /onboarding,
 * xong hết thì về đúng trang trong `next`.
 */
export async function postAuthDestination(
  supabase: SupabaseClient<Database>,
  next?: string | null,
): Promise<string> {
  const target = safeNext(next ?? null);
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) return target;

  const { data } = await supabase
    .from("profiles")
    .select(ONBOARDING_FLAG_COLUMNS)
    .eq("id", user.id)
    .maybeSingle();

  return destinationFor(onboardingStep(data), target);
}
