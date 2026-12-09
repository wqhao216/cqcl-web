// Batch RL1, RL2: kiểm tra Fillback lấy được ảnh của Google Form không, bằng ĐÚNG bộ đọc của app (scripts/relay-lib.mjs).
// Chạy trên máy mình (cần mạng tới Google).
//
//   node scripts/check-form-images.mjs "<link 1>" ["<link 2>" ...]
//       → CHỈ ĐỌC: ảnh phần đầu (đọc từ trang viewform). Mục ở phần sau còn thiếu ảnh (lấy lúc bấm "Tiếp").
//   PowerShell:  $env:RELAY_IMAGE_WALK="1"; node scripts/check-form-images.mjs --steps "<link>"
//   Git Bash:    RELAY_IMAGE_WALK=1 node scripts/check-form-images.mjs --steps "<link>"
//       → giả lập đúng đường của app (Batch RL2): mỗi lần sang phần mới gọi fetchSectionImages với câu trả lời hợp lệ
//         do script tự chọn (không in ra), đi phần 1 → 2 → 3 … Google chỉ mở phần kế (POST continue=1), KHÔNG ghi
//         nhận câu trả lời. In số link ảnh mỗi phần, số lần POST và thời gian.
//         Sau khi chạy, mở tab Câu trả lời của form: số câu trả lời phải GIỮ NGUYÊN.
//
// Kết quả lưu trong kiem-tra-form/anh-<n>.md (thư mục đã nằm trong .gitignore).

import { mkdirSync, writeFileSync } from "node:fs";
import {
  UA, fetchFormPage, fetchSectionImages, imageUrlsByItem, imageWalkEnabled, missingImage, parseHtml, toViewUrl, withSectionImages,
} from "./relay-lib.mjs";

const STEPS = process.argv.includes("--steps");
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
  const out = [`# Ảnh của form ${n}`, "", `Link: ${link}`, `Lấy ảnh phần sau (--steps, RELAY_IMAGE_WALK=1): ${STEPS ? (imageWalkEnabled() ? "BẬT" : "TẮT vì chưa đặt RELAY_IMAGE_WALK=1") : "không chạy"}`, ""];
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
  let schema = parsed.schema;
  const raw = JSON.parse(page.html.match(/FB_PUBLIC_LOAD_DATA_\s*=\s*([\s\S]*?);\s*<\/script>/)[1]);
  const rawById = new Map(arr(arr(raw[1])[1]).map((it) => [String(arr(it)[0]), arr(it)]));
  const htmlUrls = imageUrlsByItem(page.html);

  const steps = STEPS ? await walkLikeApp(schema, out) : null;
  if (steps) schema = steps.schema;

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
      out.push(`- Ảnh câu hỏi: ${it.image ? `${await probe(it.image)} · ${it.image.slice(0, 90)}…` : "THIẾU (thẻ Hình chưa tải được)"}`);
    }
    for (const o of it.options ?? []) {
      if (o.image === undefined || o.image === null) continue;
      out.push(`- Ảnh lựa chọn "${o.label}": ${o.image ? `${await probe(o.image)} · ${o.image.slice(0, 90)}…` : "THIẾU (thẻ Hình chưa tải được)"}`);
    }
    out.push("");
  }
  out.push(`Tổng: ${withImage} mục có ảnh hoặc video · còn thiếu ảnh: ${missing}${steps ? ` · ${steps.posts} lần POST continue=1 · ${steps.ms} ms` : ""}`);
  writeFileSync(`kiem-tra-form/anh-${n}.md`, out.join("\n"));
  console.log(`Form ${n}: ${withImage} mục có ảnh hoặc video · số mục còn thiếu ảnh = ${missing} → kiem-tra-form/anh-${n}.md`);
  if (steps) console.log("Mở tab Câu trả lời của form: số câu trả lời phải giữ nguyên.");
}

/** Câu trả lời hợp lệ do script tự chọn cho các câu của phần s (không in ra). Câu chuyển phần: ưu tiên lựa chọn
 *  dẫn tới phần chưa đi. Trả lời ngắn/đoạn văn ghi "5" (qua được kiểm tra số thường gặp). */
function answerSection(schema, s, answers, visited) {
  for (const it of schema.items.filter((x) => x.section === s)) {
    const plain = (it.options ?? []).filter((o) => !o.other && o.label);
    if ((it.kind === "radio" || it.kind === "dropdown") && it.entry && plain.length) {
      const fwd = plain.find((o) => o.goTo !== null && o.goTo !== undefined && o.goTo >= 0 && !visited.has(o.goTo));
      const stay = plain.find((o) => o.goTo === null || o.goTo === undefined);
      answers[it.entry] = [(fwd ?? stay ?? plain[0]).label];
    } else if (["checkbox", "scale", "rating"].includes(it.kind) && it.entry && plain.length) {
      answers[it.entry] = [plain[0].label];
    } else if ((it.kind === "short" || it.kind === "paragraph") && it.entry) {
      answers[it.entry] = ["5"];
    } else if (it.rows && it.columns?.length) {
      for (const r of it.rows) answers[r.entry] = [it.columns[0]];
    } else if (it.kind === "date" && it.entry) {
      answers[it.entry] = [it.date?.time ? "2026-12-01T10:00" : "2026-12-01"];
    } else if (it.kind === "time" && it.entry) {
      answers[it.entry] = ["10:00"];
    }
  }
  if (s === 0 && schema.askEmail) answers.emailAddress = ["fillback.preview@example.com"];
}

/** Phần kế: cùng luật với nextSection() của components/participant/relay-form.tsx. -1 = gửi form. */
function nextSection(schema, cur, answers) {
  for (const it of schema.items.filter((x) => x.section === cur)) {
    if ((it.kind === "radio" || it.kind === "dropdown") && it.entry) {
      const v = answers[it.entry]?.[0];
      const opt = it.options?.find((o) => (o.other ? v === "__other_option__" : o.label === v));
      if (opt && opt.goTo !== null && opt.goTo !== undefined) return opt.goTo;
    }
  }
  const after = schema.sections[cur + 1]?.goTo;
  if (after !== null && after !== undefined) return after;
  return cur + 1 < schema.sections.length ? cur + 1 : -1;
}

/** Đi như người điền bấm "Tiếp": mỗi phần mới gọi fetchSectionImages một lần (giống app). */
async function walkLikeApp(schema, out) {
  const t0 = Date.now();
  let posts = 0;
  const answers = {};
  const path = [0];
  const visited = new Set([0]);
  out.push("## Đi qua từng phần (--steps)");
  if (!imageWalkEnabled()) {
    out.push("- RELAY_IMAGE_WALK chưa bằng 1: không đi.", "");
    console.log("RELAY_IMAGE_WALK chưa bằng 1: --steps không đi qua phần nào.");
    return { schema, posts, ms: 0 };
  }
  for (;;) {
    const cur = path[path.length - 1];
    answerSection(schema, cur, answers, visited);
    const next = nextSection(schema, cur, answers);
    if (next < 0 || visited.has(next)) break;
    path.push(next);
    visited.add(next);
    const s0 = Date.now();
    const r = await fetchSectionImages(schema, answers, {}, path, 10_000);
    posts += r.posts;
    const line = r.ok
      ? `Phần ${next + 1}: ${Object.values(r.images).reduce((a, v) => a + v.length, 0)} link ảnh cho ${Object.keys(r.images).length} mục · ${r.posts} lần POST · ${Date.now() - s0} ms${r.cached ? " (bộ nhớ đệm)" : ""}`
      : `Phần ${next + 1}: KHÔNG lấy được (${r.reason}) · ${r.posts} lần POST · ${Date.now() - s0} ms`;
    out.push(`- ${line}`);
    console.log(line);
    if (!r.ok) break;
    schema = withSectionImages(schema, r.images);
  }
  out.push("");
  return { schema, posts, ms: Date.now() - t0 };
}
