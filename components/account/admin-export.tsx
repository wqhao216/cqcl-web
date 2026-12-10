"use client";
// Batch EX1: nút "Xuất dữ liệu" nhỏ ở góc trên trang Quản trị, bấm mở danh sách 9 loại CSV.
// Mỗi mục tải 1 file từ /api/admin/export, số liệu lấy ngay lúc bấm.
import { ChevronDown, Download } from "lucide-react";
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
  return (
    <DropdownMenu>
      <DropdownMenuTrigger asChild>
        <Button variant="outline" size="sm">
          <Download />
          Xuất dữ liệu
          <ChevronDown />
        </Button>
      </DropdownMenuTrigger>
      <DropdownMenuContent align="end" className="w-64">
        <DropdownMenuLabel className="text-xs font-normal text-muted-foreground">
          Tải file CSV, số liệu lúc bấm
        </DropdownMenuLabel>
        <DropdownMenuSeparator />
        {EXPORT_KINDS.map((k) => (
          <DropdownMenuItem key={k.kind} asChild>
            <a href={`/api/admin/export?kind=${k.kind}`} download title={k.note} className="cursor-pointer">
              {k.label}
            </a>
          </DropdownMenuItem>
        ))}
      </DropdownMenuContent>
    </DropdownMenu>
  );
}
