// Trang Quản trị (is_admin). Trên cùng là "Việc cần làm" (Batch A5): duyệt form, lượt mốc vận hành (ops_hours, 48 giờ),
// khiếu nại, lượt có cờ và lượt chưa khớp mã quá mốc tự duyệt (auto_accept_hours, 24 giờ). Mốc đổi 12/12/2026 (Batch MG1). Tiếp theo là "Đơn Gói Tăng tốc" (Batch B1b, fn_admin_list_orders).
// Batch AD1: ngay dưới "Việc cần làm" là "Tất cả form" (fn_admin_list_surveys, chỉ xem).
// Bên dưới: số liệu đợt test, nhãn và điều chỉnh xu, góp ý.
// Số liệu chính không tính tài khoản thành viên nhóm, tài khoản test, form test và form seed (seed tính riêng).
// Batch EX1: nút Xuất dữ liệu (CSV, ZIP) ở đầu trang.
import { Suspense } from "react";
import { AdminLabelsPanel } from "@/components/account/admin-labels-panel";
import { AdminQueues, type QueueDispute, type QueueTurn } from "@/components/account/admin-queues";
import type { QueueExtension } from "@/components/account/admin-extension-card";
import type { QueueSurvey } from "@/components/account/admin-review-card";
import { AdminOrders } from "@/components/account/admin-orders";
import { AdminAllSurveys } from "@/components/account/admin-all-surveys";
import { AdminExportMenu } from "@/components/account/admin-export-menu";
import { Icon, type IconName } from "@/components/brand/icons";
import { PushToggle } from "@/components/pwa/push-toggle";
import { formatDate, rpc, vnd, type ReciprocityStats } from "@/lib/cqcl";
import type { AdminBoostOrder } from "@/lib/boost";
import type { AdminSurveyRow } from "@/lib/admin-surveys";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Quản trị" };

type Metrics = {
  generated_at: string;
  users: { signed_up: number; onboarded: number; new_7d: number; active_7d: number };
  surveys: Record<string, number>;
  forms_connected: number;
  turns: { started: number; submitted: number; accepted: number; rejected: number; auto_verified: number; median_minutes_to_accept: number | null };
  points_earned: number;
  // Batch B1a: đếm theo boost_orders; refund_vnd là tiền đã và sẽ hoàn của đơn đã quyết toán
  purchases: { paid: number; revenue_vnd: number; waiting: number; refund_vnd?: number };
  feedback: { count: number; avg_rating: number | null; nps: number | null };
  daily: { day: string; signups: number; started: number; accepted: number }[];
  // Có từ Batch A2; database chưa chạy migration A2 thì thiếu 2 khóa này
  seed?: { surveys: Record<string, number>; turns: { started: number; submitted: number; accepted: number; rejected: number }; points_earned: number };
  excluded?: { team_accounts: number; test_accounts: number; test_surveys: number };
  // Có từ Batch A6 (chỉ số H8): người đăng duy nhất đã thấy thẻ "Gói Tăng tốc sắp mở" và đã bấm "Báo tôi khi mở bán"
  offers?: { viewers: number; interested: number; by_moment: { a: number; b: number; c: number } };
};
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
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div className="min-w-0 space-y-1">
          <h1 className="t-lt">Quản trị</h1>
          <p className="t-sub c2">
            Số liệu thực tế của đợt thử nghiệm, không tính tài khoản thành viên nhóm, tài khoản test, form test và form seed. Có thể dùng trực tiếp cho báo cáo.
          </p>
        </div>
        <AdminExportMenu />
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

/** Batch NT1: ghim app, thông báo đẩy, tin gộp (fn_admin_push_stats). Bỏ tài khoản test và thành viên nhóm. */
type PushStats = {
  onboarded: number;
  pinned_total: number;
  pinned_by_platform: { platform: string; users: number }[];
  push_users: number;
  push_devices: number;
  by_kind: { kind: string; sent: number; failed: number; capped: number; clicked: number; click_rate: number | null }[];
  digests: { day: string; hour: number; users: number; with_new: number; recip_only: number }[];
};

const PLATFORM_LABEL: Record<string, string> = {
  android_chrome: "Android",
  ios_safari: "iPhone",
  ios_other: "iPhone (trình duyệt khác)",
  in_app: "Trong Zalo, Messenger…",
  desktop: "Máy tính",
  other: "Khác",
};
const PUSH_KIND_LABEL: Record<string, string> = { digest: "Tin gộp 8:00 và 20:00", survey_full: "Form đủ lượt" };

function pct(a: number, b: number): string {
  return b > 0 ? `${Math.round((a / b) * 1000) / 10}%` : "–";
}

function PushStatsCard({ p }: { p: PushStats }) {
  const nums: { value: string | number; label: string }[] = [
    { value: p.pinned_total, label: `Người đã ghim app (${pct(p.pinned_total, p.onboarded)} người dùng thật)` },
    { value: p.push_users, label: `Người bật thông báo (${pct(p.push_users, p.onboarded)})` },
    { value: p.push_devices, label: "Thiết bị đang nhận thông báo" },
  ];
  return (
    <section className="card-soft space-y-4 p-6">
      <div className="space-y-0.5">
        <h2 className="t-hl">App và thông báo đẩy</h2>
        <p className="t-cap c2">
          {p.pinned_by_platform.length
            ? p.pinned_by_platform.map((x) => `${PLATFORM_LABEL[x.platform] ?? x.platform}: ${x.users}`).join(" · ")
            : "Chưa ai mở Fillback từ màn hình chính."}
        </p>
      </div>
      <div className="grid grid-cols-2 gap-x-4 gap-y-3 sm:grid-cols-3">
        {nums.map((n) => (
          <div key={n.label}>
            <p className="text-[24px] font-extrabold leading-none tracking-[-0.02em]">{n.value}</p>
            <p className="t-cap c2 mt-1">{n.label}</p>
          </div>
        ))}
      </div>
      {p.by_kind.length > 0 && (
        <div className="overflow-x-auto">
          <table className="w-full text-sm">
            <thead>
              <tr className="t-cap c2 text-left">
                <th className="py-1.5 pr-4 font-semibold">Loại tin đẩy</th>
                <th className="py-1.5 pr-4 font-semibold">Đã gửi</th>
                <th className="py-1.5 pr-4 font-semibold">Lỗi</th>
                <th className="py-1.5 pr-4 font-semibold">Quá giới hạn ngày</th>
                <th className="py-1.5 font-semibold">Bấm mở</th>
              </tr>
            </thead>
            <tbody>
              {p.by_kind.map((k) => (
                <tr key={k.kind} className="border-t border-border">
                  <td className="py-1.5 pr-4">{PUSH_KIND_LABEL[k.kind] ?? k.kind}</td>
                  <td className="py-1.5 pr-4">{k.sent}</td>
                  <td className="py-1.5 pr-4">{k.failed}</td>
                  <td className="py-1.5 pr-4">{k.capped}</td>
                  <td className="py-1.5">
                    {k.clicked} {k.click_rate != null && <span className="c2">({k.click_rate}%)</span>}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      {p.digests.length > 0 && (
        <div className="overflow-x-auto">
          <table className="w-full text-sm">
            <thead>
              <tr className="t-cap c2 text-left">
                <th className="py-1.5 pr-4 font-semibold">Tin gộp</th>
                <th className="py-1.5 pr-4 font-semibold">Người nhận</th>
                <th className="py-1.5 pr-4 font-semibold">Có lượt mới</th>
                <th className="py-1.5 font-semibold">Chỉ nhắc điền lại</th>
              </tr>
            </thead>
            <tbody>
              {p.digests.slice(0, 14).map((d) => (
                <tr key={`${d.day}-${d.hour}`} className="border-t border-border">
                  <td className="py-1.5 pr-4">
                    {d.hour}:00 {d.day.split("-").reverse().slice(0, 2).join("/")}
                  </td>
                  <td className="py-1.5 pr-4">{d.users}</td>
                  <td className="py-1.5 pr-4">{d.with_new}</td>
                  <td className="py-1.5">{d.recip_only}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}

/** Batch CQ1: số liệu "Có qua có lại" (fn_admin_reciprocity_stats), cùng quy tắc loại tài khoản và form như Số liệu. */
function ReciprocityCard({ r }: { r: ReciprocityStats }) {
  const nums: { value: string | number; label: string }[] = [
    { value: r.pairs, label: "Cặp người đăng và người từng điền giúp" },
    { value: r.reciprocal_turns, label: "Lượt điền lại" },
    { value: r.reciprocal_accepted, label: "Lượt điền lại được chấp nhận" },
    { value: r.reciprocal_share == null ? "–" : `${r.reciprocal_share}%`, label: `Tỷ lệ trên ${r.submitted_turns} lượt đã gửi` },
    { value: r.notify_open_sent, label: "Thông báo đã gửi" },
    { value: r.notify_open_converted, label: "Thông báo dẫn tới lượt trong 7 ngày" },
  ];
  return (
    <section className="card-soft space-y-4 p-6">
      <div className="space-y-0.5">
        <h2 className="t-hl">Có qua có lại</h2>
        <p className="t-cap c2">Lượt điền lại: người đăng điền form của người từng điền cho mình, bắt đầu sau lượt của người đó.</p>
      </div>
      <div className="grid grid-cols-2 gap-x-4 gap-y-3 sm:grid-cols-3">
        {nums.map((n) => (
          <div key={n.label}>
            <p className="text-[24px] font-extrabold leading-none tracking-[-0.02em]">{n.value}</p>
            <p className="t-cap c2 mt-1">{n.label}</p>
          </div>
        ))}
      </div>
      <div className="overflow-x-auto">
        <table className="w-full text-sm">
          <thead>
            <tr className="t-cap c2 text-left">
              <th className="py-1.5 pr-4 font-semibold">Ngày</th>
              <th className="py-1.5 font-semibold">Lượt điền lại</th>
            </tr>
          </thead>
          <tbody className="divide-y divide-border">
            {r.by_day.map((d) => (
              <tr key={d.day}>
                <td className="py-1.5 pr-4">{`${d.day.slice(8, 10)}/${d.day.slice(5, 7)}`}</td>
                <td className="py-1.5 font-semibold">{d.reciprocal_turns}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </section>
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
  const [orders, feedback, disputes, qSurveys, qFlagged, qUnmatched, qOps, qDisputes, allSurveys, recip, qExtensions, pushStats] = await Promise.all([
    rpc<AdminBoostOrder[]>(supabase, "fn_admin_list_orders", { p_limit: 200 }).catch(() => [] as AdminBoostOrder[]),
    rpc<Feedback[]>(supabase, "fn_admin_list_feedback").catch(() => [] as Feedback[]),
    // Database chưa chạy migration A4 thì chưa có hàm này: coi như chưa có khiếu nại
    rpc<Dispute[]>(supabase, "fn_admin_list_disputes").catch(() => [] as Dispute[]),
    rpc<QueueSurvey[]>(supabase, "fn_admin_queue_surveys").catch(() => [] as QueueSurvey[]),
    rpc<QueueTurn[]>(supabase, "fn_admin_queue_flagged").catch(() => [] as QueueTurn[]),
    rpc<QueueTurn[]>(supabase, "fn_admin_queue_unmatched").catch(() => [] as QueueTurn[]),
    rpc<QueueTurn[]>(supabase, "fn_admin_queue_ops").catch(() => [] as QueueTurn[]),
    rpc<QueueDispute[]>(supabase, "fn_admin_queue_disputes").catch(() => [] as QueueDispute[]),
    // Batch AD1: database chưa chạy migration AD1 thì coi như rỗng
    rpc<AdminSurveyRow[]>(supabase, "fn_admin_list_surveys").catch(() => [] as AdminSurveyRow[]),
    // Batch CQ1: lỗi (ví dụ chưa chạy migration CQ1) thì ẩn thẻ "Có qua có lại"
    rpc<ReciprocityStats>(supabase, "fn_admin_reciprocity_stats").catch(() => null),
    // Batch GH2: yêu cầu gia hạn kèm sửa nội dung. Chưa chạy migration GH2 thì coi như rỗng
    rpc<QueueExtension[]>(supabase, "fn_admin_queue_extensions").catch(() => [] as QueueExtension[]),
    // Batch NT1: chưa chạy migration NT1 thì ẩn thẻ "App và thông báo đẩy"
    rpc<PushStats>(supabase, "fn_admin_push_stats").catch(() => null),
  ]);
  const decidedDisputes = disputes.filter((d) => d.status !== "open");
  const acceptRate = m.turns.submitted ? Math.round((m.turns.accepted / m.turns.submitted) * 100) : 0;
  const max = Math.max(1, ...m.daily.map((d) => Math.max(d.started, d.signups)));

  return (
    <div className="space-y-6">
      {/* Batch AD2: bật thông báo quản trị trên điện thoại (tự ẩn khi chưa cấu hình khóa VAPID) */}
      <PushToggle audience="admin" />

      <AdminQueues
        surveys={qSurveys}
        flagged={qFlagged}
        unmatched={qUnmatched}
        ops={qOps}
        disputes={qDisputes}
        extensions={qExtensions}
        duplicates={Object.fromEntries((allSurveys ?? []).map((x) => [x.id, x.duplicates ?? []]))}
      />

      <AdminAllSurveys surveys={allSurveys ?? []} />

      <AdminOrders orders={orders} />

      <h2 className="t-t2 pt-2">Số liệu</h2>
      <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">
        <Tile icon="profile" tint="bg-peri-soft text-peri" value={m.users.onboarded} label="Người dùng thật" note={`${m.users.new_7d} mới · ${m.users.active_7d} hoạt động trong 7 ngày`} />
        <Tile icon="turns" tint="bg-butter-soft" value={m.turns.accepted} label="Lượt được duyệt" note={`${acceptRate}% số lượt đã gửi · ${m.turns.auto_verified} lượt robot tự duyệt`} />
        <Tile icon="clock" tint="bg-peach-soft" value={m.turns.median_minutes_to_accept ?? "–"} label="Phút từ gửi tới duyệt" note="Trung vị" />
        <Tile icon="coin" tint="bg-success-soft text-success" value={vnd(m.purchases.revenue_vnd)} label="Doanh thu" note={`${m.purchases.paid} đơn đã nhận tiền · ${m.purchases.waiting} chờ${m.purchases.refund_vnd ? ` · hoàn ${vnd(m.purchases.refund_vnd)}` : ""}`} />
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

      {recip && <ReciprocityCard r={recip} />}

      {pushStats && <PushStatsCard p={pushStats} />}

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
