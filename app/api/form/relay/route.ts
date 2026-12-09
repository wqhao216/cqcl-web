// Điền ngay trên Fillback.
//   GET  ?surveyId=…  → cấu trúc form cho người đã bắt đầu lượt (không có đáp án câu bẫy)
//   POST { surveyId, answers, other, pages } → chấm câu bẫy, gửi hộ về Google Form, tự duyệt lượt
import { NextResponse } from "next/server";
import { countWrong, type Answers, type Trap } from "@/lib/form-schema";
import { missingRequired, readPublicForm, READ_REASON, submitToGoogle } from "@/lib/gform-public";
import { fillSectionImages } from "@/lib/gform-sections";
import { createClient } from "@/lib/supabase/server";

type Ctx =
  | { result: "ok"; turn_id: string; code: string; status: string; hold_until: string; points: number;
      relay_form_id: string; trap_limit: number; traps: Trap[] }
  | { result: "not_relay" | "no_turn" };

export const maxDuration = 30;

async function context(surveyId: string | null) {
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
  return { ctx, supabase, secret };
}

const viewUrl = (id: string) => `https://docs.google.com/forms/d/e/${id}/viewform`;

export async function GET(request: Request) {
  const surveyId = new URL(request.url).searchParams.get("surveyId");
  const c = await context(surveyId);
  if ("error" in c) return c.error;
  const r = await readPublicForm(viewUrl(c.ctx.relay_form_id));
  if (!r.ok) return NextResponse.json({ error: READ_REASON[r.reason] ?? "Không đọc được form." }, { status: 502 });
  // Batch RL1: ảnh của phần 2 trở đi (chỉ khi RELAY_IMAGE_WALK=1). Chỉ ở GET để hiện form; POST gửi câu trả lời không gọi.
  await fillSectionImages(r.schema);
  return NextResponse.json({
    schema: r.schema,
    turn: { id: c.ctx.turn_id, code: c.ctx.code, status: c.ctx.status, hold_until: c.ctx.hold_until, points: c.ctx.points },
  });
}

export async function POST(request: Request) {
  const body = (await request.json().catch(() => ({}))) as {
    surveyId?: string; answers?: Answers; other?: Record<string, string>; pages?: number[];
  };
  const c = await context(body.surveyId ?? null);
  if ("error" in c) return c.error;
  const { ctx, supabase, secret } = c;

  // Đã gửi rồi (bấm 2 lần, mở 2 tab): không gửi lại về Google
  if (!["filling", "hold_expired"].includes(ctx.status)) {
    return NextResponse.json({ result: ctx.status === "pending_review" ? "flagged" : ctx.status });
  }

  const r = await readPublicForm(viewUrl(ctx.relay_form_id), { fresh: true });
  if (!r.ok) return NextResponse.json({ error: READ_REASON[r.reason] ?? "Không đọc được form." }, { status: 502 });
  const schema = r.schema;

  // Chỉ giữ câu trả lời thuộc form, giới hạn độ dài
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
  const pages = [...new Set((body.pages ?? [0]).filter((p) => Number.isInteger(p) && p >= 0 && p <= maxSection))].sort((a, b) => a - b);

  const missing = missingRequired(schema, answers, pages);
  if (missing.length) {
    return NextResponse.json({ error: `Bạn chưa trả lời câu bắt buộc: ${missing.slice(0, 3).join("; ")}`, missing }, { status: 400 });
  }

  // Câu bẫy: sai từ ngưỡng trở lên thì từ chối, không gửi câu trả lời về form
  const wrong = ctx.traps.length ? countWrong(ctx.traps, answers) : 0;
  if (ctx.traps.length && wrong >= (ctx.trap_limit || 1)) {
    const { data } = await supabase.rpc("fn_relay_trap_failed" as never, {
      p_secret: secret, p_survey_id: body.surveyId, p_code: ctx.code, p_wrong: wrong,
    } as never);
    return NextResponse.json({ result: (data as { result?: string } | null)?.result ?? "rejected", reason: "attention_check_failed" });
  }

  // Không ghi log câu trả lời ở bất kỳ đâu: chỉ chuyển tiếp tới Google. Lỗi mạng cũng không in nội dung.
  let sent: { ok: boolean; status: number };
  try {
    sent = await submitToGoogle(schema, answers, other, pages, r.fbzx);
  } catch {
    sent = { ok: false, status: 0 };
  }
  if (!sent.ok) {
    return NextResponse.json(
      { error: "Google Form chưa nhận câu trả lời. Vui lòng kiểm tra các câu bắt buộc rồi gửi lại.", status: sent.status },
      { status: 502 },
    );
  }

  const { data, error } = await supabase.rpc("fn_plugin_submit" as never, {
    p_secret: secret, p_survey_id: body.surveyId, p_code: ctx.code, p_submitted_at: new Date().toISOString(), p_graded: true,
  } as never);
  if (error) return NextResponse.json({ error: error.message }, { status: 500 });
  return NextResponse.json(data);
}
