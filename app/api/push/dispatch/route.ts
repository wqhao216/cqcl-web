// Batch NT1: gửi thông báo đẩy (Web Push) cho các dòng đến hạn trong push_outbox.
// Người gọi: pg_cron 'fillback-push' (mỗi 2 phút, qua public.fn__push_kick và pg_net) và fn_push_test.
// Header: Authorization: Bearer <PLUGIN_SECRET>, cùng mã với app_secrets 'plugin' trong database.
// Thiếu khóa VAPID thì trả 503 và không nhận việc (tin nằm chờ, cấu hình xong lần gọi sau tự gửi).
// Payload gửi đi chỉ có title, body, url, tag, outbox_id: không có email hay thông tin hồ sơ.
import { timingSafeEqual } from "node:crypto";
import { NextResponse } from "next/server";
import webpush from "web-push";
import { createClient } from "@/lib/supabase/server";

// Chạy Node.js (mặc định của route): web-push cần thư viện crypto của Node. Không khai báo `runtime` vì
// next.config bật cacheComponents, Next không cho đặt runtime ở từng route.
export const maxDuration = 60;

type Job = { id: number; endpoint: string; p256dh: string; auth: string; title: string; body: string; url: string | null; tag: string | null };
type Result = { id: number; ok: boolean; status_code: number | null; error: string | null };

const CONCURRENCY = 10;
const TTL_SECONDS = 12 * 3600;

function sameSecret(header: string | null, secret: string): boolean {
  const a = Buffer.from(header ?? "");
  const b = Buffer.from(`Bearer ${secret}`);
  return a.length === b.length && timingSafeEqual(a, b);
}

async function sendOne(job: Job): Promise<Result> {
  const payload = JSON.stringify({ title: job.title, body: job.body, url: job.url ?? "/notifications", tag: job.tag, outbox_id: job.id });
  try {
    const res = await webpush.sendNotification({ endpoint: job.endpoint, keys: { p256dh: job.p256dh, auth: job.auth } }, payload, {
      TTL: TTL_SECONDS,
      urgency: "normal",
      timeout: 15000,
    });
    return { id: job.id, ok: true, status_code: res.statusCode, error: null };
  } catch (e) {
    const err = e as { statusCode?: number; message?: string };
    // Không ghi endpoint hay nội dung tin vào lỗi
    return { id: job.id, ok: false, status_code: typeof err.statusCode === "number" ? err.statusCode : null, error: (err.message ?? "send_failed").slice(0, 200) };
  }
}

async function sendAll(jobs: Job[]): Promise<Result[]> {
  const results: Result[] = [];
  let next = 0;
  async function worker() {
    while (next < jobs.length) {
      const job = jobs[next++];
      results.push(await sendOne(job));
    }
  }
  await Promise.all(Array.from({ length: Math.min(CONCURRENCY, jobs.length) }, worker));
  return results;
}

export async function POST(request: Request) {
  const secret = process.env.PLUGIN_SECRET;
  if (!secret || !sameSecret(request.headers.get("authorization"), secret)) {
    return NextResponse.json({ error: "Không có quyền." }, { status: 401 });
  }
  const publicKey = process.env.NEXT_PUBLIC_VAPID_PUBLIC_KEY;
  const privateKey = process.env.VAPID_PRIVATE_KEY;
  const subject = process.env.VAPID_SUBJECT;
  if (!publicKey || !privateKey || !subject) {
    return NextResponse.json({ error: "Chưa cấu hình khóa VAPID." }, { status: 503 });
  }
  webpush.setVapidDetails(subject, publicKey, privateKey);

  const supabase = await createClient();
  const { data, error } = await supabase.rpc("fn_push_claim" as never, { p_secret: secret, p_limit: 200 } as never);
  if (error) {
    console.error("[push-dispatch] fn_push_claim lỗi:", error.message);
    return NextResponse.json({ error: "Không nhận được việc." }, { status: 500 });
  }
  const jobs = (data as Job[] | null) ?? [];
  if (jobs.length === 0) return NextResponse.json({ claimed: 0 });

  const results = await sendAll(jobs);
  const { data: report, error: reportError } = await supabase.rpc("fn_push_report" as never, { p_secret: secret, p_results: results } as never);
  if (reportError) {
    // Các dòng nằm ở "sending" quá 10 phút sẽ được nhận lại
    console.error("[push-dispatch] fn_push_report lỗi:", reportError.message);
    return NextResponse.json({ claimed: jobs.length, error: "Không ghi được kết quả." }, { status: 500 });
  }
  return NextResponse.json({ claimed: jobs.length, report });
}
