// Batch RL2: ảnh của một phần sau phần đầu, gọi lúc người điền bấm "Tiếp" (trang điền trên Fillback).
//   POST { surveyId, answers, other, pages } → 200 { images } | 200 { images: {}, reason }
// pages là đường người điền đã đi, phần cuối của pages là phần cần ảnh. Câu trả lời chỉ dùng để Google mở phần đó
// (POST continue=1, không ghi nhận câu trả lời), không lưu, không ghi log. Xem luật an toàn ở lib/gform-sections.ts.
import { NextResponse } from "next/server";
import type { Answers } from "@/lib/form-schema";
import { readPublicForm, withCodeAnswer } from "@/lib/gform-public";
import { fetchSectionImages, IMAGE_RATE_MESSAGE, imageWalkEnabled, takeImageCall } from "@/lib/gform-sections";
import { cleanRelayInput, relayContext, relayViewUrl } from "@/lib/relay-context";

export const maxDuration = 30;

export async function POST(request: Request) {
  const body = (await request.json().catch(() => ({}))) as {
    surveyId?: string; answers?: Answers; other?: Record<string, string>; pages?: number[];
  };
  const c = await relayContext(body.surveyId ?? null);
  if ("error" in c) return c.error;
  if (!imageWalkEnabled()) return NextResponse.json({ images: {}, reason: "off" });
  if (!Array.isArray(body.pages)) return NextResponse.json({ images: {}, reason: "bad_pages" });
  if (!takeImageCall(c.userId)) return NextResponse.json({ error: IMAGE_RATE_MESSAGE }, { status: 429 });

  const r = await readPublicForm(relayViewUrl(c.ctx.relay_form_id));
  if (!r.ok) return NextResponse.json({ images: {}, reason: "not_form" });
  const { answers, other, pages } = cleanRelayInput(r.schema, body);
  // Batch FM1: đi qua phần có câu "Mã Fillback" bắt buộc thì cần mã lượt, không thì Google không mở phần kế
  const res = await fetchSectionImages(r.schema, withCodeAnswer(r.schema, answers, c.ctx.code), other, pages, 10_000).catch(
    () => ({ ok: false as const, reason: "network" as const, posts: 0 }),
  );
  return NextResponse.json(res.ok ? { images: res.images } : { images: {}, reason: res.reason });
}
