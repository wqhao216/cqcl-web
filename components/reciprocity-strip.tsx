// Batch CQ1 "Có qua có lại": dải nhắc dùng chung (server component).
// Batch NT1: không còn trang nào dùng, thay bởi ReciprocityBanner (NT1) ở components/reciprocity-banner.tsx.
// Giữ file để dùng lại nếu cần.
// N = số form đang mở của người từng điền cho bạn mà bạn điền được (available.length của fn_reciprocity_for_me).
// N < 1 thì không hiện gì. Trang gọi RPC tự bắt lỗi: lỗi thì truyền 0, dải ẩn.
import Link from "next/link";
import { Icon } from "@/components/brand/icons";

export function ReciprocityStrip({ count }: { count: number }) {
  if (!(count >= 1)) return null;
  return (
    <div className="flex flex-wrap items-center justify-between gap-x-4 gap-y-2 rounded-3xl border border-border bg-card px-5 py-4">
      <p className="t-sub flex min-w-0 flex-1 items-center gap-3">
        <span className="flex h-9 w-9 flex-none items-center justify-center rounded-full bg-peach-soft">
          <Icon name="gift" size={18} />
        </span>
        <span>
          <b>{count}</b> người từng điền form cho bạn đang cần lượt
        </span>
      </p>
      <Link
        href="/co-qua-co-lai"
        className="press inline-flex h-10 flex-none items-center rounded-full border border-border bg-card px-5 text-sm font-semibold"
      >
        Xem
      </Link>
    </div>
  );
}
