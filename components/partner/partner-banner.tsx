"use client";

// Batch PTN1: banner đối tác trên /surveys, đặt dưới InstallHintCard. Thẻ tĩnh: không vuốt, không tự chuyển ảnh,
// không chặn thao tác khác. Nút X ẩn tới hết ngày hôm đó theo giờ Việt Nam (khóa localStorage theo ngày),
// từ 0 giờ hôm sau hiện lại. Lỗi localStorage thì coi như chưa ẩn; lỗi ghi sự kiện thì bỏ qua.
// Sự kiện: fn_track(p_name, p_partner_slug) với partner_banner_view (1 lần mỗi lần hiện), _click, _dismiss.
// Batch PTN1c: đổi dải chữ "Hãy trải nghiệm..." từ khối nền trắng dưới ảnh sang đè thẳng lên đáy ảnh (dải mờ dần
// bg-gradient-to-t), chữ nhỏ lại để đỡ chiếm chiều cao. Người đăng đã xem và chấp nhận đánh đổi: trên điện thoại
// dải chữ có thể che một phần logo đối tác ở đáy ảnh.
import Image from "next/image";
import { useEffect, useRef, useState } from "react";
import { Icon } from "@/components/brand/icons";
import { rpc } from "@/lib/cqcl";
import type { DoiTac } from "@/lib/doi-tac";
import { storageGet, storageSet, vnDay } from "@/lib/pwa";
import { createClient } from "@/lib/supabase/client";

const PREFIX = "fb:doi-tac-an:";

function track(name: "partner_banner_view" | "partner_banner_click" | "partner_banner_dismiss", slug: string) {
  rpc(createClient(), "fn_track", { p_name: name, p_partner_slug: slug }).catch(() => {});
}

/** Xóa khóa ẩn của những ngày trước (mỗi đối tác chỉ giữ khóa của hôm nay). */
function donKhoaCu(slug: string, today: string) {
  try {
    const ls = window.localStorage;
    const old: string[] = [];
    for (let i = 0; i < ls.length; i++) {
      const k = ls.key(i);
      if (k && k.startsWith(`${PREFIX}${slug}:`) && k !== `${PREFIX}${slug}:${today}`) old.push(k);
    }
    old.forEach((k) => ls.removeItem(k));
  } catch {
    // bỏ qua
  }
}

export function PartnerBanner({ doiTac }: { doiTac: DoiTac }) {
  const [show, setShow] = useState(false);
  // Chỉ ghi partner_banner_view 1 lần cho mỗi lần thẻ được gắn vào trang (kể cả khi React chạy effect 2 lần ở dev)
  const viewed = useRef(false);

  useEffect(() => {
    const today = vnDay();
    donKhoaCu(doiTac.slug, today);
    if (storageGet(`${PREFIX}${doiTac.slug}:${today}`)) return;
    setShow(true);
    if (!viewed.current) {
      viewed.current = true;
      track("partner_banner_view", doiTac.slug);
    }
  }, [doiTac.slug]);

  if (!show) return null;
  return (
    <div className="shadow-soft relative w-full overflow-hidden rounded-3xl bg-card">
      <a
        href={doiTac.link}
        target="_blank"
        rel="noopener noreferrer"
        onClick={() => track("partner_banner_click", doiTac.slug)}
        className="press block"
      >
        <span className="relative block aspect-[2056/765] w-full overflow-hidden bg-muted">
          <Image src={doiTac.anh} alt={doiTac.ten} fill sizes="(min-width: 1024px) 768px, 100vw" className="object-cover" />
          {/* Batch PTN1c: dải chữ đè lên đáy ảnh, chữ nhỏ (text-xs) để đỡ chiếm chiều cao của banner. */}
          <span className="pointer-events-none absolute inset-x-0 bottom-0 bg-gradient-to-t from-black/80 via-black/35 to-transparent px-3 pb-2 pt-6">
            {/* Batch PTN1d: câu giới thiệu ngắn của đối tác (lib/doi-tac.ts, trường moTa), có bóng chữ cho nổi trên ảnh */}
            <span className="block text-xs font-bold leading-tight text-white [text-shadow:0_1px_3px_rgba(0,0,0,0.7)]">{doiTac.moTa}</span>
            {/* Không dùng lớp t-foot ở đây: .t-foot (13px) khai báo sau Tailwind nên sẽ đè text-[11px].
                Chữ trắng đặc (không mờ) kèm bóng chữ, sát dòng trên. */}
            <span className="mt-px inline-flex items-center gap-0.5 text-[11px] font-bold leading-tight text-white [text-shadow:0_1px_3px_rgba(0,0,0,0.8)]">
              Xem ngay
              <Icon name="chevron" size={12} className="drop-shadow-[0_1px_2px_rgba(0,0,0,0.8)]" />
            </span>
          </span>
        </span>
        <span className="sr-only"> (mở trang mới)</span>
      </a>
      <span className="t-cap pointer-events-none absolute left-3 top-3 rounded-full bg-black/40 px-2.5 py-0.5 text-white">
        Fillback x {doiTac.ten}
      </span>
      <button
        type="button"
        aria-label={`Ẩn banner ${doiTac.ten} hôm nay`}
        onClick={() => {
          track("partner_banner_dismiss", doiTac.slug);
          storageSet(`${PREFIX}${doiTac.slug}:${vnDay()}`, "1");
          setShow(false);
        }}
        className="press absolute right-2 top-2 flex h-10 w-10 items-center justify-center rounded-full bg-black/40 text-white backdrop-blur-sm hover:bg-black/55"
      >
        <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.4" strokeLinecap="round" aria-hidden="true">
          <path d="M6 6l12 12M18 6L6 18" />
        </svg>
      </button>
    </div>
  );
}
