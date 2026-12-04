// Chi tiết trang trí dùng chung. Nguyên tắc: mỗi màn hình tối đa MỘT điểm nhấn trang trí.

/** Ngôi sao bốn cánh. Chỉ đặt quanh thẻ nổi bật hoặc Formi, không đặt cạnh ô nhập liệu. */
export function Sparkle({ size = 16, color = "#1B2340", className }: { size?: number; color?: string; className?: string }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" aria-hidden className={className}>
      <path d="M12 1.5C12.8 8 16 11.2 22.5 12C16 12.8 12.8 16 12 22.5C11.2 16 8 12.8 1.5 12C8 11.2 11.2 8 12 1.5Z" fill={color} />
    </svg>
  );
}

/** Vòng tiến độ. value: 0 đến 100. */
export function ProgressRing({
  value,
  size = 64,
  stroke = 7,
  color = "#1B2340",
  track = "rgba(27,35,64,0.10)",
  showLabel = true,
}: {
  value: number;
  size?: number;
  stroke?: number;
  color?: string;
  track?: string;
  showLabel?: boolean;
}) {
  const v = Math.max(0, Math.min(100, Math.round(value)));
  const r = (size - stroke) / 2;
  const c = 2 * Math.PI * r;
  return (
    <svg width={size} height={size} viewBox={`0 0 ${size} ${size}`} role="img" aria-label={`${v}%`}>
      <circle cx={size / 2} cy={size / 2} r={r} fill="none" stroke={track} strokeWidth={stroke} />
      <circle
        cx={size / 2}
        cy={size / 2}
        r={r}
        fill="none"
        stroke={color}
        strokeWidth={stroke}
        strokeLinecap="round"
        strokeDasharray={`${(c * v) / 100} ${c}`}
        transform={`rotate(-90 ${size / 2} ${size / 2})`}
      />
      {showLabel && (
        <text x="50%" y="50%" textAnchor="middle" dominantBaseline="central" fontSize={Math.round(size * 0.24)} fontWeight={800} fill="#1B2340">
          {v}%
        </text>
      )}
    </svg>
  );
}

/** Mũi tên vòng nhỏ lấy từ logo, thỉnh thoảng xoay một vòng. Dùng trong nút "Điền ngay". */
export function LoopArrow({ size = 18, color = "currentColor" }: { size?: number; color?: string }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" aria-hidden>
      <g className="fb-spin">
        <path d="M5 9h10a4.5 4.5 0 0 1 0 9h-3" fill="none" stroke={color} strokeWidth="2.4" strokeLinecap="round" />
        <path d="M14 15l-3 3 3 3" fill="none" stroke={color} strokeWidth="2.4" strokeLinecap="round" strokeLinejoin="round" />
      </g>
    </svg>
  );
}
