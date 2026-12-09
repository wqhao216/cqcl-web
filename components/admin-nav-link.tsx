// Batch AD1: mục "Quản trị" ở thanh bên (máy tính), chỉ người quản trị thấy, kèm số form chờ duyệt.
// Tách riêng khỏi AppNav (client, không biết ai là quản trị) để không đụng các điểm neo data-tour của hướng dẫn.
// Điện thoại không có mục này: thanh dưới đã đủ chỗ, người quản trị vào /admin từ trang Tài khoản.
import { AdminNavLinkClient } from "@/components/admin-nav-link-client";
import { rpc } from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/server";

type ProfilesTable = {
  from: (t: string) => {
    select: (c: string) => { eq: (k: string, v: string) => { maybeSingle: () => PromiseLike<{ data: { is_admin: boolean } | null }> } };
  };
};

export async function AdminNavLink() {
  const supabase = await createClient();
  const { data: auth } = await supabase.auth.getUser();
  if (!auth.user) return null;
  // RLS cho người dùng đọc dòng hồ sơ của chính mình
  const { data: p } = await (supabase as unknown as ProfilesTable)
    .from("profiles")
    .select("is_admin")
    .eq("id", auth.user.id)
    .maybeSingle();
  if (!p?.is_admin) return null;
  const count = await rpc<number>(supabase, "fn_admin_pending_count").catch(() => null);
  return <AdminNavLinkClient initial={count} />;
}
