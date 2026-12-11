"use client";

// Batch NT1: hướng dẫn ghim Fillback ra màn hình chính, nội dung đổi theo thiết bị (lib/pwa.ts detectPlatform).
// - Đang mở dạng app rồi: báo đã ghim, chuyển sang bước bật thông báo (pushStep).
// - Android Chrome / Samsung Internet: nút "Cài Fillback vào màn hình chính" (sự kiện beforeinstallprompt), không có
//   thì hướng dẫn tay qua menu ⋮.
// - iPhone Safari: 3 bước Chia sẻ → Thêm vào MH chính → mở từ biểu tượng mới. iOS dưới 16.4 ghim được nhưng không có
//   thông báo.
// - iPhone trình duyệt khác: mở bằng Safari, nút Sao chép link.
// - Trình duyệt trong Zalo, Messenger, Facebook, Instagram, TikTok: khối "Mở bằng Chrome/Safari" (InAppBrowserBox).
// - Máy tính: nút cài nếu trình duyệt hỗ trợ, nói rõ thông báo trên điện thoại hữu ích hơn.
import { useEffect, useState } from "react";
import { Icon } from "@/components/brand/icons";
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

/** Biểu tượng nút Chia sẻ của Safari (ô vuông, mũi tên lên) */
function ShareGlyph() {
  return (
    <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden>
      <path d="M12 3v12M8 7l4-4 4 4" />
      <path d="M7 10H6a2 2 0 0 0-2 2v7a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-7a2 2 0 0 0-2-2h-1" />
    </svg>
  );
}

/** Biểu tượng "Thêm vào MH chính" (ô vuông có dấu cộng) */
function AddGlyph() {
  return (
    <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" aria-hidden>
      <rect x="4" y="4" width="16" height="16" rx="4" />
      <path d="M12 8.5v7M8.5 12h7" />
    </svg>
  );
}

function Step({ n, title, children, glyph }: { n: number; title: React.ReactNode; children?: React.ReactNode; glyph?: React.ReactNode }) {
  return (
    <li className="flex gap-4">
      <span className="flex h-9 w-9 flex-none items-center justify-center rounded-full bg-butter text-[15px] font-extrabold">{n}</span>
      <span className="min-w-0 flex-1 space-y-1 pt-1">
        <span className="flex flex-wrap items-center gap-2 text-[15px] font-bold">
          {title}
          {glyph && <span className="inline-flex h-8 w-8 items-center justify-center rounded-xl bg-muted text-foreground">{glyph}</span>}
        </span>
        {children && <span className="t-sub c2 block">{children}</span>}
      </span>
    </li>
  );
}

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

export function InstallGuide({ pushStep }: { pushStep?: React.ReactNode }) {
  const [view, setView] = useState<View | null>(null);
  const [installed, setInstalled] = useState(false);

  useEffect(() => {
    const read = () =>
      setView({ platform: detectPlatform(), standalone: isStandalone(), canInstall: canPromptInstall(), ios: iosVersion() });
    read();
    window.addEventListener(INSTALL_CHANGED, read);
    return () => window.removeEventListener(INSTALL_CHANGED, read);
  }, []);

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

  if (view.platform === "in_app") return <InAppBrowserBox />;

  if (installed) {
    return (
      <section className="card-soft space-y-2 p-5">
        <p className="t-hl">Đã cài Fillback</p>
        <p className="t-sub c2">Mở Fillback từ biểu tượng mới trên màn hình chính, rồi vào lại trang này để bật thông báo.</p>
      </section>
    );
  }

  if (view.platform === "ios_safari") {
    const oldIos = view.ios !== null && !iosSupportsPush();
    return (
      <section className="card-soft space-y-5 p-5 sm:p-6">
        <p className="t-hl">Ghim Fillback trên iPhone</p>
        <ol className="space-y-5">
          <Step n={1} title={<>Bấm nút Chia sẻ</>} glyph={<ShareGlyph />}>
            Nút nằm ở thanh dưới cùng của Safari (iPad: góc trên bên phải).
          </Step>
          <Step n={2} title={<>Chọn &ldquo;Thêm vào MH chính&rdquo;</>} glyph={<AddGlyph />}>
            Kéo danh sách xuống nếu chưa thấy. Bấm <b>Thêm</b> ở góc trên.
          </Step>
          <Step
            n={3}
            title={<>Mở Fillback từ biểu tượng mới</>}
            glyph={
              // eslint-disable-next-line @next/next/no-img-element
              <img src="/icons/icon-192.png" alt="" width={32} height={32} className="h-8 w-8 rounded-lg" />
            }
          >
            Lần đầu mở từ biểu tượng, bạn đăng nhập Google một lần nữa. Sau đó bật thông báo ở trang này.
          </Step>
        </ol>
        {oldIos && (
          <p className="t-sub rounded-2xl bg-warning-soft px-4 py-3">
            iPhone của bạn đang chạy iOS {view.ios?.toFixed(1)}. Vẫn ghim được, nhưng phải cập nhật lên iOS 16.4 trở lên mới nhận được
            thông báo.
          </p>
        )}
      </section>
    );
  }

  if (view.platform === "ios_other") {
    return (
      <section className="card-soft space-y-4 p-5 sm:p-6">
        <p className="t-hl">Mở trang này bằng Safari</p>
        <p className="t-sub c2">
          Trên iPhone, chỉ Safari ghim được Fillback ra màn hình chính để nhận thông báo. Sao chép link, mở Safari, dán vào thanh địa chỉ rồi
          làm theo hướng dẫn.
        </p>
        <CopyLinkButton />
      </section>
    );
  }

  if (view.platform === "android_chrome") {
    return (
      <section className="card-soft space-y-5 p-5 sm:p-6">
        <p className="t-hl">Ghim Fillback trên Android</p>
        {view.canInstall ? (
          <>
            <p className="t-sub c2">Bấm nút dưới đây rồi chọn Cài đặt. Fillback hiện trên màn hình chính như một ứng dụng.</p>
            <button type="button" onClick={install} className={btnPrimary}>
              Cài Fillback vào màn hình chính
            </button>
          </>
        ) : (
          <ol className="space-y-5">
            <Step n={1} title={<>Bấm nút ⋮ ở góc trên bên phải</>} />
            <Step n={2} title={<>Chọn &ldquo;Thêm vào màn hình chính&rdquo; hoặc &ldquo;Cài đặt ứng dụng&rdquo;</>}>
              Samsung Internet: bấm ☰ ở thanh dưới, chọn <b>Thêm trang vào</b> rồi <b>Màn hình chờ</b>.
            </Step>
            <Step n={3} title={<>Mở Fillback từ biểu tượng mới</>}>
              Sau đó bật thông báo ở trang này.
            </Step>
          </ol>
        )}
        {/* Android nhận thông báo cả khi chưa ghim, nên cho bật luôn */}
        {pushStep}
      </section>
    );
  }

  // Máy tính và trình duyệt khác
  return (
    <section className="card-soft space-y-4 p-5 sm:p-6">
      <p className="t-hl">{view.platform === "desktop" ? "Cài Fillback trên máy tính" : "Ghim Fillback"}</p>
      <p className="t-sub c2">
        Thông báo trên điện thoại hữu ích hơn: mở fillback.io.vn bằng Chrome (Android) hoặc Safari (iPhone) rồi vào lại trang này.
      </p>
      {view.canInstall && (
        <button type="button" onClick={install} className={btnOutline}>
          Cài Fillback trên máy này
        </button>
      )}
      {pushStep}
    </section>
  );
}
