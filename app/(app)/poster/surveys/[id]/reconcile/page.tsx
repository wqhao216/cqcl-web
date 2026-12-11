// Quản lý lượt của một form: trạng thái robot, đọc câu trả lời ngay, đối soát tay dự phòng.
import Link from "next/link";
import { notFound } from "next/navigation";
import { Suspense } from "react";
import { ProgressRing } from "@/components/brand/decor";
import { Icon } from "@/components/brand/icons";
import { OrderStrip } from "@/components/boost/order-list";
import { BoostNudge } from "@/components/poster/boost-nudge";
import { PendingTurns } from "@/components/poster/pending-turns";
import { ReconcilePanel } from "@/components/poster/reconcile-panel";
import { RobotConnectInline } from "@/components/poster/robot-connect-inline";
import { SyncNowButton } from "@/components/poster/sync-now-button";
import { ROBOT_ENABLED, SURVEY_STATUS, formatDate, rpc, type MySurvey } from "@/lib/cqcl";
import { isGoogleFormUrl } from "@/lib/form-schema";
import type { BoostOrder } from "@/lib/boost";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Quản lý lượt" };

export default function ReconcilePage({ params }: { params: Promise<{ id: string }> }) {
  return (
    <div className="space-y-5">
      <Link href="/poster/surveys" className="t-foot font-semibold text-muted-foreground hover:text-foreground">
        ‹ Form của tôi
      </Link>
      <Suspense fallback={<div className="h-48 animate-pulse rounded-3xl bg-muted" aria-busy="true" />}>
        <Body params={params} />
      </Suspense>
    </div>
  );
}

async function Body({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await createClient();
  const [list, orders] = await Promise.all([
    rpc<MySurvey[]>(supabase, "fn_my_surveys"),
    rpc<BoostOrder[]>(supabase, "fn_my_boost_orders").catch(() => [] as BoostOrder[]),
  ]);
  const s = list.find((x) => x.id === id);
  if (!s) notFound();
  const need = s.turns_needed ?? 0;
  const relay = s.fill_mode === "relay";
  const google = isGoogleFormUrl(s.form_url ?? "");

  return (
    <div className="space-y-4">
      <section className="bg-glow shadow-soft flex items-center justify-between gap-4 rounded-3xl p-5 sm:p-6">
        <div className="min-w-0 space-y-1">
          <p className="t-cap c2">{SURVEY_STATUS[s.status]} · hạn {formatDate(s.deadline)}</p>
          <h1 className="line-clamp-2 text-[22px] font-extrabold leading-tight tracking-[-0.02em]">{s.title}</h1>
          <p className="t-foot">
            <b>{s.accepted}</b>/{need} lượt được duyệt · <b>{s.pending}</b> lượt chờ xem · quỹ còn {s.fund} xu
          </p>
        </div>
        <div className="flex-none rounded-full bg-white/75 p-1.5">
          <ProgressRing value={need ? (s.accepted / need) * 100 : 0} size={76} />
        </div>
      </section>

      <OrderStrip orders={orders.filter((o) => o.survey_id === s.id)} />
      <BoostNudge s={s} onReconcilePage />
      {relay ? (
        <section className="card-soft flex items-start gap-3 p-6">
          <span className="flex h-11 w-11 flex-none items-center justify-center rounded-full bg-success-soft text-success">
            <Icon name="check" size={22} />
          </span>
          <div className="min-w-0 space-y-0.5">
            <p className="t-hl">Người điền làm ngay trên Fillback</p>
            <p className="t-foot c2">
              Câu trả lời về thẳng Google Form và Sheet của bạn. Gửi xong là lượt được duyệt
              {s.has_attention_check ? ", lượt sai câu bẫy bị loại và không gửi về form" : ""}. Lượt điền quá nhanh chờ bạn xem bên dưới.
            </p>
          </div>
        </section>
      ) : google && (ROBOT_ENABLED || s.form_connected) ? (
        <section data-tour="ds-robot" className="card-soft space-y-4 p-6">
          <div className="flex items-start gap-3">
            <span className={`flex h-11 w-11 flex-none items-center justify-center rounded-full ${s.form_connected ? "bg-success-soft text-success" : "bg-muted"}`}>
              <Icon name="robot" size={22} />
            </span>
            <div className="min-w-0 space-y-0.5">
              <p className="t-hl">{s.form_connected ? "Robot đang tự đối soát" : "Chưa kết nối robot"}</p>
              <p className="t-foot c2">
                {s.form_connected
                  ? s.form_sync_error
                    ? `Lần đọc gần nhất bị lỗi: ${s.form_sync_error}. Kiểm tra robot vẫn là cộng tác viên của form.`
                    : `Robot đọc câu trả lời mỗi 5 phút${s.form_synced_at ? `, lần gần nhất ${formatDate(s.form_synced_at)}` : ""}. Lượt bình thường${s.has_attention_check ? " và đúng câu bẫy" : ""} được duyệt ngay, lượt đáng ngờ chờ bạn xem bên dưới.`
                  : "Kết nối để Fillback tự dò mã và duyệt lượt, bạn không phải dán mã bằng tay nữa."}
              </p>
            </div>
          </div>
          {s.form_connected ? <SyncNowButton surveyId={s.id} /> : <RobotConnectInline surveyId={s.id} />}
        </section>
      ) : null}

      <PendingTurns surveyId={s.id} allowedReasons={(s.allowed_reject_reasons ?? []).filter((r) => !relay || r !== "code_not_found")} />

      {!relay && (
        <section className="space-y-3">
          <div>
            <div className="flex flex-wrap items-baseline justify-between gap-x-3">
              <h2 className="t-hl">Đối soát bằng mã</h2>
              {/* Batch UX4: chạy lại hướng dẫn đối soát dù đã xem (?tour=, components/tour/tour-launcher.tsx) */}
              <Link
                href={`/poster/surveys/${s.id}/reconcile?tour=doi-soat`}
                scroll={false}
                className="t-foot c2 font-semibold underline underline-offset-4"
              >
                Xem hướng dẫn
              </Link>
            </div>
            <p className="t-foot c2">
              {google
                ? "Mở Sheet câu trả lời, chép cả cột Mã Fillback rồi dán vào đây."
                : "Tải file kết quả từ nền tảng form (Excel/CSV), chép cả cột Mã Fillback rồi dán vào đây."}
            </p>
          </div>
          <ReconcilePanel surveyId={s.id} />
        </section>
      )}
    </div>
  );
}
