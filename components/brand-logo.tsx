import { Repeat2 } from "lucide-react";

export function BrandLogo({ size = 28 }: { size?: number }) {
  return (
    <span className="flex flex-none items-center justify-center rounded-lg bg-primary text-primary-foreground" style={{ width: size, height: size }} aria-hidden>
      <Repeat2 size={Math.round(size * 0.6)} strokeWidth={2.4} />
    </span>
  );
}
