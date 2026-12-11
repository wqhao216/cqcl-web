// Batch NT1: các hàm phía trình duyệt cho Fillback dạng app (PWA): đăng ký service worker, nhận ra đang chạy từ
// biểu tượng màn hình chính hay trong trình duyệt, nhận ra nền tảng (Android, iPhone, trình duyệt trong Zalo...).
// Chỉ gọi trong client component (cần window, navigator). Mọi hàm an toàn khi trình duyệt không hỗ trợ.

export type Platform = "android_chrome" | "ios_safari" | "ios_other" | "in_app" | "desktop" | "other";

function ua(): string {
  return typeof navigator === "undefined" ? "" : navigator.userAgent || "";
}

/** iPhone, iPad (kể cả iPad iPadOS 13+ tự nhận là Mac nhưng có màn cảm ứng). */
export function isIOS(): boolean {
  if (typeof navigator === "undefined") return false;
  const u = ua();
  if (/iPhone|iPad|iPod/i.test(u)) return true;
  return /Macintosh/i.test(u) && (navigator.maxTouchPoints ?? 0) > 1;
}

export function isAndroid(): boolean {
  return /Android/i.test(ua());
}

/** Trình duyệt nhúng trong app khác: Zalo, Facebook, Messenger, Instagram, TikTok, Line, WebView Android. */
export function isInAppBrowser(): boolean {
  const u = ua();
  return (
    /Zalo/i.test(u) ||
    /FBAN|FBAV|FB_IAB|FBIOS/i.test(u) ||
    /Messenger/i.test(u) ||
    /Instagram/i.test(u) ||
    /musical_ly|BytedanceWebview|TikTok/i.test(u) ||
    /\bLine\//i.test(u) ||
    (isAndroid() && /; wv\)/i.test(u))
  );
}

/** Phiên bản iOS (ví dụ 16.4), null nếu không phải iOS hoặc không đọc được. */
export function iosVersion(): number | null {
  const m = ua().match(/OS (\d+)[_.](\d+)/i);
  if (!m || !isIOS()) return null;
  return Number(m[1]) + Number(m[2]) / 10;
}

/** iOS từ 16.4 mới nhận thông báo đẩy (chỉ khi mở từ biểu tượng màn hình chính). */
export function iosSupportsPush(): boolean {
  const v = iosVersion();
  return v !== null && v >= 16.4;
}

export function detectPlatform(): Platform {
  if (typeof navigator === "undefined") return "other";
  if (isInAppBrowser()) return "in_app";
  const u = ua();
  if (isIOS()) {
    // Chrome, Firefox, Edge... trên iPhone đều có chữ riêng; Safari thì không
    return /CriOS|FxiOS|EdgiOS|OPiOS|YaBrowser|GSA\//i.test(u) ? "ios_other" : "ios_safari";
  }
  if (isAndroid()) return /Chrome\//i.test(u) || /SamsungBrowser/i.test(u) ? "android_chrome" : "other";
  if (/Windows|Macintosh|Linux|CrOS/i.test(u)) return "desktop";
  return "other";
}

/** Đang mở từ biểu tượng màn hình chính (không có thanh địa chỉ). */
export function isStandalone(): boolean {
  if (typeof window === "undefined") return false;
  try {
    if (window.matchMedia?.("(display-mode: standalone)").matches) return true;
    if (window.matchMedia?.("(display-mode: fullscreen)").matches) return true;
  } catch {
    // bỏ qua
  }
  return (navigator as Navigator & { standalone?: boolean }).standalone === true;
}

/** Điện thoại (theo trình duyệt), để quyết định có hiện gợi ý ghim không. */
export function isMobile(): boolean {
  return isIOS() || isAndroid();
}

/** Đăng ký /sw.js (phạm vi cả site). Trả null khi trình duyệt không hỗ trợ hoặc lỗi. */
export async function registerServiceWorker(): Promise<ServiceWorkerRegistration | null> {
  if (typeof navigator === "undefined" || !("serviceWorker" in navigator)) return null;
  try {
    return await navigator.serviceWorker.register("/sw.js", { scope: "/" });
  } catch {
    return null;
  }
}

/** localStorage có bọc lỗi (Safari chế độ riêng tư, trình duyệt chặn bộ nhớ): lỗi thì coi như không có giá trị. */
export function storageGet(key: string): string | null {
  try {
    return window.localStorage.getItem(key);
  } catch {
    return null;
  }
}

export function storageSet(key: string, value: string): void {
  try {
    window.localStorage.setItem(key, value);
  } catch {
    // bỏ qua
  }
}

/** Đã bấm "Để sau" và chưa tới hạn hiện lại. Lưu dạng mốc thời gian (ms). */
export function snoozed(key: string, now: number = Date.now()): boolean {
  const v = Number(storageGet(key));
  return Number.isFinite(v) && v > now;
}

export function snooze(key: string, ms: number): void {
  storageSet(key, String(Date.now() + ms));
}

/** Link mở trang hiện tại bằng Chrome trên Android (thoát trình duyệt trong Zalo, Messenger...). */
export function chromeIntentUrl(href: string): string {
  const u = new URL(href);
  return `intent://${u.host}${u.pathname}${u.search}#Intent;scheme=https;package=com.android.chrome;end`;
}

/** Sao chép chữ vào bộ nhớ tạm; trình duyệt cũ không có clipboard API thì dùng ô nhập ẩn. */
export async function copyText(text: string): Promise<boolean> {
  try {
    await navigator.clipboard.writeText(text);
    return true;
  } catch {
    try {
      const el = document.createElement("textarea");
      el.value = text;
      el.setAttribute("readonly", "");
      el.style.position = "fixed";
      el.style.opacity = "0";
      document.body.appendChild(el);
      el.select();
      const ok = document.execCommand("copy");
      document.body.removeChild(el);
      return ok;
    } catch {
      return false;
    }
  }
}

// ---------------------------------------------------------------------------
// Nút "Cài Fillback" trên Android Chrome, máy tính Chrome/Edge.
// Trình duyệt chỉ bắn sự kiện beforeinstallprompt 1 lần lúc tải trang, có thể trước khi người dùng mở /cai-app,
// nên PwaBoot (gắn ở khung app) bắt sẵn và giữ lại đây.
// ---------------------------------------------------------------------------
type InstallPromptEvent = Event & {
  prompt: () => Promise<void>;
  userChoice: Promise<{ outcome: "accepted" | "dismissed" }>;
};

let deferredInstall: InstallPromptEvent | null = null;
let captured = false;
export const INSTALL_CHANGED = "fillback:install-changed";

export function captureInstallPrompt(): void {
  if (captured || typeof window === "undefined") return;
  captured = true;
  window.addEventListener("beforeinstallprompt", (e) => {
    e.preventDefault();
    deferredInstall = e as InstallPromptEvent;
    window.dispatchEvent(new Event(INSTALL_CHANGED));
  });
  window.addEventListener("appinstalled", () => {
    deferredInstall = null;
    window.dispatchEvent(new Event(INSTALL_CHANGED));
  });
}

export function canPromptInstall(): boolean {
  return deferredInstall !== null;
}

export async function promptInstall(): Promise<"accepted" | "dismissed" | "unavailable"> {
  const ev = deferredInstall;
  if (!ev) return "unavailable";
  deferredInstall = null;
  try {
    await ev.prompt();
    const choice = await ev.userChoice;
    return choice.outcome;
  } catch {
    return "unavailable";
  } finally {
    window.dispatchEvent(new Event(INSTALL_CHANGED));
  }
}

/** Ngày theo giờ Việt Nam dạng YYYY-MM-DD (để ghi "đã mở dạng app" tối đa 1 lần mỗi ngày). */
export function vnDay(now: Date = new Date()): string {
  return new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Ho_Chi_Minh" }).format(now);
}
