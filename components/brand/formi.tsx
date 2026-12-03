// Linh vật Formi (bản 2): tờ form có tay chân, thân loang màu như ảnh mẫu.
// Ấm (bơ, đào) khi chào và vui; mát (xanh dịu) khi chờ và ngủ.
// Chuyển động nằm trong app/globals.css (lớp fm-*). Tự tắt khi người dùng bật giảm chuyển động.

const INK = "#1B2340";
const WARM = ["#FFF1BF", "#FFE07A", "#FFCB5C", "#FFAF78", "#FF8F73"];
const COOL = ["#E6ECFF", "#C6D4FF", "#A5BCFF", "#87A2F2", "#6A8AE6"];

// Các vệt màu loang trong thân (tính sẵn, cùng hình cho mọi trạng thái)
const BANDS = [
  "M147.0 104.0 L147.7 110.7 L147.8 117.5 L147.2 124.2 L145.6 130.8 L143.2 137.2 L140.1 143.2 L136.3 148.8 L132.1 154.1 L127.7 159.0 L123.2 163.7 L118.6 168.3 L114.0 172.9 L109.4 177.5 L104.6 181.9 L99.5 186.3 L94.1 190.3 L88.3 193.7 L82.1 196.5 L75.6 198.5 L68.9 199.6 L62.1 199.9 L55.3 199.4 L48.7 198.4 L42.2 197.1 L35.9 195.5 L29.6 193.9 L23.3 192.2 L17.1 190.4 L10.8 188.5 L4.5 186.3 L-1.7 183.6 L-7.6 180.3 L-13.1 176.3 L-18.1 171.7 L-22.4 166.4 L-26.0 160.7 L-29.0 154.6 L-31.4 148.4 L-33.5 142.1 L-35.3 135.8 L-37.0 129.5 L-38.7 123.3 L-40.3 117.0 L-41.8 110.6 L-43.0 104.0 L-43.7 97.3 L-43.8 90.5 L-43.2 83.8 L-41.6 77.2 L-39.2 70.8 L-36.1 64.8 L-32.3 59.2 L-28.1 53.9 L-23.7 49.0 L-19.2 44.3 L-14.6 39.7 L-10.0 35.1 L-5.4 30.5 L-0.6 26.1 L4.5 21.7 L9.9 17.7 L15.7 14.3 L21.9 11.5 L28.4 9.5 L35.1 8.4 L41.9 8.1 L48.7 8.6 L55.3 9.6 L61.8 10.9 L68.1 12.5 L74.4 14.1 L80.7 15.8 L86.9 17.6 L93.2 19.5 L99.5 21.7 L105.7 24.4 L111.6 27.7 L117.1 31.7 L122.1 36.3 L126.4 41.6 L130.0 47.3 L133.0 53.4 L135.4 59.6 L137.5 65.9 L139.3 72.2 L141.0 78.5 L142.7 84.7 L144.3 91.0 L145.8 97.4Z",
  "M126.0 104.0 L126.2 109.2 L125.6 114.3 L124.2 119.4 L122.2 124.1 L119.8 128.7 L117.0 132.9 L114.1 137.0 L111.2 141.0 L108.3 144.9 L105.5 148.9 L102.7 153.0 L99.8 157.1 L96.6 161.0 L93.0 164.8 L89.0 168.1 L84.6 170.8 L79.8 172.9 L74.8 174.2 L69.7 174.9 L64.5 175.0 L59.4 174.7 L54.5 174.3 L49.6 173.7 L44.7 173.2 L39.9 172.8 L34.9 172.4 L29.9 171.9 L24.9 171.1 L19.9 169.9 L15.0 168.1 L10.4 165.7 L6.2 162.6 L2.6 158.9 L-0.6 154.8 L-3.2 150.4 L-5.5 145.8 L-7.6 141.3 L-9.6 136.7 L-11.6 132.3 L-13.7 127.9 L-15.8 123.4 L-17.8 118.8 L-19.7 114.1 L-21.1 109.1 L-22.0 104.0 L-22.2 98.8 L-21.6 93.7 L-20.2 88.6 L-18.2 83.9 L-15.8 79.3 L-13.0 75.1 L-10.1 71.0 L-7.2 67.0 L-4.3 63.1 L-1.5 59.1 L1.3 55.0 L4.2 50.9 L7.4 47.0 L11.0 43.2 L15.0 39.9 L19.4 37.2 L24.2 35.1 L29.2 33.8 L34.3 33.1 L39.5 33.0 L44.6 33.3 L49.5 33.7 L54.4 34.3 L59.3 34.8 L64.1 35.2 L69.1 35.6 L74.1 36.1 L79.1 36.9 L84.1 38.1 L89.0 39.9 L93.6 42.3 L97.8 45.4 L101.4 49.1 L104.6 53.2 L107.2 57.6 L109.5 62.2 L111.6 66.7 L113.6 71.3 L115.6 75.7 L117.7 80.1 L119.8 84.6 L121.8 89.2 L123.7 93.9 L125.1 98.9Z",
  "M108.2 104.0 L107.5 107.9 L106.2 111.6 L104.6 115.2 L102.7 118.5 L100.9 121.8 L99.2 125.0 L97.6 128.3 L96.2 131.6 L94.7 135.0 L93.2 138.6 L91.4 142.0 L89.2 145.3 L86.6 148.3 L83.5 150.8 L80.1 152.7 L76.4 154.0 L72.5 154.7 L68.6 155.1 L64.8 155.2 L61.0 155.3 L57.4 155.4 L53.8 155.6 L50.2 156.0 L46.5 156.5 L42.7 157.0 L38.8 157.1 L34.8 156.9 L30.9 156.1 L27.3 154.7 L23.9 152.7 L20.9 150.1 L18.3 147.1 L16.1 143.9 L14.0 140.7 L12.1 137.5 L10.2 134.4 L8.2 131.4 L6.0 128.4 L3.7 125.5 L1.5 122.4 L-0.6 119.1 L-2.4 115.6 L-3.7 111.8 L-4.3 107.9 L-4.2 104.0 L-3.5 100.1 L-2.2 96.4 L-0.6 92.8 L1.3 89.5 L3.1 86.2 L4.8 83.0 L6.4 79.7 L7.8 76.4 L9.3 73.0 L10.8 69.4 L12.6 66.0 L14.8 62.7 L17.4 59.7 L20.5 57.2 L23.9 55.3 L27.6 54.0 L31.5 53.3 L35.4 52.9 L39.2 52.8 L43.0 52.7 L46.6 52.6 L50.2 52.4 L53.8 52.0 L57.5 51.5 L61.3 51.0 L65.2 50.9 L69.2 51.1 L73.1 51.9 L76.7 53.3 L80.1 55.3 L83.1 57.9 L85.7 60.9 L87.9 64.1 L90.0 67.3 L91.9 70.5 L93.8 73.6 L95.8 76.6 L98.0 79.6 L100.3 82.5 L102.5 85.6 L104.6 88.9 L106.4 92.4 L107.7 96.2 L108.3 100.1Z",
  "M90.3 104.0 L89.3 106.6 L88.1 109.1 L87.1 111.5 L86.2 113.8 L85.6 116.2 L85.2 118.8 L84.8 121.5 L84.4 124.2 L83.7 127.0 L82.6 129.6 L81.0 132.0 L79.0 134.0 L76.6 135.5 L74.0 136.6 L71.2 137.2 L68.4 137.6 L65.7 137.8 L63.1 138.1 L60.6 138.5 L58.2 139.2 L55.8 140.1 L53.3 141.2 L50.7 142.1 L47.9 142.9 L45.1 143.3 L42.2 143.1 L39.5 142.4 L37.0 141.1 L34.8 139.3 L32.8 137.2 L31.1 135.0 L29.6 132.7 L28.0 130.6 L26.4 128.7 L24.6 127.0 L22.6 125.4 L20.5 123.7 L18.3 121.9 L16.3 119.9 L14.5 117.6 L13.2 115.1 L12.5 112.4 L12.4 109.6 L12.8 106.7 L13.7 104.0 L14.7 101.4 L15.9 98.9 L16.9 96.5 L17.8 94.2 L18.4 91.8 L18.8 89.2 L19.2 86.5 L19.6 83.8 L20.3 81.0 L21.4 78.4 L23.0 76.0 L25.0 74.0 L27.4 72.5 L30.0 71.4 L32.8 70.8 L35.6 70.4 L38.3 70.2 L40.9 69.9 L43.4 69.5 L45.8 68.8 L48.2 67.9 L50.7 66.8 L53.3 65.9 L56.1 65.1 L58.9 64.7 L61.8 64.9 L64.5 65.6 L67.0 66.9 L69.2 68.7 L71.2 70.8 L72.9 73.0 L74.4 75.3 L76.0 77.4 L77.6 79.3 L79.4 81.0 L81.4 82.6 L83.5 84.3 L85.7 86.1 L87.7 88.1 L89.5 90.4 L90.8 92.9 L91.5 95.6 L91.6 98.4 L91.2 101.3Z",
  "M72.2 104.0 L71.7 105.4 L71.4 106.7 L71.5 108.1 L71.8 109.7 L72.2 111.4 L72.6 113.2 L72.7 115.0 L72.4 116.8 L71.7 118.3 L70.6 119.6 L69.1 120.5 L67.3 121.0 L65.5 121.3 L63.7 121.4 L62.1 121.5 L60.6 121.7 L59.3 122.2 L58.2 123.0 L57.0 124.0 L55.7 125.2 L54.4 126.4 L52.8 127.4 L51.2 128.1 L49.5 128.3 L47.8 127.9 L46.3 127.0 L44.9 125.8 L43.8 124.4 L42.8 122.9 L41.9 121.5 L41.0 120.3 L39.9 119.5 L38.7 118.8 L37.2 118.3 L35.5 117.9 L33.8 117.3 L32.1 116.4 L30.7 115.3 L29.7 113.9 L29.2 112.3 L29.2 110.5 L29.6 108.8 L30.3 107.1 L31.1 105.5 L31.8 104.0 L32.3 102.6 L32.6 101.3 L32.5 99.9 L32.2 98.3 L31.8 96.6 L31.4 94.8 L31.3 93.0 L31.6 91.2 L32.3 89.7 L33.4 88.4 L34.9 87.5 L36.7 87.0 L38.5 86.7 L40.3 86.6 L41.9 86.5 L43.4 86.3 L44.7 85.8 L45.8 85.0 L47.0 84.0 L48.3 82.8 L49.6 81.6 L51.2 80.6 L52.8 79.9 L54.5 79.7 L56.2 80.1 L57.7 81.0 L59.1 82.2 L60.2 83.6 L61.2 85.1 L62.1 86.5 L63.0 87.7 L64.1 88.5 L65.3 89.2 L66.8 89.7 L68.5 90.1 L70.2 90.7 L71.9 91.6 L73.3 92.7 L74.3 94.1 L74.8 95.7 L74.8 97.5 L74.4 99.2 L73.7 100.9 L72.9 102.5Z"
];

export type FormiState = "idle" | "happy" | "wait" | "sleep";

const LABEL: Record<FormiState, string> = {
  idle: "Formi đang vẫy chào",
  happy: "Formi vui vì lượt đã được duyệt",
  wait: "Formi đang chờ",
  sleep: "Formi đang ngủ vì chưa có gì",
};

const L = { fill: "none", stroke: INK, strokeWidth: 2.6, strokeLinecap: "round" as const, strokeLinejoin: "round" as const };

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

function Body({ pal }: { pal: string[] }) {
  return (
    <>
      <defs>
        <clipPath id="fm-clip">
          <rect x="38" y="24" width="64" height="76" rx="18" />
        </clipPath>
        <linearGradient id="fm-shine" x1="0" y1="0" x2="0" y2="1">
          <stop offset="0" stopColor="#fff" stopOpacity=".55" />
          <stop offset=".5" stopColor="#fff" stopOpacity="0" />
        </linearGradient>
        <filter id="fm-blur">
          <feGaussianBlur stdDeviation="0.9" />
        </filter>
      </defs>
      <g clipPath="url(#fm-clip)">
        <rect x="38" y="24" width="64" height="76" fill={pal[0]} />
        <g filter="url(#fm-blur)">
          {BANDS.map((d, i) => (
            <path key={i} d={d} fill={pal[Math.min(i, 4)]} />
          ))}
        </g>
        <rect x="38" y="24" width="64" height="76" fill="url(#fm-shine)" />
      </g>
      <path d="M50 38h26M50 45h16" stroke="#fff" strokeOpacity=".85" strokeWidth="3" strokeLinecap="round" />
      <rect x="58" y="17" width="24" height="11" rx="5.5" fill="#fff" stroke={INK} strokeWidth="2.4" />
    </>
  );
}

function Face({ state }: { state: FormiState }) {
  switch (state) {
    case "idle":
      return (
        <>
          <g className="fm-blink">
            <circle cx="62" cy="66" r="2.3" fill={INK} />
            <circle cx="78" cy="66" r="2.3" fill={INK} />
          </g>
          <path d="M66 72q4 4 8 0" {...L} />
        </>
      );
    case "happy":
      return (
        <>
          <path d="M58 67q4-5 8 0M74 67q4-5 8 0" {...L} />
          <path d="M64 72q6 7 12 0z" fill={INK} />
        </>
      );
    case "wait":
      return (
        <>
          <g className="fm-look">
            <circle cx="61" cy="66" r="2.3" fill={INK} />
            <circle cx="77" cy="66" r="2.3" fill={INK} />
          </g>
          <path d="M66 74h7" {...L} />
        </>
      );
    case "sleep":
      return (
        <>
          <path d="M58 66q4 4 8 0M74 66q4 4 8 0" {...L} />
          <circle cx="70" cy="75" r="2.2" {...L} />
        </>
      );
  }
}

function Limbs({ state }: { state: FormiState }) {
  if (state === "happy") {
    return (
      <>
        <path d="M60 100l-6 14 -7-2" {...L} />
        <path d="M80 100l6 14 7-2" {...L} />
        <g className="fm-cheer-l">
          <path d="M38 62q-12-8-14-22" {...L} />
          <circle cx="23" cy="38" r="3.2" {...L} />
        </g>
        <g className="fm-cheer-r">
          <path d="M102 62q12-8 14-22" {...L} />
          <circle cx="117" cy="38" r="3.2" {...L} />
        </g>
      </>
    );
  }
  const legs = (
    <>
      <path d="M60 100v18l-6 2" {...L} />
      <path d="M80 100v18l6 2" {...L} />
    </>
  );
  if (state === "idle") {
    return (
      <>
        {legs}
        <path d="M38 70q-10 6-4 16q4 3 8-2" {...L} />
        <g className="fm-wave">
          <path d="M102 64q11-6 13-18" {...L} />
          <circle cx="115.5" cy="42.5" r="3.6" {...L} fill="#fff" />
          <path d="M113.6 39.4l-1.6-6.4M117.6 39.6l2.4-5.6" {...L} />
        </g>
      </>
    );
  }
  if (state === "wait") {
    return (
      <>
        {legs}
        <path d="M38 72q-8 8 4 10" {...L} />
        <path d="M102 72q8 8-4 10" {...L} />
      </>
    );
  }
  return (
    <>
      {legs}
      <path d="M38 72q-6 10-2 16" {...L} />
      <path d="M102 72q6 10 2 16" {...L} />
    </>
  );
}

export function Formi({ state = "idle", size = 120, className, label }: { state?: FormiState; size?: number; className?: string; label?: string }) {
  const pal = state === "wait" || state === "sleep" ? COOL : WARM;
  return (
    <svg width={size} height={Math.round((size * 124) / 120)} viewBox="12 8 120 124" role="img" aria-label={label ?? LABEL[state]} className={className}>
      <ellipse cx="70" cy="124" rx="24" ry="3.5" fill={INK} opacity=".07" />
      <g className={state === "happy" ? "fm-jump" : "fm-bob"}>
        <Body pal={pal} />
        <Limbs state={state} />
        <Face state={state} />
        {state === "wait" && (
          <g className="fm-flip">
            <path d="M66 84h8l-4 6 4 6h-8l4-6z" fill="#fff" stroke={INK} strokeWidth="2" strokeLinejoin="round" />
          </g>
        )}
      </g>
      {state === "happy" && (
        <>
          <Spark x={20} y={20} s={6} color="#FFD45C" delay={0} />
          <Spark x={124} y={24} s={5} color="#8FA8F0" delay={0.3} />
          <Spark x={126} y={96} s={5} color="#FFD45C" delay={0.6} />
        </>
      )}
      {state === "sleep" && (
        <>
          <path className="fm-z" d="M110 30h8l-8 8h8" fill="none" stroke="#8FA8F0" strokeWidth="2.6" strokeLinecap="round" strokeLinejoin="round" />
          <path className="fm-z" style={{ animationDelay: "1.2s" }} d="M120 16h6l-6 6h6" fill="none" stroke="#8FA8F0" strokeWidth="2.6" strokeLinecap="round" strokeLinejoin="round" />
        </>
      )}
    </svg>
  );
}
