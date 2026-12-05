// Gói Tăng tốc. Fillback không bán xu: xu chỉ kiếm được bằng cách điền form.
// Thứ được bán là LƯỢT trả lời được duyệt cho một form: Gói Tăng tốc 45.000đ = 30 lượt Ngắn · 15 Vừa · 10 Dài, tối đa 5 gói/form, người điền nhận gấp đôi xu (thưởng bằng xu cơ bản).
import { Suspense } from "react";
import { BuyPanel, type BuyForm } from "@/components/account/buy-panel";
import { Sparkle } from "@/components/brand/decor";
import { Icon } from "@/components/brand/icons";
import { BUYABLE_STATUS, LENGTH_TIERS, MAX_PACKS, PACK_PRICE, PAID_ENABLED, packTurns, rpc, vnd, type MySurvey } from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Gói Tăng tốc" };

const SUPPORT_EMAIL = process.env.NEXT_PUBLIC_SUPPORT_EMAIL || "fillback.team@gmail.com";

type Req = { id: string; packs: number; turns: number; amount_vnd: number; transfer_code: string; status: string; created_at: string; survey_title: string | null };

const STATUS: Record<string, { label: string; cls: string }> = {
  pending: { label: "Chờ chuyển khoản", cls: "bg-muted" },
  submitted: { label: "Đang kiểm tra", cls: "bg-peri-soft" },
  paid: { label: "Đã mở lượt", cls: "bg-success-soft" },
  cancelled: { label: "Đã hủy", cls: "bg-destructive/10 text-destructive" },
};

type Search = Promise<{ survey?: string; packs?: string }>;

export default function PricingPage({ searchParams }: { searchParams: Search }) {
  // Chưa mở thu tiền (Batch A6): không giá, không nút mua, không lời chào bán. Lời chào chỉ ở 3 thời điểm
  // trong trang form của người đăng (thẻ "Gói Tăng tốc sắp mở").
  if (!PAID_ENABLED) return <FreePilot />;
  return (
    <div className="space-y-8">
      <section className="bg-glow shadow-soft relative overflow-hidden rounded-3xl p-6 sm:p-8">
        <Sparkle size={22} className="absolute right-8 top-7" />
        <Sparkle size={12} color="#6F8FE8" className="absolute right-16 top-16" />
        <p className="t-cap c2">Bảng giá</p>
        <h1 className="t-lt mt-1 max-w-[600px]">Chọn gói phù hợp với tiến độ khảo sát</h1>
        <p className="t-sub mt-2 max-w-[560px] text-foreground/80">
          Đổi lượt điền trong cộng đồng hoàn toàn miễn phí. Cần đủ mẫu gấp thì mua thêm lượt, chỉ trả cho lượt được duyệt.
        </p>
      </section>
      <Suspense fallback={<div className="h-96 animate-pulse rounded-3xl bg-muted" aria-busy="true" />}>
        <Body searchParams={searchParams} />
      </Suspense>
    </div>
  );
}

function FreePilot() {
  return (
    <section className="bg-glow shadow-soft relative overflow-hidden rounded-3xl p-6 sm:p-8">
      <Sparkle size={22} className="absolute right-8 top-7" />
      <p className="t-cap c2">Đợt thử nghiệm</p>
      <h1 className="t-lt mt-1 max-w-[600px]">Fillback đang miễn phí</h1>
      <p className="t-sub mt-2 max-w-[560px] text-foreground/80">
        Bạn điền form của người khác để kiếm xu, rồi dùng xu tuyển người trả lời cho form của mình. Xu chỉ kiếm được bằng
        cách điền form.
      </p>
      <a
        href="/surveys"
        className="press mt-5 inline-flex h-12 items-center justify-center rounded-full bg-primary px-6 text-[15px] font-semibold text-primary-foreground"
      >
        Điền form kiếm xu
      </a>
    </section>
  );
}

function Feature({ children }: { children: React.ReactNode }) {
  return (
    <li className="flex gap-2.5">
      <Icon name="check" size={20} className="mt-0.5 flex-none text-success" />
      <span className="t-sub">{children}</span>
    </li>
  );
}

/** Thẻ gói: tên, giá, một dòng mô tả cùng chiều cao ở cả 3 thẻ để các phần bên dưới thẳng hàng. */
function PlanCard({
  name,
  price,
  unit,
  note,
  badge,
  highlight,
  children,
}: {
  name: string;
  price: string;
  unit?: string;
  note: string;
  badge?: string;
  highlight?: boolean;
  children: React.ReactNode;
}) {
  return (
    <article
      className={
        highlight
          ? "shadow-soft relative flex flex-col gap-5 rounded-3xl bg-butter-soft p-6 ring-2 ring-foreground"
          : "card-soft flex flex-col gap-5 p-6"
      }
    >
      {badge && <span className="t-cap absolute -top-3 left-6 rounded-full bg-foreground px-3 py-1 text-white">{badge}</span>}
      <div>
        <p className="t-hl">{name}</p>
        <p className="mt-2 flex items-baseline gap-1.5">
          <span className="text-[34px] font-extrabold leading-none tracking-[-0.03em]">{price}</span>
          {unit && <span className="t-sub c2">{unit}</span>}
        </p>
        <p className="t-foot c2 mt-2 lg:min-h-[2.75rem]">{note}</p>
      </div>
      {children}
    </article>
  );
}

async function Body({ searchParams }: { searchParams: Search }) {
  const sp = await searchParams;
  const supabase = await createClient();
  const { data: auth } = await supabase.auth.getUser();
  const loggedIn = !!auth.user;
  const [mine, reqs] = loggedIn
    ? await Promise.all([
        rpc<MySurvey[]>(supabase, "fn_my_surveys").catch(() => [] as MySurvey[]),
        rpc<Req[]>(supabase, "fn_my_purchase_requests").catch(() => [] as Req[]),
      ])
    : [[] as MySurvey[], [] as Req[]];
  const forms: BuyForm[] = mine
    .filter((s) => BUYABLE_STATUS.includes(s.status))
    .map((s) => ({ id: s.id, title: s.title, status: s.status, points: s.points ?? 1 }));

  return (
    <>
      <div className="mx-auto grid max-w-[880px] items-stretch gap-4 md:grid-cols-2">
        <PlanCard name="Cộng đồng" price="Miễn phí" note="Điền form kiếm xu, dùng xu để đăng form">
          <ul className="flex-1 space-y-3">
            <Feature>Tặng 10 xu khi tạo tài khoản</Feature>
            <Feature>Chỉ thấy form đúng đối tượng của bạn</Feature>
            <Feature>Điền ngay trong app, được duyệt tự động</Feature>
          </ul>
          <a href="/surveys" className="press inline-flex h-12 items-center justify-center rounded-full border border-border bg-card text-[15px] font-semibold">
            Điền form kiếm xu
          </a>
        </PlanCard>

        <PlanCard
          name="Gói Tăng tốc"
          price={vnd(PACK_PRICE)}
          unit="/ gói"
          note="Khi cần đủ mẫu trước thời hạn"
          badge="Khi cần gấp"
          highlight
        >
          <div className="rounded-2xl bg-white/80 px-4 py-1">
            {LENGTH_TIERS.map((t) => (
              <div key={t.name} className="flex items-baseline justify-between gap-3 border-b border-border/70 py-2.5 last:border-0">
                <span className="t-sub">
                  Form {t.name.toLowerCase()} <span className="c2">· {t.range}</span>
                </span>
                <span className="text-[15px] font-bold">{packTurns(t.points)} lượt</span>
              </div>
            ))}
          </div>
          <ul className="flex-1 space-y-3">
            <Feature>Người thật, đúng đối tượng, chỉ tính lượt được duyệt</Feature>
            <Feature>Form lên đầu danh sách, được điền nhanh hơn</Feature>
            <Feature>Hoàn tiền phần lượt còn thiếu</Feature>
          </ul>
          <BuyPanel
            loggedIn={loggedIn}
            forms={forms}
            primary
            defaultFormId={sp.survey}
            defaultPacks={Number(sp.packs) || 1}
            defaultOpen={!!sp.survey && loggedIn}
          />
        </PlanCard>
      </div>
      <p className="t-foot c2 text-center">
        Cần số lượng lớn cho cả lớp hoặc nhóm nghiên cứu?{" "}
        <a
          href={`mailto:${SUPPORT_EMAIL}?subject=${encodeURIComponent("Fillback: cần số lượng lớn")}`}
          className="font-semibold text-foreground underline underline-offset-2"
        >
          Liên hệ nhóm Fillback
        </a>
      </p>

      {reqs.length > 0 && (
        <section className="card-soft space-y-2 p-6">
          <h2 className="t-hl">Đơn của bạn</h2>
          <ul className="divide-y divide-border">
            {reqs.map((r) => {
              const st = STATUS[r.status] ?? { label: r.status, cls: "bg-muted" };
              return (
                <li key={r.id} className="flex flex-wrap items-center justify-between gap-2 py-3">
                  <span>
                    <span className="block text-[15px] font-semibold">
                      {r.packs} gói Tăng tốc · {r.turns} lượt
                    </span>
                    <span className="t-foot c2">
                      {r.survey_title ?? "Form"} · {vnd(r.amount_vnd)} · nội dung <span className="font-mono">{r.transfer_code}</span>
                    </span>
                  </span>
                  <span className={`t-cap rounded-full px-2.5 py-1 ${st.cls}`}>{st.label}</span>
                </li>
              );
            })}
          </ul>
        </section>
      )}

      <section className="space-y-3">
        <h2 className="t-t2">Câu hỏi thường gặp</h2>
        <div className="grid gap-3 md:grid-cols-2">
          {[
            ["Vì sao Fillback không bán xu?", "Xu là công sức điền form của cộng đồng, nên chỉ kiếm được bằng cách điền. Thứ bạn mua là lượt trả lời cho form của bạn, vì vậy người trả tiền và người không trả tiền vẫn công bằng khi đổi lượt với nhau."],
            ["Form Ngắn, Vừa, Dài là sao?", "Dựa trên thời lượng ước tính của form, nhóm Fillback duyệt lại trước khi mở: Ngắn 3–5 phút, Vừa 6–10 phút, Dài 11–15 phút. Form dài cần nhiều công hơn nên một gói được ít lượt hơn."],
            ["Mua xong bao lâu có người điền?", "Trong vòng 12 giờ sau khi nhóm nhận tiền, form được mở thêm lượt và đưa lên đầu danh sách. Bạn theo dõi tiến độ ở Form của tôi."],
            ["Nếu không đủ lượt thì sao?", "Bạn chỉ trả cho lượt được duyệt. Khi form đóng mà còn lượt chưa có người, Fillback hoàn tiền phần đó trong 7 ngày."],
            ["Vì sao form có gói được điền nhanh hơn?", "Form có gói được đưa lên đầu danh sách Khám phá, và người điền nhận gấp đôi xu cho mỗi lượt nên ưu tiên chọn form của bạn."],
            ["Một form mua được bao nhiêu gói?", `Tối đa ${MAX_PACKS} gói cho mỗi form. Bạn mua được khi form đang chờ duyệt, đang chạy hoặc tạm dừng, không cần đủ xu.`],
            ["Có gói thì đăng được nhiều form cùng lúc không?", "Không. Mỗi tài khoản chỉ có 1 form chờ duyệt, đang chạy hoặc tạm dừng, dù có gói hay không. Gói Tăng tốc chỉ thêm lượt cho form đó."],
          ].map(([q, a]) => (
            <details key={q} className="card-soft group p-5">
              <summary className="flex cursor-pointer list-none items-center justify-between gap-3 text-[15px] font-bold">
                {q}
                <Icon name="chevron" size={18} className="flex-none transition-transform group-open:rotate-90" />
              </summary>
              <p className="t-sub c2 mt-2">{a}</p>
            </details>
          ))}
        </div>
      </section>
    </>
  );
}
