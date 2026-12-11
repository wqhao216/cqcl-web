// Batch NT1: service worker của Fillback, viết tay (không dùng thư viện PWA).
// Chỉ làm 3 việc: cài đặt, nhận thông báo đẩy, mở đúng trang khi bấm thông báo.
// KHÔNG lưu đệm trang hay API (không có xử lý "fetch"), nên không bao giờ hiện số xu cũ hay phiên đăng nhập cũ.

self.addEventListener("install", () => {
  self.skipWaiting();
});

self.addEventListener("activate", (event) => {
  event.waitUntil(self.clients.claim());
});

// Chỉ nhận đường dẫn nội bộ ("/..."), không nhận "//site-khac" hay link tuyệt đối
function safePath(url) {
  return typeof url === "string" && url.startsWith("/") && !url.startsWith("//") && !url.startsWith("/\\") ? url : "/notifications";
}

self.addEventListener("push", (event) => {
  let data = {};
  try {
    data = event.data ? event.data.json() : {};
  } catch {
    data = { body: event.data ? event.data.text() : "" };
  }
  const title = typeof data.title === "string" && data.title ? data.title : "Fillback";
  // Luôn hiện thông báo: iPhone thu hồi quyền nếu nhận tin đẩy mà không hiện gì
  event.waitUntil(
    self.registration.showNotification(title, {
      body: typeof data.body === "string" ? data.body : "",
      icon: "/icons/icon-192.png",
      badge: "/icons/badge-96.png",
      tag: typeof data.tag === "string" && data.tag ? data.tag : undefined,
      renotify: !!data.tag,
      data: { url: safePath(data.url), outbox_id: data.outbox_id ?? null },
      lang: "vi",
    }),
  );
});

self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  const d = event.notification.data || {};
  const target = new URL(safePath(d.url), self.location.origin);
  target.searchParams.set("src", "push");
  if (d.outbox_id) target.searchParams.set("o", String(d.outbox_id));
  event.waitUntil(
    (async () => {
      const wins = await self.clients.matchAll({ type: "window", includeUncontrolled: true });
      for (const w of wins) {
        if (new URL(w.url).origin === self.location.origin && "focus" in w) {
          await w.focus();
          if ("navigate" in w) return w.navigate(target.href);
          return undefined;
        }
      }
      return self.clients.openWindow(target.href);
    })(),
  );
});
