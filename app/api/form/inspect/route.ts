// Người đăng dán link form: Fillback nhận ra nền tảng và kiểm tra có điền ngay trên Fillback được không.
import { NextResponse } from "next/server";
import { isGoogleFormUrl } from "@/lib/form-schema";
import { READ_REASON, readPublicForm } from "@/lib/gform-public";
import { createClient } from "@/lib/supabase/server";

export async function POST(request: Request) {
  const supabase = await createClient();
  const { data: auth } = await supabase.auth.getUser();
  if (!auth.user) return NextResponse.json({ error: "Bạn cần đăng nhập." }, { status: 401 });

  const { url } = (await request.json().catch(() => ({}))) as { url?: string };
  const link = (url ?? "").trim();
  if (!/^https:\/\/\S+$/i.test(link)) {
    return NextResponse.json({ error: "Link form phải bắt đầu bằng https://" }, { status: 400 });
  }
  if (!isGoogleFormUrl(link)) return NextResponse.json({ platform: "other" });

  const r = await readPublicForm(link, { fresh: true });
  if (!r.ok) {
    return NextResponse.json({ platform: "google", relay: false, reason: r.reason, reasonText: READ_REASON[r.reason] });
  }
  const s = r.schema;
  if (s.blockers.length) {
    const reason = s.blockers.includes("upload") ? "upload" : "unreadable";
    return NextResponse.json({
      platform: "google", relay: false, reason, reasonText: READ_REASON[reason],
      title: s.title, description: s.description, questionCount: s.questionCount, estimatedMinutes: s.estimatedMinutes,
    });
  }
  return NextResponse.json({
    platform: "google",
    relay: true,
    formId: s.formId,
    viewUrl: `https://docs.google.com/forms/d/e/${s.formId}/viewform`,
    title: s.title,
    description: s.description,
    questionCount: s.questionCount,
    estimatedMinutes: s.estimatedMinutes,
    sections: s.sections.length,
    items: s.items,
  });
}
