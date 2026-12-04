"use client";

import { useState } from "react";
import { createClient } from "@/lib/supabase/client";
import { cn } from "@/lib/utils";

// Công tắc "Nhận lời mời khảo sát qua email" (cột accepts_invites của hồ sơ).
export function InviteToggle({ userId, initial }: { userId: string; initial: boolean }) {
  const [on, setOn] = useState(initial);
  const [busy, setBusy] = useState(false);
  async function toggle() {
    const next = !on;
    setOn(next);
    setBusy(true);
    const { error } = await (createClient() as unknown as {
      from: (t: string) => { update: (p: object) => { eq: (k: string, v: string) => PromiseLike<{ error: unknown }> } };
    })
      .from("profiles")
      .update({ accepts_invites: next })
      .eq("id", userId);
    if (error) setOn(!next);
    setBusy(false);
  }
  return (
    <button
      type="button"
      role="switch"
      aria-checked={on}
      aria-label="Nhận lời mời khảo sát qua email"
      disabled={busy}
      onClick={toggle}
      className={cn("relative h-7 w-12 flex-none rounded-full transition-colors outline-none focus-visible:ring-2 focus-visible:ring-ring", on ? "bg-success" : "bg-input")}
    >
      <span className={cn("absolute top-0.5 h-6 w-6 rounded-full bg-white shadow transition-all", on ? "left-[22px]" : "left-0.5")} />
    </button>
  );
}
