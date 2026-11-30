"use server";

import { createClient as createAdminClient } from "@supabase/supabase-js";
import { createClient } from "@/lib/supabase/server";
import type { Database } from "@/lib/database.types";

export type DeleteAccountResult = { ok: boolean; message?: string };

/**
 * Phương án dự phòng cho fn_accept_terms(p_is_18 => false):
 * contracts.md mục 4 nói nếu database không đủ quyền xoá thì trả `delete_failed`
 * và app xoá bằng server action dùng secret key.
 *
 * Chỉ xoá đúng tài khoản của người đang gọi, và chỉ khi hồ sơ chưa hoàn tất
 * (chưa có onboarded_at) để không bao giờ xoá tài khoản đã có ví và sổ điểm.
 */
export async function deleteOwnAccount(): Promise<DeleteAccountResult> {
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();

  // Không còn phiên: fn_accept_terms đã xoá xong rồi.
  if (!user) return { ok: true };

  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const secret = process.env.SUPABASE_SECRET_KEY;
  if (!url || !secret) {
    return {
      ok: false,
      message:
        "Chưa cấu hình SUPABASE_SECRET_KEY nên app không xoá được tài khoản. Mời bạn nhắn nhóm vận hành để xoá giúp.",
    };
  }

  const admin = createAdminClient<Database>(url, secret, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data: profile, error: readError } = await admin
    .from("profiles")
    .select("onboarded_at")
    .eq("id", user.id)
    .maybeSingle();
  if (readError) return { ok: false, message: readError.message };
  if (profile?.onboarded_at) {
    return {
      ok: false,
      message: "Tài khoản đã hoàn tất hồ sơ, không tự xoá được. Mời bạn nhắn nhóm vận hành.",
    };
  }

  const { error } = await admin.auth.admin.deleteUser(user.id);
  if (error) return { ok: false, message: error.message };
  return { ok: true };
}
