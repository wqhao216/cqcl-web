// Batch B1b: trang minh họa giao diện Gói Tăng tốc bằng dữ liệu mẫu, để chụp ảnh docs/screenshots/b1b-*.png.
// CHỈ chạy trên máy dev (npm run dev). Bản build production (Vercel preview và production) trả 404.
// Không gọi database: các nút chạy ở chế độ demo. Tài khoản ngân hàng là giá trị giữ chỗ DEMO-KB06 (KB-06 chưa chốt).
import { notFound } from "next/navigation";
import { Suspense } from "react";
import { B1bFixtures } from "./fixtures";

export const metadata = { title: "Minh họa B1b", robots: { index: false } };

type Search = Promise<{ view?: string }>;

export default function DevB1bPage({ searchParams }: { searchParams: Search }) {
  if (process.env.NODE_ENV === "production") notFound();
  return (
    <Suspense fallback={null}>
      <Body searchParams={searchParams} />
    </Suspense>
  );
}

async function Body({ searchParams }: { searchParams: Search }) {
  const { view } = await searchParams;
  return <B1bFixtures view={view ?? "all"} />;
}
