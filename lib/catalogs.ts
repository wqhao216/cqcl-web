import { createClient } from "@/lib/supabase/server";
import { MAJOR_GROUPS_FALLBACK, SCHOOLS_FALLBACK, type Option } from "@/lib/cqcl";

type Row = { code: string; label: string };

// Đọc danh mục trường và nhóm ngành; không đọc được thì dùng danh sách mã cố định.
export async function loadCatalogs(): Promise<{ schools: Option[]; majorGroups: Option[] }> {
  const supabase = await createClient();
  const db = supabase as unknown as {
    from: (t: string) => {
      select: (c: string) => {
        eq: (k: string, v: boolean) => { order: (k: string) => PromiseLike<{ data: Row[] | null }> };
      };
    };
  };
  const [s, m] = await Promise.all([
    db.from("schools").select("code,label").eq("is_active", true).order("sort_order"),
    db.from("major_groups").select("code,label").eq("is_active", true).order("sort_order"),
  ]);
  return {
    schools: s.data?.length ? s.data : SCHOOLS_FALLBACK,
    majorGroups: m.data?.length ? m.data : MAJOR_GROUPS_FALLBACK,
  };
}
