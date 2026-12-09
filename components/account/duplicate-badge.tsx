"use client";

// Batch FD1: nhãn "Trùng link với N form khác" cho quản trị (khối "Tất cả form" và thẻ duyệt form).
// Bấm nhãn thì mở danh sách form trùng: tiêu đề, người đăng, trạng thái. Dữ liệu từ fn_admin_list_surveys.duplicates,
// chỉ quản trị đọc được (hàm gọi fn__require_admin).
import { useState } from "react";
import { SURVEY_STATUS } from "@/lib/cqcl";
import type { AdminDuplicate } from "@/lib/admin-surveys";

export function DuplicateBadge({ id, items }: { id: string; items: AdminDuplicate[] }) {
  const [open, setOpen] = useState(false);
  if (!items.length) return null;
  const listId = `dup-${id}`;
  return (
    <span className="inline-flex flex-col gap-1.5">
      <button
        type="button"
        aria-expanded={open}
        aria-controls={listId}
        onClick={() => setOpen((v) => !v)}
        className="press t-cap inline-flex w-fit items-center rounded-full bg-warning-soft px-2.5 py-0.5 font-semibold"
      >
        Trùng link với {items.length} form khác {open ? "▴" : "▾"}
      </button>
      {open && (
        <ul id={listId} className="t-foot space-y-1 rounded-2xl bg-muted/60 px-3.5 py-2.5">
          {items.map((d) => (
            <li key={d.id}>
              <b className="text-foreground">{d.title || "Form không có tiêu đề"}</b> · {d.poster_email} ·{" "}
              {SURVEY_STATUS[d.status] ?? d.status}
            </li>
          ))}
        </ul>
      )}
    </span>
  );
}
