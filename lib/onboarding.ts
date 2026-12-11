import type { Database } from "@/lib/database.types";

/** Trang mặc định sau khi đăng nhập và onboarding xong. */
export const DEFAULT_AFTER_LOGIN = "/surveys";
export const LOGIN_PATH = "/login";
export const ONBOARDING_PATH = "/onboarding";

/**
 * Các cột của profiles quyết định người dùng còn phải qua bước nào.
 * Dùng chung cho proxy (middleware), route callback và trang /onboarding
 * để ba nơi không bao giờ lệch nhau.
 */
export const ONBOARDING_FLAG_COLUMNS =
  "confirmed_18_at, agreed_terms_at, agreed_data_at, onboarded_at" as const;

export type OnboardingFlags = Pick<
  Database["public"]["Tables"]["profiles"]["Row"],
  "confirmed_18_at" | "agreed_terms_at" | "agreed_data_at" | "onboarded_at"
>;

/** consent = chưa đồng ý điều khoản · profile = chưa xong hồ sơ bắt buộc · done = vào app được. */
export type OnboardingStep = "consent" | "profile" | "done";

export function onboardingStep(flags: OnboardingFlags | null | undefined): OnboardingStep {
  if (!flags) return "consent";
  if (!flags.confirmed_18_at || !flags.agreed_terms_at || !flags.agreed_data_at) return "consent";
  if (!flags.onboarded_at) return "profile";
  return "done";
}

/** Đường dẫn công khai: xem được khi chưa đăng nhập, và không bị đẩy về /onboarding. */
// /api tự kiểm tra quyền trong từng route; /pricing và /demo là trang giới thiệu công khai.
// /dev: trang minh họa giao diện chỉ chạy trên máy dev (Batch B1b), bản build production tự trả 404, không có dữ liệu thật.
// Batch NT1: /cai-app công khai: người mở link trong Zalo, Messenger (chưa đăng nhập được) vẫn xem được cách mở bằng Chrome/Safari
const PUBLIC_BASES = ["/s", "/legal", "/auth", LOGIN_PATH, "/api", "/pricing", "/demo", "/dev", "/cai-app"];

function isUnder(pathname: string, base: string) {
  return pathname === base || pathname.startsWith(base + "/");
}

export function isPublicPath(pathname: string) {
  return PUBLIC_BASES.some((base) => isUnder(pathname, base));
}

export function isOnboardingPath(pathname: string) {
  return isUnder(pathname, ONBOARDING_PATH);
}

export function isLoginPath(pathname: string) {
  return isUnder(pathname, LOGIN_PATH);
}

/**
 * Chỉ nhận đường dẫn nội bộ của chính site, chặn open redirect
 * (`//evil.com`, `https://evil.com`, `/\evil.com`) và chặn vòng lặp
 * về chính trang đăng nhập hoặc onboarding.
 */
export function safeNext(raw: string | null | undefined): string {
  if (!raw) return DEFAULT_AFTER_LOGIN;
  if (!raw.startsWith("/")) return DEFAULT_AFTER_LOGIN;
  if (raw.startsWith("//") || raw.startsWith("/\\")) return DEFAULT_AFTER_LOGIN;
  if (/[\s\\]/.test(raw)) return DEFAULT_AFTER_LOGIN;
  const pathname = raw.split("?")[0].split("#")[0];
  if (pathname === "/") return DEFAULT_AFTER_LOGIN;
  if (isLoginPath(pathname) || isOnboardingPath(pathname) || isUnder(pathname, "/auth")) {
    return DEFAULT_AFTER_LOGIN;
  }
  return raw;
}

export function loginUrl(next: string) {
  return next === DEFAULT_AFTER_LOGIN
    ? LOGIN_PATH
    : `${LOGIN_PATH}?next=${encodeURIComponent(next)}`;
}

export function onboardingUrl(next: string) {
  return next === DEFAULT_AFTER_LOGIN
    ? ONBOARDING_PATH
    : `${ONBOARDING_PATH}?next=${encodeURIComponent(next)}`;
}

/** Trang cần tới sau khi đã có phiên đăng nhập: còn bước thì về /onboarding. */
export function destinationFor(step: OnboardingStep, next: string) {
  return step === "done" ? next : onboardingUrl(next);
}
