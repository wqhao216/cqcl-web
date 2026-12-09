"use client";

// Batch UX1: quyết định khi nào chạy tour nào và gọi driver.js. Dữ liệu tour ở lib/tour.ts, cách dùng ở docs/tour.md.
// - Tự chạy lần đầu vào trang của tour (đọc localStorage fillback.tour.v1.<tên>).
// - URL có ?tour=<tên> trên đúng trang: chạy dù đã xem, rồi xóa tham số để tải lại trang không chạy nữa.
// - Không chạy 2 tour cùng lúc, không chạy khi trang đang có hộp thoại mở.
// Batch UX4: tour có match khớp trang có tham số (/s/[slug], /poster/surveys/[id]/reconcile). Tour trigger "event"
// không tự chạy khi vào trang, chỉ chạy khi component gọi requestTour (sự kiện "fillback:tour").
import "driver.js/dist/driver.css";
import { driver, type DriveStep, type Driver } from "driver.js";
import { usePathname, useRouter, useSearchParams } from "next/navigation";
import { useEffect } from "react";
import {
  TOURS, TOUR_EVENT, dialogOpen, findVisible, hasSeen, isTourName, markSeen, tourMatches,
  type TourName, type TourRequest,
} from "@/lib/tour";

const POLL_MS = 200;
/** Chờ nội dung trang (Suspense) tối đa 4 giây; quá thì không chạy và không đánh dấu đã xem. */
const WAIT_MS = 4000;
/** Sau khi trang sẵn sàng, chờ thêm tối đa 1 giây cho các khối tải riêng (viên xu, chuông) để không bỏ sót bước. */
const SETTLE_MS = 1000;

// Một tour tại một thời điểm cho cả trang (layout chỉ gắn 1 launcher, nhưng giữ ở mức module cho chắc).
// pathname: trang lúc tour bắt đầu (tour có match thì path chỉ để ghi tài liệu).
let active: { driver: Driver; pathname: string } | null = null;

function startTour(name: TourName, pathname: string) {
  const tour = TOURS[name];
  const reduce = typeof window.matchMedia === "function" && window.matchMedia("(prefers-reduced-motion: reduce)").matches;

  // Bước có neo mà không thấy phần tử (ví dụ danh sách form trống) thì bỏ, không hiện ô trống giữa màn hình.
  const steps: DriveStep[] = [];
  for (const s of tour.steps) {
    const popover = { title: s.title, description: typeof s.body === "function" ? s.body() : s.body };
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
  active = { driver: d, pathname };
  d.drive();
}

/**
 * Chờ neo ready của tour (tối đa 4 giây từ lúc gọi) và không có hộp thoại mở, rồi chạy.
 * Trả về hàm hủy. onStarted gọi sau khi tour đã bắt đầu.
 */
function waitAndStart(name: TourName, pathname: string, onStarted?: () => void): () => void {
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
    startTour(name, pathname);
    onStarted?.();
  };
  timer = window.setTimeout(tick, POLL_MS);

  return () => {
    cancelled = true;
    window.clearTimeout(timer);
  };
}

export function TourLauncher() {
  const pathname = usePathname();
  const router = useRouter();
  const params = useSearchParams();
  const requested = params.get("tour");

  useEffect(() => {
    // Rời trang khi tour đang chạy: đóng tour (driver.js gắn vào body, không tự mất khi đổi trang).
    if (active && active.pathname !== pathname) active.driver.destroy();
    if (active) return;

    const forced = isTourName(requested) && tourMatches(requested, pathname) ? requested : null;
    // Tự chạy: chỉ tour không có trigger "event", đúng trang, chưa xem
    const name =
      forced ??
      (Object.keys(TOURS) as TourName[]).find((n) => !TOURS[n].trigger && tourMatches(n, pathname) && !hasSeen(n)) ??
      null;
    if (!name) return;

    return waitAndStart(name, pathname, () => {
      if (forced) {
        // Xóa ?tour= để tải lại trang không chạy nữa; giữ các tham số khác nếu có.
        const rest = new URLSearchParams(window.location.search);
        rest.delete("tour");
        const qs = rest.toString();
        router.replace(qs ? `${pathname}?${qs}` : pathname, { scroll: false });
      }
    });
  }, [pathname, requested, router]);

  // Batch UX4: component xin chạy tour (requestTour). Đúng tên, đúng trang, chưa xem hoặc force, không có tour đang chạy.
  useEffect(() => {
    let cancel: (() => void) | null = null;
    const onRequest = (e: Event) => {
      const detail = (e as CustomEvent<TourRequest>).detail;
      const name = detail?.name;
      if (!isTourName(name) || !tourMatches(name, pathname) || active) return;
      if (hasSeen(name) && !detail.force) return;
      cancel?.();
      cancel = waitAndStart(name, pathname);
    };
    window.addEventListener(TOUR_EVENT, onRequest);
    return () => {
      window.removeEventListener(TOUR_EVENT, onRequest);
      cancel?.();
    };
  }, [pathname]);

  // Launcher bị gỡ (ví dụ rời /s/[slug] sang trang không có launcher): đóng tour đang chạy.
  useEffect(() => () => active?.driver.destroy(), []);

  return null;
}
