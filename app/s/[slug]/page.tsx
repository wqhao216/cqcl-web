// M4-02: trang chia sẻ /s/[slug], xem được khi chưa đăng nhập.
// Màn hình làm việc: một thẻ nổi bật ở đầu (bg-glow-cool), phần còn lại là thẻ trắng.
import Link from "next/link";
import { notFound } from "next/navigation";
import { Suspense } from "react";
import { Wordmark } from "@/components/brand-logo";
import { Formi } from "@/components/brand/formi";
import { Sparkle } from "@/components/brand/decor";
import { StartTurnPanel } from "@/components/participant/start-turn-panel";
import { CopyLinkButton } from "@/components/poster/copy-link-button";
import { TourLauncher } from "@/components/tour/tour-launcher";
import { InAppBrowserBox } from "@/components/pwa/install-guide";
import { REJECT_REASON, criteriaText, formatDate, rpc, type Criteria } from "@/lib/cqcl";
import { BOOST_LABEL } from "@/lib/boost";
import { createClient } from "@/lib/supabase/server";

type PublicSurvey = {
  id: string;
  share_slug: string;
  status: "open" | "paused";
  title: string;
  objective: string | null;
  minutes: number;
  points: number;
  target_criteria: Criteria;
  deadline: string | null;
  has_attention_check: boolean;
  allowed_reject_reasons: string[];
  fill_mode?: "link" | "relay";
  screening_questions: { id: string; text: string }[];
  is_owner: boolean;
  has_slot: boolean;
  /** Batch B1a: form còn suất Paid (Gói Tăng tốc) */
  boosted?: boolean;
  /** Batch FD1: người đang xem đã điền form gốc ở một đợt trước của cùng người đăng */
  filled_before?: boolean;
};

export default function SharePage({ params }: { params: Promise<{ slug: string }> }) {
  return (
    <div className="min-h-screen bg-background">
      <header className="glass sticky top-0 z-10">
        <div className="mx-auto flex h-16 max-w-[720px] items-center justify-between px-4">
          <Link href="/surveys" aria-label="Fillback, về trang khám phá">
            <Wordmark height={24} />
          </Link>
          <Link href="/surveys" className="t-foot font-semibold text-muted-foreground hover:text-foreground">
            Khám phá form khác
          </Link>
        </div>
      </header>
      <main className="mx-auto max-w-[720px] space-y-4 px-4 pb-16 pt-5">
        {/* Batch NT1: mở trong Zalo/Messenger thì đăng nhập Google hay lỗi, gợi ý mở bằng Chrome/Safari. */}
        <InAppBrowserBox compact />
        <Suspense fallback={<Skeleton />}>
          <Body params={params} />
        </Suspense>
      </main>
      {/* Batch UX4: hướng dẫn Mã Fillback (tour dien-ma) chạy khi thẻ mã lượt hiện. Bọc Suspense vì launcher đọc useSearchParams. */}
      <Suspense fallback={null}>
        <TourLauncher />
      </Suspense>
    </div>
  );
}

function Chip({ children, dot }: { children: React.ReactNode; dot?: string }) {
  return (
    <span className="inline-flex items-center gap-1.5 rounded-full bg-white/85 px-3 py-1.5 text-[13px] font-semibold">
      {dot && <span className={`h-2 w-2 rounded-full ${dot}`} />}
      {children}
    </span>
  );
}

async function Body({ params }: { params: Promise<{ slug: string }> }) {
  const { slug } = await params;
  const supabase = await createClient();
  const s = await rpc<PublicSurvey | null>(supabase, "fn_get_survey_by_slug", { p_slug: slug });
  if (!s) notFound();

  const {
    data: { user },
  } = await supabase.auth.getUser();
  const isLoggedIn = !!user;
  const reasons = s.allowed_reject_reasons.filter((r) => s.fill_mode !== "relay" || r !== "code_not_found");

  return (
    <>
      <section className="bg-glow-cool shadow-soft relative space-y-3 overflow-hidden rounded-3xl p-6 sm:p-7">
        <Sparkle size={20} className="absolute right-6 top-5" />
        <Sparkle size={10} color="#6F8FE8" className="absolute right-14 top-12" />
        <p className="t-cap c2">Khảo sát · {s.status === "paused" ? "tạm dừng" : "đang nhận lượt"}</p>
        <h1 className="max-w-[560px] pr-10 text-[26px] font-extrabold leading-tight tracking-[-0.02em]">{s.title}</h1>
        {s.objective && <p className="t-sub max-w-[560px] text-foreground/80">{s.objective}</p>}
        {s.boosted && (
          <p className="t-foot max-w-[560px]">
            Form đang có Gói Tăng tốc: lượt dùng suất Tăng tốc được cộng thêm {s.points} xu thưởng khi được chấp nhận.
          </p>
        )}
        <div className="flex flex-wrap gap-2 pt-1">
          <Chip>{s.minutes} phút</Chip>
          <Chip dot="bg-butter">+{s.points} xu</Chip>
          {s.boosted && <Chip dot="bg-foreground">⚡ {BOOST_LABEL}</Chip>}
          <Chip dot="bg-peri">{criteriaText(s.target_criteria)}</Chip>
          {/* Batch FM1: ghi rõ cách điền */}
          {s.fill_mode === "relay" ? <Chip dot="bg-success">Điền ngay trong app</Chip> : <Chip dot="bg-peri">Mở form gốc</Chip>}
        </div>
      </section>

      <section className="shadow-soft rounded-3xl bg-card p-6">
        {s.is_owner ? (
          <div className="space-y-3">
            <p className="t-hl">Đây là form của bạn</p>
            <p className="t-sub c2">Gửi link trang này vào nhóm lớp, Zalo, Facebook để có thêm người điền.</p>
            <CopyLinkButton slug={s.share_slug} />
          </div>
        ) : s.filled_before ? (
          <Notice title="Bạn đã điền form này" text="Bạn đã điền form này ở một đợt trước nên không điền lại được." />
        ) : s.status === "paused" ? (
          <Notice title="Form đang tạm dừng" text="Người đăng đang bổ sung xu hoặc đối soát. Vui lòng quay lại sau." />
        ) : !s.has_slot ? (
          <Notice title="Form vừa hết lượt" text="Các lượt đã có người giữ chỗ. Bạn có thể xem các form khác." />
        ) : !isLoggedIn ? (
          <div className="flex items-center justify-between gap-4">
            <div className="space-y-3">
              <p className="t-hl">Điền form này và nhận {s.points} xu</p>
              <p className="t-sub c2">Đăng nhập bằng Gmail để bắt đầu. Xu dùng để đăng form của chính bạn.</p>
              <Link
                href={`/login?next=${encodeURIComponent(`/s/${s.share_slug}`)}`}
                className="press inline-flex h-11 items-center rounded-full bg-primary px-6 text-[15px] font-semibold text-primary-foreground"
              >
                Đăng nhập để tham gia
              </Link>
            </div>
            <Formi state="idle" size={96} className="hidden flex-none sm:block" />
          </div>
        ) : (
          <StartTurnPanel
            surveyId={s.id}
            points={s.points}
            minutes={s.minutes}
            screeningQuestions={s.screening_questions}
            isLoggedIn={isLoggedIn}
            isOwner={s.is_owner}
            fillMode={s.fill_mode ?? "link"}
          />
        )}
      </section>

      <section className="shadow-soft rounded-3xl bg-card p-6">
        <h2 className="t-hl mb-3">Thông tin</h2>
        <dl className="t-sub divide-y divide-border">
          <Row label="Thời lượng">{s.minutes} phút</Row>
          <Row label="Đối tượng">{criteriaText(s.target_criteria)}</Row>
          <Row label="Hạn chót">{formatDate(s.deadline)}</Row>
          <Row label="Lượt không được duyệt nếu">
            <ul className="space-y-1">
              {reasons.map((r) => (
                <li key={r}>{REJECT_REASON[r] ?? r}</li>
              ))}
              {reasons.length === 0 && <li>Không có điều kiện riêng, điền đủ là được duyệt</li>}
            </ul>
          </Row>
        </dl>
      </section>
    </>
  );
}

function Row({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <div className="grid grid-cols-1 gap-1 py-3 first:pt-0 last:pb-0 sm:grid-cols-[180px,1fr] sm:gap-4">
      <dt className="c2">{label}</dt>
      <dd className="font-medium">{children}</dd>
    </div>
  );
}

function Notice({ title, text }: { title: string; text: string }) {
  return (
    <div className="flex items-center gap-4">
      <Formi state="sleep" size={72} className="flex-none" />
      <div className="space-y-1">
        <p className="t-hl">{title}</p>
        <p className="t-sub c2">{text}</p>
        <Link href="/surveys" className="t-sub font-semibold underline underline-offset-4">
          Xem form khác
        </Link>
      </div>
    </div>
  );
}

function Skeleton() {
  return (
    <div className="space-y-4" aria-busy="true" aria-label="Đang tải">
      <div className="h-48 animate-pulse rounded-3xl bg-muted" />
      <div className="h-40 animate-pulse rounded-3xl bg-muted" />
    </div>
  );
}
