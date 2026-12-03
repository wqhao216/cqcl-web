"use client";

// Chấm sao trải nghiệm ngay sau khi điền xong một form.
import { useState } from "react";
import { createClient } from "@/lib/supabase/client";
import { rpc } from "@/lib/cqcl";
import { cn } from "@/lib/utils";

export function TurnRating({ turnId }: { turnId: string }) {
  const [rating, setRating] = useState(0);
  const [hover, setHover] = useState(0);
  const [sent, setSent] = useState(false);

  async function rate(v: number) {
    setRating(v);
    try {
      await rpc(createClient(), "fn_submit_feedback", { p_kind: "turn", p_rating: v, p_turn_id: turnId, p_page: "/s" });
      setSent(true);
    } catch {
      setSent(false);
    }
  }

  return (
    <div className="flex flex-wrap items-center gap-3 rounded-2xl bg-muted/60 px-4 py-3">
      <span className="text-sm font-semibold">{sent ? "Cảm ơn bạn đã chấm điểm!" : "Điền form này có dễ không?"}</span>
      <div className="flex" role="radiogroup" aria-label="Chấm từ 1 đến 5 sao" onMouseLeave={() => setHover(0)}>
        {[1, 2, 3, 4, 5].map((v) => (
          <button
            key={v}
            type="button"
            role="radio"
            aria-checked={rating === v}
            aria-label={`${v} sao`}
            onMouseEnter={() => setHover(v)}
            onClick={() => rate(v)}
            className="press p-0.5 outline-none focus-visible:ring-2 focus-visible:ring-ring"
          >
            <svg width="24" height="24" viewBox="0 0 24 24" aria-hidden>
              <path
                d="M12 4l2.3 4.8 5.2.7-3.8 3.6.9 5.2L12 15.8l-4.6 2.5.9-5.2-3.8-3.6 5.2-.7z"
                className={cn((hover || rating) >= v ? "fill-butter stroke-butter" : "fill-transparent stroke-muted-foreground/50")}
                strokeWidth="1.5"
                strokeLinejoin="round"
              />
            </svg>
          </button>
        ))}
      </div>
    </div>
  );
}
