// Logo Fillback. Chữ f có nét ngang vòng lại thành mũi tên màu bơ.
// Quy tắc (docs/design.md): không đặt biểu tượng cạnh chữ "fillback" (lặp chữ f),
// không đặt f trắng trên nền xanh dương (giống Facebook).

const INK = "#1B2340";
const BUTTER = "#FFD45C";

function FMark({ stem, loop }: { stem: string; loop: string }) {
  return (
    <>
      <path d="M46 93V49A24 24 0 0 1 70 25H80" fill="none" stroke={stem} strokeWidth={13} strokeLinecap="round" />
      <path d="M28 55H76A16 16 0 0 1 76 87H73" fill="none" stroke={loop} strokeWidth={13} />
      <path d="M28 55H40" stroke={loop} strokeWidth={13} strokeLinecap="round" />
      <path d="M0 0L13 -13.5L13 13.5Z" transform="translate(61 87)" fill={loop} stroke={loop} strokeWidth={8} strokeLinejoin="round" />
    </>
  );
}

/** Biểu tượng vuông: icon app, favicon, ảnh đại diện. */
export function BrandLogo({ size = 28, variant = "tile" }: { size?: number; variant?: "tile" | "plain" }) {
  return (
    <svg width={size} height={size} viewBox="0 0 120 120" role="img" aria-label="Fillback" className="flex-none">
      {variant === "tile" && <rect width="120" height="120" rx="30" fill={INK} />}
      <FMark stem={variant === "tile" ? "#FFFFFF" : INK} loop={BUTTER} />
    </svg>
  );
}

/** Logo chữ: biểu tượng đứng vào vị trí chữ f, "illback" vẽ cùng nét. */
export function Wordmark({ height = 28, tone = "dark", className }: { height?: number; tone?: "dark" | "light"; className?: string }) {
  const ink = tone === "dark" ? INK : "#FFFFFF";
  const s = { fill: "none", stroke: ink, strokeWidth: 13, strokeLinecap: "round" as const, strokeLinejoin: "round" as const };
  const width = Math.round((height * 414) / 92);
  return (
    <svg width={width} height={height} viewBox="14 14 414 92" role="img" aria-label="Fillback" className={className}>
      <FMark stem={ink} loop={BUTTER} />
      <path d="M118 55V93" {...s} />
      <circle cx="118" cy="31" r="7.8" fill={ink} />
      <path d="M145 25V93" {...s} />
      <path d="M172 25V93" {...s} />
      <path d="M199 25V93" {...s} />
      <circle cx="218" cy="74" r="19" {...s} />
      <circle cx="283" cy="74" r="19" {...s} />
      <path d="M302 55V93" {...s} />
      <path d="M361.4 60.6A19 19 0 1 0 361.4 87.4" {...s} />
      <path d="M389 25V93" {...s} />
      <path d="M412 55L392 75L414 93" {...s} />
    </svg>
  );
}
