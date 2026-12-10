// Batch EX1: tải CSV dữ liệu quản trị, số liệu lấy realtime lúc bấm.
// GET /api/admin/export?kind=summary|users|surveys|turns|transactions|disputes|orders|feedback|audit
// Dùng phiên đăng nhập của người bấm (không dùng khóa service role): fn_admin_export tự kiểm tra
// quyền quản trị, người thường gọi sẽ nhận 403. Có BOM UTF-8 để Excel hiện đúng tiếng Việt.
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

function cell(v: unknown): string {
  if (v === null || v === undefined) return "";
  let s: string;
  if (typeof v === "boolean") s = v ? "có" : "không";
  else if (typeof v === "object") s = JSON.stringify(v);
  else s = String(v);
  if (typeof v === "string" && ISO_TIME.test(v)) s = vnTime(v);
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

async function summaryRows(supabase: Awaited<ReturnType<typeof createClient>>): Promise<Row[]> {
  const metrics = await rpc<Row>(supabase, "fn_admin_metrics");
  // Database chưa chạy migration CQ1 thì bỏ phần Có qua có lại
  const recip = await rpc<Row>(supabase, "fn_admin_reciprocity_stats").catch(() => null);
  const out: Row[] = [];
  flatten(metrics, "Chung", [], out, true);
  if (recip) flatten({ reciprocity: recip }, "Chung", [], out, true);
  return out;
}

export async function GET(request: Request) {
  const kind = new URL(request.url).searchParams.get("kind") as ExportKind | null;
  const def = EXPORT_KINDS.find((k) => k.kind === kind);
  if (!def) return NextResponse.json({ error: "Loại dữ liệu không hợp lệ." }, { status: 400 });

  const supabase = await createClient();
  const { data: auth } = await supabase.auth.getUser();
  if (!auth.user) return NextResponse.json({ error: "Bạn cần đăng nhập." }, { status: 401 });

  let rows: Row[];
  try {
    rows = def.kind === "summary" ? await summaryRows(supabase) : await rpc<Row[]>(supabase, "fn_admin_export", { p_kind: def.kind });
  } catch (e) {
    const forbidden = e instanceof RpcError && e.code === "FB015";
    return NextResponse.json({ error: (e as Error).message }, { status: forbidden ? 403 : 500 });
  }

  const header = def.columns.map(([, label]) => cell(label)).join(",");
  const lines = rows.map((r) =>
    def.columns
      .map(([key]) => {
        const v = r[key];
        return cell(key === "status" && def.status && typeof v === "string" ? (def.status[v] ?? v) : v);
      })
      .join(","),
  );
  const csv = "﻿" + [header, ...lines].join("\r\n") + "\r\n";

  const stamp = new Date().toLocaleString("sv-SE", { timeZone: TZ }).replace(/[: ]/g, "-").slice(0, 16);
  return new NextResponse(csv, {
    headers: {
      "Content-Type": "text/csv; charset=utf-8",
      "Content-Disposition": `attachment; filename="fillback-${def.kind}-${stamp}.csv"`,
      "Cache-Control": "no-store",
    },
  });
}
