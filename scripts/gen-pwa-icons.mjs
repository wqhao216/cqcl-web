// Batch NT1: sinh biểu tượng PNG cho Fillback dạng app (PWA) từ app/icon.svg. Chạy 1 lần, commit file PNG:
//   node scripts/gen-pwa-icons.mjs
// Dùng sharp có sẵn trong node_modules (Next cài kèm). Không có thì:
//   npx --yes -p sharp node scripts/gen-pwa-icons.mjs
// Sinh vào public/icons/:
//   icon-192.png, icon-512.png       biểu tượng thường (góc bo như app/icon.svg)
//   icon-512-maskable.png            nền tràn viền, logo thu vào vùng an toàn ~60% (Android tự cắt hình tròn, vuông bo)
//   apple-touch-icon.png (180)       nền tràn viền (iPhone tự bo góc; nền trong suốt bị tô đen nên không dùng)
//   badge-96.png                     hình đơn sắc trắng trên nền trong suốt cho thanh trạng thái Android
import { mkdir, readFile } from "node:fs/promises";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const out = join(root, "public", "icons");
const BG = "#1B2340";

const { default: sharp } = await import("sharp");
const svg = await readFile(join(root, "app", "icon.svg"), "utf8");
// Phần vẽ bên trong (bỏ thẻ <svg> và ô nền bo góc) để đặt lại lên nền tràn viền
const inner = svg.replace(/^.*?<svg[^>]*>/s, "").replace(/<\/svg>\s*$/s, "").replace(/<rect[^>]*\/>/, "");

/** Logo trên nền vuông tràn viền; scale: tỷ lệ logo so với cạnh (1 = như bản gốc). */
function fullBleed(scale) {
  const off = (120 - 120 * scale) / 2;
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 120 120"><rect width="120" height="120" fill="${BG}"/><g transform="translate(${off} ${off}) scale(${scale})">${inner}</g></svg>`;
}

/** Huy hiệu thanh trạng thái: chỉ nét, màu trắng, nền trong suốt. */
function badge() {
  const white = inner.replace(/#FFD45C/gi, "#FFFFFF");
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 120 120">${white}</svg>`;
}

async function png(source, size, file) {
  await sharp(Buffer.from(source), { density: 512 }).resize(size, size).png().toFile(join(out, file));
  console.log("đã tạo", join("public", "icons", file));
}

await mkdir(out, { recursive: true });
await png(svg, 192, "icon-192.png");
await png(svg, 512, "icon-512.png");
await png(fullBleed(0.62), 512, "icon-512-maskable.png");
await png(fullBleed(0.82), 180, "apple-touch-icon.png");
await png(badge(), 96, "badge-96.png");
