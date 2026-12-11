"use client";

// Batch NT1: chạy 1 lần trong khung app (app/(app)/layout.tsx), không vẽ gì.
// - Đăng ký service worker /sw.js (chỉ để nhận thông báo đẩy, không lưu đệm trang).
// - Bắt sẵn sự kiện "cài app" của Chrome để trang /cai-app dùng được nút Cài (lib/pwa.ts).
// - Đang chạy dạng app (mở từ biểu tượng màn hình chính): ghi fn_pwa_seen tối đa 1 lần mỗi ngày, để đếm người đã ghim.
// - Mở từ thông báo đẩy (URL có src=push&o=<id>): ghi fn_push_clicked rồi xóa 2 tham số đó khỏi địa chỉ.
// - Đã bật thông báo: gắn đăng ký của máy này với người đang đăng nhập (mỗi người mỗi ngày 1 lần), để đổi tài khoản
//   trên cùng máy thì tin của người cũ không tới nữa.
import { useEffect } from "react";
import { rpc } from "@/lib/cqcl";
import { captureInstallPrompt, detectPlatform, isStandalone, registerServiceWorker, storageGet, storageSet, vnDay } from "@/lib/pwa";
import { syncPushOwner } from "@/lib/push";
import { createClient } from "@/lib/supabase/client";

const SEEN_KEY = "fb:pwa-seen-day";
const SYNC_KEY = "fb:push-sync";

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

    const url = new URL(window.location.href);
    if (url.searchParams.get("src") === "push") {
      const id = Number(url.searchParams.get("o"));
      url.searchParams.delete("src");
      url.searchParams.delete("o");
      window.history.replaceState(window.history.state, "", url.pathname + url.search + url.hash);
      if (Number.isSafeInteger(id) && id > 0) {
        rpc(createClient(), "fn_push_clicked", { p_outbox_id: id }).catch(() => undefined);
      }
    }

    void createClient()
      .auth.getSession()
      .then(({ data }) => {
        const uid = data.session?.user.id;
        if (!uid) return;
        const mark = `${uid}:${vnDay()}`;
        if (storageGet(SYNC_KEY) === mark) return;
        return syncPushOwner().then(() => storageSet(SYNC_KEY, mark));
      })
      .catch(() => undefined);
  }, []);
  return null;
}
