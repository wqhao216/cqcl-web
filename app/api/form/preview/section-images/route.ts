// Batch RL2: ảnh của một phần sau phần đầu khi người đăng xem thử form (trước khi đăng).
//   POST { url, answers, other, pages } → 200 { images } | 200 { images: {}, reason }
// Chỉ cần đăng nhập (không có lượt). Câu trả lời chỉ dùng để Google mở phần đó (POST continue=1, không ghi nhận
// câu trả lời), không lưu, không ghi log. Xem luật an toàn ở lib/gform-sections.ts.
import { NextResponse } from "next/server";
import type { Answers } from "@/lib/form-schema";
import { readPublicForm, withCodeAnswer } from "@/lib/gform-public";
import { fetchSectionImages, IMAGE_RATE_MESSAGE, imageWalkEnabled, takeImageCall } from "@/lib/gform-sections";
import { cleanRelayInput } from "@/lib/relay-context";
import { createClient } from "@/lib/supabase/server";

export const maxDuration = 30;

export async function POST(request: Request) {
  const body = (await request.json().catch(() => ({}))) as {
    url?: string; answers?: Answers; other?: Record<string, string>; pages?: number[];
  };
  const supabase = await createClient();
  const { data: auth } = await supabase.auth.getUser();
  if (!auth.user) return NextResponse.json({ error: "Bạn cần đăng nhập." }, { status: 401 });

  const url = typeof body.url === "string" ? body.url : "";
  if (!/^https:\/\//i.test(url)) return NextResponse.json({ error: "Link form không hợp lệ." }, { status: 400 });
  if (!imageWalkEnabled()) return NextResponse.json({ images: {}, reason: "off" });
  if (!Array.isArray(body.pages)) return NextResponse.json({ images: {}, reason: "bad_pages" });
  if (!takeImageCall(auth.user.id)) return NextResponse.json({ error: IMAGE_RATE_MESSAGE }, { status: 429 });

  const r = await readPublicForm(url);
  if (!r.ok) return NextResponse.json({ images: {}, reason: "not_form" });
  const { answers, other, pages } = cleanRelayInput(r.schema, body);
  // Batch FM1: bản xem thử không có lượt nên gửi "PREVIEW" vào câu "Mã Fillback" để đi qua phần chứa câu đó.
  // Chỉ dùng cho POST continue=1 (Google không ghi nhận câu trả lời), bản xem thử không bao giờ gửi câu trả lời thật.
  const res = await fetchSectionImages(r.schema, withCodeAnswer(r.schema, answers, "PREVIEW"), other, pages, 10_000).catch(
    () => ({ ok: false as const, reason: "network" as const, posts: 0 }),
  );
  return NextResponse.json(res.ok ? { images: res.images } : { images: {}, reason: res.reason });
}
