"use client";

// Batch UX1: quyết định khi nào chạy tour nào và gọi driver.js. Dữ liệu tour ở lib/tour.ts, cách dùng ở docs/tour.md.
// - Tự chạy lần đầu vào trang của tour (đọc localStorage fillback.tour.v1.<tên>).
// - URL có ?tour=<tên> trên đúng trang: chạy dù đã xem, rồi xóa tham số để tải lại trang không chạy nữa.
// - Không chạy 2 tour cùng lúc, không chạy khi trang đang có hộp thoại mở.
import "driver.js/dist/driver.css";
import { driver, type DriveStep, type Driver } from "driver.js";
import { usePathname, useRouter, useSearchParams } from "next/navigation";
import { useEffect } from "react";
import { TOURS, dialogOpen, findVisible, hasSeen, isTourName, markSeen, type TourName } from "@/lib/tour";

const POLL_MS = 200;
/** Chờ nội dung trang (Suspense) tối đa 4 giây; quá thì không chạy và không đánh dấu đã xem. */
const WAIT_MS = 4000;
/** Sau khi trang sẵn sàng, chờ thêm tối đa 1 giây cho các khối tải riêng (viên xu, chuông) để không bỏ sót bước. */
const SETTLE_MS = 1000;

// Một tour tại một thời điểm cho cả trang (layout chỉ gắn 1 launcher, nhưng giữ ở mức module cho chắc).
let active: { driver: Driver; path: string } | null = null;

function startTour(name: TourName) {
  const tour = TOURS[name];
  const reduce = typeof window.matchMedia === "function" && window.matchMedia("(prefers-reduced-motion: reduce)").matches;

  // Bước có neo mà không thấy phần tử (ví dụ danh sách form trống) thì bỏ, không hiện ô trống giữa màn hình.
  const steps: DriveStep[] = [];
  for (const s of tour.steps) {
    const popover = { title: s.title, description: s.body };
    if (!s.anchor) {
      steps.push({ popover });
      continue;
    }
    const el = findVisible(s.anchor);
    if (el) steps.push({ element: el, popover });
  }
  if (!steps.length) return;

  const d = driver({
    steps,
    showProgress: true,
    progressText: "{{current}}/{{total}}",
    nextBtnText: "Tiếp",
    prevBtnText: "Quay lại",
    doneBtnText: "Xong",
    closeBtnLabel: "Đóng hướng dẫn",
    allowClose: true,
    disableActiveInteraction: true,
    popoverClass: "fillback-tour",
    stageRadius: 16,
    animate: !reduce,
    smoothScroll: !reduce,
    // Bấm Xong, bấm ×, Esc hay bấm ra ngoài đều tính là đã xem.
    onDestroyed: () => {
      markSeen(name);
      if (active?.driver === d) active = null;
    },
  });
  active = { driver: d, path: tour.path };
  d.drive();
}

export function TourLauncher() {
  const pathname = usePathname();
  const router = useRouter();
  const params = useSearchParams();
  const requested = params.get("tour");

  useEffect(() => {
    // Rời trang khi tour đang chạy: đóng tour (driver.js gắn vào body, không tự mất khi đổi trang).
    if (active && active.path !== pathname) active.driver.destroy();
    if (active) return;

    const forced = isTourName(requested) && TOURS[requested].path === pathname ? requested : null;
    const name =
      forced ?? (Object.keys(TOURS) as TourName[]).find((n) => TOURS[n].path === pathname && !hasSeen(n)) ?? null;
    if (!name) return;

    const tour = TOURS[name];
    const startedAt = Date.now();
    let readyAt: number | null = null;
    let cancelled = false;
    let timer: number | undefined;

    const tick = () => {
      if (cancelled || active) return;
      const now = Date.now();
      if (!findVisible(tour.ready) || dialogOpen()) {
        if (now - startedAt < WAIT_MS) timer = window.setTimeout(tick, POLL_MS);
        return;
      }
      readyAt ??= now;
      const missing = tour.steps.some((s) => s.anchor && !findVisible(s.anchor));
      if (missing && now - readyAt < SETTLE_MS) {
        timer = window.setTimeout(tick, POLL_MS);
        return;
      }
      startTour(name);
      if (forced) {
        // Xóa ?tour= để tải lại trang không chạy nữa; giữ các tham số khác nếu có.
        const rest = new URLSearchParams(window.location.search);
        rest.delete("tour");
        const qs = rest.toString();
        router.replace(qs ? `${pathname}?${qs}` : pathname, { scroll: false });
      }
    };
    timer = window.setTimeout(tick, POLL_MS);

    return () => {
      cancelled = true;
      window.clearTimeout(timer);
    };
  }, [pathname, requested, router]);

  return null;
}
