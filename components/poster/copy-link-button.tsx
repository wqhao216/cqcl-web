"use client";

import { useState } from "react";
import { cn } from "@/lib/utils";

// Bấm là sao chép link trang chia sẻ /s/[slug] để gửi bạn bè, nhóm Facebook, Zalo.
export function CopyLinkButton({ slug, className }: { slug: string; className?: string }) {
  const [copied, setCopied] = useState(false);

  async function copy() {
    const url = `${window.location.origin}/s/${slug}`;
    try {
      await navigator.clipboard.writeText(url);
    } catch {
      window.prompt("Sao chép link này:", url);
    }
    setCopied(true);
    setTimeout(() => setCopied(false), 2000);
  }

  return (
    <button
      type="button"
      onClick={copy}
      className={cn("press inline-flex h-9 items-center rounded-full border border-border bg-card px-4 text-[13px] font-semibold", className)}
    >
      {copied ? "Đã sao chép ✓" : "Sao chép link"}
    </button>
  );
}
