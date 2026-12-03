// Kiểm tra Fillback có đọc được và gửi hộ được Google Form không. Chạy trên máy mình (cần mạng tới Google).
//
//   node scripts/check-form.mjs "<link 1>" "<link 2>" "<link 3>"          → chỉ đọc, không gửi gì
//   node scripts/check-form.mjs "<link form TEST của mình>" --submit       → gửi THỬ 1 câu trả lời "Fillback test"
//
// CHỈ dùng --submit với form test do mình tạo: nó tạo thật 1 câu trả lời trong form.
// Kết quả lưu trong thư mục kiem-tra-form/: ket-qua.md (bảng tóm tắt) + form-N.html (trang form gốc) để gửi lại
// cho người code chạy bộ đọc form thật của app trên đúng trang đó.

import { mkdirSync, writeFileSync } from "node:fs";

const TYPE = {
  0: "Trả lời ngắn", 1: "Đoạn văn", 2: "Trắc nghiệm", 3: "Danh sách", 4: "Hộp kiểm", 5: "Thang điểm",
  6: "Tiêu đề/mô tả", 7: "Lưới", 8: "Phần mới", 9: "Ngày", 10: "Giờ", 11: "Hình ảnh", 12: "Video",
  13: "Tải tệp lên", 18: "Đánh giá sao",
};
const UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124 Safari/537.36";

const args = process.argv.slice(2);
const doSubmit = args.includes("--submit");
const links = args.filter((a) => !a.startsWith("--"));
if (!links.length || links.some((l) => !/^https:\/\//.test(l))) {
  console.log('Cách dùng: node scripts/check-form.mjs "https://forms.gle/..." ["link khác" ...] [--submit]');
  console.log("Nhớ thay chữ trong ngoặc kép bằng link form thật.");
  process.exit(1);
}

function toViewUrl(url) {
  if (/^https:\/\/forms\.gle\//i.test(url)) return url.split("?")[0];
  const pub = url.match(/docs\.google\.com\/forms\/(?:u\/\d+\/)?d\/e\/([A-Za-z0-9_-]{20,})/);
  if (pub) return `https://docs.google.com/forms/d/e/${pub[1]}/viewform`;
  const edit = url.match(/docs\.google\.com\/forms\/(?:u\/\d+\/)?d\/([A-Za-z0-9_-]{20,})/);
  if (edit) return `https://docs.google.com/forms/d/${edit[1]}/viewform`;
  return null;
}

mkdirSync("kiem-tra-form", { recursive: true });
const rows = [];

for (let n = 0; n < links.length; n++) {
  const link = links[n];
  const tag = `form-${n + 1}`;
  const row = { n: n + 1, link, read: "", detail: "", submit: doSubmit ? "" : "không thử" };
  rows.push(row);
  console.log(`\n=== ${tag}: ${link}`);
  const view = toViewUrl(link);
  if (!view) {
    row.read = "❌ không phải link Google Form";
    console.log(row.read);
    continue;
  }
  let res;
  try {
    res = await fetch(view, { redirect: "follow", headers: { "user-agent": UA, "accept-language": "vi,en;q=0.8" } });
  } catch (e) {
    row.read = `❌ lỗi mạng: ${e.message}`;
    console.log(row.read);
    continue;
  }
  const finalUrl = res.url;
  if (/accounts\.google\.com|ServiceLogin/.test(finalUrl)) {
    row.read = "⚠️ bắt đăng nhập";
    row.detail = "Form giới hạn người dùng (ví dụ chỉ tài khoản UEH) hoặc giới hạn 1 câu trả lời → dùng mã lượt";
    console.log(row.read, "·", row.detail);
    continue;
  }
  if (/closedform/.test(finalUrl)) {
    row.read = "⚠️ form đang đóng";
    console.log(row.read);
    continue;
  }
  const html = await res.text();
  writeFileSync(`kiem-tra-form/${tag}.html`, html);
  const m = html.match(/FB_PUBLIC_LOAD_DATA_\s*=\s*([\s\S]*?);\s*<\/script>/);
  if (!m) {
    row.read = "❌ không thấy dữ liệu form";
    console.log(row.read);
    continue;
  }
  const data = JSON.parse(m[1]);
  const items = data?.[1]?.[1] ?? [];
  const fbzx = html.match(/name="fbzx"\s+value="([^"]+)"/)?.[1] ?? null;
  const askEmail = /name="emailAddress"/.test(html);
  const sectionIds = items.filter((it) => it?.[3] === 8).map((it) => String(it[0]));
  const imgItems = new Set();
  for (const part of html.split(/data-item-id="/).slice(1)) {
    const id = part.match(/^(\d+)"/)?.[1];
    if (id && /googleusercontent\.com\//.test(part.slice(0, 4000))) imgItems.add(id);
  }

  const kinds = {};
  let branching = 0;
  let grids = 0;
  let required = 0;
  const blockers = [];
  const answers = new URLSearchParams();
  for (const it of items) {
    const [id, title, , type, entries] = it;
    const name = TYPE[type] ?? `Loại ${type} (chưa biết)`;
    kinds[name] = (kinds[name] ?? 0) + 1;
    if (type === 13) blockers.push("có câu tải tệp");
    if (!(type in TYPE)) blockers.push(`loại câu ${type} chưa hỗ trợ`);
    if (type === 7) grids++;
    if (entries?.some((e) => e?.[2] === 1)) required++;
    for (const o of entries?.[0]?.[1] ?? []) if (typeof o?.[2] === "number" && o[2] !== -2) branching++;
    const req = entries?.some((e) => e?.[2] === 1) ? " *" : "";
    const opts = entries?.[0]?.[1]?.map((o) => (o?.[4] === 1 ? "Mục khác" : o?.[0])).filter(Boolean) ?? [];
    console.log(`- [${name}]${req}${imgItems.has(String(id)) ? " [có ảnh]" : ""} ${String(title ?? "").slice(0, 60)}${type === 7 ? ` (${entries.length} hàng)` : ""}`);
    if (opts.length) console.log(`    ${opts.slice(0, 5).join(" | ")}${opts.length > 5 ? " …" : ""}`);

    // Câu trả lời thử cho --submit: chọn phương án đầu tiên, gõ "Fillback test"
    for (const e of entries ?? []) {
      const eid = e?.[0];
      if (!eid) continue;
      const first = e?.[1]?.find((o) => o?.[0])?.[0];
      if (type === 0 || type === 1) answers.append(`entry.${eid}`, "Fillback test");
      else if ([2, 3, 4, 5, 7, 18].includes(type) && first) answers.append(`entry.${eid}`, first);
      else if (type === 9) {
        answers.append(`entry.${eid}_year`, "2026"); answers.append(`entry.${eid}_month`, "12"); answers.append(`entry.${eid}_day`, "4");
      } else if (type === 10) {
        answers.append(`entry.${eid}_hour`, "10"); answers.append(`entry.${eid}_minute`, "00");
      }
    }
  }
  const sections = sectionIds.length + 1;
  row.read = blockers.length ? `⚠️ đọc được, nhưng ${[...new Set(blockers)].join(", ")}` : "✅ điền trong app được";
  row.detail = `${items.length} mục · ${sections} phần · ${grids} lưới · ${imgItems.size} mục có ảnh · ${branching} lựa chọn chuyển phần · ${required} câu bắt buộc${askEmail ? " · hỏi email" : ""}`;
  console.log(`\n${row.read}\n${row.detail}`);
  writeFileSync(`kiem-tra-form/${tag}.json`, JSON.stringify({ link, finalUrl, fbzx, askEmail, kinds, data }, null, 1));

  if (!doSubmit) continue;
  if (blockers.length) {
    row.submit = "bỏ qua (có câu không gửi hộ được)";
    continue;
  }
  if (askEmail) answers.append("emailAddress", "test@fillback.vn");
  answers.append("fvv", "1");
  answers.append("pageHistory", Array.from({ length: sections }, (_, i) => i).join(","));
  if (fbzx) {
    answers.append("fbzx", fbzx);
    answers.append("partialResponse", JSON.stringify([null, null, fbzx]));
  }
  const action = finalUrl.replace(/\/viewform.*$/, "/formResponse");
  const post = await fetch(action, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded", "user-agent": UA },
    body: answers.toString(),
  });
  const body = await post.text();
  writeFileSync(`kiem-tra-form/${tag}-gui-thu.html`, body);
  // Trang xác nhận của Google có thể vẫn chứa FB_PUBLIC_LOAD_DATA_, nên dò dấu hiệu cụ thể
  const okMark = /freebirdFormviewerViewResponseConfirmationMessage|đã được ghi lại|has been recorded|vHW8K|Gửi câu trả lời khác|Submit another response/i.test(body);
  const errTitles = [...body.matchAll(/aria-label="([^"]{3,120})"[^>]*aria-invalid="true"/g)].map((x) => x[1]);
  const reqMark = /câu hỏi bắt buộc|required question/i.test(body);
  const ok = post.status === 200 && (okMark || !/FB_PUBLIC_LOAD_DATA_/.test(body));
  row.submit = ok
    ? "✅ Google đã nhận (mở tab Câu trả lời để xem dòng Fillback test)"
    : `❌ chưa nhận (HTTP ${post.status}${reqMark ? ", Google báo thiếu câu bắt buộc" : ""}${errTitles.length ? `, câu lỗi: ${errTitles.slice(0, 3).join(" / ")}` : ""})`;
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
  "Gửi lại cả thư mục kiem-tra-form/ (file .md, các file form-N.html và form-N-gui-thu.html).",
].join("\n");
writeFileSync("kiem-tra-form/ket-qua.md", md);
console.log("\n" + md);
