"use client";

// Batch NT1: chạy 1 lần trong khung app (app/(app)/layout.tsx), không vẽ gì.
// - Đăng ký service worker /sw.js (chỉ để nhận thông báo đẩy, không lưu đệm trang).
// - Bắt sẵn sự kiện "cài app" của Chrome để trang /cai-app dùng được nút Cài (lib/pwa.ts).
// - Đang chạy dạng app (mở từ biểu tượng màn hình chính): ghi fn_pwa_seen tối đa 1 lần mỗi ngày, để đếm người đã ghim.
import { useEffect } from "react";
import { rpc } from "@/lib/cqcl";
import { captureInstallPrompt, detectPlatform, isStandalone, registerServiceWorker, storageGet, storageSet, vnDay } from "@/lib/pwa";
import { createClient } from "@/lib/supabase/client";

const SEEN_KEY = "fb:pwa-seen-day";

export function PwaBoot() {
  useEffect(() => {
    captureInstallPrompt();
    void registerServiceWorker();
    if (isStandalone()) {
      const today = vnDay();
      if (storageGet(SEEN_KEY) !== today) {
        rpc(createClient(), "fn_pwa_seen", { p_platform: detectPlatform() })
          .then(() => storageSet(SEEN_KEY, today))
          .catch(() => undefined);
      }
    }
  }, []);
  return null;
}
