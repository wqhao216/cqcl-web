"use client";

// Batch PO1: thẻ chia sẻ form đang mở cho người đăng. Link trang chia sẻ /s/[slug] chỉ có sau khi form được duyệt
// (share_slug tạo ở fn_review_survey). Sao chép link, sao chép lời mời soạn sẵn, hoặc mở bảng chia sẻ của điện thoại.
// minutes, points là số đã chốt khi duyệt (approved_minutes, points của MySurvey), không dùng số khai.
import { useEffect, useState } from "react";
import { PAUSE_REASON, criteriaText, type Criteria } from "@/lib/cqcl";
import { publicSiteUrl } from "@/lib/site-url";
import { cn } from "@/lib/utils";

type Props = {
  slug: string;
  title: string | null;
  minutes: number | null;
  points: number | null;
  criteria: Criteria | null;
  status: string;
  pausedReason?: string | null;
};

/** Sao chép chữ. Trình duyệt chặn clipboard (trang không an toàn, iOS cũ) thì mở hộp để người dùng tự chép. */
async function copyText(text: string): Promise<void> {
  try {
    await navigator.clipboard.writeText(text);
  } catch {
    window.prompt("Sao chép nội dung này:", text);
  }
}

export function ShareSurveyCard({ slug, title, minutes, points, criteria, status, pausedReason }: Props) {
  // Batch DM1: có NEXT_PUBLIC_SITE_URL (gắn lúc build, server và trình duyệt cùng giá trị) thì dùng ngay, vẽ trên
  // server cũng đúng. Không có (chạy máy local): origin chỉ có ở trình duyệt, lần vẽ đầu trên server để trống,
  // sau khi gắn vào trang mới điền, nên hai lần vẽ không lệch nhau.
  const [origin, setOrigin] = useState(() => publicSiteUrl() ?? "");
  const [canShare, setCanShare] = useState(false);
  const [copied, setCopied] = useState<"link" | "invite" | null>(null);

  useEffect(() => {
    if (!publicSiteUrl()) setOrigin(window.location.origin);
    setCanShare(typeof navigator !== "undefined" && typeof navigator.share === "function");
  }, []);

  const url = `${origin}/s/${slug}`;
  const name = title?.trim() || "Form khảo sát";
  const invite =
    `Mình đang cần người điền form “${name}”${minutes ? ` (khoảng ${minutes} phút)` : ""}. ` +
    `Bạn điền qua Fillback sẽ nhận ${points ?? 1} xu để sau này đổi lượt điền cho form của bạn. ` +
    `Đăng nhập bằng Google rồi điền tại: ${url}`;

  async function copy(kind: "link" | "invite") {
    await copyText(kind === "link" ? url : invite);
    setCopied(kind);
    setTimeout(() => setCopied(null), 2000);
  }

  async function share() {
    try {
      await navigator.share({ title: name, text: invite.replace(` ${url}`, ""), url });
    } catch {
      // Người dùng đóng bảng chia sẻ: không làm gì
    }
  }

  const btn = "press inline-flex h-10 items-center justify-center rounded-full px-4 text-sm font-semibold";

  return (
    <section className="card-soft space-y-4 p-5" aria-label="Chia sẻ form">
      <div className="space-y-1">
        <p className="t-hl">Chia sẻ form để có người điền</p>
        <p className="t-foot c2">Gửi link này cho bạn bè. Họ điền qua Fillback thì lượt được ghi nhận cho form của bạn.</p>
      </div>

      {status === "paused" && (
        <p role="status" className="t-sub rounded-2xl bg-warning-soft px-4 py-3">
          Form đang tạm dừng{pausedReason ? ` (${PAUSE_REASON[pausedReason] ?? pausedReason})` : ""}, người khác chưa điền được cho tới
          khi form mở lại.
        </p>
      )}

      <div className="flex flex-col gap-2 sm:flex-row">
        <input
          readOnly
          value={origin ? url : `/s/${slug}`}
          aria-label="Link chia sẻ form"
          onFocus={(e) => e.currentTarget.select()}
          className="h-11 w-full min-w-0 rounded-2xl border border-input bg-muted/40 px-4 font-mono text-[13px] outline-none focus-visible:ring-2 focus-visible:ring-ring"
        />
        <button type="button" onClick={() => void copy("link")} disabled={!origin} className={cn(btn, "flex-none bg-primary text-primary-foreground disabled:opacity-50")}>
          {copied === "link" ? "Đã sao chép ✓" : "Sao chép link"}
        </button>
      </div>
      <div className="flex flex-wrap gap-2">
        <button type="button" onClick={() => void copy("invite")} disabled={!origin} className={cn(btn, "border border-border bg-card disabled:opacity-50")}>
          {copied === "invite" ? "Đã sao chép lời mời ✓" : "Sao chép lời mời"}
        </button>
        {canShare && (
          <button type="button" onClick={() => void share()} className={cn(btn, "border border-border bg-card")}>
            Chia sẻ…
          </button>
        )}
      </div>

      <ol className="t-foot list-decimal space-y-1 pl-5">
        <li>Sao chép link hoặc lời mời.</li>
        <li>Gửi vào nhóm lớp, Zalo, Messenger.</li>
        <li>Bạn bè đăng nhập Fillback bằng Google, hoàn tất hồ sơ rồi bấm Bắt đầu điền.</li>
      </ol>
      <p className="t-cap c2">
        Chỉ người đúng tiêu chí ({criteriaText(criteria)}) mới điền được. Bạn không tự điền form của mình.
      </p>
    </section>
  );
}
