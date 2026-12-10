"use client";

// Batch EX1: nút "Xuất dữ liệu" ở đầu trang Quản trị. Tải 1 file CSV cho từng loại hoặc 1 file ZIP gồm cả 9 loại
// qua /api/admin/export. Tải bằng fetch rồi Blob để lỗi (401, 403, 500) hiện thành dòng báo lỗi ngay dưới nút.
import { useState } from "react";
import { ChevronDown, Download, Loader2 } from "lucide-react";
import {
  DropdownMenu,
  DropdownMenuCheckboxItem,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuLabel,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
} from "@/components/ui/dropdown-menu";
import { EXPORT_DEFS, EXPORT_KINDS } from "@/lib/admin-export";

const ITEM = "min-h-11 cursor-pointer px-3 text-sm";

export function AdminExportMenu() {
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [note, setNote] = useState<string | null>(null);
  const [includeAll, setIncludeAll] = useState(false);

  async function download(kind: string) {
    setBusy(kind);
    setError(null);
    setNote(null);
    try {
      const res = await fetch(`/api/admin/export?kind=${kind}&scope=${includeAll ? "all" : "real"}`, { cache: "no-store" });
      if (!res.ok) {
        const j = (await res.json().catch(() => null)) as { error?: string } | null;
        throw new Error(j?.error ?? "Không xuất được dữ liệu. Em thử lại sau ít phút.");
      }
      const blob = await res.blob();
      const name = /filename="([^"]+)"/.exec(res.headers.get("Content-Disposition") ?? "")?.[1] ?? `fillback_${kind}.csv`;
      const href = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = href;
      a.download = name;
      document.body.appendChild(a);
      a.click();
      a.remove();
      setTimeout(() => URL.revokeObjectURL(href), 10000);
      if (res.headers.get("X-Export-Truncated") === "1") setNote("File đã bị cắt ở 20.000 dòng.");
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(null);
    }
  }

  return (
    <div className="flex max-w-full flex-col items-start gap-1">
      <DropdownMenu>
        <DropdownMenuTrigger asChild>
          <button
            type="button"
            disabled={busy !== null}
            className="press inline-flex h-10 max-w-full shrink-0 items-center gap-2 rounded-full border border-border bg-card px-5 text-sm font-semibold disabled:opacity-50"
          >
            {busy ? (
              <Loader2 className="size-4 shrink-0 animate-spin" aria-hidden />
            ) : (
              <Download className="size-4 shrink-0" aria-hidden />
            )}
            <span className="truncate">{busy ? "Đang tạo file…" : "Xuất dữ liệu"}</span>
            {!busy && <ChevronDown className="size-4 shrink-0 opacity-60" aria-hidden />}
          </button>
        </DropdownMenuTrigger>
        <DropdownMenuContent align="start" className="w-[min(20rem,calc(100vw-2rem))] rounded-2xl p-1.5">
          <DropdownMenuLabel className="px-3 text-xs font-medium text-muted-foreground">
            Tải file CSV, số liệu lúc bấm
          </DropdownMenuLabel>
          {EXPORT_KINDS.map((k) => (
            <DropdownMenuItem key={k} className={ITEM} onSelect={() => void download(k)}>
              {EXPORT_DEFS[k].label}
            </DropdownMenuItem>
          ))}
          <DropdownMenuSeparator />
          <DropdownMenuItem className={`${ITEM} font-semibold`} onSelect={() => void download("all")}>
            Tải tất cả (.zip)
          </DropdownMenuItem>
          <DropdownMenuSeparator />
          <DropdownMenuCheckboxItem
            checked={includeAll}
            onCheckedChange={(v) => setIncludeAll(v === true)}
            onSelect={(e) => e.preventDefault()}
            className="min-h-11 cursor-pointer text-sm"
          >
            Gồm cả tài khoản nhóm, tài khoản test, form seed
          </DropdownMenuCheckboxItem>
          <p className="px-3 pb-1.5 pt-2 text-xs text-muted-foreground">
            File có dữ liệu cá nhân (không có email), đừng đăng công khai.
          </p>
        </DropdownMenuContent>
      </DropdownMenu>
      {error && (
        <p role="alert" className="max-w-[20rem] text-xs text-destructive">
          {error}
        </p>
      )}
      {note && <p className="max-w-[20rem] text-xs text-muted-foreground">{note}</p>}
    </div>
  );
}
