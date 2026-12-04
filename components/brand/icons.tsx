// Bộ icon Fillback: nét 1,5px khi bình thường, bản đặc kèm một điểm màu bơ khi đang chọn.
// Màu nét lấy từ currentColor, nên chỉ cần đổi màu chữ (text-...) là icon đổi theo.

export type IconName =
  | "explore" | "post" | "forms" | "turns" | "wallet" | "reconcile" | "bell" | "profile" | "home"
  | "gift" | "lock" | "unlock" | "clock" | "coin" | "return" | "check" | "star" | "spark"
  | "gear" | "shield" | "logout" | "chat" | "chart" | "chevron" | "robot" | "copy";

const P = {
  home: "M4 10.4c0-.6.3-1.2.8-1.6l6.2-4.8a1.6 1.6 0 0 1 2 0l6.2 4.8c.5.4.8 1 .8 1.6V18a2.5 2.5 0 0 1-2.5 2.5h-11A2.5 2.5 0 0 1 4 18z",
  doc: "M13.6 3.5H7.5A2.5 2.5 0 0 0 5 6v12a2.5 2.5 0 0 0 2.5 2.5h9A2.5 2.5 0 0 0 19 18V8.9z",
  ticket: "M3.5 7.5A1.5 1.5 0 0 1 5 6h14a1.5 1.5 0 0 1 1.5 1.5v2.3a2.2 2.2 0 0 0 0 4.4v2.3A1.5 1.5 0 0 1 19 18H5a1.5 1.5 0 0 1-1.5-1.5v-2.3a2.2 2.2 0 0 0 0-4.4z",
  wallet: "M4 7.5A2.5 2.5 0 0 1 6.5 5h11A2.5 2.5 0 0 1 20 7.5v9a2.5 2.5 0 0 1-2.5 2.5h-11A2.5 2.5 0 0 1 4 16.5z",
  bell: "M6 10a6 6 0 0 1 12 0v3.6l1.4 2.6a.8.8 0 0 1-.7 1.2H5.3a.8.8 0 0 1-.7-1.2L6 13.6z",
  body: "M5.5 19.6c.8-3 3.4-5.1 6.5-5.1s5.7 2.1 6.5 5.1a.8.8 0 0 1-.8 1H6.3a.8.8 0 0 1-.8-1z",
  stackBack: "M9 3.5h8A2.5 2.5 0 0 1 19.5 6v9",
  stackFront: "M6.5 6.5h7A2.5 2.5 0 0 1 16 9v9a2.5 2.5 0 0 1-2.5 2.5h-7A2.5 2.5 0 0 1 4 18V9a2.5 2.5 0 0 1 2.5-2.5z",
};

const ACCENT = "#FFD45C";

function Line({ name }: { name: IconName }) {
  switch (name) {
    case "home":
      return <><path d={P.home} /><path d="M9.8 16.5h4.4" /></>;
    case "explore":
      return <><circle cx="12" cy="12" r="8.5" /><path d="M15.2 8.8l-1.8 4.6-4.6 1.8 1.8-4.6z" /></>;
    case "post":
      return <><path d={P.doc} /><path d="M13.6 3.5V7a1.9 1.9 0 0 0 1.9 1.9H19" /><path d="M12 11.6v5M9.5 14.1h5" /></>;
    case "forms":
      return <><path d={P.stackBack} /><path d={P.stackFront} /><path d="M7.5 12h5M7.5 15.5h3" /></>;
    case "turns":
      return <><path d={P.ticket} /><path d="M15 6.5v11" strokeDasharray="1.6 2.4" /></>;
    case "wallet":
      return <><path d={P.wallet} /><path d="M20 9.5h-3.2a2.5 2.5 0 0 0 0 5H20" /></>;
    case "reconcile":
      return <><path d="M4 8.5v-2A2.5 2.5 0 0 1 6.5 4h2M15.5 4h2A2.5 2.5 0 0 1 20 6.5v2M20 15.5v2a2.5 2.5 0 0 1-2.5 2.5h-2M8.5 20h-2A2.5 2.5 0 0 1 4 17.5v-2" /><path d="M8.6 12.3l2.3 2.3 4.6-4.8" /></>;
    case "bell":
      return <><path d={P.bell} /><path d="M10 20.4a2.3 2.3 0 0 0 4 0" /></>;
    case "profile":
      return <><circle cx="12" cy="8.3" r="3.6" /><path d={P.body} /></>;
    default:
      return null;
  }
}

function Solid({ name }: { name: IconName }) {
  const F = { fill: "currentColor" };
  const A = { stroke: ACCENT, strokeWidth: 1.8 };
  switch (name) {
    case "home":
      return <><path d={P.home} {...F} /><path d="M9.8 16.5h4.4" {...A} /></>;
    case "explore":
      return <><circle cx="12" cy="12" r="8.5" {...F} /><path d="M15.2 8.8l-1.8 4.6-4.6 1.8 1.8-4.6z" fill={ACCENT} stroke={ACCENT} /></>;
    case "post":
      return <><path d={P.doc} {...F} /><path d="M12 11.6v5M9.5 14.1h5" {...A} /></>;
    case "forms":
      return <><path d={P.stackBack} /><path d={P.stackFront} {...F} /><path d="M7.5 12h5M7.5 15.5h3" {...A} /></>;
    case "turns":
      return <><path d={P.ticket} {...F} /><path d="M15 7.5v9" {...A} strokeDasharray="1.6 2.4" /></>;
    case "wallet":
      return <><path d={P.wallet} {...F} /><circle cx="16.5" cy="12" r="1.6" fill={ACCENT} stroke="none" /></>;
    case "reconcile":
      return <><rect x="4" y="4" width="16" height="16" rx="5" {...F} /><path d="M8.6 12.3l2.3 2.3 4.6-4.8" {...A} /></>;
    case "bell":
      return <><path d={P.bell} {...F} /><path d="M10 20.4a2.3 2.3 0 0 0 4 0" /><circle cx="17.6" cy="5.4" r="2.6" fill="#FF8A6B" stroke="#fff" strokeWidth="1.6" /></>;
    case "profile":
      return <><circle cx="12" cy="8.3" r="3.6" {...F} /><path d={P.body} {...F} /></>;
    default:
      return null;
  }
}


// Icon phụ (dùng trong danh sách, không dùng cho điều hướng): bản đặc giống bản nét.
function Extra({ name }: { name: IconName }) {
  switch (name) {
    case "gift":
      return <><rect x="4" y="9" width="16" height="11" rx="2.5" /><path d="M3.5 9h17M12 9v11" /><path d="M12 9c-1.5-3.5-5-3.5-5-1.2C7 9 9 9 12 9zM12 9c1.5-3.5 5-3.5 5-1.2C17 9 15 9 12 9z" /></>;
    case "lock":
      return <><rect x="5" y="10.5" width="14" height="10" rx="3" /><path d="M8.5 10.5V8a3.5 3.5 0 0 1 7 0v2.5" /><path d="M12 14.5v2" /></>;
    case "unlock":
      return <><rect x="5" y="10.5" width="14" height="10" rx="3" /><path d="M8.5 10.5V8a3.5 3.5 0 0 1 6.8-1.2" /><path d="M12 14.5v2" /></>;
    case "clock":
      return <><circle cx="12" cy="12" r="8.5" /><path d="M12 7.5V12l3 2" /></>;
    case "coin":
      return <><circle cx="12" cy="12" r="8.5" /><path d="M12 7.8l1.3 2.7 3 .4-2.2 2.1.5 3-2.6-1.4-2.6 1.4.5-3-2.2-2.1 3-.4z" /></>;
    case "return":
      return <><path d="M9 7L5 11l4 4" /><path d="M5 11h9.5a4.5 4.5 0 0 1 0 9H12" /></>;
    case "check":
      return <><circle cx="12" cy="12" r="8.5" /><path d="M8.3 12.3l2.5 2.5 5-5.2" /></>;
    case "star":
      return <path d="M12 4l2.3 4.8 5.2.7-3.8 3.6.9 5.2L12 15.8l-4.6 2.5.9-5.2-3.8-3.6 5.2-.7z" />;
    case "spark":
      return <path d="M12 3.5c.6 4.6 2.9 6.9 7.5 7.5-4.6.6-6.9 2.9-7.5 7.5-.6-4.6-2.9-6.9-7.5-7.5 4.6-.6 6.9-2.9 7.5-7.5z" />;
    case "gear":
      return <><circle cx="12" cy="12" r="3" /><path d="M12 3.5v2M12 18.5v2M3.5 12h2M18.5 12h2M6 6l1.4 1.4M16.6 16.6L18 18M6 18l1.4-1.4M16.6 7.4L18 6" /></>;
    case "shield":
      return <><path d="M12 3.5l7 2.6v5.4c0 4.4-3 7.7-7 9-4-1.3-7-4.6-7-9V6.1z" /><path d="M9 12l2 2 4-4.2" /></>;
    case "logout":
      return <><path d="M14 4.5H7.5A2.5 2.5 0 0 0 5 7v10a2.5 2.5 0 0 0 2.5 2.5H14" /><path d="M11 12h9M17 8.5l3.5 3.5-3.5 3.5" /></>;
    case "chat":
      return <path d="M5 5.5h14A1.5 1.5 0 0 1 20.5 7v8.5A1.5 1.5 0 0 1 19 17h-7.5L7 20.5V17H5a1.5 1.5 0 0 1-1.5-1.5V7A1.5 1.5 0 0 1 5 5.5z" />;
    case "chart":
      return <><path d="M4 20h16" /><rect x="6" y="11" width="3" height="6" rx="1" /><rect x="10.5" y="7" width="3" height="10" rx="1" /><rect x="15" y="13" width="3" height="4" rx="1" /></>;
    case "chevron":
      return <path d="M9.5 6l6 6-6 6" />;
    case "robot":
      return <><rect x="5" y="8" width="14" height="11" rx="3.5" /><path d="M12 4.5V8" /><circle cx="12" cy="4" r="1" /><circle cx="9.5" cy="13" r="1.1" /><circle cx="14.5" cy="13" r="1.1" /><path d="M10 16.2h4" /></>;
    case "copy":
      return <><rect x="8" y="8" width="12" height="12" rx="3" /><path d="M16 8V6.5A2.5 2.5 0 0 0 13.5 4h-7A2.5 2.5 0 0 0 4 6.5v7A2.5 2.5 0 0 0 6.5 16H8" /></>;
    default:
      return null;
  }
}

const EXTRA = new Set<IconName>(["gift", "lock", "unlock", "clock", "coin", "return", "check", "star", "spark", "gear", "shield", "logout", "chat", "chart", "chevron", "robot", "copy"]);

export function Icon({ name, solid = false, size = 22, className, label }: { name: IconName; solid?: boolean; size?: number; className?: string; label?: string }) {
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth={1.5}
      strokeLinecap="round"
      strokeLinejoin="round"
      className={className}
      role={label ? "img" : undefined}
      aria-label={label}
      aria-hidden={label ? undefined : true}
    >
      {EXTRA.has(name) ? <Extra name={name} /> : solid ? <Solid name={name} /> : <Line name={name} />}
    </svg>
  );
}
