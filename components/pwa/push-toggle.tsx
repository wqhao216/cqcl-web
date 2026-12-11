"use client";

// Batch NT1: bật hoặc tắt thông báo đẩy trên thiết bị này.
// - PushToggle: dùng ở /cai-app (bước 2) và /settings. Chưa có khóa VAPID công khai thì ẩn hẳn.
//   Batch AD2: audience="admin" ở trang Quản trị, lời giải thích nói về tin quản trị (cùng một đăng ký thiết bị).
//   iPhone chưa mở dạng app: không có nút, chỉ hướng dẫn ghim. Trước khi trình duyệt hỏi quyền luôn có màn giải thích;
//   trình duyệt chỉ hỏi sau khi người dùng bấm "Cho phép thông báo". Đã chặn: hướng dẫn mở lại theo máy, không hỏi lại.
// - PushInvite: thẻ mời nhỏ, chỉ ở 2 lúc: gửi duyệt form thành công và nộp lượt thành công. "Để sau" ẩn 7 ngày.
//   Ẩn khi đã bật, đã chặn, chưa cấu hình hoặc trình duyệt không hỗ trợ.
import Link from "next/link";
import { useCallback, useEffect, useState } from "react";
import { Icon } from "@/components/brand/icons";
import { ptMessage } from "@/lib/errors";
import { PUSH_CHANGED, disablePush, enablePush, pushState, sendTestPush, type PushState } from "@/lib/push";
import { detectPlatform, isAndroid, isIOS, snooze, snoozed, type Platform } from "@/lib/pwa";
import { createClient } from "@/lib/supabase/client";
import { cn } from "@/lib/utils";

const btnPrimary =
  "press inline-flex h-11 items-center justify-center gap-2 rounded-full bg-primary px-5 text-sm font-semibold text-primary-foreground disabled:opacity-50";
const btnGhost = "press inline-flex h-11 items-center justify-center rounded-full px-4 text-sm font-semibold text-muted-foreground disabled:opacity-50";
const btnOutline =
  "press inline-flex h-11 items-center justify-center gap-2 rounded-full border border-border bg-card px-5 text-sm font-semibold disabled:opacity-50";

const INVITE_KEY = "fb:push-invite-until";
const SEVEN_DAYS = 7 * 24 * 3600 * 1000;

function errText(e: unknown): string {
  const err = e as { code?: string | null; message?: string };
  return ptMessage({ code: err?.code ?? null }, "Chưa bật được thông báo. Bạn thử lại sau nhé.");
}

/** Đọc trạng thái thông báo và tự cập nhật khi bật/tắt ở chỗ khác hoặc quay lại tab. */
function usePushState(): [PushState | null, () => void] {
  const [state, setState] = useState<PushState | null>(null);
  const refresh = useCallback(() => {
    void pushState().then(setState);
  }, []);
  useEffect(() => {
    refresh();
    const onVisible = () => document.visibilityState === "visible" && refresh();
    window.addEventListener(PUSH_CHANGED, refresh);
    document.addEventListener("visibilitychange", onVisible);
    return () => {
      window.removeEventListener(PUSH_CHANGED, refresh);
      document.removeEventListener("visibilitychange", onVisible);
    };
  }, [refresh]);
  return [state, refresh];
}

type Audience = "user" | "admin";

/** Câu giải thích hiện trước khi trình duyệt hỏi quyền */
function Explain({ audience = "user" }: { audience?: Audience }) {
  if (audience === "admin") {
    return (
      <ul className="t-sub space-y-1.5">
        <li className="flex gap-2">
          <Icon name="shield" size={18} className="mt-0.5 flex-none text-muted-foreground" />
          <span>
            Báo ngay khi có form chờ duyệt, yêu cầu gia hạn, đơn Gói Tăng tốc (đơn mới, báo đã chuyển khoản, cần hoàn tiền), khiếu nại,
            lượt chờ vận hành, góp ý và lỗi hệ thống.
          </span>
        </li>
        <li className="flex gap-2">
          <Icon name="clock" size={18} className="mt-0.5 flex-none text-muted-foreground" />
          <span>
            Tóm tắt việc đang chờ và số liệu 24 giờ lúc <b>8:00</b> và <b>20:00</b>.
          </span>
        </li>
        <li className="flex gap-2">
          <Icon name="gear" size={18} className="mt-0.5 flex-none text-muted-foreground" />
          <span>Chỉ tài khoản quản trị nhận các tin này. Tắt lúc nào cũng được.</span>
        </li>
      </ul>
    );
  }
  return (
    <ul className="t-sub space-y-1.5">
      <li className="flex gap-2">
        <Icon name="clock" size={18} className="mt-0.5 flex-none text-muted-foreground" />
        <span>
          Chỉ 2 lần mỗi ngày, lúc <b>8:00</b> và <b>20:00</b>, khi form của bạn có lượt điền mới hoặc có người đang chờ bạn điền lại.
        </span>
      </li>
      <li className="flex gap-2">
        <Icon name="check" size={18} className="mt-0.5 flex-none text-muted-foreground" />
        <span>Form của bạn đủ lượt thì báo ngay.</span>
      </li>
      <li className="flex gap-2">
        <Icon name="gear" size={18} className="mt-0.5 flex-none text-muted-foreground" />
        <span>Tắt lúc nào cũng được trong Cài đặt.</span>
      </li>
    </ul>
  );
}

function DeniedHelp({ platform }: { platform: Platform }) {
  let steps: string;
  if (isIOS()) steps = "Mở Cài đặt của iPhone, chọn Thông báo, chọn Fillback rồi bật Cho phép thông báo. Sau đó mở lại Fillback.";
  else if (platform === "android_chrome" || isAndroid())
    steps =
      "Bấm biểu tượng bên trái địa chỉ web (hoặc ⋮ rồi Cài đặt trang), chọn Quyền, Thông báo, Cho phép. Nếu đã cài app: giữ biểu tượng Fillback, chọn Thông tin ứng dụng, Thông báo, bật lên.";
  else steps = "Bấm biểu tượng bên trái địa chỉ web, tìm mục Thông báo và chọn Cho phép, rồi tải lại trang.";
  return (
    <div className="space-y-1">
      <p className="text-[15px] font-semibold">Thông báo đang bị chặn trên thiết bị này</p>
      <p className="t-sub c2">{steps}</p>
    </div>
  );
}

export function PushToggle({ variant = "block", audience = "user" }: { variant?: "block" | "row"; audience?: Audience }) {
  const [state, refresh] = usePushState();
  const [explaining, setExplaining] = useState(false);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  const [signedIn, setSignedIn] = useState<boolean | null>(null);
  const [platform, setPlatform] = useState<Platform>("other");

  useEffect(() => {
    setPlatform(detectPlatform());
    void createClient()
      .auth.getSession()
      .then(({ data }) => setSignedIn(!!data.session))
      .catch(() => setSignedIn(false));
  }, []);

  if (state === null || state === "unconfigured") return null;

  const wrap = cn(variant === "block" ? "space-y-3 rounded-2xl border border-border bg-card p-4" : "space-y-3 px-5 py-4");
  const head = (
    <div className="flex items-start gap-3">
      <span className="flex h-10 w-10 flex-none items-center justify-center rounded-full bg-peri-soft">
        <Icon name="bell" size={20} />
      </span>
      <span className="min-w-0 flex-1">
        <span className="block text-[15px] font-semibold">
          {audience === "admin" ? "Thông báo quản trị trên thiết bị này" : "Thông báo trên thiết bị này"}
        </span>
        <span className="t-foot c2 block">
          {state === "on"
            ? "Đang bật trên thiết bị này"
            : audience === "admin"
              ? "Báo ngay khi có việc cần quản trị xử lý"
              : "Nhận tin lúc 8:00 và 20:00 khi có việc cần làm"}
        </span>
      </span>
    </div>
  );

  async function allow() {
    setBusy(true);
    setMsg(null);
    try {
      const r = await enablePush();
      if (r === "on") setMsg({ ok: true, text: "Đã bật. Fillback vừa gửi một thông báo thử tới máy này." });
      else if (r === "dismissed") setMsg({ ok: false, text: "Bạn chưa chọn Cho phép. Bấm lại khi sẵn sàng nhé." });
      setExplaining(false);
    } catch (e) {
      setMsg({ ok: false, text: errText(e) });
    } finally {
      setBusy(false);
      refresh();
    }
  }

  async function test() {
    setBusy(true);
    setMsg(null);
    try {
      await sendTestPush();
      setMsg({ ok: true, text: "Đã gửi. Thông báo thử tới trong vài phút." });
    } catch (e) {
      setMsg({ ok: false, text: errText(e) });
    } finally {
      setBusy(false);
    }
  }

  async function off() {
    setBusy(true);
    setMsg(null);
    await disablePush().catch(() => undefined);
    setBusy(false);
    refresh();
  }

  let body: React.ReactNode;
  if (state === "needs_pin") {
    body = (
      <p className="t-sub c2">
        Trên iPhone, bạn cần ghim Fillback ra màn hình chính và mở từ biểu tượng đó thì mới bật được thông báo (iOS 16.4 trở lên).{" "}
        <Link href="/cai-app" className="font-semibold text-foreground underline underline-offset-2">
          Xem cách ghim
        </Link>
      </p>
    );
  } else if (state === "unsupported") {
    body = <p className="t-sub c2">Trình duyệt này chưa nhận được thông báo. Bạn mở Fillback bằng Chrome (Android) hoặc Safari (iPhone).</p>;
  } else if (state === "denied") {
    body = <DeniedHelp platform={platform} />;
  } else if (signedIn === false) {
    body = (
      <Link href="/login?next=/cai-app" className={btnPrimary}>
        Đăng nhập để bật thông báo
      </Link>
    );
  } else if (state === "on") {
    body = (
      <div className="flex flex-wrap gap-2">
        <button type="button" onClick={test} disabled={busy} className={btnOutline}>
          Gửi thử
        </button>
        <button type="button" onClick={off} disabled={busy} className={btnGhost}>
          Tắt
        </button>
      </div>
    );
  } else if (explaining) {
    body = (
      <div className="space-y-3">
        <Explain audience={audience} />
        <div className="flex flex-wrap gap-2">
          <button type="button" onClick={allow} disabled={busy} className={btnPrimary}>
            {busy ? "Đang bật…" : "Cho phép thông báo"}
          </button>
          <button type="button" onClick={() => setExplaining(false)} disabled={busy} className={btnGhost}>
            Để sau
          </button>
        </div>
      </div>
    );
  } else {
    body = (
      <button type="button" onClick={() => setExplaining(true)} className={btnPrimary}>
        Bật thông báo
      </button>
    );
  }

  return (
    <div className={wrap}>
      {head}
      {body}
      {msg && (
        <p role="status" className={cn("t-foot", msg.ok ? "text-success" : "text-destructive")}>
          {msg.text}
        </p>
      )}
    </div>
  );
}

/**
 * Thẻ mời bật thông báo sau một việc vừa xong (gửi duyệt form, nộp lượt). Không tự hỏi quyền:
 * bấm "Bật" mở màn giải thích, rồi mới hỏi. iPhone chưa ghim: nút dẫn tới /cai-app.
 */
export function PushInvite({ context }: { context: "survey" | "turn" }) {
  const [state, refresh] = usePushState();
  const [hidden, setHidden] = useState(true);
  const [explaining, setExplaining] = useState(false);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const [done, setDone] = useState(false);

  useEffect(() => {
    setHidden(snoozed(INVITE_KEY));
  }, []);

  if (hidden || state === null) return null;
  if (!done && state !== "off" && state !== "needs_pin") return null;

  const lead =
    context === "survey"
      ? "Bật thông báo để biết ngay khi form có người điền và khi form đủ lượt."
      : "Bật thông báo để biết khi lượt được chấp nhận và khi có người chờ bạn điền lại.";

  async function allow() {
    setBusy(true);
    setErr(null);
    try {
      const r = await enablePush();
      if (r === "on") setDone(true);
      else if (r === "denied") setHidden(true);
      setExplaining(false);
    } catch (e) {
      setErr(errText(e));
    } finally {
      setBusy(false);
      refresh();
    }
  }

  if (done) {
    return (
      <div role="status" className="flex items-center gap-3 rounded-3xl bg-success-soft px-5 py-4 text-left">
        <Icon name="check" size={20} className="flex-none" />
        <span className="t-sub">Đã bật thông báo. Fillback vừa gửi một tin thử tới máy này.</span>
      </div>
    );
  }

  return (
    <div className="space-y-3 rounded-3xl border border-border bg-card px-5 py-4 text-left">
      <div className="flex items-start gap-3">
        <span className="flex h-10 w-10 flex-none items-center justify-center rounded-full bg-peri-soft">
          <Icon name="bell" size={20} />
        </span>
        <p className="t-sub min-w-0 flex-1">{lead}</p>
      </div>
      {explaining && <Explain />}
      {err && <p className="t-foot text-destructive">{err}</p>}
      <div className="flex flex-wrap justify-end gap-2">
        <button
          type="button"
          onClick={() => {
            snooze(INVITE_KEY, SEVEN_DAYS);
            setHidden(true);
          }}
          disabled={busy}
          className={btnGhost}
        >
          Để sau
        </button>
        {state === "needs_pin" ? (
          <Link href="/cai-app" className={btnPrimary}>
            Ghim Fillback để nhận thông báo
          </Link>
        ) : explaining ? (
          <button type="button" onClick={allow} disabled={busy} className={btnPrimary}>
            {busy ? "Đang bật…" : "Cho phép thông báo"}
          </button>
        ) : (
          <button type="button" onClick={() => setExplaining(true)} className={btnPrimary}>
            Bật
          </button>
        )}
      </div>
    </div>
  );
}
