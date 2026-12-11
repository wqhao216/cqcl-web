// Gói Tăng tốc. Fillback không bán xu: xu chỉ kiếm được bằng cách điền form.
// Thứ được bán là LƯỢT trả lời đã xác minh cho một form: Gói Tăng tốc 45.000đ = 30 lượt Ngắn · 15 Vừa · 10 Dài, mỗi lần 1 đến 5 gói,
// người điền nhận gấp đôi xu (thưởng bằng xu cơ bản). Batch B1b: đơn theo boost_orders (fn_create_boost_order, fn_my_boost_orders).
// Trang này là nơi thanh toán, chỉ đến từ 3 thẻ chào bán (Product Document 4.4): không còn lối vào ở thanh bên, Tài khoản, Cài đặt, Ví.
// Câu hỏi thường gặp chỉ giữ cam kết có trong Product Document 1.0 (Bảng 1, mục 3.4, 3.5, Bảng 10 bước E1 đến E6, Bảng 13).
import { Suspense } from "react";
import { BuySheet, type BuyForm } from "@/components/boost/buy-sheet";
import { OfferSeen } from "@/components/boost/offer-seen";
import { OrderList } from "@/components/boost/order-list";
import { Sparkle } from "@/components/brand/decor";
import { Icon } from "@/components/brand/icons";
import { BUYABLE_STATUS, LENGTH_TIERS, PACK_PRICE, PAID_ENABLED, packTurns, rpc, vnd, type MySurvey } from "@/lib/cqcl";
import { BOOST_LABEL, COURSE_PROJECT_NOTE, REFUND_POLICY_HREF, effectiveStatus, payeeNote, type BoostOrder } from "@/lib/boost";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Gói Tăng tốc" };

const SUPPORT_EMAIL = process.env.NEXT_PUBLIC_SUPPORT_EMAIL || "fillback.team@gmail.com";

type Search = Promise<{ survey?: string; packs?: string; order?: string }>;

export default function PricingPage({ searchParams }: { searchParams: Search }) {
  // Chưa mở thu tiền (Batch A6): không giá, không nút mua, không lời chào bán. Lời chào chỉ ở 3 thời điểm
  // trong trang form của người đăng (thẻ "Gói Tăng tốc sắp mở").
  if (!PAID_ENABLED)
    return (
      <div className="space-y-6">
        <FreePilot />
        <PaymentNote />
        {/* Đơn đã có (nếu sau Paid GO lại tắt cờ) vẫn phải theo dõi được tới khi quyết toán và hoàn tiền */}
        <Suspense fallback={null}>
          <MyOrders />
        </Suspense>
      </div>
    );
  return (
    <div className="space-y-8">
      <section className="bg-glow shadow-soft relative overflow-hidden rounded-3xl p-6 sm:p-8">
        <Sparkle size={22} className="absolute right-8 top-7" />
        <Sparkle size={12} color="#6F8FE8" className="absolute right-16 top-16" />
        <p className="t-cap c2">Bảng giá</p>
        <h1 className="t-lt mt-1 max-w-[600px]">Chọn gói phù hợp với tiến độ khảo sát</h1>
        <p className="t-sub mt-2 max-w-[560px] text-foreground/80">
          Đổi lượt điền trong cộng đồng hoàn toàn miễn phí. Cần đủ mẫu gấp thì mua thêm lượt: trả trước, lượt không giao được hoàn tiền theo
          đơn giá.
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

/**
 * Batch PG: ghi chú ngay dưới bảng giá. Câu dự án môn học luôn hiện (điều kiện giảng viên, Bảng 16).
 * Câu người nhận tiền chỉ hiện khi đã mở thu tiền và đủ 4 biến BANK (tên đọc từ biến, không ghi cứng).
 */
function PaymentNote() {
  const payee = PAID_ENABLED ? payeeNote() : null;
  return (
    <aside className="card-soft mx-auto max-w-[880px] space-y-1.5 px-6 py-4" data-tour="goi-thanh-toan">
      <p className="t-sub">{COURSE_PROJECT_NOTE}</p>
      {payee && <p className="t-sub">{payee}</p>}
      <p className="t-foot c2">
        Xem{" "}
        <a href={REFUND_POLICY_HREF} className="font-semibold text-foreground underline underline-offset-2">
          Chính sách thanh toán và hoàn tiền
        </a>
        .
      </p>
    </aside>
  );
}

async function loadOrders(): Promise<{ loggedIn: boolean; orders: BoostOrder[] }> {
  const supabase = await createClient();
  const { data: auth } = await supabase.auth.getUser();
  if (!auth.user) return { loggedIn: false, orders: [] };
  const orders = await rpc<BoostOrder[]>(supabase, "fn_my_boost_orders").catch(() => [] as BoostOrder[]);
  return { loggedIn: true, orders };
}

async function MyOrders() {
  const { orders } = await loadOrders();
  return <OrderList orders={orders} />;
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
  tour,
  children,
}: {
  name: string;
  price: string;
  unit?: string;
  note: string;
  badge?: string;
  highlight?: boolean;
  tour?: string;
  children: React.ReactNode;
}) {
  return (
    <article
      data-tour={tour}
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
  const [mine, orders] = loggedIn
    ? await Promise.all([
        rpc<MySurvey[]>(supabase, "fn_my_surveys").catch(() => [] as MySurvey[]),
        rpc<BoostOrder[]>(supabase, "fn_my_boost_orders").catch(() => [] as BoostOrder[]),
      ])
    : [[] as MySurvey[], [] as BoostOrder[]];
  const now = Date.now();
  const forms: BuyForm[] = mine
    .filter((s) => BUYABLE_STATUS.includes(s.status) && !!s.deadline && new Date(s.deadline).getTime() > now)
    .map((s) => ({ id: s.id, title: s.title, status: s.status, points: s.points ?? 1, deadline: s.deadline }));
  // Link "Mở lại mã QR": mở đúng đơn đang chờ chuyển khoản của chính người mua. QR1: QR đã quá hạn thì không mở lại.
  const reopen = sp.order ? (orders.find((o) => o.id === sp.order && effectiveStatus(o, now) === "awaiting_payment") ?? null) : null;
  // Batch TT1: người có form mua được thấy hộp mua ở đây, tức đã thấy lời chào: ghi offer_view (moment "pricing").
  // Không có form mua được thì không ghi (họ chưa mua được). Gắn form chỉ khi link mở sẵn một form của chính người đó.
  const seenFormId = sp.survey && forms.some((f) => f.id === sp.survey) ? sp.survey : null;

  return (
    <>
      <div className="mx-auto grid grid-cols-1 max-w-[880px] items-stretch gap-4 md:grid-cols-2">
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

        <PlanCard name="Gói Tăng tốc" price={vnd(PACK_PRICE)} unit="/ gói" note="Khi cần đủ mẫu trước hạn chót" badge="Khi cần gấp" highlight tour="goi-gia">
          <div className="rounded-2xl bg-white/80 px-4 py-1">
            {LENGTH_TIERS.map((t) => (
              <div key={t.name} className="flex items-baseline justify-between gap-3 border-b border-border/70 py-2.5 last:border-0">
                <span className="t-sub">
                  Form {t.name.toLowerCase()} <span className="c2">· {t.range}</span>
                </span>
                <span className="text-[15px] font-bold">
                  {packTurns(t.points)} lượt <span className="t-cap c2 font-normal">· {vnd(PACK_PRICE / packTurns(t.points))}/lượt</span>
                </span>
              </div>
            ))}
          </div>
          <ul className="flex-1 space-y-3">
            <Feature>Lượt trả lời đã xác minh, chỉ tính lượt được chấp nhận</Feature>
            <Feature>Form xếp xen kẽ với form khác, có nhãn “{BOOST_LABEL}”</Feature>
            <Feature>Lượt không giao được hoàn tiền theo đơn giá</Feature>
          </ul>
          {/* Batch UX3: neo tour "goi-tang-toc" (lib/tour.ts); BuySheet là client component nên bọc div */}
          <div data-tour="goi-mua" className="flex flex-col">
            {forms.length > 0 && <OfferSeen surveyId={seenFormId} moment="pricing" />}
            <BuySheet
              loggedIn={loggedIn}
              forms={forms}
              defaultFormId={sp.survey}
              defaultPacks={Number(sp.packs) || 1}
              defaultOpen={!!sp.survey && loggedIn}
              initialOrder={reopen}
            />
          </div>
        </PlanCard>
      </div>
      <PaymentNote />
      <p className="t-foot c2 text-center">
        Cần số lượng lớn cho cả lớp hoặc nhóm nghiên cứu?{" "}
        <a
          href={`mailto:${SUPPORT_EMAIL}?subject=${encodeURIComponent("Fillback: cần số lượng lớn")}`}
          className="font-semibold text-foreground underline underline-offset-2"
        >
          Liên hệ nhóm Fillback
        </a>
      </p>

      <OrderList orders={orders} />

      <section className="space-y-3" data-tour="goi-hoi-dap">
        <h2 className="t-t2">Câu hỏi thường gặp</h2>
        <div className="grid grid-cols-1 gap-3 md:grid-cols-2">
          {FAQ.map(([q, a]) => (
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

// Mỗi câu ghi nguồn trong Product Document 1.0. Không thêm cam kết thời gian nào ngoài các con số trong đó.
const FAQ: [string, string][] = [
  // Bảng 1 "Thứ được bán"
  [
    "Vì sao Fillback không bán xu?",
    "Xu là công sức điền form của cộng đồng, nên chỉ kiếm được bằng cách điền. Thứ bạn mua là lượt trả lời đã xác minh cho form của bạn, vì vậy người trả tiền và người không trả tiền vẫn công bằng khi đổi lượt với nhau.",
  ],
  // Mục 3.1 mức xu theo thời lượng
  [
    "Form Ngắn, Vừa, Dài là sao?",
    "Dựa trên thời lượng nhóm Fillback chốt khi duyệt form: Ngắn 3–5 phút, Vừa 6–10 phút, Dài 11–15 phút. Form dài cần nhiều công hơn nên một gói được ít lượt hơn: 30, 15 và 10 lượt.",
  ],
  // Bảng 10 bước E2, E4; Bảng 13 vai Thanh toán "Xác nhận 2 giờ"
  [
    "Mua xong bao lâu thì form có thêm lượt?",
    "Sau khi bạn bấm “Tôi đã chuyển khoản”, nhóm Fillback đối chiếu sao kê trong 2 giờ (khung 08:00–22:00). Đúng số tiền và đúng nội dung thì lượt được mở ngay cho form. Form có câu sàng lọc thì nhóm kiểm tra số người phù hợp trước khi cấp mã QR, cũng trong 2 giờ của khung này.",
  ],
  // Mục 3.4: tối đa 7 ngày kể từ khi kích hoạt, không quá hạn chót
  [
    "Gói giao lượt trong bao lâu?",
    "Mỗi đơn nhận lượt tối đa 7 ngày kể từ khi Fillback xác nhận chuyển khoản, và không quá hạn chót của form. Hết thời gian này, form đủ số lượt đã mua hoặc form đóng thì đơn ngừng nhận lượt Tăng tốc mới; lượt đang điền dở hoặc đang chờ đối soát vẫn được xử lý bình thường.",
  ],
  // Mục 3.5 Quyết toán và hoàn tiền; Bảng 10 bước E6; Bảng 13 "hoàn trong 7 ngày"
  [
    "Nếu không giao đủ lượt thì sao?",
    "Khi đơn ngừng nhận lượt, Fillback chờ mọi lượt Tăng tốc của đơn có kết quả cuối (kể cả 48 giờ khiếu nại) rồi quyết toán. Tiền hoàn = (số lượt đã mua − số lượt Tăng tốc được chấp nhận) × giá mỗi lượt của mức form. Nhóm Fillback chuyển khoản hoàn vào tài khoản bạn đã chuyển trong 7 ngày kể từ ngày quyết toán và lưu chứng từ. Lượt đã giao hợp lệ không hoàn; tiền hoàn không đổi thành xu.",
  ],
  // Bảng 6 dòng "Chuyển khoản sai số tiền hoặc sai nội dung"; quyết định B1a: sai lệch là trạng thái kết thúc
  [
    "Chuyển khoản sai số tiền hoặc sai nội dung thì sao?",
    "Fillback không mở lượt cho đơn đó và hoàn đủ khoản đã nhận vào tài khoản bạn đã chuyển. Nhóm Thanh toán liên hệ bạn trong 2 giờ (khung 08:00–22:00); khoản hoàn được chuyển trong 7 ngày.",
  ],
  // Bảng 1 "Quyền lợi của gói"; mục 3.4 nhãn và thứ tự danh sách
  [
    "Vì sao form có gói được điền nhanh hơn?",
    `Người điền nhận gấp đôi xu cho mỗi lượt Tăng tốc, và form còn suất được xếp xen kẽ với form khác trong danh sách Khám phá, có nhãn “${BOOST_LABEL}”. Fillback không cam kết mẫu đại diện thống kê.`,
  ],
  // Bảng 1 "Giới hạn bán", "Số form mở"; CLAUDE.md: mỗi lần mua 1 đến 5 gói
  [
    "Mua được bao nhiêu gói?",
    "Mỗi lần mua 1 đến 5 gói cho một form đang mở hoặc tạm dừng, còn hạn chót. Fillback chỉ bán khi số người phù hợp ít nhất gấp 2 lần số lượt mua, và toàn hệ thống tối đa 5 gói đang xử lý cùng lúc.",
  ],
  [
    "Có gói thì đăng được nhiều form cùng lúc không?",
    "Không. Mỗi tài khoản chỉ có 1 form chờ duyệt, đang mở hoặc tạm dừng, dù có gói hay không. Gói Tăng tốc chỉ thêm lượt cho form đó.",
  ],
];
