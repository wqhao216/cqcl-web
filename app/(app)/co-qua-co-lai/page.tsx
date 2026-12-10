// Batch CQ1 "Có qua có lại": form đang mở của những người từng điền form cho bạn, mà bạn điền được.
// Riêng tư (Hạo chốt 09/12): chỉ hiện form và số lượt người đó đã điền cho bạn, không bao giờ hiện họ là ai.
// Dữ liệu: fn_reciprocity_for_me (không trả id, email hay hồ sơ của người kia). Không có thưởng xu riêng:
// "Điền lại" chỉ dẫn tới /s/[slug], điền như mọi form khác.
import Link from "next/link";
import { Suspense } from "react";
import { Formi } from "@/components/brand/formi";
import { Icon } from "@/components/brand/icons";
import { Button } from "@/components/ui/button";
import { BOOST_LABEL } from "@/lib/boost";
import {
  boostBonus,
  criteriaText,
  formatDate,
  lengthTier,
  rpc,
  type MySurvey,
  type Reciprocity,
  type ReciprocityItem,
  type ReciprocityReturned,
} from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Có qua có lại" };

// Chữ trạng thái lượt của bạn trên form người kia (gộp pending_review và ops_review thành "Chờ đối soát")
const MY_TURN_STATUS: Record<string, { label: string; chip: string }> = {
  filling: { label: "Đang điền", chip: "bg-peri-soft" },
  hold_expired: { label: "Hết giờ giữ chỗ", chip: "bg-muted text-muted-foreground" },
  pending_review: { label: "Chờ đối soát", chip: "bg-warning-soft" },
  ops_review: { label: "Chờ đối soát", chip: "bg-warning-soft" },
  accepted: { label: "Được chấp nhận", chip: "bg-success-soft" },
  rejected: { label: "Bị từ chối", chip: "bg-destructive/10 text-destructive" },
  disputed: { label: "Đang khiếu nại", chip: "bg-peri-soft" },
};

/** "09/12" theo giờ Việt Nam */
function dayMonth(iso: string | null): string {
  if (!iso) return "";
  return new Intl.DateTimeFormat("vi-VN", { timeZone: "Asia/Ho_Chi_Minh", day: "2-digit", month: "2-digit" }).format(new Date(iso));
}

const TINTS = ["bg-peach-soft", "bg-butter-soft", "bg-peri-soft"];

export default function ReciprocityPage() {
  return (
    <div className="space-y-6">
      <Suspense fallback={<Skeleton />}>
        <Body />
      </Suspense>
    </div>
  );
}

async function Body() {
  const supabase = await createClient();
  const [r, mine] = await Promise.all([
    rpc<Reciprocity>(supabase, "fn_reciprocity_for_me"),
    rpc<MySurvey[]>(supabase, "fn_my_surveys").catch(() => [] as MySurvey[]),
  ]);

  return (
    <>
      <header className="space-y-1" data-tour="cq-tieu-de">
        <h1 className="t-lt">Có qua có lại</h1>
        <p className="t-sub c2">Những người đã điền form cho bạn cũng đang cần lượt. Nếu bạn hợp, điền lại giúp họ nhé.</p>
        {r.helpers_total > 0 && (
          <p className="t-foot pt-1">
            Bạn đã điền lại{" "}
            <b>
              {r.returned_count} / {r.helpers_total}
            </b>{" "}
            người từng giúp bạn
          </p>
        )}
      </header>

      {r.helpers_total === 0 ? (
        <Empty hasForm={mine.length > 0} />
      ) : (
        <>
          {r.available.length > 0 && (
            <section className="space-y-3">
              <div className="flex items-baseline justify-between">
                <h2 className="t-t2">Đang cần lượt, bạn điền được</h2>
                <span className="t-foot c2">{r.available.length} form</span>
              </div>
              <div className="grid grid-cols-1 gap-3 lg:grid-cols-2">
                {r.available.map((s, i) => (
                  <AvailableRow key={s.survey_id} s={s} i={i} />
                ))}
              </div>
            </section>
          )}

          {r.unavailable_count > 0 && (
            <p className="t-sub c2 rounded-3xl border border-border bg-card px-5 py-4">
              {r.unavailable_count} người khác đã giúp bạn nhưng form của họ đang đóng hoặc chưa hợp tiêu chí của bạn. Khi họ mở form
              bạn điền được, Fillback sẽ báo bạn.
            </p>
          )}

          {r.returned.length > 0 && (
            <section className="space-y-3">
              <h2 className="t-t2">Bạn đã điền lại</h2>
              <ul className="shadow-soft divide-y divide-border overflow-hidden rounded-3xl bg-card">
                {r.returned.map((t) => (
                  <ReturnedRow key={t.survey_id} t={t} />
                ))}
              </ul>
            </section>
          )}
        </>
      )}

      <p className="t-foot c2" data-tour="cq-rieng-tu">
        Bạn chỉ thấy form của người đã điền cho bạn, không thấy họ là ai. Họ cũng không biết bạn là ai.
      </p>
    </>
  );
}

function AvailableRow({ s, i }: { s: ReciprocityItem; i: number }) {
  const points = s.points ?? 0;
  return (
    <article className="shadow-soft flex flex-col gap-3 rounded-3xl bg-card p-4">
      <div className="flex items-start gap-3.5">
        <span className={`flex h-12 w-12 flex-none items-center justify-center rounded-full ${TINTS[i % 3]}`}>
          <Icon name="gift" size={22} />
        </span>
        <span className="min-w-0 flex-1 space-y-0.5">
          <span className="line-clamp-2 block text-[15px] font-bold leading-snug">{s.title || "Form không có tiêu đề"}</span>
          <span className="t-foot c2 block truncate">
            Form {lengthTier(s.minutes).name.toLowerCase()} · {s.minutes ?? "?"} phút · {criteriaText(s.target_criteria)}
          </span>
          <span className="t-foot c2 block">
            Hạn {formatDate(s.deadline)}
            {s.fill_mode === "relay" ? <span className="font-semibold text-success"> · điền ngay trong app</span> : " · mở form gốc"}
          </span>
        </span>
        <span className="flex flex-none flex-col items-end gap-2">
          <span className={`rounded-full px-2.5 py-1 text-[13px] font-extrabold ${s.boosted ? "bg-butter" : "bg-butter-soft"}`}>
            +{points + (s.boosted ? boostBonus(points) : 0)} xu
          </span>
          {s.boosted && <span className="t-cap whitespace-nowrap rounded-full bg-foreground px-2 py-0.5 text-white">⚡ {BOOST_LABEL}</span>}
        </span>
      </div>
      <div className="flex flex-wrap items-center justify-between gap-2">
        <span className="t-cap rounded-full bg-peach-soft px-2.5 py-1">
          Đã điền {s.helped_turns} lượt cho form của bạn
          {s.last_helped_at ? ` · gần nhất ${dayMonth(s.last_helped_at)}` : ""}
        </span>
        {s.share_slug && (
          <Link
            href={`/s/${s.share_slug}`}
            data-tour={i === 0 ? "cq-dien-lai" : undefined}
            className="press inline-flex h-10 flex-none items-center rounded-full bg-primary px-5 text-sm font-semibold text-primary-foreground"
          >
            Điền lại
          </Link>
        )}
      </div>
    </article>
  );
}

function ReturnedRow({ t }: { t: ReciprocityReturned }) {
  const st = MY_TURN_STATUS[t.my_turn_status] ?? { label: t.my_turn_status, chip: "bg-muted" };
  const inner = (
    <>
      <span className="min-w-0 flex-1 truncate text-[15px] font-semibold">{t.title || "Form không có tiêu đề"}</span>
      <span className={`t-cap flex-none rounded-full px-2.5 py-1 ${st.chip}`}>{st.label}</span>
    </>
  );
  return (
    <li>
      {t.is_open && t.share_slug ? (
        <Link href={`/s/${t.share_slug}`} className="flex items-center gap-3 px-5 py-3.5 hover:bg-muted/50">
          {inner}
        </Link>
      ) : (
        <div className="flex items-center gap-3 px-5 py-3.5">{inner}</div>
      )}
    </li>
  );
}

function Empty({ hasForm }: { hasForm: boolean }) {
  return (
    <div className="shadow-soft flex flex-col items-center gap-3 rounded-3xl bg-card px-6 py-10 text-center">
      <Formi state="sleep" size={104} />
      <p className="t-sub c2 max-w-[360px]">Khi có người điền form của bạn, họ sẽ hiện ở đây.</p>
      <Button asChild size="sm">
        {hasForm ? <Link href="/surveys">Khám phá form</Link> : <Link href="/poster/surveys/new">Đăng form</Link>}
      </Button>
    </div>
  );
}

function Skeleton() {
  return (
    <div className="space-y-6" aria-busy="true" aria-label="Đang tải">
      <div className="space-y-2">
        <div className="h-9 w-56 animate-pulse rounded-xl bg-muted" />
        <div className="h-5 w-80 max-w-full animate-pulse rounded-lg bg-muted" />
      </div>
      <div className="grid grid-cols-1 gap-3 lg:grid-cols-2">
        {[0, 1].map((k) => (
          <div key={k} className="h-[132px] animate-pulse rounded-3xl bg-muted" />
        ))}
      </div>
    </div>
  );
}
