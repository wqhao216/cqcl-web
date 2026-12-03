// Gói Premium. Giá khớp bản MVP: Gói Tăng tốc 100 điểm 45.000đ, Tuyển bổ sung 2.000đ/lượt (form tới 5 phút).
import { Suspense } from "react";
import { BuyPanel } from "@/components/account/buy-panel";
import { Sparkle } from "@/components/brand/decor";
import { Icon } from "@/components/brand/icons";
import { rpc, vnd, type MySurvey } from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Gói Premium" };

type Req = { id: string; kind: string; turns: number | null; amount_vnd: number; transfer_code: string; status: string; created_at: string };

const STATUS: Record<string, { label: string; cls: string }> = {
  pending: { label: "Chờ chuyển khoản", cls: "bg-muted" },
  submitted: { label: "Đang kiểm tra", cls: "bg-peri-soft" },
  paid: { label: "Đã nhận tiền", cls: "bg-success-soft" },
  cancelled: { label: "Đã hủy", cls: "bg-destructive/10 text-destructive" },
};

export default function PricingPage() {
  return (
    <div className="space-y-8">
      <section className="bg-glow shadow-soft relative overflow-hidden rounded-3xl p-6 sm:p-8">
        <Sparkle size={22} className="absolute right-8 top-7" />
        <Sparkle size={12} color="#6F8FE8" className="absolute right-16 top-16" />
        <p className="t-cap c2">Gói Fillback</p>
        <h1 className="t-lt mt-1 max-w-[560px]">Đủ người điền đúng hạn, không phải năn nỉ trong nhóm lớp.</h1>
        <p className="t-sub mt-2 max-w-[560px] text-foreground/80">
          Dùng Fillback miễn phí bằng cách điền form của người khác. Cần nhanh hơn thì mua thêm điểm hoặc để Fillback tuyển giúp.
        </p>
      </section>
      <Suspense fallback={<div className="h-96 animate-pulse rounded-3xl bg-muted" aria-busy="true" />}>
        <Body />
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

async function Body() {
  const supabase = await createClient();
  const { data: auth } = await supabase.auth.getUser();
  const loggedIn = !!auth.user;
  const [mine, reqs] = loggedIn
    ? await Promise.all([
        rpc<MySurvey[]>(supabase, "fn_my_surveys").catch(() => [] as MySurvey[]),
        rpc<Req[]>(supabase, "fn_my_purchase_requests").catch(() => [] as Req[]),
      ])
    : [[] as MySurvey[], [] as Req[]];
  const surveys = mine.filter((s) => ["open", "paused", "pending_review", "draft"].includes(s.status)).map((s) => ({ id: s.id, title: s.title }));

  return (
    <>
      <div className="grid gap-4 lg:grid-cols-3">
        <article className="card-soft flex flex-col gap-5 p-6">
          <div>
            <p className="t-hl">Cộng đồng</p>
            <p className="mt-2 text-[34px] font-extrabold leading-none tracking-[-0.03em]">Miễn phí</p>
            <p className="t-foot c2 mt-1">Điền form để kiếm điểm, dùng điểm để đăng form</p>
          </div>
          <ul className="flex-1 space-y-2.5">
            <Feature>10 điểm khởi đầu khi hoàn tất hồ sơ</Feature>
            <Feature>Mỗi form bạn điền được 1–2 điểm</Feature>
            <Feature>Chỉ thấy form đúng đối tượng của bạn</Feature>
            <Feature>Robot tự đối soát, không cần dò mã bằng tay</Feature>
          </ul>
          <a href="/surveys" className="press inline-flex h-12 items-center justify-center rounded-full border border-border bg-card text-[15px] font-semibold">
            Điền form kiếm điểm
          </a>
        </article>

        <article className="shadow-soft relative flex flex-col gap-5 rounded-3xl bg-butter-soft p-6 ring-2 ring-foreground">
          <span className="t-cap absolute -top-3 left-6 rounded-full bg-foreground px-3 py-1 text-white">Phổ biến nhất</span>
          <div>
            <p className="t-hl">Gói Tăng tốc</p>
            <p className="mt-2 flex items-baseline gap-1.5">
              <span className="text-[34px] font-extrabold leading-none tracking-[-0.03em]">{vnd(45000)}</span>
            </p>
            <p className="t-foot c2 mt-1">100 điểm · 450đ mỗi điểm · dùng trong 12 tháng</p>
          </div>
          <ul className="flex-1 space-y-2.5">
            <Feature>Đủ cho khoảng 100 lượt điền form dưới 5 phút</Feature>
            <Feature>Đăng form ngay, không phải điền đủ điểm trước</Feature>
            <Feature>Điểm thừa khi form đóng được trả lại ví</Feature>
            <Feature>Cộng vào ví trong 12 giờ sau khi nhận tiền</Feature>
          </ul>
          <BuyPanel kind="boost100" loggedIn={loggedIn} label="Mua Gói Tăng tốc" primary />
        </article>

        <article className="card-soft flex flex-col gap-5 p-6">
          <div>
            <p className="t-hl">Tuyển bổ sung</p>
            <p className="mt-2 flex items-baseline gap-1.5">
              <span className="text-[34px] font-extrabold leading-none tracking-[-0.03em]">{vnd(2000)}</span>
              <span className="t-sub c2">/ lượt</span>
            </p>
            <p className="t-foot c2 mt-1">Form tới 5 phút · form dài hơn báo giá riêng</p>
          </div>
          <ul className="flex-1 space-y-2.5">
            <Feature>Fillback tìm thêm người đúng tiêu chí của bạn</Feature>
            <Feature>Chỉ tính tiền lượt được duyệt</Feature>
            <Feature>Không đủ lượt thì hoàn tiền phần thiếu</Feature>
            <Feature>Hợp với khóa luận cần 100–300 phiếu gấp</Feature>
          </ul>
          <BuyPanel kind="recruit" loggedIn={loggedIn} label="Đặt tuyển bổ sung" surveys={surveys} />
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
                      {r.kind === "boost100" ? "Gói Tăng tốc 100 điểm" : `Tuyển bổ sung ${r.turns} lượt`}
                    </span>
                    <span className="t-foot c2">
                      {vnd(r.amount_vnd)} · nội dung <span className="font-mono">{r.transfer_code}</span>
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
            ["Điểm mua có hết hạn không?", "Điểm của Gói Tăng tốc dùng trong 12 tháng. Fillback luôn dùng điểm sắp hết hạn trước."],
            ["Bao lâu thì điểm vào ví?", "Trong vòng 12 giờ sau khi nhóm nhận được tiền. Bạn xem trạng thái ở mục Đơn của bạn."],
            ["Nếu tuyển không đủ người thì sao?", "Bạn chỉ trả cho lượt được duyệt. Phần chưa tuyển được, Fillback hoàn tiền trong 7 ngày."],
            ["Có hóa đơn không?", "Trong đợt thử nghiệm, nhóm gửi biên nhận qua email khi bạn cần."],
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
