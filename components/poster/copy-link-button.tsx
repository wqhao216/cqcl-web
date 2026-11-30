"use client";

import { useState } from "react";

// Bấm là sao chép link trang chia sẻ /s/[slug] để gửi bạn bè, nhóm Facebook, Zalo.
export function CopyLinkButton({ slug }: { slug: string }) {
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
    <button type="button" onClick={copy} className="press rounded-lg border border-border px-3 py-1.5 text-sm text-foreground">
      {copied ? "Đã sao chép ✓" : "Sao chép link"}
    </button>
  );
}
