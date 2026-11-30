import Link from "next/link";

export const metadata = { title: "Chưa đủ tuổi tham gia" };

export default function Page() {
  return (
    <main className="flex min-h-svh w-full items-center justify-center bg-background p-6">
      <div className="flex w-full max-w-[420px] flex-col gap-3 rounded-2xl bg-card p-6 text-center">
        <h1 className="t-t2">Chưa đủ tuổi tham gia</h1>
        <p className="t-sub c2">
          Nền tảng chỉ dành cho người từ 18 tuổi. Tài khoản vừa tạo đã được xoá và hồ sơ của
          bạn không được lưu lại.
        </p>
        <Link
          href="/login"
          className="press mt-2 inline-flex min-h-[50px] items-center justify-center rounded-xl bg-secondary px-6 text-[17px] font-semibold text-secondary-foreground"
        >
          Về trang đăng nhập
        </Link>
      </div>
    </main>
  );
}
