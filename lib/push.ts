// Batch NT1: thông báo đẩy (Web Push) phía trình duyệt. Chỉ dùng trong component client.
// Khóa công khai VAPID (NEXT_PUBLIC_VAPID_PUBLIC_KEY) không phải bí mật; khóa riêng chỉ nằm ở server.
// Thiếu khóa công khai thì coi như chưa mở tính năng: nút bật thông báo ẩn.
import { rpc } from "@/lib/cqcl";
import { detectPlatform, isIOS, isStandalone } from "@/lib/pwa";
import { createClient } from "@/lib/supabase/client";

export const VAPID_PUBLIC_KEY = process.env.NEXT_PUBLIC_VAPID_PUBLIC_KEY ?? "";
/** Phát ra khi bật hoặc tắt thông báo, để các thẻ mời tự ẩn. */
export const PUSH_CHANGED = "fillback:push-changed";

export type PushState = "unconfigured" | "unsupported" | "needs_pin" | "denied" | "off" | "on";

export function pushConfigured(): boolean {
  return VAPID_PUBLIC_KEY.length > 0;
}

export function pushSupported(): boolean {
  return typeof window !== "undefined" && "serviceWorker" in navigator && "PushManager" in window && typeof Notification !== "undefined";
}

/** Đăng ký đẩy hiện có của trình duyệt này (null nếu chưa có hoặc lỗi). */
export async function currentSubscription(): Promise<PushSubscription | null> {
  try {
    if (!pushSupported()) return null;
    const reg = await navigator.serviceWorker.getRegistration("/");
    return (await reg?.pushManager.getSubscription()) ?? null;
  } catch {
    return null;
  }
}

export async function pushState(): Promise<PushState> {
  if (!pushConfigured()) return "unconfigured";
  // iPhone chỉ nhận thông báo khi mở Fillback từ biểu tượng màn hình chính (iOS 16.4 trở lên)
  if (isIOS() && !isStandalone()) return "needs_pin";
  if (!pushSupported()) return "unsupported";
  if (Notification.permission === "denied") return "denied";
  if (Notification.permission === "granted" && (await currentSubscription())) return "on";
  return "off";
}

function keyBytes(base64url: string): Uint8Array<ArrayBuffer> {
  const pad = "=".repeat((4 - (base64url.length % 4)) % 4);
  const raw = atob((base64url + pad).replace(/-/g, "+").replace(/_/g, "/"));
  const out = new Uint8Array(new ArrayBuffer(raw.length));
  for (let i = 0; i < raw.length; i++) out[i] = raw.charCodeAt(i);
  return out;
}

/** Gửi đăng ký của trình duyệt này lên server (gắn với người đang đăng nhập). */
async function saveSubscription(sub: PushSubscription): Promise<void> {
  const json = sub.toJSON();
  await rpc(createClient(), "fn_push_subscribe", {
    p_endpoint: sub.endpoint,
    p_p256dh: json.keys?.p256dh ?? "",
    p_auth: json.keys?.auth ?? "",
    p_platform: detectPlatform(),
    p_user_agent: navigator.userAgent.slice(0, 300),
  });
}

function announce() {
  window.dispatchEvent(new Event(PUSH_CHANGED));
}

/**
 * Bật thông báo: CHỈ gọi sau khi người dùng bấm nút (trình duyệt chặn hỏi quyền tự động).
 * Trả "on" khi xong, "denied" khi người dùng chặn, "dismissed" khi đóng hộp hỏi mà chưa chọn.
 * Lỗi mạng hoặc lỗi server thì ném lỗi để nơi gọi báo.
 */
export async function enablePush(): Promise<"on" | "denied" | "dismissed"> {
  const permission = await Notification.requestPermission();
  if (permission === "denied") {
    announce();
    return "denied";
  }
  if (permission !== "granted") return "dismissed";
  const reg = (await navigator.serviceWorker.getRegistration("/")) ?? (await navigator.serviceWorker.register("/sw.js", { scope: "/" }));
  await navigator.serviceWorker.ready;
  const sub =
    (await reg.pushManager.getSubscription()) ??
    (await reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: keyBytes(VAPID_PUBLIC_KEY) }));
  await saveSubscription(sub);
  await sendTestPush().catch(() => undefined);
  announce();
  return "on";
}

/** Gửi thử tới mọi thiết bị đang bật (tối đa 3 lần mỗi giờ, FB032). */
export async function sendTestPush(): Promise<void> {
  await rpc(createClient(), "fn_push_test");
}

/** Tắt trên thiết bị này: báo server trước (khi còn đăng nhập) rồi hủy đăng ký của trình duyệt. */
export async function disablePush(): Promise<void> {
  const sub = await currentSubscription();
  if (!sub) return;
  await rpc(createClient(), "fn_push_unsubscribe", { p_endpoint: sub.endpoint }).catch(() => undefined);
  await sub.unsubscribe().catch(() => false);
  announce();
}

/**
 * Đồng bộ đăng ký với người đang đăng nhập (gọi từ PwaBoot). Cùng một máy đổi tài khoản thì endpoint chuyển sang
 * người mới, tin của người cũ không tới máy này nữa. Không hỏi quyền, không làm gì khi chưa bật.
 */
export async function syncPushOwner(): Promise<void> {
  if (!pushConfigured() || !pushSupported() || Notification.permission !== "granted") return;
  const sub = await currentSubscription();
  if (sub) await saveSubscription(sub);
}
