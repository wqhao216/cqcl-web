// Batch SG1: sinh lại scripts/relay-lib.mjs từ đúng code của app, để scripts/check-form.mjs và
// scripts/check-form-images.mjs kiểm tra bằng ĐÚNG bộ đọc và gửi hộ Google Form mà app đang chạy.
//
//   node scripts/gen-relay-lib.mjs
//
// Chạy lại mỗi khi sửa lib/form-schema.ts, lib/fill-mode.ts, lib/gform-public.ts hoặc lib/gform-sections.ts.
// Cách làm: bỏ kiểu TypeScript của từng file (typescript.transpileModule), bỏ các dòng import "@/lib/…"
// (mọi file nằm chung một file .mjs nên tên dùng trực tiếp), rồi nối theo thứ tự phụ thuộc.
import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import ts from "typescript";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const FILES = ["lib/form-schema.ts", "lib/fill-mode.ts", "lib/gform-public.ts", "lib/gform-sections.ts"];

const parts = [
  "// TỰ SINH bằng scripts/gen-relay-lib.mjs từ " + FILES.join(" + ") + " (đúng bộ đọc và gửi hộ của app). Đừng sửa tay.",
  "// Dùng cho scripts/check-form.mjs, scripts/check-form-images.mjs chạy thử trên máy có mạng tới Google.",
];

for (const file of FILES) {
  const src = readFileSync(join(root, file), "utf8")
    // import từ file khác trong lib (một dòng): tên đã có sẵn trong file gộp
    .replace(/^import\s+(?:type\s+)?\{[^}]*\}\s+from\s+"@\/lib\/[^"]+";\s*$/gm, "")
    // xuất lại tên lấy từ file khác (export { READ_REASON }; export type { FillMode };)
    .replace(/^export\s+(?:type\s+)?\{[^}]*\};\s*$/gm, "");
  if (/from\s+"@\//.test(src)) throw new Error(`${file}: còn import "@/..." nhiều dòng, sửa gen-relay-lib.mjs`);
  const out = ts.transpileModule(src, {
    fileName: file,
    compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.ESNext, removeComments: false },
  }).outputText;
  parts.push(`// ---- ${file} ----`, out.replace(/^export \{\};\s*$/gm, "").trim());
}

writeFileSync(join(root, "scripts/relay-lib.mjs"), parts.join("\n") + "\n");
console.log("Đã sinh scripts/relay-lib.mjs từ", FILES.join(", "));
