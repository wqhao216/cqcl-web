// Trang Quản trị (is_admin). Trên cùng là "Việc cần làm" (Batch A5): duyệt form, lượt mốc 120 giờ, khiếu nại,
// lượt có cờ và lượt chưa khớp mã quá 72 giờ. Bên dưới: số liệu đợt test, nhãn và điều chỉnh xu, chuyển khoản, góp ý.
// Số liệu chính không tính tài khoản thành viên nhóm, tài khoản test, form test và form seed (seed tính riêng).
import { Suspense } from "react";
import { AdminLabelsPanel } from "@/components/account/admin-labels-panel";
import { AdminQueues, type QueueDispute, type QueueTurn } from "@/components/account/admin-queues";
import type { QueueSurvey } from "@/components/account/admin-review-card";
import { AdminPurchaseActions, AdminRefundButton } from "@/components/account/admin-purchase-actions";
import { Icon, type IconName } from "@/components/brand/icons";
import { formatDate, rpc, vnd } from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Quản trị" };

type Metrics = {
  generated_at: string;
  users: { signed_up: number; onboarded: number; new_7d: number; active_7d: number };
  surveys: Record<string, number>;
  forms_connected: number;
  turns: { started: number; submitted: number; accepted: number; rejected: number; auto_verified: number; median_minutes_to_accept: number | null };
  points_earned: number;
  purchases: { paid: number; revenue_vnd: number; waiting: number };
  feedback: { count: number; avg_rating: number | null; nps: number | null };
  daily: { day: string; signups: number; started: number; accepted: number }[];
  // Có từ Batch A2; database chưa chạy migration A2 thì thiếu 2 khóa này
  seed?: { surveys: Record<string, number>; turns: { started: number; submitted: number; accepted: number; rejected: number }; points_earned: number };
  excluded?: { team_accounts: number; test_accounts: number; test_surveys: number };
  // Có từ Batch A6 (chỉ số H8): người đăng duy nhất đã thấy thẻ "Gói Tăng tốc sắp mở" và đã bấm "Báo tôi khi mở bán"
  offers?: { viewers: number; interested: number; by_moment: { a: number; b: number; c: number } };
};
type Purchase = { id: string; packs: number; turns: number; amount_vnd: number; transfer_code: string; status: string; created_at: string; email: string; survey_title: string | null };
type Refund = { batch_id: string; remaining: number; refund_vnd: number | null; email: string; transfer_code: string | null; survey_title: string | null };
type Dispute = {
  id: number;
  status: "open" | "accepted" | "rejected";
  message: string;
  created_at: string;
  due_at: string;
  decided_at: string | null;
  decision_note: string | null;
  code: string;
  points: number;
  reject_reason: string | null;
  reject_note: string | null;
  survey_title: string | null;
  survey_status: string;
  filler_email: string;
  poster_email: string;
  is_self: boolean;
};
type Feedback = { id: number; kind: string; rating: number | null; score: number | null; message: string | null; page: string | null; created_at: string; email: string; survey_title: string | null };

export default function AdminPage() {
  return (
    <div className="space-y-6">
      <div className="space-y-1">
        <h1 className="t-lt">Quản trị</h1>
        <p className="t-sub c2">
          Số liệu thực tế của đợt thử nghiệm, không tính tài khoản thành viên nhóm, tài khoản test, form test và form seed. Có thể dùng trực tiếp cho báo cáo.
        </p>
      </div>
      <Suspense fallback={<div className="h-96 animate-pulse rounded-3xl bg-muted" aria-busy="true" />}>
        <Body />
      </Suspense>
    </div>
  );
}

function Tile({ icon, tint, value, label, note }: { icon: IconName; tint: string; value: string | number; label: string; note?: string }) {
  return (
    <div className="card-soft space-y-3 p-5">
      <span className={`flex h-10 w-10 items-center justify-center rounded-full ${tint}`}>
        <Icon name={icon} size={20} />
      </span>
      <div>
        <p className="text-[30px] font-extrabold leading-none tracking-[-0.02em]">{value}</p>
        <p className="mt-1 text-sm font-semibold">{label}</p>
        {note && <p className="t-cap c2">{note}</p>}
      </div>
    </div>
  );
}

async function Body() {
  const supabase = await createClient();
  let m: Metrics;
  try {
    m = await rpc<Metrics>(supabase, "fn_admin_metrics");
  } catch (e) {
    return <p className="card-soft t-sub p-6">{(e as Error).message}</p>;
  }
  // Hàng chờ: database chưa chạy migration A5 thì chưa có các hàm này, coi như rỗng
  const [purchases, feedback, refunds, disputes, qSurveys, qFlagged, qUnmatched, qOps, qDisputes] = await Promise.all([
    rpc<Purchase[]>(supabase, "fn_admin_list_purchases").catch(() => [] as Purchase[]),
    rpc<Feedback[]>(supabase, "fn_admin_list_feedback").catch(() => [] as Feedback[]),
    rpc<Refund[]>(supabase, "fn_admin_list_refunds").catch(() => [] as Refund[]),
    // Database chưa chạy migration A4 thì chưa có hàm này: coi như chưa có khiếu nại
    rpc<Dispute[]>(supabase, "fn_admin_list_disputes").catch(() => [] as Dispute[]),
    rpc<QueueSurvey[]>(supabase, "fn_admin_queue_surveys").catch(() => [] as QueueSurvey[]),
    rpc<QueueTurn[]>(supabase, "fn_admin_queue_flagged").catch(() => [] as QueueTurn[]),
    rpc<QueueTurn[]>(supabase, "fn_admin_queue_unmatched").catch(() => [] as QueueTurn[]),
    rpc<QueueTurn[]>(supabase, "fn_admin_queue_ops").catch(() => [] as QueueTurn[]),
    rpc<QueueDispute[]>(supabase, "fn_admin_queue_disputes").catch(() => [] as QueueDispute[]),
  ]);
  const decidedDisputes = disputes.filter((d) => d.status !== "open");
  const acceptRate = m.turns.submitted ? Math.round((m.turns.accepted / m.turns.submitted) * 100) : 0;
  const max = Math.max(1, ...m.daily.map((d) => Math.max(d.started, d.signups)));

  return (
    <div className="space-y-6">
      <AdminQueues surveys={qSurveys} flagged={qFlagged} unmatched={qUnmatched} ops={qOps} disputes={qDisputes} />

      <h2 className="t-t2 pt-2">Số liệu</h2>
      <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">
        <Tile icon="profile" tint="bg-peri-soft text-peri" value={m.users.onboarded} label="Người dùng thật" note={`${m.users.new_7d} mới · ${m.users.active_7d} hoạt động trong 7 ngày`} />
        <Tile icon="turns" tint="bg-butter-soft" value={m.turns.accepted} label="Lượt được duyệt" note={`${acceptRate}% số lượt đã gửi · ${m.turns.auto_verified} lượt robot tự duyệt`} />
        <Tile icon="clock" tint="bg-peach-soft" value={m.turns.median_minutes_to_accept ?? "–"} label="Phút từ gửi tới duyệt" note="Trung vị" />
        <Tile icon="coin" tint="bg-success-soft text-success" value={vnd(m.purchases.revenue_vnd)} label="Doanh thu" note={`${m.purchases.paid} đơn đã nhận tiền · ${m.purchases.waiting} chờ`} />
        <Tile icon="forms" tint="bg-muted" value={Object.values(m.surveys).reduce((a, b) => a + b, 0)} label="Form đã tạo" note={`${m.surveys.open ?? 0} đang mở · ${m.forms_connected} kết nối robot`} />
        <Tile icon="wallet" tint="bg-muted" value={m.points_earned} label="Xu đã trao" />
        <Tile icon="star" tint="bg-butter" value={m.feedback.avg_rating ?? "–"} label="Điểm hài lòng trung bình" note="Chấm sao sau lượt điền, thang 5" />
        <Tile icon="chat" tint="bg-peri-soft text-peri" value={m.feedback.nps ?? "–"} label="NPS" note={`${m.feedback.count} góp ý`} />
      </div>

      {(m.seed || m.excluded || m.offers) && (
        <div className="card-soft t-sub space-y-1 px-6 py-4">
          {m.offers && (
            <p>
              <b>Lời chào Gói Tăng tốc (H8):</b> {m.offers.viewers} người đăng đã thấy · {m.offers.interested} người bấm “Báo tôi
              khi mở bán”
              {m.offers.viewers ? ` (${Math.round((m.offers.interested / m.offers.viewers) * 100)}%)` : ""}
              <span className="c2">
                {" "}
                · thấy lúc thiếu xu khi gửi duyệt {m.offers.by_moment.a}, sắp tới hạn {m.offers.by_moment.b}, tạm dừng vì hết suất{" "}
                {m.offers.by_moment.c}
              </span>
            </p>
          )}
          {m.seed && (
            <p>
              <b>Form seed (tính riêng):</b> {Object.values(m.seed.surveys).reduce((a, b) => a + b, 0)} form · {m.seed.turns.started} lượt bắt đầu ·{" "}
              {m.seed.turns.accepted} lượt được duyệt · {m.seed.points_earned} xu đã trao
            </p>
          )}
          {m.excluded && (
            <p className="c2">
              Đã loại khỏi số liệu: {m.excluded.team_accounts} tài khoản thành viên nhóm · {m.excluded.test_accounts} tài khoản test ·{" "}
              {m.excluded.test_surveys} form test
            </p>
          )}
        </div>
      )}

      <AdminLabelsPanel />

      <section className="card-soft space-y-4 p-6">
        <div className="flex flex-wrap items-baseline justify-between gap-2">
          <h2 className="t-hl">14 ngày gần nhất</h2>
          <span className="t-cap c2 flex gap-4">
            <span className="flex items-center gap-1.5"><span className="h-2.5 w-2.5 rounded-full bg-peri" />Đăng ký</span>
            <span className="flex items-center gap-1.5"><span className="h-2.5 w-2.5 rounded-full bg-butter" />Lượt bắt đầu</span>
            <span className="flex items-center gap-1.5"><span className="h-2.5 w-2.5 rounded-full bg-success" />Lượt duyệt</span>
          </span>
        </div>
        <div className="flex h-44 items-end gap-1.5">
          {m.daily.map((d) => (
            <div key={d.day} className="flex flex-1 flex-col items-center gap-1" title={`${d.day}: ${d.signups} đăng ký, ${d.started} bắt đầu, ${d.accepted} duyệt`}>
              <div className="flex h-36 w-full items-end justify-center gap-0.5">
                <span className="w-1/3 rounded-t bg-peri" style={{ height: `${(d.signups / max) * 100}%` }} />
                <span className="w-1/3 rounded-t bg-butter" style={{ height: `${(d.started / max) * 100}%` }} />
                <span className="w-1/3 rounded-t bg-success" style={{ height: `${(d.accepted / max) * 100}%` }} />
              </div>
              <span className="t-cap c2">{d.day.slice(8, 10)}</span>
            </div>
          ))}
        </div>
      </section>

      {refunds.length > 0 && (
        <section className="card-soft space-y-2 p-6">
          <h2 className="t-hl">Cần hoàn tiền</h2>
          <p className="t-foot c2">Form đã đóng mà còn lượt trả trước chưa có người. Chuyển khoản trả lại số tiền dưới đây rồi bấm “Đã hoàn tiền”.</p>
          <ul className="divide-y divide-border">
            {refunds.map((r) => (
              <li key={r.batch_id} className="flex flex-wrap items-center justify-between gap-3 py-3">
                <span className="min-w-0">
                  <span className="block text-[15px] font-semibold">
                    {r.refund_vnd != null ? vnd(r.refund_vnd) : "Tính tay"} · {r.survey_title ?? "Form"}
                  </span>
                  <span className="t-foot c2">
                    {r.email}
                    {r.transfer_code ? ` · đơn ${r.transfer_code}` : ""}
                  </span>
                </span>
                <AdminRefundButton batchId={r.batch_id} />
              </li>
            ))}
          </ul>
        </section>
      )}

      <section className="card-soft space-y-2 p-6">
        <h2 className="t-hl">Đơn chuyển khoản</h2>
        <p className="t-foot c2">So nội dung chuyển khoản trong app ngân hàng với mã đơn, đúng thì bấm “Đã nhận tiền”. Form được mở thêm số lượt đã mua ngay.</p>
        {purchases.length ? (
          <ul className="divide-y divide-border">
            {purchases.map((p) => (
              <li key={p.id} className="flex flex-wrap items-center justify-between gap-3 py-3">
                <span className="min-w-0">
                  <span className="block text-[15px] font-semibold">
                    <span className="font-mono">{p.transfer_code}</span> · {vnd(p.amount_vnd)} ·{" "}
                    {p.packs} gói · {p.turns} lượt{p.survey_title ? ` cho “${p.survey_title}”` : ""}
                  </span>
                  <span className="t-foot c2">
                    {p.email} · {formatDate(p.created_at)}
                  </span>
                </span>
                {p.status === "pending" || p.status === "submitted" ? (
                  <span className="flex items-center gap-2">
                    {p.status === "submitted" && <span className="t-cap rounded-full bg-peri-soft px-2.5 py-1">Đã báo chuyển</span>}
                    <AdminPurchaseActions id={p.id} />
                  </span>
                ) : (
                  <span className={`t-cap rounded-full px-2.5 py-1 ${p.status === "paid" ? "bg-success-soft" : "bg-muted"}`}>{p.status === "paid" ? "Đã nhận tiền" : "Đã hủy"}</span>
                )}
              </li>
            ))}
          </ul>
        ) : (
          <p className="t-sub c2">Chưa có đơn nào.</p>
        )}
      </section>

      {decidedDisputes.length > 0 && (
        <section className="card-soft space-y-2 p-6">
          <h2 className="t-hl">Khiếu nại đã quyết định</h2>
          <ul className="divide-y divide-border">
            {decidedDisputes.map((d) => (
              <li key={d.id} className="space-y-1 py-3">
                <p className="text-[15px] font-semibold">
                  <span className="font-mono">{d.code}</span> · {d.survey_title ?? "Form"}
                  <span className={`t-cap ml-2 rounded-full px-2.5 py-1 ${d.status === "accepted" ? "bg-success-soft" : "bg-muted"}`}>
                    {d.status === "accepted" ? "Đã chấp nhận" : "Giữ từ chối"}
                  </span>
                </p>
                <p className="t-foot c2">
                  {d.filler_email} · {formatDate(d.decided_at)} · {d.decision_note}
                </p>
              </li>
            ))}
          </ul>
        </section>
      )}

      <section className="card-soft space-y-2 p-6">
        <h2 className="t-hl">Góp ý mới nhất</h2>
        {feedback.length ? (
          <ul className="divide-y divide-border">
            {feedback.map((f) => (
              <li key={f.id} className="space-y-1 py-3">
                <p className="flex flex-wrap items-center gap-2 text-sm">
                  {f.rating !== null && <span className="t-cap rounded-full bg-butter-soft px-2 py-0.5">{"★".repeat(f.rating)}</span>}
                  {f.score !== null && <span className="t-cap rounded-full bg-peri-soft px-2 py-0.5">NPS {f.score}</span>}
                  <span className="c2">
                    {f.email} · {formatDate(f.created_at)}
                    {f.survey_title ? ` · ${f.survey_title}` : ""}
                  </span>
                </p>
                {f.message && <p className="t-sub">{f.message}</p>}
              </li>
            ))}
          </ul>
        ) : (
          <p className="t-sub c2">Chưa có góp ý nào.</p>
        )}
      </section>
    </div>
  );
}
