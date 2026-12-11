// Batch NT1: manifest để ghim Fillback ra màn hình chính (Next phục vụ ở /manifest.webmanifest).
// Biểu tượng PNG sinh bằng scripts/gen-pwa-icons.mjs từ app/icon.svg.
import type { MetadataRoute } from "next";

export default function manifest(): MetadataRoute.Manifest {
  return {
    id: "/",
    name: "Fillback",
    short_name: "Fillback",
    description: "Fillback: điền một form, nhận lại một form. Trao đổi lượt khảo sát giữa sinh viên, mỗi lượt được xác nhận tự động.",
    lang: "vi",
    start_url: "/surveys?src=pwa",
    scope: "/",
    display: "standalone",
    background_color: "#F8F7F4",
    theme_color: "#F8F7F4",
    icons: [
      { src: "/icons/icon-192.png", sizes: "192x192", type: "image/png", purpose: "any" },
      { src: "/icons/icon-512.png", sizes: "512x512", type: "image/png", purpose: "any" },
      { src: "/icons/icon-512-maskable.png", sizes: "512x512", type: "image/png", purpose: "maskable" },
    ],
  };
}
