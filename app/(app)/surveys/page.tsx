// Trang Khám phá form. Màn hình làm việc: nền trơn, đúng MỘT thẻ nổi bật (form của bạn).
// Batch AD1: người quản trị thấy thêm khối "Form ngoài tiêu chí của bạn" dưới danh sách chính (chỉ xem, không có nút
// Bắt đầu điền: fn_start_turn vẫn chặn FB018). Người không phải quản trị: không gọi thêm hàm nào.
// Batch CQ1: dải "Có qua có lại" trên khối "Hợp với bạn" và nhãn "Đã điền cho bạn" trên thẻ form của người từng
// điền cho bạn. Không đổi thứ tự danh sách; lỗi fn_reciprocity_for_me thì ẩn cả hai.
import Link from "next/link";
import { Suspense } from "react";
import { Formi } from "@/components/brand/formi";
import { Icon, type IconName } from "@/components/brand/icons";
import { ProgressRing, Sparkle } from "@/components/brand/decor";
import { Button } from "@/components/ui/button";
import { ReciprocityStrip } from "@/components/reciprocity-strip";
import { boostBonus, PAUSE_REASON, criteriaText, formatDate, lengthTier, rpc, type Criteria, type MySurvey, type Reciprocity } from "@/lib/cqcl";
import { BOOST_LABEL } from "@/lib/boost";
import { MISMATCH_LABEL, type AdminSurveyRow } from "@/lib/admin-surveys";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Khám phá form" };

type Item = {
  id: string;
  share_slug: string;
  title: string;
  objective: string | null;
  minutes: number;
  points: number;
  target_criteria: Criteria;
  deadline: string | null;
  boosted?: boolean;
  fill_mode?: "link" | "relay";
};

type WalletLite = { available: number; locked: number; in_funds: number } | null;

// Phần cần cho dải nhắc lượt đang điền dở (fn_my_turns, xem app/(app)/turns/page.tsx)
type TurnLite = { id: string; status: string; hold_until: string; title: string | null; share_slug: string | null };

/** "14:05" theo giờ Việt Nam */
function vnTime(iso: string): string {
  return new Intl.DateTimeFormat("vi-VN", { timeZone: "Asia/Ho_Chi_Minh", hour: "2-digit", minute: "2-digit" }).format(new Date(iso));
}

const TINTS = ["bg-butter-soft", "bg-peri-soft", "bg-peach-soft"];
const ICONS: IconName[] = ["post", "explore", "forms"];

export default function SurveysPage() {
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
  const [items, mine, wallet, turns, recip] = await Promise.all([
    rpc<Item[]>(supabase, "fn_list_surveys_for_me"),
    rpc<MySurvey[]>(supabase, "fn_my_surveys").catch(() => [] as MySurvey[]),
    rpc<WalletLite>(supabase, "fn_my_wallet").catch(() => null),
    // Lỗi thì bỏ qua, không hiện dải nhắc
    rpc<TurnLite[]>(supabase, "fn_my_turns").catch(() => [] as TurnLite[]),
    rpc<Reciprocity>(supabase, "fn_reciprocity_for_me").catch(() => null),
  ]);
  const helpedMe = new Set((recip?.available ?? []).map((r) => r.survey_id));
  const outside = await adminOutsideList(supabase);
  const active = mine.find((s) => s.status === "open" || s.status === "paused");
  // Lượt đang điền còn giờ giữ chỗ (fn_my_turns đã đổi lượt quá giờ thành hold_expired). Nhiều lượt: lấy lượt hết hạn sớm nhất.
  const now = Date.now();
  const filling = (turns ?? [])
    .filter((t) => t.status === "filling" && t.share_slug && new Date(t.hold_until).getTime() > now)
    .sort((a, b) => new Date(a.hold_until).getTime() - new Date(b.hold_until).getTime())[0];

  return (
    <>
      <header className="flex items-start justify-between gap-4">
        <div className="space-y-1">
          <h1 className="t-lt">Khám phá form</h1>
          <p className="t-sub c2">Điền form của người khác để nhận xu, dùng xu để đăng form của bạn.</p>
        </div>
        {wallet && (
          <Link
            href="/wallet"
            className="press shadow-soft flex flex-none items-center gap-2 rounded-full bg-card py-1.5 pl-1.5 pr-4"
            aria-label={`Ví: ${wallet.available} xu dùng được`}
            data-tour="xu"
          >
            <span className="flex h-8 w-8 items-center justify-center rounded-full bg-butter text-sm font-extrabold">★</span>
            <span className="text-[15px] font-extrabold">{wallet.available}</span>
          </Link>
        )}
      </header>

      {active ? <MyFormCard s={active} /> : <PostCta available={wallet?.available ?? 0} />}

      <section className="space-y-3" data-tour="danh-sach">
        {filling && <FillingReminder t={filling} />}
        <ReciprocityStrip count={recip?.available.length ?? 0} />
        <div className="flex items-baseline justify-between">
          <h2 className="t-t2">Hợp với bạn</h2>
          {items.length > 0 && <span className="t-foot c2">{items.length} form</span>}
        </div>
        {items.length ? (
          <div className="grid grid-cols-1 gap-3 lg:grid-cols-2">
            {items.map((s, i) => (
              <SurveyRow key={s.id} s={s} i={i} helpedMe={helpedMe.has(s.id)} />
            ))}
          </div>
        ) : (
          <EmptyList />
        )}
      </section>

      {outside && outside.length > 0 && <AdminOutside items={outside} />}
    </>
  );
}

type ProfilesTable = {
  from: (t: string) => {
    select: (c: string) => { eq: (k: string, v: string) => { maybeSingle: () => PromiseLike<{ data: { is_admin: boolean } | null }> } };
  };
};

/** Form đang mở của người khác mà không hiện trong Khám phá của người quản trị. null: không phải quản trị hoặc lỗi. */
async function adminOutsideList(supabase: Awaited<ReturnType<typeof createClient>>): Promise<AdminSurveyRow[] | null> {
  const { data: auth } = await supabase.auth.getUser();
  if (!auth.user) return null;
  // RLS cho người dùng đọc dòng hồ sơ của chính mình
  const { data: p } = await (supabase as unknown as ProfilesTable)
    .from("profiles")
    .select("is_admin")
    .eq("id", auth.user.id)
    .maybeSingle();
  if (!p?.is_admin) return null;
  const all = await rpc<AdminSurveyRow[]>(supabase, "fn_admin_list_surveys").catch(() => null);
  return (all ?? []).filter((s) => s.status === "open" && !s.is_self && s.share_slug && s.mismatch?.length > 0);
}

function AdminOutside({ items }: { items: AdminSurveyRow[] }) {
  return (
    <section className="space-y-3">
      <div className="space-y-0.5">
        <div className="flex items-baseline justify-between">
          <h2 className="t-t2">Form ngoài tiêu chí của bạn</h2>
          <span className="t-foot c2">{items.length} form</span>
        </div>
        <p className="t-foot c2">Chỉ người quản trị thấy khối này</p>
      </div>
      <div className="grid grid-cols-1 gap-3 lg:grid-cols-2">
        {items.map((s) => (
          <div key={s.id} className="flex items-center gap-3.5 rounded-3xl border border-border bg-card p-3.5 pr-4">
            <span className="min-w-0 flex-1 space-y-1">
              <span className="line-clamp-2 block text-[15px] font-bold leading-snug">{s.title || "Form không có tiêu đề"}</span>
              <span className="t-foot c2 block truncate">
                {s.approved_minutes ?? "?"} phút · {criteriaText(s.target_criteria)}
              </span>
              <span className="flex flex-wrap gap-1.5">
                {s.mismatch.map((m) => (
                  <span key={m} className="t-cap rounded-full bg-muted px-2.5 py-0.5">
                    {MISMATCH_LABEL[m] ?? m}
                  </span>
                ))}
              </span>
            </span>
            <Link
              href={`/s/${s.share_slug}`}
              className="press inline-flex h-10 flex-none items-center rounded-full border border-border bg-card px-4 text-sm font-semibold"
            >
              Xem form
            </Link>
          </div>
        ))}
      </div>
    </section>
  );
}

function MyFormCard({ s }: { s: MySurvey }) {
  const need = s.turns_needed ?? 0;
  const pct = need ? (s.accepted / need) * 100 : 0;
  return (
    <Link
      href={`/poster/surveys/${s.id}`}
      className="press bg-glow shadow-soft relative flex items-center justify-between gap-4 overflow-hidden rounded-3xl p-5 sm:p-6"
    >
      <Sparkle size={14} className="absolute right-28 top-4 hidden sm:block" />
      <div className="min-w-0 space-y-1.5">
        <p className="t-cap c2">Form của bạn</p>
        <p className="line-clamp-2 text-[19px] font-bold leading-snug tracking-[-0.01em]">{s.title ?? "Chưa đặt tên"}</p>
        <p className="t-foot">
          <b>
            {s.accepted} / {need}
          </b>{" "}
          lượt · hạn {formatDate(s.deadline)}
        </p>
        <div className="flex flex-wrap gap-1.5 pt-1">
          {s.status === "paused" && (
            <span className="t-cap rounded-full bg-white/80 px-2.5 py-1 text-warning">
              Tạm dừng{s.paused_reason ? `: ${PAUSE_REASON[s.paused_reason] ?? s.paused_reason}` : ""}
            </span>
          )}
          {s.pending > 0 && (
            <span className="t-cap rounded-full bg-white/80 px-2.5 py-1">{s.pending} lượt chờ đối soát</span>
          )}
        </div>
      </div>
      <div className="flex-none rounded-full bg-white/75 p-1.5">
        <ProgressRing value={pct} size={76} />
      </div>
    </Link>
  );
}

function PostCta({ available }: { available: number }) {
  return (
    <div className="bg-glow shadow-soft relative flex items-center justify-between gap-4 overflow-hidden rounded-3xl p-5 sm:p-6">
      <div className="space-y-3">
        <div className="space-y-1">
          <p className="t-cap c2">Bạn đang có {available} xu</p>
          <p className="text-[19px] font-bold leading-snug tracking-[-0.01em]">Cần người điền khảo sát?</p>
          <p className="t-foot c2">Đăng form trong 2 phút. Mỗi lượt điền được xác nhận tự động.</p>
        </div>
        <Button asChild size="sm">
          <Link href="/poster/surveys/new">Đăng form của bạn</Link>
        </Button>
      </div>
      <Formi state="idle" size={92} className="hidden flex-none sm:block" />
    </div>
  );
}

/** Batch UX1: nhắc lượt đang điền dở. Thẻ trắng viền mảnh, không thêm bg-glow (trang đã có 1 thẻ nổi bật). */
function FillingReminder({ t }: { t: TurnLite }) {
  return (
    <div role="status" className="flex flex-wrap items-center justify-between gap-x-4 gap-y-2 rounded-3xl border border-border bg-card px-5 py-4">
      <p className="t-sub min-w-0 flex-1">
        Bạn đang điền dở <b>“{t.title || "Form không có tiêu đề"}”</b>. Giữ chỗ tới {vnTime(t.hold_until)}.
      </p>
      <Link
        href={`/s/${t.share_slug}`}
        className="press inline-flex h-10 flex-none items-center rounded-full bg-primary px-5 text-sm font-semibold text-primary-foreground"
      >
        Tiếp tục
      </Link>
    </div>
  );
}

function SurveyRow({ s, i, helpedMe }: { s: Item; i: number; helpedMe: boolean }) {
  return (
    <Link
      href={`/s/${s.share_slug}`}
      data-tour={i === 0 ? "form-dau-tien" : undefined}
      className="press shadow-soft group flex items-center gap-3.5 rounded-3xl bg-card p-3.5 pr-4 transition-shadow hover:shadow-md"
    >
      <span className={`flex h-12 w-12 flex-none items-center justify-center rounded-full ${TINTS[i % 3]}`}>
        <Icon name={ICONS[i % 3]} size={22} />
      </span>
      <span className="min-w-0 flex-1 space-y-0.5">
        <span className="line-clamp-2 block text-[15px] font-bold leading-snug">{s.title}</span>
        <span className="t-foot c2 block truncate">
          Form {lengthTier(s.minutes).name.toLowerCase()} · {s.minutes} phút · {criteriaText(s.target_criteria)}
        </span>
        <span className="t-foot c2 block">
          Hạn {formatDate(s.deadline)}
          {/* Batch FM1: ghi rõ cách điền */}
          {s.fill_mode === "relay" ? <span className="font-semibold text-success"> · điền ngay trong app</span> : " · mở form gốc"}
        </span>
        {helpedMe && (
          <span className="t-cap mt-1 inline-block rounded-full bg-peach-soft px-2.5 py-0.5">Đã điền cho bạn</span>
        )}
      </span>
      <span className="flex flex-none flex-col items-end gap-2">
        <span className={`rounded-full px-2.5 py-1 text-[13px] font-extrabold ${s.boosted ? "bg-butter" : "bg-butter-soft"}`}>
          +{s.points + (s.boosted ? boostBonus(s.points) : 0)} xu
        </span>
        {s.boosted && <span className="t-cap whitespace-nowrap rounded-full bg-foreground px-2 py-0.5 text-white">⚡ {BOOST_LABEL}</span>}
        <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" className="text-muted-foreground transition-transform group-hover:-translate-y-0.5 group-hover:translate-x-0.5" aria-hidden>
          <path d="M7 17L17 7M9 7h8v8" />
        </svg>
      </span>
    </Link>
  );
}

function EmptyList() {
  return (
    <div className="shadow-soft flex flex-col items-center gap-3 rounded-3xl bg-card px-6 py-10 text-center">
      <Formi state="sleep" size={104} />
      <div className="space-y-1">
        <p className="t-hl">Chưa có form hợp với bạn</p>
        <p className="t-sub c2 max-w-[360px]">Hoàn thiện hồ sơ để thấy nhiều form phù hợp hơn, hoặc quay lại sau ít phút.</p>
      </div>
      <Button asChild variant="outline" size="sm">
        <Link href="/profile">Xem hồ sơ</Link>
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
      <div className="h-32 animate-pulse rounded-3xl bg-muted" />
      <div className="grid grid-cols-1 gap-3 lg:grid-cols-2">
        {[0, 1, 2, 3].map((k) => (
          <div key={k} className="h-[92px] animate-pulse rounded-3xl bg-muted" />
        ))}
      </div>
    </div>
  );
}
