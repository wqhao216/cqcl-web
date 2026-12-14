"use client";

// Batch GY1: thẻ form được ghim ở đầu trang Khám phá (chỗ banner đối tác cũ). Nền xanh than, điểm nhấn màu bơ
// (màu của xu thưởng), để khác hẳn thẻ "Form của bạn" (bg-glow) mà không thành thẻ bg-glow thứ hai.
// Sự kiện: dùng lại fn_track(p_name, p_partner_slug, p_survey_id) của PTN1 với maSuKien riêng ("fillback-gop-y"),
// nên không cần migration. Số liệu của banner đối tác lọc theo slug đối tác, không lẫn với thẻ này.
import Link from "next/link";
import { useEffect, useRef } from "react";
import { Sparkle } from "@/components/brand/decor";
import { Icon } from "@/components/brand/icons";
import { rpc } from "@/lib/cqcl";
import type { FormGhim } from "@/lib/ghim-form";
import { createClient } from "@/lib/supabase/client";

type Props = {
  ghim: FormGhim;
  surveyId: string;
  title: string;
  minutes: number;
  points: number;
};

function track(name: "partner_banner_view" | "partner_banner_click", slug: string, surveyId: string) {
  rpc(createClient(), "fn_track", { p_name: name, p_partner_slug: slug, p_survey_id: surveyId }).catch(() => {});
}

export function PinnedFormCard({ ghim, surveyId, title, minutes, points }: Props) {
  const viewed = useRef(false);
  useEffect(() => {
    if (viewed.current) return;
    viewed.current = true;
    track("partner_banner_view", ghim.maSuKien, surveyId);
  }, [ghim.maSuKien, surveyId]);

  const bonus = Math.max(0, ghim.tongXu - points);
  const total = points + bonus;

  return (
    <Link
      href={`/s/${ghim.shareSlug}`}
      onClick={() => track("partner_banner_click", ghim.maSuKien, surveyId)}
      className="press shadow-soft group relative flex items-center gap-4 overflow-hidden rounded-3xl bg-foreground p-5 text-white ring-2 ring-butter sm:p-6"
    >
      <Sparkle size={14} color="#FFD45C" className="absolute right-6 top-4" />
      <Sparkle size={9} color="#FFD45C" className="absolute bottom-5 right-[7.5rem] hidden opacity-70 sm:block" />

      <div className="min-w-0 flex-1 space-y-2">
        <span className="t-cap inline-flex items-center gap-1 rounded-full bg-butter px-2.5 py-1 font-bold text-foreground">
          <Icon name="star" size={13} /> Ghim bởi nhóm Fillback
        </span>
        <p className="text-[19px] font-extrabold leading-snug tracking-[-0.01em] sm:text-[21px]">{ghim.tieuDe}</p>
        <p className="line-clamp-1 text-[13px] text-white/70">{title}</p>
        <p className="text-[13px] leading-snug text-white/90">
          {minutes} phút
          {bonus > 0 ? (
            <>
              {" "}· {points} xu như mọi lượt, cộng thêm <b className="text-butter">{bonus} xu thưởng</b> sau khi lượt được duyệt
            </>
          ) : null}
        </p>
        <span className="mt-1 inline-flex h-10 items-center gap-1 rounded-full bg-butter px-5 text-sm font-bold text-foreground transition-transform group-hover:translate-x-0.5">
          Góp ý ngay
          <Icon name="chevron" size={16} />
        </span>
      </div>

      <div className="flex h-[84px] w-[84px] flex-none flex-col items-center justify-center rounded-full bg-butter text-foreground sm:h-24 sm:w-24">
        <span className="text-[30px] font-extrabold leading-none tracking-[-0.02em] sm:text-[34px]">+{total}</span>
        <span className="text-xs font-bold">xu</span>
      </div>
    </Link>
  );
}
