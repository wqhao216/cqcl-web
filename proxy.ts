import { canonicalRedirect, requestHost } from "@/lib/site-url";
import { updateSession } from "@/lib/supabase/proxy";
import { NextResponse, type NextRequest } from "next/server";

export async function proxy(request: NextRequest) {
  // Batch DM1: bản production chỉ phục vụ ở tên miền chính (NEXT_PUBLIC_SITE_URL). Mở cqcl-web.vercel.app hay
  // www.fillback.io.vn thì chuyển 308, giữ nguyên đường dẫn và query (kể cả /auth/callback?code=…). Không chuyển /api/*.
  // Chạy trước updateSession để không tạo phiên Supabase trên tên miền sắp rời.
  const target = canonicalRedirect({
    vercelEnv: process.env.VERCEL_ENV,
    siteUrl: process.env.NEXT_PUBLIC_SITE_URL,
    host: requestHost(request.headers.get("x-forwarded-host"), request.headers.get("host")),
    pathname: request.nextUrl.pathname,
    search: request.nextUrl.search,
  });
  if (target) return NextResponse.redirect(target, 308);
  return await updateSession(request);
}

export const config = {
  matcher: [
    /*
     * Match all request paths except:
     * - _next/static (static files)
     * - _next/image (image optimization files)
     * - favicon.ico (favicon file)
     * - images - .svg, .png, .jpg, .jpeg, .gif, .webp
     * Feel free to modify this pattern to include more paths.
     */
    "/((?!_next/static|_next/image|favicon.ico|.*\\.(?:svg|png|jpg|jpeg|gif|webp)$).*)",
  ],
};
