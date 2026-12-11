"use client";

// Batch NT1: banner "điền lại" ở đầu mọi trang trong khung app (thay ReciprocityStrip của CQ1).
// - Chỉ hiện khi có ít nhất 1 người từng điền form cho bạn đang có form bạn điền được (fn_home_banner, recip_count).
// - "Điền lại ngay": chỉ 1 form thì mở thẳng form đó (/s/<share_slug>), nhiều form thì tới /co-qua-co-lai.
// - "Để sau": ẩn tới mốc 08:00 hoặc 20:00 (giờ VN) kế tiếp, lưu trong localStorage (lỗi thì coi như chưa ẩn).
// - Đọc lại khi đổi trang và khi quay lại tab (giống NotificationBell). Ẩn ở /co-qua-co-lai, /cai-app và các màn soạn form.
// fn_home_banner chỉ trả số đếm, tiêu đề và link form: không có tên, email hay hồ sơ của người kia.
import Link from "next/link";
import { usePathname } from "next/navigation";
import { useEffect, useState } from "react";
import { Icon } from "@/components/brand/icons";
import { rpc } from "@/lib/cqcl";
import { snooze, snoozed } from "@/lib/pwa";
import { createClient } from "@/lib/supabase/client";

type Banner = {
  new_fills_24h: number;
  forms_with_new: number;
  recip_count: number;
  recip_forms: number;
  recip_first: { title: string; link: string } | null;
};

const SNOOZE_KEY = "fb:recip-banner-until";
const VN_OFFSET = 7 * 3600 * 1000;
const HIDDEN_ON = [/^\/co-qua-co-lai(\/|$)/, /^\/cai-app(\/|$)/, /^\/poster\/surveys\/new(\/|$)/, /^\/poster\/surveys\/[^/]+\/extend(\/|$)/];

/** Số mili giây tới mốc 08:00 hoặc 20:00 giờ VN kế tiếp */
function msToNextSlot(now = Date.now()): number {
  const vn = new Date(now + VN_OFFSET);
  const dayStart = Date.UTC(vn.getUTCFullYear(), vn.getUTCMonth(), vn.getUTCDate()) - VN_OFFSET;
  const next = [8, 20, 32].map((h) => dayStart + h * 3600 * 1000).find((t) => t > now) ?? now + 12 * 3600 * 1000;
  return next - now;
}

export function ReciprocityBanner() {
  const pathname = usePathname();
  const [data, setData] = useState<Banner | null>(null);
  const [hidden, setHidden] = useState(true);

  useEffect(() => {
    let alive = true;
    const load = () => {
      setHidden(snoozed(SNOOZE_KEY));
      rpc<Banner>(createClient(), "fn_home_banner")
        .then((b) => alive && setData(b))
        .catch(() => alive && setData(null));
    };
    const onVisible = () => document.visibilityState === "visible" && load();
    load();
    document.addEventListener("visibilitychange", onVisible);
    return () => {
      alive = false;
      document.removeEventListener("visibilitychange", onVisible);
    };
  }, [pathname]);

  if (hidden || !data || !(data.recip_count >= 1)) return null;
  if (HIDDEN_ON.some((re) => re.test(pathname))) return null;

  const href = data.recip_forms === 1 && data.recip_first ? data.recip_first.link : "/co-qua-co-lai";
  // "trong số đó" chỉ đúng khi số người vừa điền không ít hơn số người đang cần lượt
  const withNew = data.new_fills_24h > 0 && data.new_fills_24h >= data.recip_count;

  return (
    <section aria-label="Điền lại cho người từng điền form cho bạn" className="mb-4 rounded-3xl bg-peach-soft p-4 sm:p-5">
      <div className="flex items-start gap-3 sm:items-center sm:gap-4">
        <span className="flex h-11 w-11 flex-none items-center justify-center rounded-full bg-card shadow-soft">
          <Icon name="gift" size={22} />
        </span>
        <p className="min-w-0 flex-1 text-[15px] leading-snug">
          {withNew ? (
            <>
              <b>Form của bạn vừa có {data.new_fills_24h} người điền!</b> {data.recip_count} người trong số đó đang cần lượt, tranh
              thủ điền lại cho họ nha.
            </>
          ) : (
            <>
              <b>{data.recip_count} người từng điền form cho bạn đang cần lượt.</b> Tranh thủ điền lại cho họ nha.
            </>
          )}
        </p>
      </div>
      <div className="mt-3 flex items-center justify-end gap-2 sm:pl-[60px]">
        <button
          type="button"
          onClick={() => {
            snooze(SNOOZE_KEY, msToNextSlot());
            setHidden(true);
          }}
          className="press inline-flex h-10 items-center rounded-full px-4 text-sm font-semibold text-foreground/70"
        >
          Để sau
        </button>
        <Link
          href={href}
          className="press inline-flex h-10 items-center rounded-full bg-primary px-5 text-sm font-semibold text-primary-foreground"
        >
          Điền lại ngay
        </Link>
      </div>
    </section>
  );
}
