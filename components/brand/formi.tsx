// Linh vật Formi: một tờ form biết cười. Chuyển động nằm trong app/globals.css (lớp fm-*).
// Dùng ở: màn hình trống (sleep), đang chờ đối soát (wait), lượt được duyệt (happy), chào (idle).

const INK = "#1B2340";
const BUTTER = "#FFD45C";
const PERI = "#6F8FE8";

export type FormiState = "idle" | "happy" | "wait" | "sleep";

const LABEL: Record<FormiState, string> = {
  idle: "Formi đang chào",
  happy: "Formi vui vì lượt đã được duyệt",
  wait: "Formi đang chờ",
  sleep: "Formi đang ngủ vì chưa có gì",
};

function Spark({ x, y, s, color, delay }: { x: number; y: number; s: number; color: string; delay: number }) {
  return (
    <path
      className="fm-pop"
      style={{ animationDelay: `${delay}s` }}
      d={`M${x} ${y - s}Q${x} ${y} ${x + s} ${y}Q${x} ${y} ${x} ${y + s}Q${x} ${y} ${x - s} ${y}Q${x} ${y} ${x} ${y - s}Z`}
      fill={color}
    />
  );
}

export function Formi({ state = "idle", size = 120, className, label }: { state?: FormiState; size?: number; className?: string; label?: string }) {
  return (
    <svg width={size} height={size} viewBox="0 0 120 120" role="img" aria-label={label ?? LABEL[state]} className={className}>
      <g className="fm-bob">
        <rect x="22" y="16" width="76" height="90" rx="18" fill="#fff" stroke={INK} strokeWidth="5" />
        <rect x="45" y="9" width="30" height="13" rx="6.5" fill={BUTTER} stroke={INK} strokeWidth="4" />
        <path d="M45 35H75" stroke={PERI} strokeWidth="5" strokeLinecap="round" />
        <ellipse cx="35" cy="71" rx="5" ry="3.5" fill={BUTTER} />
        <ellipse cx="85" cy="71" rx="5" ry="3.5" fill={BUTTER} />

        {(state === "idle" || state === "wait") && (
          <>
            <circle cx="46" cy="56" r="8.5" fill="#fff" stroke={INK} strokeWidth="4" />
            <circle cx="74" cy="56" r="8.5" fill="#fff" stroke={INK} strokeWidth="4" />
            <g className={state === "idle" ? "fm-blink" : "fm-look"}>
              <circle cx="46" cy="56" r="4" fill={INK} />
              <circle cx="74" cy="56" r="4" fill={INK} />
            </g>
          </>
        )}
        {state === "idle" && <path d="M47 76Q60 88 73 76" fill="none" stroke={INK} strokeWidth="5" strokeLinecap="round" />}
        {state === "wait" && <path d="M52 80H68" fill="none" stroke={INK} strokeWidth="5" strokeLinecap="round" />}

        {state === "happy" && (
          <>
            <path className="fm-check" d="M39 56l5 5 9-10" fill="none" stroke={INK} strokeWidth="5" strokeLinecap="round" strokeLinejoin="round" />
            <path className="fm-check" d="M67 56l5 5 9-10" fill="none" stroke={INK} strokeWidth="5" strokeLinecap="round" strokeLinejoin="round" />
            <path d="M45 72H75Q75 90 60 90Q45 90 45 72Z" fill={INK} />
            <path d="M52 85Q60 80 68 85Q64 90 60 90Q56 90 52 85Z" fill="#FF8A6B" />
          </>
        )}

        {state === "sleep" && (
          <>
            <path d="M39 57Q46 63 53 57" fill="none" stroke={INK} strokeWidth="4.5" strokeLinecap="round" />
            <path d="M67 57Q74 63 81 57" fill="none" stroke={INK} strokeWidth="4.5" strokeLinecap="round" />
            <circle cx="60" cy="80" r="4" fill="none" stroke={INK} strokeWidth="4" />
          </>
        )}
      </g>

      {state === "happy" && (
        <>
          <Spark x={12} y={30} s={8} color={BUTTER} delay={0} />
          <Spark x={108} y={24} s={6} color={PERI} delay={0.3} />
          <Spark x={106} y={92} s={7} color={BUTTER} delay={0.6} />
        </>
      )}
      {state === "wait" &&
        [0, 1, 2].map((i) => <circle key={i} className="fm-dot" style={{ animationDelay: `${i * 0.2}s` }} cx={52 + i * 8} cy={115} r={3} fill={PERI} />)}
      {state === "sleep" && (
        <>
          <path className="fm-z" d="M100 30h8l-8 8h8" fill="none" stroke={PERI} strokeWidth="3" strokeLinecap="round" strokeLinejoin="round" />
          <path className="fm-z" style={{ animationDelay: "1.2s" }} d="M108 16h6l-6 6h6" fill="none" stroke={PERI} strokeWidth="3" strokeLinecap="round" strokeLinejoin="round" />
        </>
      )}
    </svg>
  );
}
