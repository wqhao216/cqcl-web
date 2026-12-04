// Thử robot Google Form bằng ĐÚNG code robot của app (scripts/robot-lib.mjs sinh từ lib/google-forms.ts).
// Chạy trên máy mình, cần mạng tới Google và file khóa JSON của tài khoản robot.
//
//   node scripts/check-robot.mjs ~/fillback-robot.json "<link CHỈNH SỬA của form TEST>"
//
// Script sẽ: (1) đăng nhập bằng khóa robot, (2) đọc form và THÊM câu "Mã Fillback" vào cuối form,
// (3) in link điền sẵn có mã thử, (4) chờ bạn mở link, điền và gửi, (5) đọc lại câu trả lời, kiểm tra
// robot tìm đúng mã và ghép đúng câu trả lời với từng câu hỏi.
// CHỈ dùng với form TEST hoặc bản sao: script thêm thật 1 câu hỏi vào form.
// KHÔNG đưa file khóa vào thư mục repo, KHÔNG gửi file khóa hay chụp màn hình nội dung của nó.

import { readFileSync, mkdirSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";

const [keyPathArg, editUrl] = process.argv.slice(2);
if (!keyPathArg || !editUrl || !/^https:\/\//.test(editUrl)) {
  console.log('Cách dùng: node scripts/check-robot.mjs ~/fillback-robot.json "https://docs.google.com/forms/d/…/edit"');
  process.exit(1);
}
const keyPath = keyPathArg.replace(/^~(?=\/)/, homedir());
if (keyPath.startsWith(process.cwd())) {
  console.log("⚠️ File khóa đang nằm trong thư mục repo. Chuyển nó ra ngoài (ví dụ ~/fillback-robot.json) rồi chạy lại.");
  process.exit(1);
}
let key;
try {
  key = JSON.parse(readFileSync(keyPath, "utf8"));
} catch {
  console.log(`❌ Không đọc được file khóa: ${keyPath}`);
  process.exit(1);
}
if (!key.client_email || !key.private_key) {
  console.log("❌ File này không phải khóa tài khoản dịch vụ (thiếu client_email hoặc private_key).");
  process.exit(1);
}
process.env.GOOGLE_SA_EMAIL = key.client_email;
process.env.GOOGLE_SA_PRIVATE_KEY = key.private_key;

const { connectForm, listCodes, parseEditFormId } = await import("./robot-lib.mjs");

const lines = [];
const log = (s = "") => { console.log(s); lines.push(s); };
const save = () => {
  mkdirSync("kiem-tra-form", { recursive: true });
  writeFileSync("kiem-tra-form/robot-ket-qua.md", lines.join("\n") + "\n");
};
const explain = (msg) => {
  if (msg === "NO_ACCESS") return "Robot chưa vào được form: thêm email robot làm cộng tác viên với quyền CHỈNH SỬA (nút ⋮ → Thêm cộng tác viên).";
  if (msg === "NOT_PUBLISHED") return "Form chưa xuất bản: bấm Xuất bản trong Google Form rồi chạy lại.";
  if (msg === "NOT_ACCEPTING") return "Form đang tắt nhận câu trả lời: bật lại rồi chạy lại.";
  if (/GOOGLE_AUTH/.test(msg)) return `Khóa robot không hợp lệ (${msg}). Tạo khóa JSON mới rồi thử lại.`;
  if (/has not been used|is disabled|SERVICE_DISABLED/i.test(msg)) return "Chưa bật Google Forms API cho dự án Google Cloud. Bật API rồi chờ 1–2 phút.";
  return msg;
};

log(`# Thử robot · ${new Date().toLocaleString("vi-VN")}`);
log(`Robot: ${key.client_email}`);

const formId = parseEditFormId(editUrl);
if (!formId) {
  log("❌ Cần link CHỈNH SỬA form (docs.google.com/forms/d/…/edit), không phải link gửi người điền (…/d/e/…/viewform).");
  save();
  process.exit(1);
}

let c;
try {
  c = await connectForm(formId);
} catch (e) {
  log(`❌ Kết nối: ${explain(e.message)}`);
  save();
  process.exit(1);
}
log(`✅ Kết nối được: "${c.title}" · ${c.questionCount} câu · ~${c.estimatedMinutes} phút`);
log(c.added ? "✅ Đã thêm câu \"Mã Fillback\" vào cuối form" : "✅ Form đã có sẵn câu \"Mã Fillback\"");
log(`   ${c.items.length} câu làm câu bẫy được (trắc nghiệm, hộp kiểm, thang điểm, lưới)`);

const code = `FBTEST${Math.random().toString(36).slice(2, 7).toUpperCase()}`;
const link = c.prefillUrl.replace("CQCLCODE", code);
log("");
log(`👉 Mở link này, điền form (chọn đáp án gì cũng được), KHÔNG sửa ô "Mã Fillback", rồi bấm Gửi:`);
log(link);
log("");
log(`Robot sẽ tìm mã ${code} trong câu trả lời, tối đa 10 phút (Ctrl+C để dừng)...`);
save();

const started = new Date(Date.now() - 60_000).toISOString();
let found = null;
for (let i = 0; i < 60 && !found; i++) {
  await new Promise((r) => setTimeout(r, 10_000));
  try {
    const rows = await listCodes(c.formId, c.questionId, started);
    found = rows.find((r) => r.code === code) ?? null;
    if (!found && rows.length && i % 3 === 0) console.log(`  …thấy ${rows.length} câu trả lời có mã, chưa thấy ${code}`);
  } catch (e) {
    log(`❌ Đọc câu trả lời: ${explain(e.message)}`);
    save();
    process.exit(1);
  }
  if (!found && i % 6 === 5) console.log(`  …vẫn đang chờ (${(i + 1) * 10} giây)`);
}

if (!found) {
  log(`❌ Sau 10 phút robot chưa thấy mã ${code}.`);
  log("   Kiểm tra: đã bấm Gửi chưa; ô Mã Fillback có giữ nguyên mã không. Nếu đã gửi đúng mà vẫn không thấy → link điền sẵn sai chỗ (entry), gửi anh file robot-ket-qua.md.");
  save();
  process.exit(1);
}

log(`✅ Robot tìm thấy mã ${code} (gửi lúc ${new Date(found.submittedAt).toLocaleString("vi-VN")})`);

// Kiểm tra ghép câu trả lời với câu hỏi: mỗi câu robot chấm được phải có câu trả lời đúng mã entry
const entries = new Map();
for (const it of c.items) {
  if (it.entry) entries.set(it.entry, it.title);
  for (const r of it.rows ?? []) entries.set(r.entry, `${it.title} › ${r.label}`);
}
let matched = 0;
log("");
log("Robot đọc được (so với những gì bạn vừa chọn):");
for (const [entry, title] of entries) {
  const a = found.answers[entry];
  if (a?.length) matched += 1;
  log(`  ${a?.length ? "✓" : "·"} ${String(title).slice(0, 60)}: ${a?.length ? a.join(", ") : "(không có câu trả lời)"}`);
}
log("");
if (entries.size === 0) log("ℹ️ Form không có câu trắc nghiệm/thang điểm nên không kiểm tra được phần câu bẫy.");
else if (matched > 0) log(`✅ Ghép đúng ${matched}/${entries.size} câu chấm được. Nếu các đáp án trên khớp với lựa chọn của bạn → robot chạy đúng.`);
else log("❌ Không ghép được câu trả lời nào với câu hỏi → gửi anh file robot-ket-qua.md.");
log("");
log("Xong. Bạn có thể xóa câu \"Mã Fillback\" và câu trả lời thử khỏi form test.");
save();
