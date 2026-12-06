// Batch FG: dòng link cuối trang pháp lý, dẫn tới các văn bản còn lại (không lặp lại trang đang xem).
import Link from "next/link";

const DOCS = [
  { href: "/legal/terms", label: "Điều khoản sử dụng" },
  { href: "/legal/data-notice", label: "Thông báo xử lý dữ liệu" },
  { href: "/legal/refund", label: "Chính sách thanh toán và hoàn tiền" },
] as const;

export function LegalLinks({ current }: { current: (typeof DOCS)[number]["href"] }) {
  const others = DOCS.filter((d) => d.href !== current);
  return (
    <p className="t-cap c2 mt-4 border-t border-border pt-4">
      Văn bản liên quan:{" "}
      {others.map((d, i) => (
        <span key={d.href}>
          {i > 0 && " · "}
          <Link href={d.href} className="font-semibold text-foreground underline underline-offset-2">
            {d.label}
          </Link>
        </span>
      ))}
    </p>
  );
}
