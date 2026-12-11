// Cài đặt: thông báo, tài khoản, hỗ trợ, pháp lý.
import Link from "next/link";
import { Suspense } from "react";
import { FeedbackDialog } from "@/components/account/feedback-dialog";
import { InviteToggle } from "@/components/account/invite-toggle";
import { SignOutRow } from "@/components/account/sign-out-row";
import { Icon } from "@/components/brand/icons";
import { InstallAppLink } from "@/components/pwa/install-hint";
import { PushToggle } from "@/components/pwa/push-toggle";
import { PAID_ENABLED } from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Cài đặt" };

const SUPPORT_EMAIL = process.env.NEXT_PUBLIC_SUPPORT_EMAIL || "fillback.team@gmail.com";
const rowCls = "flex w-full items-center gap-3 px-5 py-4 text-left";

export default function SettingsPage() {
  return (
    <div className="mx-auto max-w-[680px] space-y-6">
      <div className="space-y-1">
        <Link href="/account" className="t-foot font-semibold text-muted-foreground hover:text-foreground">
          ‹ Tài khoản
        </Link>
        <h1 className="t-lt">Cài đặt</h1>
      </div>
      <Suspense fallback={<div className="h-80 animate-pulse rounded-3xl bg-muted" aria-busy="true" />}>
        <Body />
      </Suspense>
    </div>
  );
}

function Group({ title, children }: { title: string; children: React.ReactNode }) {
  return (
    <section className="space-y-2">
      <h2 className="t-cap c2 px-1 uppercase tracking-wider">{title}</h2>
      <div className="card-soft divide-y divide-border overflow-hidden p-0">{children}</div>
    </section>
  );
}

function LinkRow({ href, label, note, external }: { href: string; label: string; note?: string; external?: boolean }) {
  return (
    <Link href={href} target={external ? "_blank" : undefined} className={`${rowCls} press hover:bg-muted/50`}>
      <span className="min-w-0 flex-1">
        <span className="block text-[15px] font-semibold">{label}</span>
        {note && <span className="t-foot c2 block">{note}</span>}
      </span>
      <Icon name="chevron" size={18} className="text-muted-foreground" />
    </Link>
  );
}

async function Body() {
  const supabase = await createClient();
  const { data: auth } = await supabase.auth.getUser();
  if (!auth.user) return <p className="t-sub c2">Bạn cần đăng nhập.</p>;
  const db = supabase as unknown as {
    from: (t: string) => { select: (c: string) => { eq: (k: string, v: string) => { maybeSingle: () => PromiseLike<{ data: { accepts_invites: boolean } | null }> } } };
  };
  const { data } = await db.from("profiles").select("accepts_invites").eq("id", auth.user.id).maybeSingle();

  return (
    <div className="space-y-6">
      <Group title="Thông báo">
        {/* Batch NT1: cài app và bật thông báo đẩy trên thiết bị này */}
        <InstallAppLink />
        <PushToggle variant="row" />
        <div className={rowCls}>
          <span className="min-w-0 flex-1">
            <span className="block text-[15px] font-semibold">Nhận lời mời khảo sát qua email</span>
            <span className="t-foot c2 block">Khi có form mới hợp với bạn. Tối đa 1 email mỗi ngày.</span>
          </span>
          <InviteToggle userId={auth.user.id} initial={data?.accepts_invites ?? false} />
        </div>
      </Group>

      <Group title="Tài khoản">
        <div className={rowCls}>
          <span className="min-w-0 flex-1">
            <span className="block text-[15px] font-semibold">Email đăng nhập</span>
            <span className="t-foot c2 block truncate">{auth.user.email}</span>
          </span>
        </div>
        <LinkRow href="/profile" label="Sửa hồ sơ" note="Trường, năm học, ngành và thông tin thêm" />
        <LinkRow href="/wallet" label="Ví xu" />
        <LinkRow href={`mailto:${SUPPORT_EMAIL}?subject=Y%C3%AAu%20c%E1%BA%A7u%20x%C3%B3a%20t%C3%A0i%20kho%E1%BA%A3n%20Fillback`} label="Xóa tài khoản" note="Gửi yêu cầu, nhóm xử lý trong 7 ngày" external />
      </Group>

      {/* Batch UX1: ?tour=<tên> chạy lại tour dù đã xem (components/tour/tour-launcher.tsx) */}
      <Group title="Hướng dẫn sử dụng">
        <LinkRow href="/surveys?tour=chung" label="Xem lại hướng dẫn chung" note="Các nút chính: xu, điền form, đăng form, thông báo" />
        <LinkRow href="/poster/surveys/new?tour=dang-form" label="Xem lại hướng dẫn đăng form" note="Từng phần của trang Đăng form" />
        <LinkRow href="/account?tour=tai-khoan" label="Xem lại hướng dẫn trang Tài khoản" note="Xu, bảng giá Gói Tăng tốc, hồ sơ, góp ý" />
        <LinkRow href="/co-qua-co-lai?tour=co-qua-co-lai" label="Xem lại hướng dẫn Có qua có lại" note="Form của người từng điền cho bạn, điền lại, riêng tư" />
        {/* Batch UX3: tour trang Gói Tăng tốc chỉ chạy khi đã mở thu tiền */}
        {PAID_ENABLED && (
          <LinkRow href="/pricing?tour=goi-tang-toc" label="Xem lại hướng dẫn Gói Tăng tốc" note="Giá, cách mua, thanh toán, giao lượt và hoàn tiền" />
        )}
        {/* Batch UX4: không phải link vì hướng dẫn Mã Fillback cần một lượt hoặc form cụ thể */}
        <div className={rowCls}>
          <span className="min-w-0 flex-1">
            <span className="block text-[15px] font-semibold">Hướng dẫn Mã Fillback</span>
            <span className="t-foot c2 block">Bấm Xem hướng dẫn cạnh mã lượt khi điền form, hoặc ở khối Đối soát bằng mã trong Quản lý lượt.</span>
          </span>
        </div>
        {/* Batch FM1: hai hướng dẫn chạy theo sự kiện, cần một form cụ thể nên không phải link */}
        <div className={rowCls}>
          <span className="min-w-0 flex-1">
            <span className="block text-[15px] font-semibold">Hướng dẫn cách điền</span>
            <span className="t-foot c2 block">
              Tự hiện lần đầu bạn bấm Kiểm tra link ở trang Đăng form, và lần đầu bạn điền một form ngay trong Fillback.
            </span>
          </span>
        </div>
      </Group>

      <Group title="Hỗ trợ">
        <FeedbackDialog
          className={`${rowCls} press hover:bg-muted/50`}
          trigger={
            <>
              <span className="min-w-0 flex-1">
                <span className="block text-[15px] font-semibold">Góp ý cho Fillback</span>
                <span className="t-foot c2 block">Nhóm đọc từng góp ý</span>
              </span>
              <Icon name="chevron" size={18} className="text-muted-foreground" />
            </>
          }
        />
        <LinkRow href={`mailto:${SUPPORT_EMAIL}`} label="Liên hệ nhóm Fillback" note={SUPPORT_EMAIL} external />
      </Group>

      <Group title="Pháp lý">
        <LinkRow href="/legal/terms" label="Điều khoản sử dụng" />
        <LinkRow href="/legal/data-notice" label="Thông báo xử lý dữ liệu" />
        {/* Batch B2: giai đoạn Free (cờ tắt) không hiện, để người dùng không gặp trang còn chỗ trống; vẫn vào được bằng URL */}
        {PAID_ENABLED && <LinkRow href="/legal/refund" label="Chính sách thanh toán và hoàn tiền" />}
      </Group>

      <div className="card-soft overflow-hidden p-0">
        <SignOutRow className={`${rowCls} press hover:bg-muted/50`} />
      </div>
      <p className="t-cap c2 text-center">Fillback · bản thử nghiệm 12/2026 · Có đi, có form.</p>
    </div>
  );
}
