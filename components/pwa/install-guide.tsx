"use client";

// Batch NT1: hướng dẫn ghim Fillback ra màn hình chính và bật thông báo.
// Batch NT1b: hai nút chọn máy (Android, iPhone), mỗi máy có hướng dẫn từng bước kèm hình minh họa
// (components/pwa/install-walkthrough.tsx). Trang tự chọn sẵn đúng loại máy đang dùng (lib/pwa.ts), đổi được.
// - Đang mở dạng app rồi: báo đã ghim, chuyển sang bước bật thông báo (pushStep).
// - Android có sự kiện beforeinstallprompt: thêm thẻ "Cài nhanh bằng 1 chạm" trên hướng dẫn.
// - iPhone trình duyệt khác Safari: nhắc mở bằng Safari, nút Sao chép link. iOS dưới 16.4: ghim được, không có thông báo.
// - Trình duyệt trong Zalo, Messenger, Facebook, Instagram, TikTok: khối "Mở bằng Chrome/Safari" (InAppBrowserBox) ở trên.
// - Máy tính: chọn máy để xem hướng dẫn; có nút cài trên máy tính nếu trình duyệt hỗ trợ.
import { useEffect, useState } from "react";
import { Icon } from "@/components/brand/icons";
import { DevicePicker, InstallWalkthrough, type DeviceKind } from "@/components/pwa/install-walkthrough";
import {
  INSTALL_CHANGED,
  canPromptInstall,
  chromeIntentUrl,
  copyText,
  detectPlatform,
  iosSupportsPush,
  iosVersion,
  isAndroid,
  isIOS,
  isInAppBrowser,
  isStandalone,
  promptInstall,
  type Platform,
} from "@/lib/pwa";
import { cn } from "@/lib/utils";

const btnPrimary =
  "press inline-flex h-12 items-center justify-center gap-2 rounded-full bg-primary px-6 text-[15px] font-semibold text-primary-foreground disabled:opacity-50";
const btnOutline =
  "press inline-flex h-11 items-center justify-center gap-2 rounded-full border border-border bg-card px-5 text-sm font-semibold";

function CopyLinkButton({ label = "Sao chép link" }: { label?: string }) {
  const [copied, setCopied] = useState(false);
  return (
    <button
      type="button"
      className={btnOutline}
      onClick={async () => {
        if (await copyText(window.location.href)) {
          setCopied(true);
          window.setTimeout(() => setCopied(false), 2500);
        }
      }}
    >
      <Icon name={copied ? "check" : "copy"} size={18} />
      {copied ? "Đã sao chép" : label}
    </button>
  );
}

/**
 * Khối "Mở bằng Chrome/Safari" cho trình duyệt nằm trong Zalo, Messenger, Facebook, Instagram, TikTok.
 * Tự ẩn khi không phải trình duyệt trong app. Dùng ở /cai-app, /login và trang chia sẻ form.
 */
export function InAppBrowserBox({ compact = false }: { compact?: boolean }) {
  const [state, setState] = useState<{ inApp: boolean; android: boolean; ios: boolean } | null>(null);
  useEffect(() => {
    // Đọc trình duyệt sau khi gắn vào trang (máy chủ không biết trình duyệt nào)
    setState({ inApp: isInAppBrowser(), android: isAndroid(), ios: isIOS() });
  }, []);
  if (!state?.inApp) return null;
  return (
    <div role="status" className={cn("space-y-3 rounded-3xl border-2 border-butter bg-butter-soft", compact ? "p-4" : "p-5")}>
      <p className="t-hl">Mở bằng {state.ios ? "Safari" : "Chrome"} để dùng Fillback đầy đủ</p>
      <p className="t-sub">
        Bạn đang mở Fillback bên trong Zalo, Messenger hay Facebook. Trình duyệt này không đăng nhập Google, không ghim ra màn hình chính
        và không nhận thông báo được.
      </p>
      {state.ios ? (
        <p className="t-sub">
          Bấm nút <b>⋯</b> (hoặc biểu tượng la bàn) ở góc màn hình, chọn <b>Mở bằng trình duyệt</b> hoặc <b>Mở trong Safari</b>. Không thấy
          nút đó thì sao chép link rồi dán vào Safari.
        </p>
      ) : (
        <p className="t-sub">
          Bấm <b>Mở bằng Chrome</b>. Không mở được thì bấm <b>⋮</b> ở góc màn hình, chọn <b>Mở bằng trình duyệt</b>, hoặc sao chép link rồi
          dán vào Chrome.
        </p>
      )}
      <div className="flex flex-wrap gap-2">
        {state.android && (
          <a href={typeof window === "undefined" ? "#" : chromeIntentUrl(window.location.href)} className={btnPrimary}>
            Mở bằng Chrome
          </a>
        )}
        <CopyLinkButton />
      </div>
    </div>
  );
}

type View = { platform: Platform; standalone: boolean; canInstall: boolean; ios: number | null };

/** Loại máy đang dùng (để chọn sẵn nút), null khi là máy tính hoặc không rõ */
function deviceOf(v: View): DeviceKind | null {
  if (isIOS()) return "iphone";
  if (isAndroid()) return "android";
  return v.platform === "ios_safari" || v.platform === "ios_other" ? "iphone" : v.platform === "android_chrome" ? "android" : null;
}

export function InstallGuide({ pushStep }: { pushStep?: React.ReactNode }) {
  const [view, setView] = useState<View | null>(null);
  const [installed, setInstalled] = useState(false);
  const [device, setDevice] = useState<DeviceKind | null>(null);

  useEffect(() => {
    const read = () =>
      setView({ platform: detectPlatform(), standalone: isStandalone(), canInstall: canPromptInstall(), ios: iosVersion() });
    read();
    window.addEventListener(INSTALL_CHANGED, read);
    return () => window.removeEventListener(INSTALL_CHANGED, read);
  }, []);

  // Chọn sẵn đúng loại máy một lần, sau đó để người dùng tự đổi
  const detected = view ? deviceOf(view) : null;
  useEffect(() => {
    if (detected) setDevice((d) => d ?? detected);
  }, [detected]);

  if (!view) return <div className="h-64 animate-pulse rounded-3xl bg-muted" aria-busy="true" />;

  async function install() {
    if ((await promptInstall()) === "accepted") setInstalled(true);
  }

  // Đang chạy dạng app: đã ghim xong
  if (view.standalone) {
    return (
      <div className="space-y-4">
        <section className="card-soft flex items-center gap-4 p-5">
          <span className="flex h-12 w-12 flex-none items-center justify-center rounded-full bg-success-soft">
            <Icon name="check" size={24} />
          </span>
          <span className="space-y-0.5">
            <span className="t-hl block">Fillback đã ở màn hình chính</span>
            <span className="t-sub c2 block">Bạn đang mở Fillback từ biểu tượng. Bước tiếp theo: bật thông báo.</span>
          </span>
        </section>
        {pushStep}
      </div>
    );
  }

  if (installed) {
    return (
      <section className="card-soft space-y-2 p-5">
        <p className="t-hl">Đã cài Fillback</p>
        <p className="t-sub c2">Mở Fillback từ biểu tượng mới trên màn hình chính, rồi vào lại trang này để bật thông báo.</p>
      </section>
    );
  }

  const onThisPhone = device !== null && device === detected;
  // Android nhận thông báo cả khi chưa ghim, nên bước cuối cho bật luôn trên chính máy đó
  const pushHere = onThisPhone && device === "android" && view.platform !== "in_app" ? pushStep : undefined;
  const oldIos = device === "iphone" && onThisPhone && view.ios !== null && !iosSupportsPush();

  return (
    <div className="space-y-4">
      {view.platform === "in_app" && <InAppBrowserBox />}

      <DevicePicker value={device} detected={detected} onChange={setDevice} />

      {device === null && (
        <p className="t-sub c2 rounded-2xl bg-muted px-4 py-3">
          Chọn loại điện thoại để xem hướng dẫn từng bước. Thông báo trên điện thoại hữu ích hơn trên máy tính: mở fillback.io.vn bằng Chrome
          (Android) hoặc Safari (iPhone) rồi làm theo.
        </p>
      )}

      {/* Android có Chrome hỗ trợ cài 1 chạm: cho cài ngay, hướng dẫn tay vẫn ở dưới */}
      {device === "android" && onThisPhone && view.canInstall && (
        <section className="card-soft flex flex-wrap items-center justify-between gap-3 p-5">
          <span className="min-w-0 flex-1 space-y-0.5">
            <span className="t-hl block">Cài nhanh bằng 1 chạm</span>
            <span className="t-sub c2 block">Bấm nút rồi chọn Cài đặt. Không được thì làm theo các bước dưới đây.</span>
          </span>
          <button type="button" onClick={install} className={btnPrimary}>
            Cài Fillback
          </button>
        </section>
      )}

      {device === "iphone" && onThisPhone && view.platform === "ios_other" && (
        <section className="space-y-3 rounded-3xl border-2 border-butter bg-butter-soft p-5">
          <p className="t-hl">Bạn đang dùng trình duyệt khác Safari</p>
          <p className="t-sub">Sao chép link, mở Safari, dán vào thanh địa chỉ rồi làm theo các bước dưới đây.</p>
          <CopyLinkButton />
        </section>
      )}

      {oldIos && (
        <p className="t-sub rounded-2xl bg-warning-soft px-4 py-3">
          iPhone của bạn đang chạy iOS {view.ios?.toFixed(1)}. Vẫn ghim được, nhưng phải cập nhật lên iOS 16.4 trở lên mới nhận được thông
          báo.
        </p>
      )}

      {device && <InstallWalkthrough device={device} lastStepExtra={pushHere} />}

      {/* Máy tính có nút cài của trình duyệt */}
      {view.platform === "desktop" && view.canInstall && (
        <section className="card-soft flex flex-wrap items-center justify-between gap-3 p-5">
          <span className="t-sub c2 min-w-0 flex-1">Muốn có Fillback trên máy tính này nữa?</span>
          <button type="button" onClick={install} className={btnOutline}>
            Cài Fillback trên máy này
          </button>
        </section>
      )}
    </div>
  );
}
