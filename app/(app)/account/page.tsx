// Trang Tài khoản: gom Ví xu, đơn Gói Tăng tốc (chỉ khi đã có đơn), Bảng giá Gói Tăng tốc, Hồ sơ, Cài đặt, Góp ý, Đăng xuất.
// Batch UX2: dòng "Bảng giá Gói Tăng tốc" là ngoại lệ nhóm chốt 06/12 (CLAUDE.md, hướng B): thông tin người dùng tự mở,
// không phải lời chào bán. Các data-tour là neo của hướng dẫn trang Tài khoản (lib/tour.ts, tour "tai-khoan").
import Link from "next/link";
import { Suspense } from "react";
import { FeedbackDialog } from "@/components/account/feedback-dialog";
import { SignOutRow } from "@/components/account/sign-out-row";
import { Icon, type IconName } from "@/components/brand/icons";
import { Button } from "@/components/ui/button";
import { PACK_PRICE, PAID_ENABLED, packTurns, rpc, vnd } from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Tài khoản" };

type Profile = {
  email: string;
  school: string | null;
  school_other: string | null;
  year_of_study: number | null;
  major_group: string | null;
  is_admin: boolean;
  created_at: string;
};

export default function AccountPage() {
  return (
    <div className="space-y-6">
      <h1 className="t-lt">Tài khoản</h1>
      <Suspense fallback={<div className="h-64 animate-pulse rounded-3xl bg-muted" aria-busy="true" />}>
        <Body />
      </Suspense>
    </div>
  );
}

const rowCls = "press flex w-full items-center gap-3.5 px-4 py-3.5 text-left hover:bg-muted/50";

function Row({
  href,
  icon,
  tint,
  title,
  note,
  badge,
  tour,
}: {
  href: string;
  icon: IconName;
  tint: string;
  title: string;
  note: React.ReactNode;
  badge?: string;
  tour?: string;
}) {
  return (
    <Link href={href} className={rowCls} data-tour={tour}>
      <RowInner icon={icon} tint={tint} title={title} note={note} badge={badge} />
    </Link>
  );
}

function RowInner({ icon, tint, title, note, badge }: { icon: IconName; tint: string; title: string; note: React.ReactNode; badge?: string }) {
  return (
    <>
      <span className={`flex h-11 w-11 flex-none items-center justify-center rounded-full ${tint}`}>
        <Icon name={icon} size={20} />
      </span>
      <span className="min-w-0 flex-1">
        <span className="flex items-center gap-2 text-[15px] font-semibold">
          {title}
          {badge && <span className="t-cap rounded-full bg-butter px-2 py-0.5">{badge}</span>}
        </span>
        <span className="t-foot c2 block">{note}</span>
      </span>
      <Icon name="chevron" size={18} className="flex-none text-muted-foreground" />
    </>
  );
}

async function Body() {
  const supabase = await createClient();
  const { data: auth } = await supabase.auth.getUser();
  if (!auth.user) {
    return (
      <div className="card-soft space-y-3 p-6">
        <p className="t-hl">Bạn chưa đăng nhập</p>
        <Button asChild>
          <Link href="/login?next=/account">Đăng nhập</Link>
        </Button>
      </div>
    );
  }
  const db = supabase as unknown as {
    from: (t: string) => { select: (c: string) => { eq: (k: string, v: string) => { maybeSingle: () => PromiseLike<{ data: Profile | null }> } } };
  };
  const [{ data: p }, wallet, orders] = await Promise.all([
    db.from("profiles").select("email,school,school_other,year_of_study,major_group,is_admin,created_at").eq("id", auth.user.id).maybeSingle(),
    rpc<{ available: number; locked: number } | null>(supabase, "fn_my_wallet").catch(() => null),
    // Batch B1b: chỉ cần biết đã có đơn Gói Tăng tốc hay chưa
    rpc<unknown[]>(supabase, "fn_my_boost_orders").catch(() => [] as unknown[]),
  ]);
  // Batch AD1: người quản trị thấy số form chờ duyệt (không tính form của chính mình). Lỗi thì bỏ qua.
  const pendingForms = p?.is_admin ? await rpc<number>(supabase, "fn_admin_pending_count").catch(() => null) : null;
  const email = p?.email ?? auth.user.email ?? "";
  const school = p?.school === "OTHER" ? p?.school_other : p?.school;
  const meta = [school, p?.year_of_study ? (p.year_of_study >= 5 ? "Năm 5+" : `Năm ${p.year_of_study}`) : null, p?.major_group]
    .filter(Boolean)
    .join(" · ");

  return (
    <div className="grid grid-cols-1 gap-4 lg:grid-cols-[1fr,1.2fr]">
      <div className="space-y-4">
        <section className="card-soft flex items-center gap-4 p-5">
          <span className="flex h-16 w-16 flex-none items-center justify-center rounded-full bg-[linear-gradient(135deg,#FFE08A,#FFC4A3)] text-2xl font-extrabold uppercase">
            {email.charAt(0)}
          </span>
          <div className="min-w-0">
            <p className="truncate text-[17px] font-bold">{email}</p>
            <p className="t-foot c2">{meta || "Chưa có thông tin trường"}</p>
            {p?.created_at && (
              <p className="t-cap c2 mt-0.5">
                Thành viên từ {new Intl.DateTimeFormat("vi-VN", { timeZone: "Asia/Ho_Chi_Minh", day: "2-digit", month: "2-digit", year: "numeric" }).format(new Date(p.created_at))}
              </p>
            )}
          </div>
        </section>

        <section className="shadow-soft space-y-4 rounded-3xl bg-butter-soft p-5" data-tour="tk-xu">
          <div className="flex items-end justify-between gap-3">
            <div>
              <p className="t-cap c2">Xu dùng được</p>
              <p className="text-[40px] font-extrabold leading-none tracking-[-0.03em]">{wallet?.available ?? 0}</p>
            </div>
            {wallet && wallet.locked > 0 && <p className="t-cap c2 max-w-[160px] text-right">{wallet.locked} xu đang khóa</p>}
          </div>
          <div className="flex gap-2">
            <Button asChild variant="outline" size="sm" className="flex-1">
              <Link href="/wallet">Xem ví</Link>
            </Button>
            {/* Không có lời chào bán ngoài 3 thời điểm (Batch A6, B1b) */}
            <Button asChild size="sm" className="flex-1">
              <Link href="/surveys">Kiếm thêm xu</Link>
            </Button>
          </div>
        </section>
      </div>

      <div className="space-y-4">
        <section className="card-soft divide-y divide-border overflow-hidden p-0">
          {orders.length > 0 && (
            <Row
              href="/pricing#orders"
              icon="spark"
              tint="bg-butter"
              title="Đơn Gói Tăng tốc của bạn"
              note="Trạng thái đơn, tiến độ giao lượt, hoàn tiền"
              tour="tk-don"
            />
          )}
          {/* Giá và số lượt đọc từ lib/cqcl (khớp fn__pack_price, fn__pack_turns), không ghi cứng */}
          <Row
            href="/pricing"
            icon="star"
            tint="bg-butter-soft"
            title="Bảng giá Gói Tăng tốc"
            note={
              PAID_ENABLED
                ? `${vnd(PACK_PRICE)}/gói · Ngắn ${packTurns(1)}, Vừa ${packTurns(2)}, Dài ${packTurns(3)} lượt · chính sách hoàn tiền`
                : "Gói Tăng tốc sắp mở. Đổi lượt bằng xu vẫn miễn phí."
            }
            tour="tk-bang-gia"
          />
          <Row
            href="/profile"
            icon="profile"
            tint="bg-peri-soft text-peri"
            title="Hồ sơ của bạn"
            note="Trường, năm học, ngành: dùng để ghép đúng form"
            tour="tk-ho-so"
          />
          <Row href="/wallet" icon="wallet" tint="bg-peach-soft" title="Ví xu" note="Lịch sử xu cộng, xu giữ cho form" />
          {/* Batch MB3: điện thoại không có thanh bên nên có dòng riêng ở đây. Máy tính đã có lối tắt ở thanh bên nên ẩn. */}
          <div className="lg:hidden">
            <Row
              href="/co-qua-co-lai"
              icon="gift"
              tint="bg-butter-soft"
              title="Có qua có lại"
              note="Form của người từng điền cho bạn, điền lại giúp họ"
            />
          </div>
          <Row href="/settings" icon="gear" tint="bg-muted" title="Cài đặt" note="Thông báo, quyền riêng tư, hỗ trợ, xem lại hướng dẫn" tour="tk-cai-dat" />
          {p?.is_admin && (
            <Row
              href="/admin"
              icon="chart"
              tint="bg-success-soft text-success"
              title="Quản trị"
              note={
                <>
                  {pendingForms !== null && (
                    <>
                      {pendingForms > 0 ? <b className="text-foreground">{pendingForms} form chờ duyệt</b> : "0 form chờ duyệt"}
                      {" · "}
                    </>
                  )}
                  Việc cần làm, đơn Gói Tăng tốc, số liệu, góp ý
                </>
              }
            />
          )}
        </section>

        <section className="card-soft divide-y divide-border overflow-hidden p-0" data-tour="tk-ho-tro">
          <FeedbackDialog className={rowCls} trigger={<RowInner icon="chat" tint="bg-peri-soft text-peri" title="Góp ý cho Fillback" note="1 phút, giúp nhóm sửa đúng chỗ" />} />
          <Row href="/legal/terms" icon="shield" tint="bg-muted" title="Điều khoản và dữ liệu" note="Điều khoản sử dụng, thông báo xử lý dữ liệu" />
          <SignOutRow className={rowCls} />
        </section>
      </div>
    </div>
  );
}
