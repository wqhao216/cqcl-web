// M5-06: trang Lượt đã điền của người điền.
// Màn hình làm việc. Thẻ nổi bật duy nhất: tổng xu đã kiếm. Formi chỉ báo trạng thái.
import Link from "next/link";
import { Suspense } from "react";
import { Formi } from "@/components/brand/formi";
import { APPEAL_EMAIL, AppealButton } from "@/components/participant/appeal-button";
import { ReportButton } from "@/components/participant/report-button";
import { Button } from "@/components/ui/button";
import { REJECT_REASON, TURN_STATUS, formatDate, rpc } from "@/lib/cqcl";
import { CHAM_NHAT_NGAY, MOC_TU_DUYET_GIO } from "@/lib/moc-doi-soat";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Lượt đã điền" };

type MyTurn = {
  id: string;
  code: string;
  points: number;
  status: string;
  started_at: string;
  hold_until: string;
  submitted_at: string | null;
  reject_reason: string | null;
  reject_note: string | null;
  rejected_at?: string | null;
  // Batch A4: còn khiếu nại được tới lúc nào (null là không), và tình trạng khiếu nại
  appeal_until?: string | null;
  dispute_status?: "open" | "accepted" | "rejected" | null;
  disputed_at?: string | null;
  dispute_note?: string | null;
  title: string | null;
  share_slug: string | null;
  form_url: string | null;
};

const STATUS_STYLE: Record<string, { chip: string; dot: string }> = {
  filling: { chip: "bg-peri-soft", dot: "bg-peri" },
  hold_expired: { chip: "bg-muted text-muted-foreground", dot: "bg-muted-foreground" },
  pending_review: { chip: "bg-peri-soft", dot: "bg-peri" },
  accepted: { chip: "bg-success-soft", dot: "bg-success" },
  rejected: { chip: "bg-destructive/10 text-destructive", dot: "bg-destructive" },
  ops_review: { chip: "bg-warning-soft", dot: "bg-warning" },
  disputed: { chip: "bg-warning-soft", dot: "bg-warning" },
};

function hint(t: MyTurn): string {
  switch (t.status) {
    case "filling":
      return `Chỗ được giữ tới ${formatDate(t.hold_until)}. Điền xong nhớ bấm “Tôi đã gửi form”.`;
    case "hold_expired":
      return "Hết giờ giữ chỗ. Nếu bạn đã gửi form, cứ bấm “Tôi đã gửi form”, còn lượt thì vẫn được ghi nhận.";
    case "pending_review":
      return `Đang chờ duyệt. Thường trong ${MOC_TU_DUYET_GIO} giờ, chậm nhất khoảng ${CHAM_NHAT_NGAY} ngày.`;
    case "accepted":
      return t.dispute_status === "accepted"
        ? `Khiếu nại được chấp nhận, +${t.points} xu vào ví.${t.dispute_note ? ` Nhóm Fillback: ${t.dispute_note}` : ""}`
        : `Đã được duyệt, +${t.points} xu vào ví.`;
    case "rejected": {
      const reason = `Bị từ chối: ${REJECT_REASON[t.reject_reason ?? ""] ?? t.reject_reason}${t.reject_note ? ` (${t.reject_note})` : ""}.`;
      if (t.dispute_status === "rejected")
        return `${reason} Khiếu nại không được chấp nhận${t.dispute_note ? `: ${t.dispute_note}` : ""}. Đây là quyết định cuối cùng.`;
      return reason;
    }
    case "disputed":
      return "Đang xem xét khiếu nại, nhóm trả lời trong 48 giờ.";
    default:
      return "Nhóm vận hành đang xem lượt này.";
  }
}

const GROUPS: { key: string; title: string; statuses: string[] }[] = [
  { key: "todo", title: "Cần làm", statuses: ["filling", "hold_expired"] },
  { key: "wait", title: "Đang chờ duyệt", statuses: ["pending_review", "ops_review", "disputed"] },
  { key: "done", title: "Đã xong", statuses: ["accepted", "rejected"] },
];

export default function TurnsPage() {
  return (
    <div className="space-y-6">
      <div className="space-y-1">
        <h1 className="t-lt">Lượt đã điền</h1>
        <p className="t-sub c2">Theo dõi mã lượt và xu bạn nhận được.</p>
      </div>
      <Suspense fallback={<Skeleton />}>
        <List />
      </Suspense>
    </div>
  );
}

async function List() {
  const supabase = await createClient();
  const turns = await rpc<MyTurn[]>(supabase, "fn_my_turns");

  if (!turns.length) {
    return (
      <div className="shadow-soft flex flex-col items-center gap-3 rounded-3xl bg-card px-6 py-12 text-center">
        <Formi state="sleep" size={112} />
        <p className="t-hl">Bạn chưa điền form nào</p>
        <p className="t-sub c2 max-w-[360px]">Mỗi form bạn điền giúp một bạn khác xong khảo sát, và bạn nhận xu để đăng form của mình.</p>
        <Button asChild size="sm">
          <Link href="/surveys">Khám phá form</Link>
        </Button>
      </div>
    );
  }

  const accepted = turns.filter((t) => t.status === "accepted");
  const earned = accepted.reduce((n, t) => n + t.points, 0);
  const waiting = turns.filter((t) => GROUPS[1].statuses.includes(t.status)).length;

  return (
    <>
      <section className="bg-glow shadow-soft flex items-center justify-between gap-4 rounded-3xl p-5 sm:p-6">
        <div className="flex gap-8">
          <Stat value={earned} label="xu đã kiếm" />
          <Stat value={accepted.length} label="lượt được duyệt" />
          <Stat value={waiting} label="lượt đang chờ" />
        </div>
        <Formi state={accepted.length ? "happy" : "idle"} size={84} className="hidden flex-none sm:block" />
      </section>

      {GROUPS.map((g) => {
        const list = turns.filter((t) => g.statuses.includes(t.status));
        if (!list.length) return null;
        return (
          <section key={g.key} className="space-y-3">
            <h2 className="t-hl">
              {g.title} <span className="c2 font-semibold">· {list.length}</span>
            </h2>
            <div className="grid grid-cols-1 gap-3 lg:grid-cols-2">
              {list.map((t) => (
                <TurnCard key={t.id} t={t} />
              ))}
            </div>
          </section>
        );
      })}
    </>
  );
}

function Stat({ value, label }: { value: number; label: string }) {
  return (
    <div>
      <p className="text-[30px] font-extrabold leading-none tracking-[-0.02em]">{value}</p>
      <p className="t-foot c2 mt-1">{label}</p>
    </div>
  );
}

function TurnCard({ t }: { t: MyTurn }) {
  const st = STATUS_STYLE[t.status] ?? { chip: "bg-muted", dot: "bg-muted-foreground" };
  const waiting = t.status === "pending_review";
  return (
    <div className="shadow-soft flex flex-col gap-3 rounded-3xl bg-card p-5">
      <div className="flex items-start justify-between gap-3">
        <div className="min-w-0 space-y-1">
          {t.share_slug ? (
            <Link href={`/s/${t.share_slug}`} className="line-clamp-2 text-[15px] font-bold leading-snug hover:underline">
              {t.title || "Form không có tiêu đề"}
            </Link>
          ) : (
            <p className="line-clamp-2 text-[15px] font-bold leading-snug">{t.title || "Form không có tiêu đề"}</p>
          )}
          <p className="t-foot c2">
            {t.points} xu · bắt đầu {formatDate(t.started_at)}
          </p>
        </div>
        <span className={`t-cap inline-flex flex-none items-center gap-1.5 rounded-full px-2.5 py-1 ${st.chip}`}>
          <span className={`h-1.5 w-1.5 rounded-full ${st.dot}`} />
          {TURN_STATUS[t.status] ?? t.status}
        </span>
      </div>

      <div className="ticket flex items-center justify-between gap-3 rounded-2xl bg-muted/70 px-4 py-3">
        <div>
          <p className="t-cap c2">Mã lượt</p>
          <p className="font-mono text-lg font-bold tracking-[0.18em]">{t.code}</p>
        </div>
        {waiting && <Formi state="wait" size={44} />}
        {t.status === "accepted" && <span className="rounded-full bg-butter px-3 py-1 text-[13px] font-extrabold">+{t.points}</span>}
      </div>

      <p className="t-foot c2">{hint(t)}</p>

      {t.status === "rejected" && t.appeal_until && <AppealButton turnId={t.id} code={t.code} until={t.appeal_until} />}

      {t.status === "disputed" && (
        <p className="t-cap c2">
          Gửi lúc {formatDate(t.disputed_at ?? null)}. Cần bổ sung thông tin, email {APPEAL_EMAIL} kèm mã lượt {t.code}.
        </p>
      )}

      {(t.status === "filling" || t.status === "hold_expired") && (
        <div className="flex flex-wrap items-center gap-2">
          {t.form_url && (
            <a
              href={t.form_url}
              target="_blank"
              rel="noopener noreferrer"
              className="press inline-flex h-10 items-center rounded-full bg-primary px-4 text-sm font-semibold text-primary-foreground"
            >
              Mở lại form
            </a>
          )}
          <ReportButton turnId={t.id} />
        </div>
      )}
    </div>
  );
}

function Skeleton() {
  return (
    <div className="space-y-4" aria-busy="true" aria-label="Đang tải">
      <div className="h-28 animate-pulse rounded-3xl bg-muted" />
      <div className="grid grid-cols-1 gap-3 lg:grid-cols-2">
        {[0, 1].map((k) => (
          <div key={k} className="h-48 animate-pulse rounded-3xl bg-muted" />
        ))}
      </div>
    </div>
  );
}
