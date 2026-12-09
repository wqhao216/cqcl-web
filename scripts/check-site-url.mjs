// Batch DM1: kiểm tra hàm quyết định chuyển hướng về tên miền chính (lib/site-url.ts).
// Chạy: node scripts/check-site-url.mjs   (Node 23.6 trở lên đọc thẳng file .ts không có import)
// Đạt: in "Tất cả đạt" và thoát mã 0. Không đạt: in dòng SAI và thoát mã 1.
import { canonicalRedirect, requestHost } from "../lib/site-url.ts";

const SITE = "https://fillback.io.vn";
const base = { vercelEnv: "production", siteUrl: SITE, pathname: "/surveys", search: "" };

const cases = [
  ["host vercel.app + production → chuyển", { ...base, host: "cqcl-web.vercel.app" }, "https://fillback.io.vn/surveys"],
  ["giữ đường dẫn và query /auth/callback?code=…", { ...base, host: "cqcl-web.vercel.app", pathname: "/auth/callback", search: "?code=abc123&next=%2Fsurveys" }, "https://fillback.io.vn/auth/callback?code=abc123&next=%2Fsurveys"],
  ["host fillback.io.vn → không", { ...base, host: "fillback.io.vn" }, null],
  ["/api/google-form/sync → không", { ...base, host: "cqcl-web.vercel.app", pathname: "/api/google-form/sync" }, null],
  ["/api → không", { ...base, host: "cqcl-web.vercel.app", pathname: "/api" }, null],
  ["/apix không phải /api → chuyển", { ...base, host: "cqcl-web.vercel.app", pathname: "/apix" }, "https://fillback.io.vn/apix"],
  ["preview → không", { ...base, vercelEnv: "preview", host: "cqcl-web-git-x.vercel.app" }, null],
  ["chạy local (không có VERCEL_ENV) → không", { ...base, vercelEnv: undefined, host: "localhost" }, null],
  ["thiếu NEXT_PUBLIC_SITE_URL → không", { ...base, siteUrl: undefined, host: "cqcl-web.vercel.app" }, null],
  ["NEXT_PUBLIC_SITE_URL rỗng → không", { ...base, siteUrl: "  ", host: "cqcl-web.vercel.app" }, null],
  ["NEXT_PUBLIC_SITE_URL sai định dạng → không", { ...base, siteUrl: "fillback.io.vn", host: "cqcl-web.vercel.app" }, null],
  ["www.fillback.io.vn → chuyển về fillback.io.vn", { ...base, host: "www.fillback.io.vn", pathname: "/s/ab12cd34" }, "https://fillback.io.vn/s/ab12cd34"],
  ["NEXT_PUBLIC_SITE_URL có / cuối vẫn đúng", { ...base, siteUrl: "https://fillback.io.vn/", host: "cqcl-web.vercel.app" }, "https://fillback.io.vn/surveys"],
  ["host chữ hoa, có cổng → so đúng", { ...base, host: requestHost(null, "FILLBACK.IO.VN:443") }, null],
];

let bad = 0;
for (const [name, input, want] of cases) {
  const got = canonicalRedirect(input);
  const ok = got === want;
  if (!ok) bad++;
  console.log(`${ok ? "ĐẠT" : "SAI"}  ${name}${ok ? "" : ` · nhận ${got}, cần ${want}`}`);
}

// requestHost: ưu tiên x-forwarded-host, lấy giá trị đầu, bỏ cổng
const hosts = [
  [["cqcl-web.vercel.app", "internal:3000"], "cqcl-web.vercel.app"],
  [["fillback.io.vn, proxy.local", null], "fillback.io.vn"],
  [[null, "localhost:3000"], "localhost"],
  [[null, null], ""],
];
for (const [[fwd, host], want] of hosts) {
  const got = requestHost(fwd, host);
  if (got !== want) bad++;
  console.log(`${got === want ? "ĐẠT" : "SAI"}  requestHost(${fwd}, ${host}) = ${got}`);
}

console.log(bad ? `${bad} trường hợp SAI` : "Tất cả đạt");
process.exit(bad ? 1 : 0);
