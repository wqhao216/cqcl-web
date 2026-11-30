// M5-06: trang Lượt đã điền của người điền.
import Link from "next/link";
import { Suspense } from "react";
import { ReportButton } from "@/components/participant/report-button";
import { REJECT_REASON, TURN_STATUS, formatDate, rpc } from "@/lib/cqcl";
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
  title: string | null;
  share_slug: string | null;
  form_url: string | null;
};

const STATUS_STYLE: Record<string, string> = {
  filling: "bg-secondary text-secondary-foreground",
  hold_expired: "bg-muted text-muted-foreground",
  pending_review: "bg-amber-50 text-amber-800",
  accepted: "bg-secondary text-secondary-foreground",
  rejected: "bg-red-50 text-red-700",
  ops_review: "bg-amber-50 text-amber-800",
  disputed: "bg-amber-50 text-amber-800",
};

function hint(t: MyTurn): string {
  switch (t.status) {
    case "filling":
      return `Bạn đang điền. Chỗ được giữ tới ${formatDate(t.hold_until)}. Điền xong nhớ bấm Tôi đã gửi form.`;
    case "hold_expired":
      return "Hết giờ giữ chỗ. Nếu bạn đã gửi form, cứ bấm Tôi đã gửi form, còn lượt thì vẫn được ghi nhận.";
    case "pending_review":
      return "Đang chờ người đăng đối soát, tối đa 72 giờ.";
    case "accepted":
      return `Đã được chấp nhận, +${t.points} điểm vào ví.`;
    case "rejected":
      return `Bị từ chối: ${REJECT_REASON[t.reject_reason ?? ""] ?? t.reject_reason}${t.reject_note ? ` (${t.reject_note})` : ""}.`;
    default:
      return "Nhóm vận hành đang xem lượt này.";
  }
}

export default function TurnsPage() {
  return (
    <div className="space-y-5">
      <h1 className="t-lt">Lượt đã điền</h1>
      <Suspense fallback={<p className="t-sub text-muted-foreground">Đang tải...</p>}>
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
      <div className="c2 space-y-2 p-6 text-center">
        <p className="t-sub text-muted-foreground">Bạn chưa điền bài nào.</p>
        <Link href="/surveys" className="t-sub text-primary">
          Xem bài phù hợp để kiếm điểm
        </Link>
      </div>
    );
  }

  return (
    <div className="space-y-3">
      {turns.map((t) => (
        <div key={t.id} className="c2 space-y-2 p-5 text-foreground">
          <div className="flex flex-wrap items-start justify-between gap-2">
            <p className="text-base font-semibold">{t.title || "(bài không có tiêu đề)"}</p>
            <span className={`t-cap rounded-full px-2.5 py-1 ${STATUS_STYLE[t.status] ?? "bg-muted"}`}>
              {TURN_STATUS[t.status] ?? t.status}
            </span>
          </div>
          <p className="text-sm text-muted-foreground">
            Mã <b className="font-mono text-foreground">{t.code}</b> · {t.points} điểm · Bắt đầu {formatDate(t.started_at)}
          </p>
          <p className="rounded-lg bg-muted/60 px-3 py-2 text-sm text-muted-foreground">{hint(t)}</p>
          {(t.status === "filling" || t.status === "hold_expired") && (
            <div className="flex flex-wrap items-center gap-2">
              {t.form_url && (
                <a
                  href={t.form_url}
                  target="_blank"
                  rel="noopener noreferrer"
                  className="press rounded-lg bg-primary px-3 py-1.5 text-sm text-primary-foreground"
                >
                  Mở lại form
                </a>
              )}
              <ReportButton turnId={t.id} />
            </div>
          )}
        </div>
      ))}
    </div>
  );
}
