// Đọc câu trả lời mới từ các Google Form đã kết nối và tự đối soát.
// Gọi theo 2 cách:
//   1. Lịch chạy (GitHub Actions mỗi 5 phút): header Authorization: Bearer <CRON_SECRET>, đọc mọi form.
//   2. Người dùng đã đăng nhập (vừa bấm "Tôi đã gửi form"): body { surveyId }, chỉ đọc form đó.
import { NextResponse } from "next/server";
import { listCodes, robotConfigured } from "@/lib/google-forms";
import { createClient } from "@/lib/supabase/server";

type Target = { survey_id: string; form_id: string; question_id: string; synced_at: string | null };
type SubmitResult = { result: string; code: string; turn_id?: string };

export const maxDuration = 60;

export async function POST(request: Request) {
  const secret = process.env.PLUGIN_SECRET;
  if (!secret || !robotConfigured()) {
    return NextResponse.json({ error: "Robot chưa được bật." }, { status: 503 });
  }
  const supabase = await createClient();
  const isCron = !!process.env.CRON_SECRET && request.headers.get("authorization") === `Bearer ${process.env.CRON_SECRET}`;
  const body = (await request.json().catch(() => ({}))) as { surveyId?: string };

  if (!isCron) {
    const { data: auth } = await supabase.auth.getUser();
    if (!auth.user || !body.surveyId) return NextResponse.json({ error: "Không có quyền." }, { status: 401 });
  }

  const { data: targets, error } = await supabase.rpc("fn_plugin_targets" as never, {
    p_secret: secret,
    p_survey_id: isCron ? null : body.surveyId,
  } as never);
  if (error) return NextResponse.json({ error: error.message }, { status: 500 });

  const results: (SubmitResult & { survey_id: string })[] = [];
  for (const t of (targets as Target[] | null) ?? []) {
    try {
      const codes = await listCodes(t.form_id, t.question_id, t.synced_at);
      for (const c of codes) {
        const { data } = await supabase.rpc("fn_plugin_submit" as never, {
          p_secret: secret,
          p_survey_id: t.survey_id,
          p_code: c.code,
          p_submitted_at: c.submittedAt,
        } as never);
        if (data) results.push({ ...(data as SubmitResult), survey_id: t.survey_id });
      }
      await supabase.rpc("fn_plugin_mark_synced" as never, { p_secret: secret, p_survey_id: t.survey_id, p_error: null } as never);
    } catch (e) {
      const msg = (e as Error).message === "NO_ACCESS" ? "Robot mất quyền vào form" : (e as Error).message;
      await supabase.rpc("fn_plugin_mark_synced" as never, { p_secret: secret, p_survey_id: t.survey_id, p_error: msg } as never);
    }
  }

  return NextResponse.json({ forms: ((targets as Target[] | null) ?? []).length, results });
}
