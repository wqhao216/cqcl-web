import type { Metadata, Viewport } from "next";
import { Be_Vietnam_Pro } from "next/font/google";
import { ThemeProvider } from "next-themes";
import { siteUrl } from "@/lib/site-url";
import "./globals.css";

// Một họ chữ duy nhất cho cả app: Be Vietnam Pro (đủ dấu tiếng Việt).
// Tiêu đề dùng đậm 700-800 và giãn chữ hẹp, nội dung 400-600.
const sans = Be_Vietnam_Pro({
  subsets: ["latin", "vietnamese"],
  weight: ["400", "500", "600", "700", "800"],
  variable: "--font-sans",
  display: "swap",
});

export const metadata: Metadata = {
  // Batch DM1: ảnh xem trước khi chia sẻ link trỏ về tên miền chính (NEXT_PUBLIC_SITE_URL), không về *.vercel.app
  metadataBase: new URL(siteUrl()),
  title: { default: "Fillback · Có đi, có form", template: "%s · Fillback" },
  description: "Fillback: điền một form, nhận lại một form. Trao đổi lượt khảo sát giữa sinh viên, mỗi lượt được xác nhận tự động.",
  // Batch NT1: ghim ra màn hình chính (app/manifest.ts, biểu tượng trong public/icons)
  manifest: "/manifest.webmanifest",
  appleWebApp: { capable: true, title: "Fillback", statusBarStyle: "default" },
  // Khai báo icons thì Next bỏ icon tự sinh từ app/icon.svg, nên ghi lại icon.svg ở đây.
  icons: { icon: [{ url: "/icon.svg", type: "image/svg+xml" }], apple: "/icons/apple-touch-icon.png" },
};

export const viewport: Viewport = {
  themeColor: "#F8F7F4",
};

export default function RootLayout({ children }: Readonly<{ children: React.ReactNode }>) {
  return (
    <html lang="vi" suppressHydrationWarning className={sans.variable}>
      <body className="font-sans antialiased">
        <ThemeProvider attribute="class" defaultTheme="light" enableSystem={false} disableTransitionOnChange>
          {children}
        </ThemeProvider>
      </body>
    </html>
  );
}
