// Batch EX1: người quản trị tải dữ liệu ở trang /admin.
// GET /api/admin/export?kind=<một trong 9 loại | all>&scope=<real | all>
// Một loại: trả 1 file CSV. kind=all: gọi lần lượt 9 loại rồi gói thành 1 file ZIP kèm file đọc tôi và mô tả cột.
// Quyền do hàm public.fn_admin_export kiểm (fn__require_admin), route chỉ chuyển lỗi thành câu dễ hiểu.
// Không đặt `export const dynamic`: dự án bật cacheComponents (Next 16) nên cấu hình này bị bỏ; route GET
// đọc cookie đăng nhập nên luôn chạy lúc có yêu cầu.
import { NextResponse } from "next/server";
import { EXPORT_DEFS, EXPORT_KINDS, dictionaryCsv, isExportKind, readmeText, stamp } from "@/lib/admin-export";
import { toCsv, type CsvCell } from "@/lib/csv";
import { makeZip, type ZipEntry } from "@/lib/zip";
import { createClient } from "@/lib/supabase/server";

export const maxDuration = 30;

type ExportResult = {
  kind: string;
  scope: string;
  generated_at: string;
  columns: string[];
  rows: CsvCell[][];
  truncated: boolean;
};

type Supabase = Awaited<ReturnType<typeof createClient>>;

class ExportError extends Error {
  constructor(
    message: string,
    readonly status: number,
  ) {
    super(message);
  }
}

async function fetchKind(supabase: Supabase, kind: string, scope: "real" | "all"): Promise<ExportResult> {
  const { data, error } = await supabase.rpc("fn_admin_export", { p_kind: kind, p_scope: scope });
  if (error) {
    // Batch B2 đổi mã lỗi PT… thành FB…; nhận cả hai cho chắc.
    if (error.code === "FB015" || error.code === "PT015" || /NOT_ADMIN/.test(error.message ?? "")) {
      throw new ExportError("Chỉ người quản trị mới xuất được dữ liệu.", 403);
    }
    throw new ExportError(error.message || "Không xuất được dữ liệu.", 500);
  }
  const result = data as unknown as ExportResult | null;
  if (!result || !Array.isArray(result.columns) || !Array.isArray(result.rows)) {
    throw new ExportError("Dữ liệu xuất không đúng dạng.", 500);
  }
  return result;
}

function vnTime(date: Date): string {
  return new Intl.DateTimeFormat("sv-SE", {
    timeZone: "Asia/Ho_Chi_Minh",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
    hourCycle: "h23",
  }).format(date);
}

export async function GET(request: Request) {
  const supabase = await createClient();
  const { data: auth } = await supabase.auth.getUser();
  if (!auth.user) return NextResponse.json({ error: "Bạn cần đăng nhập." }, { status: 401 });

  const params = new URL(request.url).searchParams;
  const kind = params.get("kind") ?? "";
  const scope: "real" | "all" = params.get("scope") === "all" ? "all" : "real";
  if (kind !== "all" && !isExportKind(kind)) {
    return NextResponse.json({ error: "Loại dữ liệu không hợp lệ." }, { status: 400 });
  }

  const now = new Date();
  const mark = stamp(now);

  try {
    if (kind !== "all") {
      const result = await fetchKind(supabase, kind, scope);
      const headers: Record<string, string> = {
        "Content-Type": "text/csv; charset=utf-8",
        "Content-Disposition": `attachment; filename="fillback_${EXPORT_DEFS[kind].file}_${mark}.csv"`,
        "Cache-Control": "no-store",
      };
      if (result.truncated) headers["X-Export-Truncated"] = "1";
      return new Response(toCsv(result.columns, result.rows), { status: 200, headers });
    }

    // Gọi tuần tự để không dồn 9 truy vấn nặng cùng lúc lên database.
    const files: ZipEntry[] = [];
    const summary: { name: string; rows: number; truncated?: boolean }[] = [];
    let anyTruncated = false;
    for (const k of EXPORT_KINDS) {
      const result = await fetchKind(supabase, k, scope);
      const def = EXPORT_DEFS[k];
      const name = `${def.order}_${def.file}.csv`;
      files.push({ name, data: toCsv(result.columns, result.rows) });
      summary.push({ name, rows: result.rows.length, truncated: result.truncated });
      if (result.truncated) anyTruncated = true;
    }
    const zip = makeZip(
      [
        { name: "00_doc_toi.txt", data: readmeText({ scope, generatedAt: vnTime(now), files: summary }) },
        { name: "00_mo_ta_cot.csv", data: dictionaryCsv() },
        ...files,
      ],
      // makeZip ghi giờ theo các trường UTC; cộng 7 giờ để giờ file trong ZIP là giờ Việt Nam.
      new Date(now.getTime() + 7 * 60 * 60 * 1000),
    );
    const headers: Record<string, string> = {
      "Content-Type": "application/zip",
      "Content-Disposition": `attachment; filename="fillback_tat_ca_${mark}.zip"`,
      "Cache-Control": "no-store",
    };
    if (anyTruncated) headers["X-Export-Truncated"] = "1";
    // new Uint8Array(zip) chép sang ArrayBuffer thường để TypeScript nhận làm BlobPart (không dùng `as any`).
    return new Response(new Blob([new Uint8Array(zip)], { type: "application/zip" }), { status: 200, headers });
  } catch (e) {
    if (e instanceof ExportError) return NextResponse.json({ error: e.message }, { status: e.status });
    return NextResponse.json({ error: (e as Error).message || "Không xuất được dữ liệu." }, { status: 500 });
  }
}
