// Kiểm tra Fillback có đọc được và gửi hộ được Google Form không, bằng ĐÚNG bộ đọc và gửi hộ của app
// (scripts/relay-lib.mjs sinh từ lib/gform-public.ts). Chạy trên máy mình (cần mạng tới Google).
//
//   node scripts/check-form.mjs "<link 1>" "<link 2>" "<link 3>"          → chỉ đọc, không gửi gì
//   node scripts/check-form.mjs "<link form TEST của mình>" --submit       → gửi THỬ 1 câu trả lời "Fillback test"
//
// CHỈ dùng --submit với form test do mình tạo: nó tạo thật 1 câu trả lời trong form.
// Kết quả lưu trong thư mục kiem-tra-form/: ket-qua.md, form-N.html (trang form), form-N-gui-thu.html (trang Google trả về).

import { mkdirSync, writeFileSync } from "node:fs";
import { SIGNIN_FIX, fetchFormPage, looksAccepted, missingRequired, parseHtml, toViewUrl, trapCandidates } from "./relay-lib.mjs";

const UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36";
const REASON = {
  login: "⚠️ bắt đăng nhập (giới hạn tài khoản, ví dụ chỉ UEH, hoặc giới hạn 1 câu trả lời) → dùng mã lượt",
  closed: "⚠️ form đang đóng",
  unreadable: "❌ không đọc được dữ liệu form",
  not_found: "❌ không phải link Google Form",
  shortlink: "❌ không mở được link rút gọn forms.gle (thử dán link đầy đủ docs.google.com/forms/...)",
  network: "❌ không kết nối được tới Google",
};

const args = process.argv.slice(2);
const doSubmit = args.includes("--submit");
const links = args.filter((a) => !a.startsWith("--"));
if (!links.length || links.some((l) => !/^https:\/\//.test(l))) {
  console.log('Cách dùng: node scripts/check-form.mjs "https://forms.gle/..." ["link khác" ...] [--submit]');
  console.log("Nhớ thay chữ trong ngoặc kép bằng link form thật.");
  process.exit(1);
}
mkdirSync("kiem-tra-form", { recursive: true });

/** Câu trả lời thử: chọn phương án KHÔNG chuyển phần (đi hết form), gõ "Fillback test". Đi qua các phần như người điền. */
function fakeAnswers(schema) {
  const answers = {};
  const pages = [0];
  let cur = 0;
  for (let guard = 0; guard < 100; guard++) {
    for (const it of schema.items.filter((i) => i.section === cur)) {
      const plain = (it.options ?? []).filter((o) => !o.other && (o.goTo === null || o.goTo === undefined));
      const first = plain[0]?.label ?? it.options?.find((o) => !o.other)?.label;
      if ((it.kind === "short" || it.kind === "paragraph") && it.entry) answers[it.entry] = ["Fillback test"];
      else if (["radio", "dropdown", "checkbox", "scale", "rating"].includes(it.kind) && it.entry && first) answers[it.entry] = [first];
      else if (it.rows && it.columns?.length) for (const r of it.rows) answers[r.entry] = [it.columns[0]];
      else if (it.kind === "date" && it.entry) answers[it.entry] = [it.date?.time ? "2026-12-04T10:00" : "2026-12-04"];
      else if (it.kind === "time" && it.entry) answers[it.entry] = ["10:00"];
    }
    const after = schema.sections[cur + 1]?.goTo;
    const next = after !== null && after !== undefined ? after : cur + 1 < schema.sections.length ? cur + 1 : -1;
    if (next === -1) break;
    cur = next;
    pages.push(cur);
  }
  if (schema.askEmail) answers.emailAddress = ["test@fillback.vn"];
  return { answers, pages };
}

/** Giống submitToGoogle của app, nhưng trả về cả trang Google trả lại để xem lỗi. */
async function submit(schema, answers, pages, fbzx) {
  const body = new URLSearchParams();
  const byEntry = new Map(schema.items.flatMap((it) => (it.entry ? [[it.entry, it]] : [])));
  for (const [entry, values] of Object.entries(answers)) {
    if (entry === "emailAddress") { body.append("emailAddress", values[0]); continue; }
    const it = byEntry.get(entry);
    if (it?.kind === "date") {
      const m = values[0].match(/^(\d{4})-(\d{2})-(\d{2})(?:T(\d{2}):(\d{2}))?/);
      if (it.date?.year !== false) body.append(`entry.${entry}_year`, m[1]);
      body.append(`entry.${entry}_month`, String(Number(m[2])));
      body.append(`entry.${entry}_day`, String(Number(m[3])));
      if (m[4]) { body.append(`entry.${entry}_hour`, m[4]); body.append(`entry.${entry}_minute`, m[5]); }
      continue;
    }
    if (it?.kind === "time") {
      const m = values[0].match(/^(\d{2}):(\d{2})/);
      body.append(`entry.${entry}_hour`, m[1]); body.append(`entry.${entry}_minute`, m[2]);
      continue;
    }
    for (const v of values) body.append(`entry.${entry}`, v);
  }
  body.append("fvv", "1");
  body.append("pageHistory", pages.join(","));
  if (fbzx) { body.append("fbzx", fbzx); body.append("partialResponse", JSON.stringify([null, null, fbzx])); }
  const res = await fetch(`https://docs.google.com/forms/d/e/${schema.formId}/formResponse`, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded", "user-agent": UA },
    body: body.toString(),
  });
  return { status: res.status, html: await res.text() };
}

const rows = [];
for (let n = 0; n < links.length; n++) {
  const link = links[n];
  const tag = `form-${n + 1}`;
  const row = { n: n + 1, link, read: "", detail: "", submit: doSubmit ? "" : "không thử" };
  rows.push(row);
  console.log(`\n=== ${tag}: ${link}`);

  const view = toViewUrl(link);
  if (!view) { row.read = REASON.not_found; console.log(row.read); continue; }
  const page = await fetchFormPage(view);
  if (page.html) writeFileSync(`kiem-tra-form/${tag}.html`, page.html);
  if (!page.ok) { row.read = REASON[page.reason] ?? page.reason; console.log(row.read); if (page.finalUrl) console.log(`  (dừng ở: ${page.finalUrl})`); continue; }
  const html = page.html;
  if (page.finalUrl !== view) console.log(`  (đã mở tới: ${page.finalUrl.slice(0, 110)})`);

  const r = parseHtml(html, page.finalUrl);
  if (!r.ok) { row.read = REASON[r.reason] ?? r.reason; console.log(row.read); continue; }
  const s = r.schema;
  const kinds = {};
  for (const it of s.items) kinds[it.kind] = (kinds[it.kind] ?? 0) + 1;
  const jumps = s.items.reduce((k, it) => k + (it.options ?? []).filter((o) => o.goTo !== null && o.goTo !== undefined).length, 0);
  const imgs = s.items.filter((it) => it.image !== null && it.image !== undefined).length;
  // Batch SG1: Google bắt đăng nhập lúc bấm Gửi (Giới hạn ở 1 câu trả lời, thu email đã xác minh…)
  row.read = s.blockers.includes("signin")
    ? "⚠️ Google bắt đăng nhập lúc bấm Gửi (Giới hạn ở 1 câu trả lời hoặc thu email đã xác minh) → không điền trên Fillback được, chỉ điền trên form gốc. Cách sửa: " + SIGNIN_FIX
    : s.blockers.length ? `⚠️ đọc được, nhưng có câu không gửi hộ được (${s.blockers.join(", ")}) → dùng mã lượt` : "✅ điền trong app được";
  row.detail = `${s.questionCount} câu hỏi · ${s.sections.length} phần · ~${s.estimatedMinutes} phút · ${jumps} lựa chọn chuyển phần · ${imgs} mục có ảnh · ${trapCandidates(s.items).length} câu làm câu bẫy được · loại: ${Object.entries(kinds).map(([k, v]) => `${k} ${v}`).join(", ")}`;
  console.log(row.read);
  console.log(row.detail);
  for (const it of s.items) {
    console.log(`  [phần ${it.section + 1}] ${it.kind}${it.required ? "*" : ""} ${String(it.title ?? "").slice(0, 70)}`);
  }

  if (!doSubmit) continue;
  if (s.blockers.length) { row.submit = "bỏ qua"; continue; }
  const { answers, pages } = fakeAnswers(s);
  const missing = missingRequired(s, answers, pages);
  if (missing.length) console.log("Câu bắt buộc chưa tự điền được:", missing.join(" / "));
  const sent = await submit(s, answers, pages, r.fbzx);
  writeFileSync(`kiem-tra-form/${tag}-gui-thu.html`, sent.html);
  const ok = sent.status === 200 && looksAccepted(sent.html);
  const confirm = /usp=form_confirm|freebirdFormviewerViewResponseConfirmationMessage|vHW8K/.test(sent.html);
  row.submit = ok
    ? `✅ Google đã nhận${confirm ? " (thấy trang xác nhận)" : ""} → mở tab Câu trả lời của ĐÚNG form này để xem dòng Fillback test`
    : `❌ chưa nhận (HTTP ${sent.status}, đi qua phần ${pages.map((p) => p + 1).join("→")})`;
  console.log("Gửi thử:", row.submit);
  console.log(`(Đã lưu trang Google trả về: kiem-tra-form/${tag}-gui-thu.html)`);
}

const md = [
  `# Kết quả kiểm tra Google Form · ${new Date().toLocaleString("vi-VN")}`,
  "",
  "| # | Link | Đọc form | Chi tiết | Gửi thử |",
  "|---|---|---|---|---|",
  ...rows.map((r) => `| ${r.n} | ${r.link} | ${r.read} | ${r.detail} | ${r.submit} |`),
  "",
  "Gửi lại cả thư mục kiem-tra-form/ (ket-qua.md, form-N.html, form-N-gui-thu.html).",
].join("\n");
writeFileSync("kiem-tra-form/ket-qua.md", md);
console.log("\n" + md);
