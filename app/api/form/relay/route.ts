// Điền ngay trên Fillback.
//   GET  ?surveyId=…  → cấu trúc form cho người đã bắt đầu lượt (không có đáp án câu bẫy)
//   POST { surveyId, answers, other, pages } → chấm câu bẫy, gửi hộ về Google Form, tự duyệt lượt
// Batch SG1: Google bắt đăng nhập lúc gửi (Giới hạn ở 1 câu trả lời, thu email đã xác minh…) thì Fillback không gửi hộ
// được. GET báo người điền ngay khi mở form (trước khi mất công điền); POST bị Google từ chối vì lý do này thì báo rõ
// thay cho câu chung chung. Cả hai trường hợp đều nhờ database báo người đăng (fn_relay_signin_blocked, tối đa 1 lần
// mỗi ngày mỗi form). Không đổi trạng thái lượt hay form, không đụng xu.
import { NextResponse } from "next/server";
import { SIGNIN_FILLER_MESSAGE } from "@/lib/fill-mode";
import { countWrong, type Answers } from "@/lib/form-schema";
import { missingRequired, readPublicForm, READ_REASON, submitToGoogle, withCodeAnswer } from "@/lib/gform-public";
import { imageWalkEnabled } from "@/lib/gform-sections";
import { cleanRelayInput, relayContext as context, relayViewUrl as viewUrl } from "@/lib/relay-context";

export const maxDuration = 30;

type Ok = Exclude<Awaited<ReturnType<typeof context>>, { error: unknown }>;

/**
 * Batch SG1: nhờ database báo người đăng tắt cài đặt bắt đăng nhập. Lỗi ở đây (ví dụ chưa chạy migration sg1)
 * không được làm hỏng câu trả lời cho người điền, nên chỉ bỏ qua.
 */
async function reportSignIn(c: Ok, surveyId: string) {
  try {
    await c.supabase.rpc("fn_relay_signin_blocked" as never, {
      p_secret: c.secret, p_survey_id: surveyId, p_user: c.userId,
    } as never);
  } catch {
    // bỏ qua
  }
}

const signInBlocked = () => NextResponse.json({ error: SIGNIN_FILLER_MESSAGE, reason: "signin" }, { status: 409 });

export async function GET(request: Request) {
  const surveyId = new URL(request.url).searchParams.get("surveyId");
  const c = await context(surveyId);
  if ("error" in c) return c.error;
  const r = await readPublicForm(viewUrl(c.ctx.relay_form_id));
  if (!r.ok) return NextResponse.json({ error: READ_REASON[r.reason] ?? "Không đọc được form." }, { status: 502 });
  // Batch SG1: lượt đã gửi rồi thì vẫn trả form như cũ (route POST tự trả kết quả cũ, không gửi lại)
  if (r.schema.blockers.includes("signin") && ["filling", "hold_expired"].includes(c.ctx.status)) {
    await reportSignIn(c, surveyId!);
    return signInBlocked();
  }
  return NextResponse.json({
    schema: r.schema,
    // Batch RL2: ảnh phần sau lấy lúc bấm "Tiếp" qua /api/form/relay/section-images (chỉ khi RELAY_IMAGE_WALK=1)
    imageSteps: imageWalkEnabled(),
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

  // Chỉ giữ câu trả lời thuộc form, giới hạn độ dài (lib/relay-context.ts)
  const clean = cleanRelayInput(schema, body);
  const { answers, other } = clean;
  const pages = clean.pages.sort((a, b) => a - b);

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
  let sent: { ok: boolean; status: number; signin?: boolean };
  try {
    // Batch FM1: form có câu "Mã Fillback" (đã ẩn với người điền) thì gửi kèm mã lượt vào câu đó, để câu bắt buộc không
    // làm Google từ chối và người đăng vẫn thấy mã trong Sheet. Thêm SAU bước chấm câu bẫy và kiểm tra câu bắt buộc.
    sent = await submitToGoogle(schema, withCodeAnswer(schema, answers, ctx.code), other, pages, r.fbzx);
  } catch {
    sent = { ok: false, status: 0 };
  }
  if (!sent.ok) {
    // Batch SG1: Google từ chối vì bắt đăng nhập lúc gửi (người đăng bật cài đặt sau khi form được duyệt)
    if (sent.signin || schema.blockers.includes("signin")) {
      await reportSignIn(c, body.surveyId!);
      return signInBlocked();
    }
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
