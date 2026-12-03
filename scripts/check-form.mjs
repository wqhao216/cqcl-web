// Kiểm tra Fillback có đọc được và gửi hộ được một Google Form không.
// Cách chạy (trong thư mục dự án):
//   node scripts/check-form.mjs "<link Google Form>"           → chỉ đọc, không gửi gì
//   node scripts/check-form.mjs "<link Google Form>" --submit  → gửi THỬ 1 câu trả lời (chỉ dùng form test!)
// Kết quả đọc được lưu vào form-dump.json để gửi lại cho anh.

import { writeFileSync } from "node:fs";

const TYPE = {
  0: "Trả lời ngắn", 1: "Đoạn văn", 2: "Trắc nghiệm (chọn 1)", 3: "Danh sách thả xuống",
  4: "Hộp kiểm (chọn nhiều)", 5: "Thang điểm", 6: "Tiêu đề/mô tả", 7: "Lưới",
  8: "Phần mới (section)", 9: "Ngày", 10: "Giờ", 11: "Hình ảnh", 12: "Video",
  13: "Tải tệp lên", 18: "Đánh giá sao",
};

const link = process.argv[2];
const doSubmit = process.argv.includes("--submit");
if (!link) {
  console.log('Cách dùng: node scripts/check-form.mjs "<link Google Form>" [--submit]');
  process.exit(1);
}

const UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124 Safari/537.36";

const res = await fetch(link, { redirect: "follow", headers: { "user-agent": UA, "accept-language": "vi,en;q=0.8" } });
const finalUrl = res.url;
console.log("Link cuối:", finalUrl, "· HTTP", res.status);
if (/accounts\.google\.com|ServiceLogin/.test(finalUrl)) {
  console.log("❌ Form bắt đăng nhập Google → không gửi hộ được, phải dùng robot.");
  process.exit(0);
}
const html = await res.text();
const m = html.match(/FB_PUBLIC_LOAD_DATA_\s*=\s*([\s\S]*?);\s*<\/script>/);
if (!m) {
  console.log("❌ Không tìm thấy dữ liệu form trong trang. Gửi anh ảnh chụp dòng này.");
  writeFileSync("form-page.html", html);
  process.exit(0);
}
const data = JSON.parse(m[1]);
const fbzx = html.match(/name="fbzx"\s+value="([^"]+)"/)?.[1] ?? null;
const askEmail = /name="emailAddress"/.test(html) || /"emailAddress"/.test(html);
const imgs = [...html.matchAll(/https:\/\/lh\d+(?:-[a-z]+)?\.googleusercontent\.com\/[^"'\s\\)]+/g)].map((x) => x[0]);

const items = data?.[1]?.[1] ?? [];
console.log("\nTên form:", data?.[1]?.[8] ?? data?.[3]);
console.log("Số mục:", items.length, "· fbzx:", fbzx ? "có" : "không", "· hỏi email:", askEmail ? "có" : "không", "· ảnh tìm thấy:", new Set(imgs).size);
console.log("");

let sections = 1;
const answers = new URLSearchParams();
let unsupported = [];
for (const it of items) {
  const [, title, , type, entries] = it;
  const name = TYPE[type] ?? `Loại ${type} (chưa biết)`;
  if (type === 8) sections++;
  const req = entries?.some((e) => e?.[2] === 1) ? " *bắt buộc*" : "";
  const opts = entries?.[0]?.[1]?.map((o) => o?.[0]).filter((x) => x !== null && x !== undefined) ?? [];
  console.log(`- [${name}]${req} ${String(title ?? "").slice(0, 70)}`);
  if (opts.length) console.log(`    lựa chọn: ${opts.slice(0, 6).join(" | ")}${opts.length > 6 ? " …" : ""}`);
  if (type === 7) console.log(`    số hàng: ${entries.length}`);
  if (type === 13) unsupported.push("Tải tệp lên");

  // Câu trả lời thử cho chế độ --submit
  if (!entries) continue;
  for (const e of entries) {
    const id = e?.[0];
    if (!id) continue;
    const first = e?.[1]?.find((o) => o?.[0])?.[0];
    if (type === 0 || type === 1) answers.append(`entry.${id}`, "Fillback test");
    else if ([2, 3, 4, 5, 7, 18].includes(type) && first) answers.append(`entry.${id}`, first);
    else if (type === 9) {
      answers.append(`entry.${id}_year`, "2026"); answers.append(`entry.${id}_month`, "12"); answers.append(`entry.${id}_day`, "3");
    } else if (type === 10) {
      answers.append(`entry.${id}_hour`, "10"); answers.append(`entry.${id}_minute`, "00");
    }
  }
}
console.log("\nSố phần (section):", sections);
if (unsupported.length) console.log("⚠️ Có câu không gửi hộ được:", [...new Set(unsupported)].join(", "));

writeFileSync("form-dump.json", JSON.stringify({ finalUrl, fbzx, askEmail, imgs: [...new Set(imgs)].slice(0, 20), data }, null, 1));
console.log("\n✅ Đọc được form. Đã lưu form-dump.json — gửi file này cho anh.");

if (!doSubmit) process.exit(0);

const action = finalUrl.replace(/\/viewform.*$/, "/formResponse");
if (askEmail) answers.append("emailAddress", "test@fillback.vn");
answers.append("fvv", "1");
answers.append("pageHistory", Array.from({ length: sections }, (_, i) => i).join(","));
if (fbzx) {
  answers.append("fbzx", fbzx);
  answers.append("partialResponse", JSON.stringify([null, null, fbzx]));
}
const post = await fetch(action, {
  method: "POST",
  headers: { "content-type": "application/x-www-form-urlencoded", "user-agent": UA },
  body: answers.toString(),
});
const body = await post.text();
const ok = post.status === 200 && !/FB_PUBLIC_LOAD_DATA_/.test(body);
console.log("\nGửi thử:", action, "· HTTP", post.status);
console.log(ok ? "✅ Gửi hộ THÀNH CÔNG — mở Google Form xem tab Câu trả lời có thêm 1 dòng 'Fillback test' không."
               : "❌ Gửi hộ chưa được. Gửi anh ảnh chụp kết quả này.");
