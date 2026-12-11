"use client";

// Batch A7: danh sách thông báo. Bấm vào một thông báo: đánh dấu đã đọc rồi mở đúng màn hình cần thao tác.
// "Đánh dấu đã đọc hết" chỉ đổi thông báo của chính mình (fn_mark_notifications_read kiểm tra ở database).
import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState } from "react";
import { Icon, type IconName } from "@/components/brand/icons";
import { NOTIFICATIONS_CHANGED } from "@/components/notification-bell";
import { createClient } from "@/lib/supabase/client";
import { formatDate, rpc } from "@/lib/cqcl";
import { cn } from "@/lib/utils";

export type Notification = {
  id: number;
  kind: string;
  title: string;
  body: string;
  link: string | null;
  read_at: string | null;
  created_at: string;
};

const KIND_ICON: Record<string, { icon: IconName; tone: string }> = {
  survey_approved: { icon: "check", tone: "bg-success-soft" },
  survey_returned: { icon: "return", tone: "bg-warning-soft" },
  survey_rejected: { icon: "forms", tone: "bg-destructive/10 text-destructive" },
  survey_paused: { icon: "clock", tone: "bg-warning-soft" },
  turns_pending: { icon: "reconcile", tone: "bg-peri-soft" },
  reconcile_reminder: { icon: "clock", tone: "bg-warning-soft" },
  turn_accepted: { icon: "coin", tone: "bg-butter" },
  turn_rejected: { icon: "return", tone: "bg-destructive/10 text-destructive" },
  appeal_result: { icon: "shield", tone: "bg-peri-soft" },
  // Batch AD1: báo người quản trị có form mới chờ duyệt
  admin_survey_pending: { icon: "forms", tone: "bg-peri-soft text-peri" },
  // Batch CQ1 "Có qua có lại"
  reciprocity_open: { icon: "gift", tone: "bg-peach-soft" },
  reciprocity_back: { icon: "check", tone: "bg-peach-soft" },
  // Batch GH1, GH2: gia hạn form
  admin_survey_extended: { icon: "forms", tone: "bg-muted" },
  admin_extension_pending: { icon: "forms", tone: "bg-peri-soft text-peri" },
  // Batch NT1: tin gộp 08:00/20:00, form đủ lượt
  digest: { icon: "bell", tone: "bg-butter-soft" },
  survey_full: { icon: "check", tone: "bg-success-soft" },
  // Batch AD2: tin riêng cho người quản trị
  admin_order: { icon: "coin", tone: "bg-butter" },
  admin_dispute: { icon: "shield", tone: "bg-destructive/10 text-destructive" },
  admin_ops_review: { icon: "clock", tone: "bg-warning-soft" },
  admin_feedback: { icon: "chat", tone: "bg-peri-soft text-peri" },
  admin_system: { icon: "gear", tone: "bg-destructive/10 text-destructive" },
  admin_digest: { icon: "chart", tone: "bg-muted" },
  // Batch D1: tin mời người chưa từng điền (nhóm B, C), chỉ trong app
  filler_invite: { icon: "explore", tone: "bg-butter-soft" },
};

function notifyBell() {
  window.dispatchEvent(new Event(NOTIFICATIONS_CHANGED));
}

export function NotificationList({ items }: { items: Notification[] }) {
  const router = useRouter();
  const [readIds, setReadIds] = useState<Set<number>>(() => new Set(items.filter((n) => n.read_at).map((n) => n.id)));
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const unread = items.filter((n) => !readIds.has(n.id)).length;

  function markOne(id: number) {
    if (readIds.has(id)) return;
    setReadIds((s) => new Set(s).add(id));
    // Không chờ: chuyển trang trong app không hủy yêu cầu này
    rpc(createClient(), "fn_mark_notifications_read", { p_ids: [id] })
      .then(notifyBell)
      .catch(() => {});
  }

  async function markAll() {
    setBusy(true);
    setError(null);
    try {
      await rpc(createClient(), "fn_mark_notifications_read", { p_ids: null });
      setReadIds(new Set(items.map((n) => n.id)));
      notifyBell();
      router.refresh();
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="space-y-3">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <p className="t-sub c2">{unread ? `${unread} thông báo chưa đọc` : "Bạn đã đọc hết thông báo."}</p>
        <button
          type="button"
          disabled={busy || !unread}
          onClick={markAll}
          className="press h-9 rounded-full border border-border bg-card px-4 text-[13px] font-semibold disabled:opacity-50"
        >
          {busy ? "Đang lưu..." : "Đánh dấu đã đọc hết"}
        </button>
      </div>
      {error && (
        <p role="alert" className="t-sub rounded-2xl bg-destructive/10 px-4 py-3 text-destructive">
          {error}
        </p>
      )}
      <ul className="card-soft divide-y divide-border overflow-hidden">
        {items.map((n) => {
          const isRead = readIds.has(n.id);
          const look = KIND_ICON[n.kind] ?? { icon: "bell" as IconName, tone: "bg-muted" };
          const inner = (
            <>
              <span className={cn("mt-0.5 flex h-9 w-9 flex-none items-center justify-center rounded-full", look.tone)}>
                <Icon name={look.icon} size={18} />
              </span>
              <span className="min-w-0 flex-1 space-y-0.5">
                <span className={cn("block text-[15px] leading-snug", isRead ? "font-semibold" : "font-bold")}>{n.title}</span>
                {n.body && <span className="t-sub c2 block">{n.body}</span>}
                <span className="t-cap c2 block">{formatDate(n.created_at)}</span>
              </span>
              {!isRead && <span className="mt-2 h-2.5 w-2.5 flex-none rounded-full bg-primary" aria-label="Chưa đọc" />}
            </>
          );
          const rowClass = cn(
            "flex w-full items-start gap-3 px-5 py-4 text-left outline-none transition-colors hover:bg-muted/60 focus-visible:bg-muted/60",
            !isRead && "bg-peri-soft/40",
          );
          // Chỉ mở link nội bộ (database chỉ ghi link bắt đầu bằng "/")
          return (
            <li key={n.id}>
              {n.link && n.link.startsWith("/") ? (
                <Link href={n.link} onClick={() => markOne(n.id)} className={rowClass}>
                  {inner}
                </Link>
              ) : (
                <button type="button" onClick={() => markOne(n.id)} className={rowClass}>
                  {inner}
                </button>
              )}
            </li>
          );
        })}
      </ul>
    </div>
  );
}
