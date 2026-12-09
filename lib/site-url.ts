// Batch DM1: tên miền chính thức của Fillback (https://fillback.io.vn). cqcl-web.vercel.app chỉ còn chuyển hướng.
// File thuần, không đọc request hay window, dùng được ở server, trình duyệt và proxy.ts.

/** Bỏ khoảng trắng và dấu / cuối. Chuỗi rỗng → null. */
function clean(url: string | undefined | null): string | null {
  const v = (url ?? "").trim().replace(/\/+$/, "");
  return v || null;
}

/**
 * Tên miền chính đặt ở biến NEXT_PUBLIC_SITE_URL (ví dụ https://fillback.io.vn), không có thì null.
 * Biến NEXT_PUBLIC_ được gắn sẵn lúc build, nên server và trình duyệt thấy cùng một giá trị (không lệch khi vẽ lại).
 */
export function publicSiteUrl(): string | null {
  return clean(process.env.NEXT_PUBLIC_SITE_URL);
}

/**
 * Địa chỉ gốc của app: NEXT_PUBLIC_SITE_URL, không có thì https://${VERCEL_URL} (từng bản deploy),
 * không có nữa thì http://localhost:3000. Không có dấu / cuối. VERCEL_URL chỉ có ở server.
 */
export function siteUrl(): string {
  return publicSiteUrl() ?? (process.env.VERCEL_URL ? `https://${clean(process.env.VERCEL_URL)}` : "http://localhost:3000");
}

/** Host của request sau proxy Vercel: x-forwarded-host (lấy giá trị đầu), không có thì host. Bỏ cổng, chữ thường. */
export function requestHost(forwardedHost: string | null | undefined, host: string | null | undefined): string {
  const raw = (forwardedHost || host || "").split(",")[0].trim().toLowerCase();
  return raw.replace(/:\d+$/, "");
}

/**
 * Có chuyển request về tên miền chính không. Trả link đích (giữ nguyên đường dẫn và query, kể cả
 * /auth/callback?code=…) hoặc null nếu không chuyển. Chỉ chuyển khi đủ cả:
 * - vercelEnv === "production" (bản preview và chạy máy local không chuyển);
 * - có siteUrl hợp lệ;
 * - đường dẫn không thuộc /api (cron, robot, GitHub Actions gọi POST tới đó);
 * - host của request khác host của siteUrl (www.fillback.io.vn cũng chuyển về fillback.io.vn).
 */
export function canonicalRedirect(input: {
  vercelEnv: string | undefined;
  siteUrl: string | undefined;
  host: string;
  pathname: string;
  search: string;
}): string | null {
  if (input.vercelEnv !== "production") return null;
  const site = clean(input.siteUrl);
  if (!site) return null;
  let target: URL;
  try {
    target = new URL(site);
  } catch {
    return null;
  }
  if (input.pathname === "/api" || input.pathname.startsWith("/api/")) return null;
  if (!input.host || input.host === target.hostname.toLowerCase()) return null;
  return `${target.origin}${input.pathname}${input.search}`;
}
