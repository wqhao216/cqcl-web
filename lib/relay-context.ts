// Dùng chung cho các route điền trên Fillback (/api/form/relay và /api/form/relay/section-images), chỉ chạy trên server.
// Batch RL2 tách từ app/api/form/relay/route.ts, giữ nguyên hành vi.
import { NextResponse } from "next/server";
import type { Answers, FormSchema, Trap } from "@/lib/form-schema";
import { createClient } from "@/lib/supabase/server";

type Ctx =
  | { result: "ok"; turn_id: string; code: string; status: string; hold_until: string; points: number;
      relay_form_id: string; trap_limit: number; traps: Trap[] }
  | { result: "not_relay" | "no_turn" };

/** Người đang đăng nhập đã bắt đầu lượt điền form này trên Fillback chưa. */
export async function relayContext(surveyId: string | null) {
  const secret = process.env.PLUGIN_SECRET;
  if (!secret) return { error: NextResponse.json({ error: "Máy chủ chưa cấu hình PLUGIN_SECRET." }, { status: 503 }) };
  if (!surveyId) return { error: NextResponse.json({ error: "Thiếu form." }, { status: 400 }) };
  const supabase = await createClient();
  const { data: auth } = await supabase.auth.getUser();
  if (!auth.user) return { error: NextResponse.json({ error: "Bạn cần đăng nhập." }, { status: 401 }) };
  const { data, error } = await supabase.rpc("fn_relay_context" as never, {
    p_secret: secret, p_survey_id: surveyId, p_user: auth.user.id,
  } as never);
  if (error) return { error: NextResponse.json({ error: error.message }, { status: 500 }) };
  const ctx = data as Ctx;
  if (ctx.result !== "ok") {
    return { error: NextResponse.json({ error: "Bạn cần bấm Bắt đầu điền trước." }, { status: 403 }) };
  }
  return { ctx, supabase, secret, userId: auth.user.id };
}

export const relayViewUrl = (id: string) => `https://docs.google.com/forms/d/e/${id}/viewform`;

/**
 * Chỉ giữ câu trả lời thuộc form, giới hạn độ dài. pages: số nguyên trong khoảng phần của form, bỏ trùng,
 * GIỮ thứ tự người điền đã đi (route gửi câu trả lời tự sắp xếp lại như trước).
 */
export function cleanRelayInput(
  schema: FormSchema,
  body: { answers?: Answers; other?: Record<string, string>; pages?: number[] },
): { answers: Answers; other: Record<string, string>; pages: number[] } {
  const allowed = new Set<string>(["emailAddress"]);
  for (const it of schema.items) {
    if (it.entry) allowed.add(it.entry);
    for (const row of it.rows ?? []) allowed.add(row.entry);
  }
  const answers: Answers = {};
  for (const [k, v] of Object.entries(body.answers ?? {})) {
    if (!allowed.has(k) || !Array.isArray(v)) continue;
    answers[k] = v.slice(0, 50).map((x) => String(x ?? "").slice(0, 5000));
  }
  const other: Record<string, string> = {};
  for (const [k, v] of Object.entries(body.other ?? {})) if (allowed.has(k)) other[k] = String(v ?? "").slice(0, 1000);
  const maxSection = schema.sections.length - 1;
  const pages = [...new Set((body.pages ?? [0]).filter((p) => Number.isInteger(p) && p >= 0 && p <= maxSection))];
  return { answers, other, pages };
}
