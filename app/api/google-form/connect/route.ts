// Chủ form bấm "Kết nối": robot đọc form, thêm câu Mã Fillback, lưu link điền sẵn vào bài.
import { NextResponse } from "next/server";
import { connectForm, parseEditFormId, robotConfigured } from "@/lib/google-forms";
import { friendlyError } from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/server";

export async function POST(request: Request) {
  const body = (await request.json().catch(() => ({}))) as { surveyId?: string; editUrl?: string };
  if (!body.surveyId || !body.editUrl) {
    return NextResponse.json({ error: "Thiếu bài hoặc link chỉnh sửa form." }, { status: 400 });
  }
  if (!robotConfigured()) {
    return NextResponse.json({ error: "Robot Fillback chưa được bật trên máy chủ. Vui lòng dùng cách đối soát bằng mã." }, { status: 503 });
  }
  const formId = parseEditFormId(body.editUrl);
  if (!formId) {
    return NextResponse.json(
      { error: "Cần link chỉnh sửa form, dạng docs.google.com/forms/d/…/edit (link trên thanh địa chỉ khi bạn đang sửa form)." },
      { status: 400 },
    );
  }

  const supabase = await createClient();
  const { data: auth } = await supabase.auth.getUser();
  if (!auth.user) return NextResponse.json({ error: "Bạn cần đăng nhập." }, { status: 401 });

  try {
    const r = await connectForm(formId);
    const { error } = await supabase.rpc("fn_connect_google_form" as never, {
      p_survey_id: body.surveyId,
      p_form_id: r.formId,
      p_question_id: r.questionId,
      p_prefill_url: r.prefillUrl,
      p_form_url: r.formUrl,
      p_title: r.title || null,
      p_objective: r.description || null,
    } as never);
    if (error) return NextResponse.json({ error: friendlyError(error.message) }, { status: 400 });
    return NextResponse.json({
      connected: true,
      added: r.added,
      title: r.title,
      objective: r.description,
      formUrl: r.formUrl,
      prefillUrl: r.prefillUrl,
      questionCount: r.questionCount,
      estimatedMinutes: r.estimatedMinutes,
      items: r.items,
    });
  } catch (e) {
    const msg = (e as Error).message;
    if (msg === "NOT_PUBLISHED" || msg === "NOT_ACCEPTING") {
      return NextResponse.json(
        {
          error:
            msg === "NOT_PUBLISHED"
              ? "Form chưa được xuất bản. Vui lòng bấm Xuất bản trong Google Form rồi bấm Kết nối lại."
              : "Form đang tắt nhận câu trả lời. Vui lòng bật lại rồi bấm Kết nối lại.",
        },
        { status: 400 },
      );
    }
    if (msg === "NO_ACCESS") {
      return NextResponse.json(
        { error: "Robot chưa truy cập được form. Vui lòng kiểm tra đã thêm email robot làm cộng tác viên với quyền chỉnh sửa." },
        { status: 403 },
      );
    }
    return NextResponse.json({ error: `Không kết nối được: ${msg}` }, { status: 502 });
  }
}
