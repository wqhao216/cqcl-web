"use client";

// Batch NT1b: hướng dẫn ghim Fillback từng bước, riêng cho Android và iPhone.
// - Hai nút chọn máy (biểu tượng Android, Apple). Trang tự chọn sẵn đúng loại máy đang dùng, người dùng bấm đổi được
//   (ví dụ đang mở trên máy tính, hoặc đang chỉ cho bạn).
// - Mỗi bước: hình vẽ màn hình điện thoại khoanh đúng chỗ cần bấm, tiêu đề, giải thích, "Bước x/6", Quay lại, Tiếp, Xong.
//   Cùng kiểu với hướng dẫn sử dụng (driver.js, lib/tour.ts) nhưng nằm trong trang, vì các nút cần bấm (Chia sẻ, ⋮)
//   thuộc trình duyệt, không nằm trong Fillback nên không tô sáng trực tiếp được.
// - Hình vẽ chỉ minh họa, không phải ảnh chụp: tên nút ghi đúng chữ tiếng Việt trên máy.
import { useEffect, useRef, useState } from "react";
import { Formi } from "@/components/brand/formi";
import { cn } from "@/lib/utils";

export type DeviceKind = "android" | "iphone";

const btnPrimary =
  "press inline-flex h-11 items-center justify-center gap-2 rounded-full bg-primary px-6 text-sm font-semibold text-primary-foreground";
const btnOutline =
  "press inline-flex h-11 items-center justify-center gap-2 rounded-full border border-border bg-card px-5 text-sm font-semibold";

// ---------------------------------------------------------------------------------------------------------------
// Biểu tượng máy
// ---------------------------------------------------------------------------------------------------------------
export function AndroidGlyph({ size = 24 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" aria-hidden>
      <path d="M7.6 9.2 5.9 6.6M16.4 9.2l1.7-2.6" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" />
      <path d="M3 17.5a9 9 0 0 1 18 0z" fill="currentColor" />
      <circle cx="8.3" cy="13.9" r="1.1" fill="hsl(var(--card))" />
      <circle cx="15.7" cy="13.9" r="1.1" fill="hsl(var(--card))" />
    </svg>
  );
}

export function AppleGlyph({ size = 24 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="currentColor" aria-hidden>
      <path d="M16.4 12.7c0-2.3 1.9-3.4 2-3.5-1.1-1.6-2.8-1.8-3.4-1.8-1.4-.1-2.8.9-3.5.9-.7 0-1.8-.8-3-.8-1.5 0-3 .9-3.8 2.3-1.6 2.8-.4 7 1.2 9.3.8 1.1 1.7 2.4 2.9 2.3 1.2 0 1.6-.7 3-.7s1.8.7 3 .7c1.3 0 2.1-1.1 2.8-2.3.9-1.3 1.3-2.6 1.3-2.7 0 0-2.5-1-2.5-3.7z" />
      <path d="M14.2 5.8c.6-.8 1.1-1.9 1-3-1 0-2.1.7-2.8 1.5-.6.7-1.1 1.8-1 2.9 1 .1 2.1-.6 2.8-1.4z" />
    </svg>
  );
}

// ---------------------------------------------------------------------------------------------------------------
// Chọn máy
// ---------------------------------------------------------------------------------------------------------------
export function DevicePicker({
  value,
  detected,
  onChange,
}: {
  value: DeviceKind | null;
  detected: DeviceKind | null;
  onChange: (v: DeviceKind) => void;
}) {
  const items: { v: DeviceKind; label: string; icon: React.ReactNode }[] = [
    { v: "android", label: "Android", icon: <AndroidGlyph size={26} /> },
    { v: "iphone", label: "iPhone", icon: <AppleGlyph size={26} /> },
  ];
  return (
    <div className="space-y-2">
      <p className="t-sub font-semibold">Bạn dùng điện thoại nào?</p>
      <div role="radiogroup" aria-label="Chọn loại điện thoại" className="grid grid-cols-2 gap-3">
        {items.map((it) => {
          const on = value === it.v;
          return (
            <button
              key={it.v}
              type="button"
              role="radio"
              aria-checked={on}
              onClick={() => onChange(it.v)}
              className={cn(
                "press relative flex h-[72px] items-center justify-center gap-3 rounded-2xl border-2 bg-card px-3 text-[16px] font-bold outline-none transition-colors focus-visible:ring-2 focus-visible:ring-ring",
                on ? "border-foreground shadow-soft" : "border-border text-muted-foreground hover:text-foreground",
              )}
            >
              <span className={cn(on && (it.v === "android" ? "text-success" : "text-foreground"))}>{it.icon}</span>
              {it.label}
              {detected === it.v && (
                <span className="absolute -top-2.5 right-3 rounded-full bg-butter px-2 py-0.5 text-[11px] font-bold text-foreground">
                  Máy của bạn
                </span>
              )}
            </button>
          );
        })}
      </div>
    </div>
  );
}

// ---------------------------------------------------------------------------------------------------------------
// Hình minh họa: khung điện thoại và dấu "bấm vào đây"
// ---------------------------------------------------------------------------------------------------------------
/** Chỗ cần bấm: viền màu và chấm nhấp nháy (tắt nhấp nháy khi máy bật giảm chuyển động) */
function Hot({ children, className }: { children: React.ReactNode; className?: string }) {
  return (
    <span className={cn("relative inline-flex rounded-lg ring-2 ring-peri ring-offset-2 ring-offset-white", className)}>
      {children}
      <span aria-hidden className="pointer-events-none absolute -right-2 -top-2 flex h-4 w-4">
        <span className="absolute inline-flex h-full w-full animate-ping rounded-full bg-peri opacity-70 motion-reduce:hidden" />
        <span className="relative inline-flex h-4 w-4 rounded-full border-2 border-white bg-peri" />
      </span>
    </span>
  );
}

/** Khung điện thoại cắt nửa: "top" thấy phần trên màn hình, "bottom" thấy phần dưới */
function Phone({ edge, children }: { edge: "top" | "bottom"; children: React.ReactNode }) {
  return (
    <div
      aria-hidden
      className={cn(
        "relative h-[190px] w-[230px] overflow-hidden border-[5px] border-[#1B2340] bg-white text-[11px] leading-tight text-[#1B2340]",
        edge === "top" ? "rounded-t-[30px] border-b-0" : "rounded-b-[30px] border-t-0",
      )}
    >
      {children}
    </div>
  );
}

function StatusBar() {
  return (
    <div className="flex items-center justify-between px-4 pb-1 pt-2 text-[10px] font-semibold">
      <span>9:41</span>
      <span className="flex gap-1">
        <span className="h-2 w-3 rounded-sm bg-[#1B2340]" />
        <span className="h-2 w-4 rounded-sm bg-[#1B2340]" />
      </span>
    </div>
  );
}

/** Vài dòng giả làm nội dung trang Fillback */
function PageLines({ className }: { className?: string }) {
  return (
    <div className={cn("space-y-2 px-4", className)}>
      <div className="h-3 w-24 rounded bg-[#1B2340]" />
      <div className="h-2 w-40 rounded bg-black/10" />
      <div className="h-14 rounded-xl bg-[#FFF3CC]" />
      <div className="h-10 rounded-xl bg-black/[0.05]" />
    </div>
  );
}

function AppIcon({ label = true }: { label?: boolean }) {
  return (
    <span className="flex flex-col items-center gap-1">
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src="/icons/icon-192.png" alt="" width={40} height={40} className="h-10 w-10 rounded-[11px]" />
      {label && <span className="text-[9px] font-semibold">Fillback</span>}
    </span>
  );
}

/** Màn hình chính với biểu tượng Fillback được khoanh */
function HomeScreen({ ios }: { ios: boolean }) {
  const cell = <span className="h-10 w-10 rounded-[11px] bg-black/[0.08]" />;
  return (
    <Phone edge="top">
      <div className={cn("h-full", ios ? "bg-[linear-gradient(160deg,#E3E9FF,#FFE2D3)]" : "bg-[linear-gradient(160deg,#DDF4EA,#E3E9FF)]")}>
        <StatusBar />
        <div className="grid grid-cols-4 justify-items-center gap-y-4 px-3 pt-3">
          {cell}
          {cell}
          {cell}
          {cell}
          {cell}
          {cell}
          <Hot className="rounded-[12px]">
            <AppIcon />
          </Hot>
          {cell}
        </div>
      </div>
    </Phone>
  );
}

// ---- Android (Chrome) ----
function ChromeBar({ hotMenu, hotUrl }: { hotMenu?: boolean; hotUrl?: boolean }) {
  const url = (
    <span className="flex h-7 flex-1 items-center gap-1.5 rounded-full bg-black/[0.06] px-3 font-medium">
      <span className="text-[9px]">🔒</span> fillback.io.vn
    </span>
  );
  const menu = <span className="flex h-7 w-6 items-center justify-center text-[16px] font-bold">⋮</span>;
  return (
    <div className="flex items-center gap-2 pb-2 pl-3 pr-5">
      {hotUrl ? <Hot className="flex-1 rounded-full">{url}</Hot> : url}
      <span className="flex h-6 w-6 items-center justify-center rounded-md border border-[#1B2340] text-[9px] font-bold">2</span>
      {hotMenu ? <Hot>{menu}</Hot> : menu}
    </div>
  );
}

function AndroidOpen() {
  return (
    <Phone edge="top">
      <StatusBar />
      <ChromeBar hotUrl />
      <PageLines />
    </Phone>
  );
}

function AndroidMenuButton() {
  return (
    <Phone edge="top">
      <StatusBar />
      <ChromeBar hotMenu />
      <PageLines />
    </Phone>
  );
}

function AndroidMenu() {
  const row = (t: string) => <div className="px-3 py-1.5">{t}</div>;
  return (
    <Phone edge="top">
      <StatusBar />
      <ChromeBar />
      <PageLines className="opacity-40" />
      <div className="absolute right-3 top-8 w-[172px] rounded-xl bg-white py-1 shadow-[0_6px_24px_rgba(27,35,64,0.25)]">
        {row("Thẻ mới")}
        {row("Lịch sử")}
        {row("Dấu trang")}
        <div className="px-1.5 py-0.5">
          <Hot className="w-full">
            <span className="block w-full whitespace-nowrap rounded-lg bg-[#E3E9FF] px-1.5 py-1.5 font-semibold">Thêm vào màn hình chính</span>
          </Hot>
        </div>
        {row("Cài đặt")}
      </div>
    </Phone>
  );
}

function AndroidInstallDialog() {
  return (
    <Phone edge="top">
      <StatusBar />
      <ChromeBar />
      <PageLines className="opacity-30" />
      <div className="absolute inset-x-3 top-12 space-y-3 rounded-2xl bg-white p-3 shadow-[0_6px_24px_rgba(27,35,64,0.25)]">
        <p className="text-[12px] font-bold">Cài đặt ứng dụng</p>
        <div className="flex items-center gap-2">
          <AppIcon label={false} />
          <span>
            <span className="block font-semibold">Fillback</span>
            <span className="block text-[9px] opacity-60">fillback.io.vn</span>
          </span>
        </div>
        <div className="flex justify-end gap-3 font-semibold">
          <span className="px-1 py-1 text-[#2B5CD6]">Hủy</span>
          <Hot className="rounded-full">
            <span className="rounded-full bg-[#2B5CD6] px-3 py-1 text-white">Cài đặt</span>
          </Hot>
        </div>
      </div>
    </Phone>
  );
}

function AndroidPermission() {
  return (
    <Phone edge="bottom">
      <PageLines className="pt-3 opacity-30" />
      <div className="absolute inset-x-2 bottom-3 space-y-2 rounded-2xl bg-[#F1F3F8] p-3 text-center">
        <span className="mx-auto block text-[16px]">🔔</span>
        <p className="text-[11px] font-semibold">Cho phép Fillback gửi thông báo cho bạn?</p>
        <Hot className="w-full rounded-full">
          <span className="block w-full rounded-full bg-[#DCE4F9] py-1.5 font-semibold">Cho phép</span>
        </Hot>
        <span className="block rounded-full py-1 font-semibold opacity-70">Không cho phép</span>
      </div>
    </Phone>
  );
}

// ---- iPhone (Safari) ----
function SafariShareIcon() {
  return (
    <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="#2B5CD6" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
      <path d="M12 3v12M8 7l4-4 4 4" />
      <path d="M7 10H6a2 2 0 0 0-2 2v7a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-7a2 2 0 0 0-2-2h-1" />
    </svg>
  );
}

function SafariBottom({ hotShare, hotUrl }: { hotShare?: boolean; hotUrl?: boolean }) {
  const url = (
    <span className="flex h-8 w-full items-center justify-center rounded-xl bg-white font-medium shadow-[0_1px_4px_rgba(27,35,64,0.15)]">
      fillback.io.vn
    </span>
  );
  const share = (
    <span className="flex h-7 w-7 items-center justify-center">
      <SafariShareIcon />
    </span>
  );
  return (
    <div className="absolute inset-x-0 bottom-0 space-y-2 bg-[#F4F4F6] px-3 pb-4 pt-2">
      {hotUrl ? <Hot className="w-full rounded-xl">{url}</Hot> : url}
      <div className="flex items-center justify-between px-1 text-[15px] text-[#2B5CD6]">
        <span>‹</span>
        <span className="opacity-40">›</span>
        {hotShare ? <Hot>{share}</Hot> : share}
        <span className="text-[13px]">▢</span>
        <span className="text-[13px]">⧉</span>
      </div>
    </div>
  );
}

function IosOpen() {
  return (
    <Phone edge="bottom">
      <PageLines className="pt-3" />
      <SafariBottom hotUrl />
    </Phone>
  );
}

function IosShareButton() {
  return (
    <Phone edge="bottom">
      <PageLines className="pt-3" />
      <SafariBottom hotShare />
    </Phone>
  );
}

function IosShareSheet() {
  const row = (t: string, icon: string) => (
    <div className="flex items-center justify-between px-3 py-1.5">
      <span>{t}</span>
      <span className="opacity-60">{icon}</span>
    </div>
  );
  return (
    <Phone edge="bottom">
      <PageLines className="pt-3 opacity-30" />
      <div className="absolute inset-x-0 bottom-0 space-y-1.5 rounded-t-2xl bg-[#F4F4F6] px-2 pb-4 pt-3">
        <div className="divide-y divide-black/5 rounded-xl bg-white">
          {row("Sao chép", "⎘")}
          {row("Thêm vào Mục ưa thích", "☆")}
        </div>
        <Hot className="w-full rounded-xl">
          <span className="flex w-full items-center justify-between rounded-xl bg-white px-3 py-1.5 font-semibold">
            Thêm vào MH chính
            <span className="flex h-4 w-4 items-center justify-center rounded border border-[#1B2340] text-[10px] leading-none">+</span>
          </span>
        </Hot>
      </div>
    </Phone>
  );
}

function IosAddScreen() {
  return (
    <Phone edge="top">
      <StatusBar />
      <div className="flex items-center justify-between py-1.5 pl-3 pr-5 font-semibold">
        <span className="text-[#2B5CD6]">Hủy</span>
        <span>Thêm vào MH chính</span>
        <Hot>
          <span className="px-1 text-[#2B5CD6]">Thêm</span>
        </Hot>
      </div>
      <div className="mx-3 mt-2 flex items-center gap-2 rounded-xl bg-[#F4F4F6] p-2">
        <AppIcon label={false} />
        <span className="min-w-0">
          <span className="block font-semibold">Fillback</span>
          <span className="block text-[9px] opacity-60">fillback.io.vn</span>
        </span>
      </div>
      <div className="mx-3 mt-2 flex items-center justify-between rounded-xl bg-[#F4F4F6] px-2 py-2">
        <span>Mở dưới dạng ứng dụng web</span>
        <span className="flex h-4 w-7 items-center justify-end rounded-full bg-[#34C759] p-0.5">
          <span className="h-3 w-3 rounded-full bg-white" />
        </span>
      </div>
    </Phone>
  );
}

function IosPermission() {
  return (
    <Phone edge="top">
      <StatusBar />
      <PageLines className="opacity-30" />
      <div className="absolute inset-x-5 top-10 overflow-hidden rounded-2xl bg-[#F4F4F6] text-center">
        <div className="space-y-1 px-3 py-3">
          <p className="text-[11px] font-semibold">&ldquo;Fillback&rdquo; muốn gửi thông báo cho bạn</p>
          <p className="text-[9px] opacity-70">Thông báo có thể là chữ, âm thanh và biểu tượng.</p>
        </div>
        <div className="grid grid-cols-2 border-t border-black/10 text-[#2B5CD6]">
          <span className="border-r border-black/10 py-2">Không cho phép</span>
          <span className="flex items-center justify-center py-1.5">
            <Hot>
              <span className="px-2 py-0.5 font-semibold">Cho phép</span>
            </Hot>
          </span>
        </div>
      </div>
    </Phone>
  );
}

// ---------------------------------------------------------------------------------------------------------------
// Nội dung từng bước
// ---------------------------------------------------------------------------------------------------------------
type WalkStep = { title: string; body: React.ReactNode; art: React.ReactNode };

const ANDROID_STEPS: WalkStep[] = [
  {
    title: "Mở Fillback bằng Chrome",
    body: (
      <>
        Mở <b>fillback.io.vn</b> bằng ứng dụng <b>Chrome</b>. Nếu đang mở trong Zalo, Messenger hay Facebook, bấm <b>⋮</b> rồi chọn{" "}
        <b>Mở bằng trình duyệt</b> trước.
      </>
    ),
    art: <AndroidOpen />,
  },
  {
    title: "Bấm nút ⋮",
    body: (
      <>
        Nút <b>⋮</b> (ba chấm dọc) nằm ở góc trên bên phải, cạnh thanh địa chỉ.
      </>
    ),
    art: <AndroidMenuButton />,
  },
  {
    title: "Chọn “Thêm vào màn hình chính”",
    body: (
      <>
        Một số máy ghi là <b>Cài đặt ứng dụng</b>. Không thấy thì kéo danh sách xuống. Dùng Samsung Internet: bấm <b>☰</b> ở thanh dưới,
        chọn <b>Thêm trang vào</b> rồi <b>Màn hình chờ</b>.
      </>
    ),
    art: <AndroidMenu />,
  },
  {
    title: "Bấm “Cài đặt”",
    body: (
      <>
        Máy hỏi có cài Fillback không, bấm <b>Cài đặt</b> (hoặc <b>Thêm</b>). Đợi vài giây để biểu tượng hiện ra.
      </>
    ),
    art: <AndroidInstallDialog />,
  },
  {
    title: "Mở Fillback từ màn hình chính",
    body: (
      <>
        Tìm biểu tượng <b>Fillback</b> nền xanh đậm trên màn hình chính (hoặc trong danh sách ứng dụng) và mở từ đó. Fillback chạy toàn
        màn hình, không còn thanh địa chỉ.
      </>
    ),
    art: <HomeScreen ios={false} />,
  },
  {
    title: "Bật thông báo",
    body: (
      <>
        Trong Fillback, vào <b>Cài đặt</b>, chọn <b>Cài app và bật thông báo</b>, bấm <b>Bật thông báo</b> rồi <b>Cho phép</b>. Fillback
        chỉ báo lúc 8:00 và 20:00 khi có việc cần làm, form đủ lượt thì báo ngay.
      </>
    ),
    art: <AndroidPermission />,
  },
];

const IPHONE_STEPS: WalkStep[] = [
  {
    title: "Mở Fillback bằng Safari",
    body: (
      <>
        Mở <b>fillback.io.vn</b> bằng <b>Safari</b> (biểu tượng la bàn xanh). Trên iPhone chỉ Safari ghim app để nhận thông báo được. Đang
        mở trong Zalo hay Messenger thì bấm <b>⋯</b>, chọn <b>Mở bằng trình duyệt</b>.
      </>
    ),
    art: <IosOpen />,
  },
  {
    title: "Bấm nút Chia sẻ",
    body: (
      <>
        Nút <b>Chia sẻ</b> là ô vuông có mũi tên đi lên, ở thanh dưới cùng. iOS 26: bấm <b>⋯</b> cạnh thanh địa chỉ rồi chọn{" "}
        <b>Chia sẻ</b>. iPad: nút nằm ở góc trên bên phải.
      </>
    ),
    art: <IosShareButton />,
  },
  {
    title: "Chọn “Thêm vào MH chính”",
    body: (
      <>
        Kéo danh sách lên để thấy dòng <b>Thêm vào MH chính</b> (có ô vuông dấu cộng). Không thấy thì kéo xuống cuối, bấm{" "}
        <b>Sửa tác vụ</b> để thêm dòng đó.
      </>
    ),
    art: <IosShareSheet />,
  },
  {
    title: "Bấm “Thêm”",
    body: (
      <>
        Giữ tên <b>Fillback</b>. Nếu có dòng <b>Mở dưới dạng ứng dụng web</b> thì để bật. Bấm <b>Thêm</b> ở góc trên bên phải.
      </>
    ),
    art: <IosAddScreen />,
  },
  {
    title: "Mở Fillback từ biểu tượng mới",
    body: (
      <>
        Về màn hình chính, mở <b>Fillback</b> từ biểu tượng vừa thêm. Lần đầu bạn <b>đăng nhập Google lại một lần</b>: iPhone tách app đã
        ghim khỏi Safari nên chưa nhớ phiên đăng nhập.
      </>
    ),
    art: <HomeScreen ios />,
  },
  {
    title: "Bật thông báo",
    body: (
      <>
        Trong Fillback vừa mở, vào <b>Cài đặt</b>, chọn <b>Cài app và bật thông báo</b>, bấm <b>Bật thông báo</b> rồi <b>Cho phép</b>.
        Cần iOS 16.4 trở lên. Fillback chỉ báo lúc 8:00 và 20:00 khi có việc cần làm, form đủ lượt thì báo ngay.
      </>
    ),
    art: <IosPermission />,
  },
];

// ---------------------------------------------------------------------------------------------------------------
// Thẻ hướng dẫn từng bước
// ---------------------------------------------------------------------------------------------------------------
export function InstallWalkthrough({ device, lastStepExtra }: { device: DeviceKind; lastStepExtra?: React.ReactNode }) {
  const steps = device === "android" ? ANDROID_STEPS : IPHONE_STEPS;
  const [i, setI] = useState(0);
  const [done, setDone] = useState(false);
  const titleRef = useRef<HTMLHeadingElement>(null);
  const moved = useRef(false);

  // Đổi máy thì về bước 1
  useEffect(() => {
    setI(0);
    setDone(false);
    moved.current = false;
  }, [device]);

  // Sau khi bấm Tiếp hoặc Quay lại, đưa tiêu đề bước vào tầm nhìn (điện thoại nhỏ) và đặt focus cho trình đọc màn hình
  useEffect(() => {
    if (!moved.current) return;
    titleRef.current?.focus({ preventScroll: true });
    titleRef.current?.closest("section")?.scrollIntoView({ block: "nearest", behavior: "smooth" });
  }, [i, done]);

  const go = (n: number) => {
    moved.current = true;
    setI(Math.max(0, Math.min(steps.length - 1, n)));
  };

  if (done) {
    return (
      <section className="card-soft flex flex-col items-center gap-3 p-6 text-center">
        <Formi state="happy" size={96} />
        <h3 ref={titleRef} tabIndex={-1} className="text-[17px] font-bold outline-none">
          Xong rồi!
        </h3>
        <p className="t-sub c2 max-w-[400px]">
          Từ giờ mở Fillback từ biểu tượng trên màn hình chính. Nhớ bật thông báo để không lỡ lượt điền và biết ngay khi form đủ lượt.
        </p>
        {lastStepExtra && <div className="w-full max-w-[440px] text-left">{lastStepExtra}</div>}
        <button
          type="button"
          onClick={() => {
            moved.current = true;
            setDone(false);
            setI(0);
          }}
          className={btnOutline}
        >
          Xem lại từ đầu
        </button>
      </section>
    );
  }

  const s = steps[i];
  const last = i === steps.length - 1;
  return (
    <section aria-roledescription="hướng dẫn từng bước" className="card-soft overflow-hidden p-0">
      <div className="flex justify-center bg-[linear-gradient(180deg,hsl(var(--muted)),hsl(var(--card)))] px-4 pt-6">{s.art}</div>
      <div className="space-y-3 p-5 sm:p-6">
        <div className="flex items-center justify-between gap-3">
          <p className="t-foot font-semibold text-muted-foreground">
            Bước {i + 1}/{steps.length}
          </p>
          <div className="flex gap-1.5" aria-hidden>
            {steps.map((_, k) => (
              <span
                key={k}
                className={cn("h-1.5 rounded-full transition-all", k === i ? "w-5 bg-foreground" : k < i ? "w-1.5 bg-foreground/40" : "w-1.5 bg-border")}
              />
            ))}
          </div>
        </div>
        <div aria-live="polite" className="space-y-1.5">
          <h3 ref={titleRef} tabIndex={-1} className="text-[17px] font-bold leading-snug tracking-[-0.01em] outline-none">
            {s.title}
          </h3>
          <p className="text-[15px] leading-relaxed text-muted-foreground [&_b]:font-semibold [&_b]:text-foreground">{s.body}</p>
        </div>
        {last && lastStepExtra}
        <div className="flex items-center justify-between gap-2 pt-1">
          {i > 0 ? (
            <button type="button" onClick={() => go(i - 1)} className={btnOutline}>
              Quay lại
            </button>
          ) : (
            <span />
          )}
          {last ? (
            <button
              type="button"
              onClick={() => {
                moved.current = true;
                setDone(true);
              }}
              className={btnPrimary}
            >
              Xong
            </button>
          ) : (
            <button type="button" onClick={() => go(i + 1)} className={btnPrimary}>
              Tiếp
            </button>
          )}
        </div>
      </div>
    </section>
  );
}
