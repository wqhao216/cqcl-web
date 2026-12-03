// Gói Premium. Fillback không bán xu: xu chỉ kiếm được bằng cách điền form.
// Thứ được bán là LƯỢT trả lời được duyệt cho một form: Gói Tăng tốc 45.000đ = 100 lượt cho mọi độ dài form; người điền nhận 1/2/3 xu theo độ dài, cộng thêm 1 xu vì điền gấp.
import { Suspense } from "react";
import { BuyPanel, type BuyForm } from "@/components/account/buy-panel";
import { Sparkle } from "@/components/brand/decor";
import { Icon } from "@/components/brand/icons";
import { BOOST_BONUS, LENGTH_TIERS, PACK_PRICE, packTurns, rpc, vnd, type MySurvey } from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Gói Premium" };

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
  return (
    <div className="space-y-8">
      <section className="bg-glow shadow-soft relative overflow-hidden rounded-3xl p-6 sm:p-8">
        <Sparkle size={22} className="absolute right-8 top-7" />
        <Sparkle size={12} color="#6F8FE8" className="absolute right-16 top-16" />
        <p className="t-cap c2">Bảng giá</p>
        <h1 className="t-lt mt-1 max-w-[600px]">Chọn gói phù hợp với tiến độ khảo sát của bạn</h1>
        <p className="t-sub mt-2 max-w-[600px] text-foreground/80">
          Trao đổi lượt điền trong cộng đồng hoàn toàn miễn phí. Khi cần đủ mẫu trước thời hạn, bạn có thể mua thêm lượt trả lời từ người thật, đúng đối tượng; Fillback chỉ tính phí cho lượt được duyệt.
        </p>
      </section>
      <Suspense fallback={<div className="h-96 animate-pulse rounded-3xl bg-muted" aria-busy="true" />}>
        <Body searchParams={searchParams} />
      </Suspense>
    </div>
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
    .filter((s) => ["draft", "returned", "pending_review", "open", "paused"].includes(s.status))
    .map((s) => ({ id: s.id, title: s.title, status: s.status, points: s.points ?? 1 }));

  return (
    <>
      <div className="grid gap-4 lg:grid-cols-3">
        <article className="card-soft flex flex-col gap-5 p-6">
          <div>
            <p className="t-hl">Cộng đồng</p>
            <p className="mt-2 text-[34px] font-extrabold leading-none tracking-[-0.03em]">Miễn phí</p>
            <p className="t-foot c2 mt-1">Điền form để kiếm xu, dùng xu để đăng form</p>
          </div>
          <ul className="flex-1 space-y-2.5">
            <Feature>Tặng 10 xu khi tạo tài khoản, dùng được ngay</Feature>
            <Feature>Form càng dài càng nhiều xu: Ngắn 1, Vừa 2, Dài 3</Feature>
            <Feature>Chỉ thấy form đúng đối tượng của bạn</Feature>
            <Feature>Điền ngay trên Fillback, tự duyệt, không cần dò mã</Feature>
          </ul>
          <a href="/surveys" className="press inline-flex h-12 items-center justify-center rounded-full border border-border bg-card text-[15px] font-semibold">
            Điền form kiếm xu
          </a>
        </article>

        <article className="shadow-soft relative flex flex-col gap-5 rounded-3xl bg-butter-soft p-6 ring-2 ring-foreground">
          <span className="t-cap absolute -top-3 left-6 rounded-full bg-foreground px-3 py-1 text-white">Khi cần gấp</span>
          <div>
            <p className="t-hl">Gói Tăng tốc</p>
            <p className="mt-2 flex items-baseline gap-1.5">
              <span className="text-[34px] font-extrabold leading-none tracking-[-0.03em]">{vnd(PACK_PRICE)}</span>
              <span className="t-sub c2">/ gói</span>
            </p>
          </div>
          <div className="space-y-2 rounded-2xl bg-white/80 p-4">
            <p className="flex items-baseline gap-1.5">
              <span className="text-[28px] font-extrabold leading-none">{packTurns()}</span>
              <span className="t-sub font-semibold">lượt được duyệt / gói, mọi độ dài form</span>
            </p>
            <p className="t-cap c2">Người điền form của bạn nhận:</p>
            <div className="grid grid-cols-3 gap-2">
              {LENGTH_TIERS.map((t) => (
                <div key={t.name} className="rounded-xl bg-butter-soft px-2 py-2 text-center">
                  <p className="text-[15px] font-extrabold leading-none">
                    {t.points}+{BOOST_BONUS} xu ⚡
                  </p>
                  <p className="t-cap mt-1">Form {t.name}</p>
                  <p className="t-cap c2">{t.range}</p>
                </div>
              ))}
            </div>
          </div>
          <ul className="flex-1 space-y-2.5">
            <Feature>Người thật, đúng đối tượng, chỉ tính lượt được duyệt</Feature>
            <Feature>Người điền được thưởng thêm 1 xu mỗi lượt ⚡ nên form được điền nhanh hơn</Feature>
            <Feature>Form được ưu tiên hiển thị đầu danh sách</Feature>
            <Feature>Không cần đủ xu vẫn đăng được form</Feature>
            <Feature>Thiếu lượt thì hoàn tiền phần thiếu trong 7 ngày</Feature>
          </ul>
          <BuyPanel
            loggedIn={loggedIn}
            forms={forms}
            primary
            defaultFormId={sp.survey}
            defaultPacks={Number(sp.packs) || 1}
            defaultOpen={!!sp.survey && loggedIn}
          />
        </article>

        <article className="card-soft flex flex-col gap-5 p-6">
          <div>
            <p className="t-hl">Nhóm, CLB, giảng viên</p>
            <p className="mt-2 text-[34px] font-extrabold leading-none tracking-[-0.03em]">Báo giá</p>
            <p className="t-foot c2 mt-1">Từ 10 gói mỗi tháng hoặc nhiều form cùng lúc</p>
          </div>
          <ul className="flex-1 space-y-2.5">
            <Feature>Gộp nhiều form của cả lớp, cả nhóm nghiên cứu</Feature>
            <Feature>Tìm người cho đối tượng khó (ngành hẹp, năm cuối)</Feature>
            <Feature>Báo cáo tiến độ và chất lượng mẫu cho phụ lục</Feature>
            <Feature>Một đầu mối hỗ trợ trong suốt đợt khảo sát</Feature>
          </ul>
          <a
            href={`mailto:${SUPPORT_EMAIL}?subject=${encodeURIComponent("Báo giá Fillback cho nhóm")}`}
            className="press inline-flex h-12 items-center justify-center rounded-full border border-border bg-card text-[15px] font-semibold"
          >
            Liên hệ báo giá
          </a>
        </article>
      </div>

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
            ["Form Ngắn, Vừa, Dài là sao?", "Dựa trên thời lượng ước tính của form, nhóm Fillback duyệt lại trước khi mở: Ngắn 3–5 phút, Vừa 6–10 phút, Dài 11–15 phút. Gói luôn là 100 lượt; form dài hơn thì người điền nhận nhiều xu hơn (1, 2 hoặc 3 xu), cộng thêm 1 xu vì điền form cần gấp."],
            ["Mua xong bao lâu có người điền?", "Trong vòng 12 giờ sau khi nhóm nhận tiền, form được mở thêm lượt và đưa lên đầu danh sách. Bạn theo dõi tiến độ ở Form của tôi."],
            ["Nếu không đủ lượt thì sao?", "Bạn chỉ trả cho lượt được duyệt. Khi form đóng mà còn lượt chưa có người, Fillback hoàn tiền phần đó trong 7 ngày."],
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
