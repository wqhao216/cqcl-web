"use client";
// Batch EX1: nút "Xuất dữ liệu" nhỏ ở góc trên trang Quản trị, bấm mở danh sách:
// "Toàn bộ dữ liệu" (1 file Excel, mỗi loại 1 trang tính) và 9 loại CSV riêng.
// Tải bằng fetch: lỗi (chưa chạy migration, không phải quản trị...) thì hiện chữ báo lỗi
// ngay dưới nút thay vì để trình duyệt tải về một file hỏng.
import { useState } from "react";
import { ChevronDown, Download, Loader2 } from "lucide-react";
import { Button } from "@/components/ui/button";
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuLabel,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
} from "@/components/ui/dropdown-menu";
import { EXPORT_KINDS } from "@/lib/admin-export";

export function AdminExport() {
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  async function download(kind: string) {
    setBusy(kind);
    setError(null);
    try {
      const res = await fetch(`/api/admin/export?kind=${kind}`, { cache: "no-store" });
      if (!res.ok) {
        const body = (await res.json().catch(() => null)) as { error?: string } | null;
        throw new Error(body?.error ?? `Lỗi ${res.status}`);
      }
      const name = /filename="([^"]+)"/.exec(res.headers.get("Content-Disposition") ?? "")?.[1] ?? `fillback-${kind}`;
      const url = URL.createObjectURL(await res.blob());
      const a = document.createElement("a");
      a.href = url;
      a.download = name;
      a.click();
      URL.revokeObjectURL(url);
    } catch (e) {
      setError(`Chưa tải được: ${(e as Error).message}`);
    } finally {
      setBusy(null);
    }
  }

  return (
    <div className="flex flex-col items-end gap-1">
      <DropdownMenu>
        <DropdownMenuTrigger asChild>
          <Button variant="outline" size="sm" disabled={busy !== null}>
            {busy ? <Loader2 className="animate-spin" /> : <Download />}
            {busy ? "Đang tải..." : "Xuất dữ liệu"}
            <ChevronDown />
          </Button>
        </DropdownMenuTrigger>
        <DropdownMenuContent align="end" className="w-64">
          <DropdownMenuItem
            onSelect={() => download("all")}
            title="1 file Excel, mỗi loại dữ liệu 1 trang tính"
            className="cursor-pointer font-semibold"
          >
            Toàn bộ dữ liệu (1 file Excel)
          </DropdownMenuItem>
          <DropdownMenuSeparator />
          <DropdownMenuLabel className="text-xs font-normal text-muted-foreground">
            Từng loại (CSV), số liệu lúc bấm
          </DropdownMenuLabel>
          {EXPORT_KINDS.map((k) => (
            <DropdownMenuItem key={k.kind} onSelect={() => download(k.kind)} title={k.note} className="cursor-pointer">
              {k.label}
            </DropdownMenuItem>
          ))}
        </DropdownMenuContent>
      </DropdownMenu>
      {error && <p className="max-w-xs text-right text-xs text-destructive">{error}</p>}
    </div>
  );
}
