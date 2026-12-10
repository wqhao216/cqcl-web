// Batch EX1: ghi CSV cho file xuất dữ liệu quản trị.
// UTF-8 có BOM để Excel và Google Sheets đọc đúng tiếng Việt, xuống dòng CRLF theo RFC 4180.
export type CsvCell = string | number | boolean | null;

const BOM = "﻿";

/** Chống chèn công thức: ô chữ bắt đầu bằng = + - @ hoặc ký tự điều khiển thì thêm dấu ' phía trước. Số và boolean giữ nguyên. */
function guard(v: string): string {
  return /^[=+\-@\t\r]/.test(v) ? `'${v}` : v;
}

function cell(v: CsvCell | undefined): string {
  if (v === null || v === undefined) return "";
  if (typeof v === "number") return Number.isFinite(v) ? String(v) : "";
  if (typeof v === "boolean") return v ? "TRUE" : "FALSE";
  const s = guard(v);
  return /[",\r\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
}

export function toCsv(columns: string[], rows: CsvCell[][]): string {
  const lines = [columns.map((c) => cell(c)).join(",")];
  for (const r of rows) lines.push(r.map((c) => cell(c)).join(","));
  return BOM + lines.join("\r\n") + "\r\n";
}
