"use client";

// Batch NT1: lối vào hướng dẫn cài app.
// - InstallHintCard: thẻ gợi ý nhỏ trên /surveys (không phải hộp thoại chặn màn hình). Chỉ điện thoại, chưa mở dạng app.
//   "Để sau" ẩn 3 ngày (localStorage, lỗi thì coi như chưa ẩn).
// - InstallAppLink: dòng "Cài app và bật thông báo" ở Cài đặt và thanh bên máy tính. Ẩn khi đã mở dạng app và đã bật
//   thông báo trên thiết bị này.
import Link from "next/link";
import { useEffect, useState } from "react";
import { Icon } from "@/components/brand/icons";
import { isMobile, isStandalone, snooze, snoozed } from "@/lib/pwa";

const HINT_KEY = "fb:pwa-hint-until";
const THREE_DAYS = 3 * 24 * 3600 * 1000;

export function InstallHintCard() {
  const [show, setShow] = useState(false);
  useEffect(() => {
    // Chỉ biết thiết bị sau khi gắn vào trang
    setShow(isMobile() && !isStandalone() && !snoozed(HINT_KEY));
  }, []);
  if (!show) return null;
  return (
    <div className="flex flex-wrap items-center justify-between gap-x-4 gap-y-2 rounded-3xl border border-border bg-card px-5 py-4">
      <p className="t-sub flex min-w-0 flex-1 items-center gap-3">
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img src="/icons/icon-192.png" alt="" width={36} height={36} className="h-9 w-9 flex-none rounded-xl" />
        <span>Ghim Fillback ra màn hình chính để không lỡ lượt điền</span>
      </p>
      <span className="flex flex-none items-center gap-1">
        <button
          type="button"
          onClick={() => {
            snooze(HINT_KEY, THREE_DAYS);
            setShow(false);
          }}
          className="press h-10 rounded-full px-4 text-sm font-semibold text-muted-foreground"
        >
          Để sau
        </button>
        <Link href="/cai-app" className="press inline-flex h-10 items-center rounded-full bg-primary px-5 text-sm font-semibold text-primary-foreground">
          Xem cách
        </Link>
      </span>
    </div>
  );
}

/** Đã bật thông báo trên thiết bị này (quyền đã cho và có đăng ký đẩy). */
async function pushOnHere(): Promise<boolean> {
  try {
    if (typeof Notification === "undefined" || Notification.permission !== "granted") return false;
    const reg = await navigator.serviceWorker?.getRegistration("/");
    return !!(await reg?.pushManager?.getSubscription());
  } catch {
    return false;
  }
}

export function InstallAppLink({ className, note = true }: { className?: string; note?: boolean }) {
  const [hidden, setHidden] = useState(false);
  useEffect(() => {
    let alive = true;
    if (isStandalone()) void pushOnHere().then((on) => alive && setHidden(on));
    return () => {
      alive = false;
    };
  }, []);
  if (hidden) return null;
  return (
    <Link href="/cai-app" className={className ?? "press flex w-full items-center gap-3 px-5 py-4 text-left hover:bg-muted/50"}>
      <span className="min-w-0 flex-1">
        <span className="block text-[15px] font-semibold">Cài app và bật thông báo</span>
        {note && <span className="t-foot c2 block">Ghim Fillback ra màn hình chính, nhận tin lúc 8:00 và 20:00</span>}
      </span>
      <Icon name="chevron" size={18} className="text-muted-foreground" />
    </Link>
  );
}
