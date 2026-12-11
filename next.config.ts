import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  cacheComponents: true,
  // Batch NT1: service worker luôn lấy bản mới (không lưu đệm), phạm vi cả site
  async headers() {
    return [
      {
        source: "/sw.js",
        headers: [
          { key: "Cache-Control", value: "no-cache, no-store, must-revalidate" },
          { key: "Content-Type", value: "application/javascript; charset=utf-8" },
          { key: "Service-Worker-Allowed", value: "/" },
        ],
      },
    ];
  },
};

export default nextConfig;
