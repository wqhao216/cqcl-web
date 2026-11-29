import Link from "next/link";

export default function NotFound() {
  return (
    <main className="flex min-h-screen items-center justify-center bg-background p-6">
      <div className="flex w-full max-w-[420px] flex-col items-center gap-2 rounded-2xl bg-card p-6 text-center">
        <span className="t-hl">Không tìm thấy bài</span>
        <span className="t-sub c2">Link có thể đã hỏng hoặc bài đã đóng.</span>
        <Link href="/surveys" className="press mt-2 inline-flex min-h-[50px] items-center justify-center rounded-xl bg-primary px-6 text-[17px] font-semibold text-primary-foreground">
          Xem các khảo sát khác
        </Link>
      </div>
    </main>
  );
}
