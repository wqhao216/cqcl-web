// Xem thử form như người điền (trước khi đăng): trả cấu trúc Google Form công khai để hiện lại trong app.
// Chỉ đọc, không gửi gì về Google, không cần database. Yêu cầu đăng nhập để route không thành proxy mở.
import { NextResponse } from "next/server";
import { READ_REASON, readPublicForm } from "@/lib/gform-public";
import { imageWalkEnabled } from "@/lib/gform-sections";
import { createClient } from "@/lib/supabase/server";

export async function GET(request: Request) {
  const supabase = await createClient();
  const { data: auth } = await supabase.auth.getUser();
  if (!auth.user) return NextResponse.json({ error: "Bạn cần đăng nhập." }, { status: 401 });

  const url = new URL(request.url).searchParams.get("url") ?? "";
  if (!/^https:\/\//i.test(url)) return NextResponse.json({ error: "Link form không hợp lệ." }, { status: 400 });

  const r = await readPublicForm(url);
  if (!r.ok) return NextResponse.json({ error: READ_REASON[r.reason] ?? "Không đọc được form." }, { status: 502 });
  // Batch RL2: ảnh phần sau lấy lúc bấm "Tiếp" qua /api/form/preview/section-images (chỉ khi RELAY_IMAGE_WALK=1)
  return NextResponse.json({ schema: r.schema, imageSteps: imageWalkEnabled() });
}
