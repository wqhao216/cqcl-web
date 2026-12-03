import Link from "next/link";
import { Formi } from "@/components/brand/formi";
import { Wordmark } from "@/components/brand-logo";

// Trang 404: màn hình cảm xúc, dùng quầng màu và Formi ngủ.
export default function NotFound() {
  return (
    <main className="bg-mesh flex min-h-screen flex-col items-center justify-center gap-8 p-6">
      <Wordmark height={28} />
      <div className="card-soft flex w-full max-w-[420px] flex-col items-center gap-3 p-8 text-center">
        <Formi state="sleep" size={112} />
        <h1 className="t-t2">Không tìm thấy trang</h1>
        <p className="t-sub c2">Link có thể đã hỏng, hoặc form đã đóng.</p>
        <Link
          href="/surveys"
          className="press mt-2 inline-flex h-12 items-center justify-center rounded-full bg-primary px-7 text-[15px] font-semibold text-primary-foreground"
        >
          Xem các form khác
        </Link>
      </div>
    </main>
  );
}
