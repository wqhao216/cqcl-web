// Batch EX1: tải CSV dữ liệu quản trị, số liệu lấy realtime lúc bấm.
// GET /api/admin/export?kind=summary|users|surveys|turns|transactions|disputes|orders|feedback|audit
// GET /api/admin/export?kind=all : 1 file Excel (.xlsx), mỗi loại 1 trang tính, để gửi 1 file là đủ toàn bộ dữ liệu.
// Dùng phiên đăng nhập của người bấm (không dùng khóa service role): fn_admin_export tự kiểm tra
// quyền quản trị, người thường gọi sẽ nhận 403. Có BOM UTF-8 để Excel hiện đúng tiếng Việt.
import ExcelJS from "exceljs";
import { NextResponse } from "next/server";
import { rpc, RpcError } from "@/lib/cqcl";
import { EXPORT_KINDS, SUMMARY_LABELS, type ExportKind } from "@/lib/admin-export";
import { createClient } from "@/lib/supabase/server";

export const maxDuration = 60;

type Row = Record<string, unknown>;

const TZ = "Asia/Ho_Chi_Minh";
const ISO_TIME = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}/;

// Giờ trong database là UTC: đổi sang giờ VN dạng "2026-12-10 11:34:07" cho dễ đọc, Excel lọc được
function vnTime(v: string): string {
  const d = new Date(v);
  if (Number.isNaN(d.getTime())) return v;
  return d.toLocaleString("sv-SE", { timeZone: TZ });
}

// Giá trị hiển thị: số giữ là số, giờ đổi sang giờ VN, đúng/sai thành có/không, object thành JSON
function display(v: unknown): string | number {
  if (v === null || v === undefined) return "";
  if (typeof v === "number") return v;
  if (typeof v === "boolean") return v ? "có" : "không";
  if (typeof v === "object") return JSON.stringify(v);
  const s = String(v);
  return ISO_TIME.test(s) ? vnTime(s) : s;
}

function cell(v: unknown): string {
  let s = String(display(v));
  // Chặn công thức Excel lọt vào từ chữ người dùng nhập (tiêu đề form, ghi chú)
  if (/^[=+\-@\t\r]/.test(s) && typeof v === "string") s = `'${s}`;
  return /[",\r\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
}

const label = (k: string) => SUMMARY_LABELS[k] ?? k;

// "Số liệu tổng": trải phẳng JSON của fn_admin_metrics và fn_admin_reciprocity_stats thành dòng Nhóm, Chỉ số, Giá trị.
// Mảng theo ngày (daily, by_day) thành mỗi ngày mỗi chỉ số 1 dòng.
function flatten(obj: unknown, section: string, prefix: string[], out: Row[], top = false) {
  if (Array.isArray(obj)) {
    for (const d of obj as Row[]) {
      const { day, ...rest } = d;
      for (const [k, v] of Object.entries(rest)) out.push({ section, item: `${day} · ${label(k)}`, value: v });
    }
    return;
  }
  if (obj && typeof obj === "object") {
    for (const [k, v] of Object.entries(obj as Row)) {
      const isGroup = top && v !== null && typeof v === "object";
      flatten(v, isGroup ? label(k) : section, isGroup ? [] : [...prefix, label(k)], out);
    }
    return;
  }
  out.push({ section, item: prefix.join(" · "), value: obj });
}

async function summaryRows(supabase: Supa): Promise<Row[]> {
  const metrics = await rpc<Row>(supabase, "fn_admin_metrics");
  // Database chưa chạy migration CQ1 thì bỏ phần Có qua có lại
  const recip = await rpc<Row>(supabase, "fn_admin_reciprocity_stats").catch(() => null);
  const out: Row[] = [];
  flatten(metrics, "Chung", [], out, true);
  if (recip) flatten({ reciprocity: recip }, "Chung", [], out, true);
  return out;
}

type Def = (typeof EXPORT_KINDS)[number];
type Supa = Awaited<ReturnType<typeof createClient>>;

async function fetchRows(supabase: Supa, def: Def): Promise<Row[]> {
  return def.kind === "summary" ? summaryRows(supabase) : rpc<Row[]>(supabase, "fn_admin_export", { p_kind: def.kind });
}

// Đổi mã trạng thái sang chữ tiếng Việt (nếu loại đó có bảng đổi)
function value(def: Def, r: Row, key: string): unknown {
  const v = r[key];
  return key === "status" && def.status && typeof v === "string" ? (def.status[v] ?? v) : v;
}

function toCsv(def: Def, rows: Row[]): string {
  const header = def.columns.map(([, l]) => cell(l)).join(",");
  const lines = rows.map((r) => def.columns.map(([key]) => cell(value(def, r, key))).join(","));
  return "\uFEFF" + [header, ...lines].join("\r\n") + "\r\n";
}

async function toXlsx(supabase: Supa): Promise<ArrayBuffer> {
  const wb = new ExcelJS.Workbook();
  wb.creator = "Fillback";
  for (const def of EXPORT_KINDS) {
    // Database chưa chạy migration của loại nào thì trang đó ghi lỗi, các trang khác vẫn có
    const rows = await fetchRows(supabase, def).catch((e: Error) => e);
    const ws = wb.addWorksheet(def.label.slice(0, 31));
    if (rows instanceof Error) {
      ws.addRow([`Không lấy được dữ liệu: ${rows.message}`]);
      continue;
    }
    ws.addRow(def.columns.map(([, l]) => l)).font = { bold: true };
    // Chữ người dùng nhập ghi dạng chữ, không bao giờ thành công thức
    for (const r of rows) ws.addRow(def.columns.map(([key]) => display(value(def, r, key))));
    ws.views = [{ state: "frozen", ySplit: 1 }];
    ws.columns.forEach((c, i) => {
      c.width = Math.min(50, Math.max(10, def.columns[i][1].length + 2));
    });
  }
  return (await wb.xlsx.writeBuffer()) as ArrayBuffer;
}

export async function GET(request: Request) {
  const kind = new URL(request.url).searchParams.get("kind") as ExportKind | "all" | null;
  const def = EXPORT_KINDS.find((k) => k.kind === kind);
  if (!def && kind !== "all") return NextResponse.json({ error: "Loại dữ liệu không hợp lệ." }, { status: 400 });

  const supabase = await createClient();
  const { data: auth } = await supabase.auth.getUser();
  if (!auth.user) return NextResponse.json({ error: "Bạn cần đăng nhập." }, { status: 401 });

  const stamp = new Date().toLocaleString("sv-SE", { timeZone: TZ }).replace(/[: ]/g, "-").slice(0, 16);

  try {
    if (!def) {
      // Kiểm tra quyền quản trị trước khi gom file (người thường nhận 403 như các loại khác)
      await rpc(supabase, "fn_admin_export", { p_kind: "feedback" });
      const buf = await toXlsx(supabase);
      return new NextResponse(buf, {
        headers: {
          "Content-Type": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
          "Content-Disposition": `attachment; filename="fillback-toan-bo-${stamp}.xlsx"`,
          "Cache-Control": "no-store",
        },
      });
    }
    const rows = await fetchRows(supabase, def);
    return new NextResponse(toCsv(def, rows), {
      headers: {
        "Content-Type": "text/csv; charset=utf-8",
        "Content-Disposition": `attachment; filename="fillback-${def.kind}-${stamp}.csv"`,
        "Cache-Control": "no-store",
      },
    });
  } catch (e) {
    const forbidden = e instanceof RpcError && e.code === "FB015";
    return NextResponse.json({ error: (e as Error).message }, { status: forbidden ? 403 : 500 });
  }
}
