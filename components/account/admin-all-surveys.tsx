"use client";

// Batch AD1: khối "Tất cả form" ở trang Quản trị. CHỈ XEM: không có nút thao tác (duyệt form vẫn ở "Việc cần làm").
// Dữ liệu do trang server đọc sẵn (fn_admin_list_surveys, tối đa 300 form, không gồm form nháp).
// Batch FD1: nhãn "Trùng link với N form khác" (bấm xem danh sách) và nhãn "Người đăng đã bỏ" (form đã bỏ, xếp cuối,
// gồm cả form Nháp đã bỏ).
// Batch FL1: mỗi dòng có ô chọn chủ đề (AdminTopicSelect), là thao tác duy nhất ở khối này; không đổi nút hay bộ lọc trạng thái.
import Link from "next/link";
import { useMemo, useState } from "react";
import { AdminTopicSelect } from "@/components/account/admin-topic-select";
import { DuplicateBadge } from "@/components/account/duplicate-badge";
import { SURVEY_STATUS, criteriaText, formatDate } from "@/lib/cqcl";
import type { AdminSurveyRow } from "@/lib/admin-surveys";
import { cn } from "@/lib/utils";

const FILTERS = [
  { key: "all", label: "Tất cả", statuses: null },
  { key: "pending", label: "Chờ duyệt", statuses: ["pending_review"] },
  { key: "open", label: "Đang mở", statuses: ["open"] },
  { key: "paused", label: "Tạm dừng", statuses: ["paused"] },
  { key: "returned", label: "Trả về/Từ chối", statuses: ["returned", "rejected"] },
  { key: "closed", label: "Đã đóng", statuses: ["closed"] },
] as const;
type FilterKey = (typeof FILTERS)[number]["key"];

const STATUS_TONE: Record<string, string> = {
  pending_review: "bg-butter",
  open: "bg-success-soft",
  paused: "bg-warning-soft",
  returned: "bg-peach-soft",
  rejected: "bg-destructive/10 text-destructive",
  closed: "bg-muted",
};

export function AdminAllSurveys({ surveys }: { surveys: AdminSurveyRow[] }) {
  const [filter, setFilter] = useState<FilterKey>("all");
  const [query, setQuery] = useState("");

  const counts = useMemo(() => {
    const c: Record<string, number> = {};
    for (const f of FILTERS) {
      c[f.key] = f.statuses ? surveys.filter((s) => (f.statuses as readonly string[]).includes(s.status)).length : surveys.length;
    }
    return c;
  }, [surveys]);

  const shown = useMemo(() => {
    const f = FILTERS.find((x) => x.key === filter)!;
    const q = query.trim().toLowerCase();
    return surveys.filter(
      (s) =>
        (!f.statuses || (f.statuses as readonly string[]).includes(s.status)) &&
        (!q || (s.title ?? "").toLowerCase().includes(q) || s.poster_email.toLowerCase().includes(q)),
    );
  }, [surveys, filter, query]);

  return (
    <section className="space-y-4">
      <div className="flex flex-wrap items-baseline justify-between gap-2">
        <h2 className="t-t2">
          Tất cả form <span className="c2 font-semibold">· {surveys.length}</span>
        </h2>
        <p className="t-cap c2">Chỉ xem. Không gồm form nháp (trừ form người đăng đã bỏ), tối đa 300 form.</p>
      </div>
      <div role="group" aria-label="Lọc theo trạng thái" className="flex flex-wrap gap-2">
        {FILTERS.map((f) => (
          <button
            key={f.key}
            type="button"
            aria-pressed={filter === f.key}
            onClick={() => setFilter(f.key)}
            className={cn(
              "press inline-flex h-9 items-center gap-2 rounded-full px-3.5 text-sm font-semibold",
              filter === f.key ? "bg-primary text-primary-foreground" : "border border-border bg-card",
            )}
          >
            {f.label}
            <span
              className={cn(
                "rounded-full px-2 py-0.5 text-[12px] font-bold",
                filter === f.key ? "bg-primary-foreground/20" : "bg-muted",
              )}
            >
              {counts[f.key]}
            </span>
          </button>
        ))}
      </div>
      <input
        type="search"
        value={query}
        onChange={(e) => setQuery(e.target.value)}
        placeholder="Tìm theo tiêu đề hoặc email người đăng"
        aria-label="Tìm form theo tiêu đề hoặc email người đăng"
        className="h-11 w-full rounded-2xl border border-border bg-card px-4 text-[15px] outline-none focus-visible:ring-2 focus-visible:ring-ring"
      />
      {shown.length ? (
        <ul className="card-soft divide-y divide-border p-0">
          {shown.map((s) => (
            <li key={s.id} className="space-y-1 px-5 py-3.5">
              <p className="flex flex-wrap items-center gap-2 text-[15px] font-semibold">
                <span className="min-w-0">{s.title || "Form không có tiêu đề"}</span>
                <span className={cn("t-cap rounded-full px-2.5 py-0.5", STATUS_TONE[s.status] ?? "bg-muted")}>
                  {SURVEY_STATUS[s.status] ?? s.status}
                </span>
                {s.is_test && <span className="t-cap rounded-full bg-muted px-2.5 py-0.5">Test</span>}
                {s.is_seed && <span className="t-cap rounded-full bg-peri-soft px-2.5 py-0.5">Seed</span>}
                {s.is_self && <span className="t-cap rounded-full bg-muted px-2.5 py-0.5">Form của bạn</span>}
                {s.discarded_at && <span className="t-cap rounded-full bg-muted px-2.5 py-0.5">Người đăng đã bỏ</span>}
                {/* Batch FL1: chủ đề hiện ở Khám phá. Sửa khi app đoán sai */}
                <AdminTopicSelect surveyId={s.id} title={s.title} topic={s.topic ?? null} />
              </p>
              {!!s.duplicates?.length && <DuplicateBadge id={s.id} items={s.duplicates} />}
              <p className="t-foot c2">
                {s.poster_email} · {criteriaText(s.target_criteria)}
              </p>
              <p className="t-foot c2">
                <b className="text-foreground">
                  {s.accepted}/{s.turns_needed ?? 0}
                </b>{" "}
                lượt
                {s.pending > 0 && <> · {s.pending} lượt chờ đối soát</>}
                {s.points_per_turn ? <> · {s.points_per_turn} xu mỗi lượt</> : null}
                {" · "}hạn {formatDate(s.deadline)}
                {s.share_slug && (s.status === "open" || s.status === "paused") && (
                  <>
                    {" · "}
                    <Link href={`/s/${s.share_slug}`} className="font-semibold text-foreground underline underline-offset-2">
                      Trang chia sẻ
                    </Link>
                  </>
                )}
              </p>
            </li>
          ))}
        </ul>
      ) : (
        <p className="card-soft t-sub c2 p-6">Không có form nào khớp bộ lọc.</p>
      )}
    </section>
  );
}
