// Đọc câu trả lời mới từ các Google Form đã kết nối robot, tự chấm câu bẫy và tự đối soát.
// Gọi theo 2 cách:
//   1. Chạy tay dự phòng (GitHub Actions, workflow_dispatch): header Authorization: Bearer <CRON_SECRET>,
//      đọc mọi form. Lịch chính mỗi 5 phút là pg_cron trong Supabase (job 'fillback-deadlines' gọi
//      fn__run_scheduled, Batch CRON), không đi qua route này.
//      Lần này cũng chạy fn_run_deadlines: hết giữ chỗ, tạm dừng form chưa dán mã, tự chấp nhận,
//      chuyển vận hành, đóng form quá hạn (mốc lấy từ bảng app_config, mỗi lần chạy ghi 1 dòng job_runs).
//      Sau đó chạy fn_run_boost_orders (Batch B1a): QR hết hạn, đóng giao, quyết toán đơn Gói Tăng tốc.
//      Hai hàm lấy cùng khóa với pg_cron: nếu pg_cron đang chạy thì trả { skipped: true }, không chạy chồng.
//   2. Người dùng đã đăng nhập (vừa bấm "Tôi đã gửi form"): body { surveyId }, chỉ đọc form đó.
import { NextResponse } from "next/server";
import { countWrong, type Trap } from "@/lib/form-schema";
import { listCodes, robotConfigured } from "@/lib/google-forms";
import { createClient } from "@/lib/supabase/server";

type Target = { survey_id: string; form_id: string; question_id: string; synced_at: string | null; traps: Trap[]; trap_limit: number };
type SubmitResult = { result: string; code?: string; turn_id?: string };
type Deadlines = {
  skipped?: boolean;
  run_id: number | null;
  holds_expired: number;
  forms_paused: number;
  auto_accepted: number;
  moved_to_ops: number;
  forms_closed: number;
  error: string | null;
};
type BoostRun = { skipped?: boolean; payments_expired: number; deliveries_closed: number; orders_settled: number; error: string | null };

export const maxDuration = 60;

export async function POST(request: Request) {
  const secret = process.env.PLUGIN_SECRET;
  if (!secret) return NextResponse.json({ error: "Thiếu PLUGIN_SECRET." }, { status: 503 });
  const supabase = await createClient();
  const isCron = !!process.env.CRON_SECRET && request.headers.get("authorization") === `Bearer ${process.env.CRON_SECRET}`;
  const body = (await request.json().catch(() => ({}))) as { surveyId?: string };

  if (!isCron) {
    const { data: auth } = await supabase.auth.getUser();
    if (!auth.user || !body.surveyId) return NextResponse.json({ error: "Không có quyền." }, { status: 401 });
  }

  // Các mốc thời gian (giữ chỗ, tạm dừng, tự chấp nhận, vận hành, hạn chót). Lỗi thì ghi log và trả 500
  // để GitHub Actions báo đỏ, không nuốt lỗi. Lỗi của từng khối nằm trong deadlines.error (và job_runs.error).
  let deadlines: Deadlines | null = null;
  let deadlineError: string | null = null;
  if (isCron) {
    const { data, error: runError } = await supabase.rpc("fn_run_deadlines" as never, { p_secret: secret } as never);
    if (runError) {
      deadlineError = runError.message;
      console.error("[fillback-sync] fn_run_deadlines lỗi:", runError.message);
    } else {
      deadlines = data as Deadlines;
      if (deadlines?.skipped) console.info("[fillback-sync] pg_cron đang chạy tác vụ định kỳ, lần chạy tay này bỏ qua.");
      if (deadlines?.error) {
        deadlineError = deadlines.error;
        console.error(`[fillback-sync] fn_run_deadlines (job_runs #${deadlines.run_id}) có khối lỗi:`, deadlines.error);
      }
    }
  }
  // Đơn Gói Tăng tốc: chạy sau các mốc lượt để quyết toán thấy kết quả lượt mới nhất. Lỗi cũng báo đỏ.
  let boost: BoostRun | null = null;
  if (isCron) {
    const { data, error: boostRunError } = await supabase.rpc("fn_run_boost_orders" as never, { p_secret: secret } as never);
    if (boostRunError) {
      deadlineError = [deadlineError, `boost: ${boostRunError.message}`].filter(Boolean).join("; ");
      console.error("[fillback-sync] fn_run_boost_orders lỗi:", boostRunError.message);
    } else {
      boost = data as BoostRun;
      if (boost?.error) {
        deadlineError = [deadlineError, `boost: ${boost.error}`].filter(Boolean).join("; ");
        console.error("[fillback-sync] fn_run_boost_orders có khối lỗi:", boost.error);
      }
    }
  }
  const autoAccepted = deadlines?.auto_accepted ?? 0;
  const status = deadlineError ? 500 : 200;

  if (!robotConfigured()) {
    return NextResponse.json(
      { forms: 0, results: [], autoAccepted, deadlines, boost, deadlineError, robot: false },
      { status: isCron ? status : 503 },
    );
  }

  const { data: targets, error } = await supabase.rpc("fn_plugin_targets" as never, {
    p_secret: secret,
    p_survey_id: isCron ? null : body.surveyId,
  } as never);
  if (error) {
    console.error("[fillback-sync] fn_plugin_targets lỗi:", error.message);
    return NextResponse.json({ error: error.message, deadlines, deadlineError }, { status: 500 });
  }

  const results: (SubmitResult & { survey_id: string })[] = [];
  for (const t of (targets as Target[] | null) ?? []) {
    try {
      const codes = await listCodes(t.form_id, t.question_id, t.synced_at);
      const traps = t.traps ?? [];
      for (const c of codes) {
        // Có câu bẫy: robot tự chấm. Sai từ ngưỡng trở lên thì từ chối, còn lại thì duyệt như bình thường.
        const wrong = traps.length ? countWrong(traps, c.answers) : 0;
        const { data } =
          traps.length && wrong >= (t.trap_limit || 1)
            ? await supabase.rpc("fn_relay_trap_failed" as never, {
                p_secret: secret,
                p_survey_id: t.survey_id,
                p_code: c.code.trim().toUpperCase(),
                p_wrong: wrong,
              } as never)
            : await supabase.rpc("fn_plugin_submit" as never, {
                p_secret: secret,
                p_survey_id: t.survey_id,
                p_code: c.code,
                p_submitted_at: c.submittedAt,
                p_graded: traps.length > 0,
              } as never);
        if (data) results.push({ ...(data as SubmitResult), survey_id: t.survey_id });
      }
      await supabase.rpc("fn_plugin_mark_synced" as never, { p_secret: secret, p_survey_id: t.survey_id, p_error: null } as never);
    } catch (e) {
      const msg = (e as Error).message === "NO_ACCESS" ? "Robot mất quyền vào form" : (e as Error).message;
      await supabase.rpc("fn_plugin_mark_synced" as never, { p_secret: secret, p_survey_id: t.survey_id, p_error: msg } as never);
    }
  }

  return NextResponse.json(
    { forms: ((targets as Target[] | null) ?? []).length, results, autoAccepted, deadlines, deadlineError },
    { status },
  );
}
