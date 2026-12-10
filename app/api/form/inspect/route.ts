// Người đăng dán link form: Fillback nhận ra nền tảng và kiểm tra có điền ngay trên Fillback được không.
// Batch FM1: mọi trường hợp đều trả thêm advice (gợi ý cách điền, lib/fill-mode.ts); khi đọc được form thì có cả
// media (số hình, video), codeQuestion (câu Mã Fillback) và formId. Giữ nguyên các field cũ.
// Người quản trị cũng gọi route này từ thẻ duyệt ("Xem gợi ý cách điền").
// Batch SG1: form Google bắt đăng nhập lúc gửi → reason "signin", chỉ điền trên form gốc, kèm cách tắt cài đặt.
import { NextResponse } from "next/server";
import { adviseFillMode, summarizeMedia } from "@/lib/fill-mode";
import { isGoogleFormUrl } from "@/lib/form-schema";
import { READ_REASON, publicIdFromUrl, readPublicForm } from "@/lib/gform-public";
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
  if (!isGoogleFormUrl(link)) {
    return NextResponse.json({ platform: "other", formRead: false, advice: adviseFillMode({ platform: "other", readable: false }) });
  }

  const r = await readPublicForm(link, { fresh: true });
  if (!r.ok) {
    return NextResponse.json({
      platform: "google", relay: false, reason: r.reason, reasonText: READ_REASON[r.reason],
      formRead: false,
      formId: publicIdFromUrl(r.viewUrl ?? link),
      advice: adviseFillMode({ platform: "google", readable: false, blockReason: r.reason }),
    });
  }
  const s = r.schema;
  const media = summarizeMedia(s.items);
  const codeQuestion = s.codeQuestion ?? null;
  if (s.blockers.length) {
    // Batch SG1: "signin" (Google bắt đăng nhập lúc gửi) đứng trước "upload": sửa cài đặt là gỡ được ngay
    const reason = s.blockers.includes("signin") ? "signin" : s.blockers.includes("upload") ? "upload" : "unreadable";
    return NextResponse.json({
      platform: "google", relay: false, reason, reasonText: READ_REASON[reason],
      title: s.title, description: s.description, questionCount: s.questionCount, estimatedMinutes: s.estimatedMinutes,
      // Đã đọc được cấu trúc form (chỉ không gửi hộ được), nên biết câu Mã Fillback và điền sẵn mã được
      formRead: true, formId: s.formId, media, codeQuestion,
      advice: adviseFillMode({ platform: "google", readable: false, blockReason: reason, media }),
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
    formRead: true,
    media,
    codeQuestion,
    advice: adviseFillMode({ platform: "google", readable: true, media }),
  });
}
