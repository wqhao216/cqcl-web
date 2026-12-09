// Batch RL1: kiểm tra Fillback lấy được ảnh của Google Form không, bằng ĐÚNG bộ đọc của app (scripts/relay-lib.mjs).
// Chạy trên máy mình (cần mạng tới Google). CHỈ ĐỌC: không gửi câu trả lời nào.
//
//   node scripts/check-form-images.mjs "<link 1>" ["<link 2>" ...]
//       → ảnh phần đầu (đọc từ trang viewform). Mục ở phần sau còn thiếu ảnh (phương án C trên giao diện).
//   PowerShell:  $env:RELAY_IMAGE_WALK="1"; node scripts/check-form-images.mjs "<link>"
//   Git Bash:    RELAY_IMAGE_WALK=1 node scripts/check-form-images.mjs "<link>"
//       → thêm phương án B: đi qua từng phần bằng nút "Tiếp" (POST continue=1, không gửi câu trả lời)
//         để lấy ảnh phần sau. Sau khi chạy, mở tab Câu trả lời của form: số câu trả lời phải GIỮ NGUYÊN.
//
// Kết quả lưu trong kiem-tra-form/anh-<n>.md (thư mục đã nằm trong .gitignore).

import { mkdirSync, writeFileSync } from "node:fs";
import { UA, fetchFormPage, fillSectionImages, imageUrlsByItem, imageWalkEnabled, missingImage, parseHtml, toViewUrl } from "./relay-lib.mjs";

const links = process.argv.slice(2).filter((a) => !a.startsWith("--"));
if (!links.length || links.some((l) => !/^https:\/\//.test(l))) {
  console.log('Cách dùng: node scripts/check-form-images.mjs "https://docs.google.com/forms/d/e/.../viewform" ["link khác" ...]');
  process.exit(1);
}
mkdirSync("kiem-tra-form", { recursive: true });

const arr = (x) => (Array.isArray(x) ? x : []);
const short = (v) => {
  const s = JSON.stringify(v ?? null);
  return s.length > 160 ? s.slice(0, 160) + "…" : s;
};

/** Thử tải ảnh như trình duyệt của người điền, không gửi referrer. Có user-agent trình duyệt:
 *  thiếu user-agent (mặc định của Node là "node") thì Google trả 400, trình duyệt thật luôn gửi nên không bị. */
async function probe(url) {
  try {
    const r = await fetch(url, {
      referrerPolicy: "no-referrer",
      redirect: "follow",
      headers: { "user-agent": UA, accept: "image/avif,image/webp,image/*,*/*;q=0.8" },
      signal: AbortSignal.timeout(8000),
    });
    await r.arrayBuffer();
    return `${r.status} ${r.headers.get("content-type") ?? "?"}`;
  } catch (e) {
    return `lỗi: ${e.message}`;
  }
}

let n = 0;
for (const link of links) {
  n++;
  const out = [`# Ảnh của form ${n}`, "", `Link: ${link}`, `Phương án B (RELAY_IMAGE_WALK=1): ${imageWalkEnabled() ? "BẬT" : "tắt"}`, ""];
  const viewUrl = toViewUrl(link);
  const page = viewUrl ? await fetchFormPage(viewUrl) : { ok: false, reason: "not_found" };
  if (!page.ok) {
    out.push(`Không đọc được form: ${page.reason}`);
    writeFileSync(`kiem-tra-form/anh-${n}.md`, out.join("\n"));
    console.log(`Form ${n}: không đọc được (${page.reason})`);
    continue;
  }
  const parsed = parseHtml(page.html, page.finalUrl);
  if (!parsed.ok) {
    out.push(`Không đọc được form: ${parsed.reason}`);
    writeFileSync(`kiem-tra-form/anh-${n}.md`, out.join("\n"));
    console.log(`Form ${n}: không đọc được (${parsed.reason})`);
    continue;
  }
  const schema = parsed.schema;
  const raw = JSON.parse(page.html.match(/FB_PUBLIC_LOAD_DATA_\s*=\s*([\s\S]*?);\s*<\/script>/)[1]);
  const rawById = new Map(arr(arr(raw[1])[1]).map((it) => [String(arr(it)[0]), arr(it)]));
  const htmlUrls = imageUrlsByItem(page.html);

  const t0 = Date.now();
  await fillSectionImages(schema);
  const walkMs = Date.now() - t0;

  let withImage = 0;
  let missing = 0;
  for (const it of schema.items) {
    const r = rawById.get(it.id) ?? [];
    const opts = arr(arr(arr(r[4])[0])[1]);
    const optImgs = opts.map((o) => arr(o)[5]).filter((x) => x != null);
    const expects = it.image !== null && it.image !== undefined || (it.options ?? []).some((o) => o.image !== undefined);
    if (!expects && !it.video) continue;
    withImage++;
    if (missingImage(it)) missing++;
    out.push(`## Phần ${it.section + 1} · ${it.kind} (type ${r[3]}) · ${it.title || "(không tiêu đề)"}`);
    out.push(`- it[6]: ${short(r[6])}`);
    out.push(`- it[9]: ${short(r[9])}`);
    if (optImgs.length) out.push(`- op[5] của ${optImgs.length} lựa chọn: ${optImgs.map(short).join(" · ")}`);
    if (it.video) out.push(`- Mã YouTube: ${it.video}`);
    out.push(`- URL trong khối HTML trang đầu (theo thứ tự): ${(htmlUrls.get(it.id) ?? []).length || "không có"}`);
    for (const u of htmlUrls.get(it.id) ?? []) out.push(`  - ${u.slice(0, 120)}…`);
    if (it.image !== null && it.image !== undefined) {
      out.push(`- Ảnh câu hỏi: ${it.image ? `${await probe(it.image)} · ${it.image.slice(0, 90)}…` : "THIẾU (thẻ Mở form gốc)"}`);
    }
    for (const o of it.options ?? []) {
      if (o.image === undefined || o.image === null) continue;
      out.push(`- Ảnh lựa chọn "${o.label}": ${o.image ? `${await probe(o.image)} · ${o.image.slice(0, 90)}…` : "THIẾU (thẻ Mở form gốc)"}`);
    }
    out.push("");
  }
  out.push(`Tổng: ${withImage} mục có ảnh hoặc video · còn thiếu ảnh: ${missing}${imageWalkEnabled() ? ` · đi qua phần mất ${walkMs} ms` : ""}`);
  writeFileSync(`kiem-tra-form/anh-${n}.md`, out.join("\n"));
  console.log(`Form ${n}: ${withImage} mục có ảnh hoặc video · số mục còn thiếu ảnh = ${missing} → kiem-tra-form/anh-${n}.md`);
}
