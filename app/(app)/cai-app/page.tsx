// Batch NT1: hướng dẫn ghim Fillback ra màn hình chính và bật thông báo.
// Trang công khai (lib/onboarding.ts PUBLIC_BASES): người mở link trong Zalo, Messenger chưa đăng nhập được vẫn thấy
// cách mở bằng Chrome/Safari. Nội dung theo thiết bị nằm ở components/pwa/install-guide.tsx (client).
import { InstallGuide } from "@/components/pwa/install-guide";
import { PushToggle } from "@/components/pwa/push-toggle";

export const metadata = { title: "Cài app và bật thông báo" };

export default function InstallAppPage() {
  return (
    <div className="mx-auto max-w-[680px] space-y-6">
      <div className="space-y-1">
        <h1 className="t-lt">Cài app và bật thông báo</h1>
        <p className="t-sub c2">
          Ghim Fillback ra màn hình chính để mở nhanh như một ứng dụng và nhận thông báo khi có người điền form của bạn.
        </p>
      </div>
      <InstallGuide pushStep={<PushToggle />} />
    </div>
  );
}
