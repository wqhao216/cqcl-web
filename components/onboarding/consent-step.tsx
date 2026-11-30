"use client";

import { useState } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { createClient } from "@/lib/supabase/client";
import { DEFAULT_ERROR_MESSAGE, ptMessage } from "@/lib/errors";
import { deleteOwnAccount } from "@/app/onboarding/actions";

type AgeChoice = "adult" | "minor";

/**
 * M1-02 · Xác nhận 18 tuổi và hai ô đồng ý riêng.
 * Gọi fn_accept_terms(p_is_18, p_agree_terms, p_agree_data) theo contracts.md mục 4.
 */
export function ConsentStep({ email }: { email: string }) {
  const router = useRouter();
  const [age, setAge] = useState<AgeChoice | null>(null);
  const [agreeTerms, setAgreeTerms] = useState(false);
  const [agreeData, setAgreeData] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const canContinue = age === "adult" && agreeTerms && agreeData;

  const accept = async () => {
    setBusy(true);
    setError(null);
    const supabase = createClient();
    const { error: rpcError } = await supabase.rpc("fn_accept_terms", {
      p_is_18: true,
      p_agree_terms: true,
      p_agree_data: true,
    });
    if (rpcError) {
      setError(ptMessage(rpcError));
      setBusy(false);
      return;
    }
    // Hồ sơ đã có 3 mốc đồng ý, trang tự chuyển sang bước hồ sơ.
    router.refresh();
  };

  const leaveAsMinor = async () => {
    setBusy(true);
    setError(null);
    const supabase = createClient();
    const { data, error: rpcError } = await supabase.rpc("fn_accept_terms", {
      p_is_18: false,
      p_agree_terms: false,
      p_agree_data: false,
    });
    if (rpcError) {
      setError(ptMessage(rpcError));
      setBusy(false);
      return;
    }

    const result = (data as { result?: string } | null)?.result;
    if (result === "delete_failed") {
      const fallback = await deleteOwnAccount();
      if (!fallback.ok) {
        setError(fallback.message ?? DEFAULT_ERROR_MESSAGE);
        setBusy(false);
        return;
      }
    }

    // Tài khoản đã xoá nhưng JWT còn hạn: phải đăng xuất ngay.
    await supabase.auth.signOut({ scope: "local" }).catch(() => undefined);
    router.replace("/auth/under-18");
  };

  return (
    <section className="flex flex-col gap-5 rounded-2xl bg-card p-6">
      <div className="flex flex-col gap-1.5">
        <span className="t-cap c2">Bước 1 trên 2</span>
        <h1 className="t-t2">Xác nhận trước khi bắt đầu</h1>
        <p className="t-sub c2">
          Bạn đang đăng nhập bằng <span className="font-medium text-foreground">{email}</span>.
        </p>
      </div>

      <fieldset className="flex flex-col gap-2">
        <legend className="t-hl mb-2">Bạn đã đủ 18 tuổi chưa?</legend>
        {(
          [
            { value: "adult", label: "Tôi đã đủ 18 tuổi" },
            { value: "minor", label: "Tôi chưa đủ 18 tuổi" },
          ] as const
        ).map((option) => (
          <label
            key={option.value}
            className="press flex min-h-[50px] cursor-pointer items-center gap-3 rounded-xl border border-input px-4 text-[17px] has-[:checked]:border-primary has-[:checked]:bg-secondary"
          >
            <input
              type="radio"
              name="age"
              value={option.value}
              checked={age === option.value}
              onChange={() => {
                setAge(option.value as AgeChoice);
                setError(null);
              }}
              disabled={busy}
              className="h-5 w-5 accent-primary"
            />
            {option.label}
          </label>
        ))}
      </fieldset>

      {age === "adult" && (
        <fieldset className="flex flex-col gap-3">
          <legend className="t-hl mb-2">Đồng ý hai văn bản sau</legend>

          <label className="flex cursor-pointer items-start gap-3">
            <input
              type="checkbox"
              checked={agreeTerms}
              onChange={(e) => setAgreeTerms(e.target.checked)}
              disabled={busy}
              className="mt-0.5 h-5 w-5 flex-none accent-primary"
            />
            <span className="t-sub">
              Tôi đồng ý{" "}
              <Link
                href="/legal/terms"
                target="_blank"
                rel="noreferrer"
                className="font-semibold text-primary underline underline-offset-4"
              >
                Điều khoản sử dụng
              </Link>
              .
            </span>
          </label>

          <label className="flex cursor-pointer items-start gap-3">
            <input
              type="checkbox"
              checked={agreeData}
              onChange={(e) => setAgreeData(e.target.checked)}
              disabled={busy}
              className="mt-0.5 h-5 w-5 flex-none accent-primary"
            />
            <span className="t-sub">
              Tôi đồng ý{" "}
              <Link
                href="/legal/data-notice"
                target="_blank"
                rel="noreferrer"
                className="font-semibold text-primary underline underline-offset-4"
              >
                Thông báo xử lý dữ liệu cá nhân
              </Link>
              .
            </span>
          </label>
        </fieldset>
      )}

      {age === "minor" && (
        <div className="flex flex-col gap-3 rounded-xl bg-secondary p-4">
          <p className="t-sub">
            Nền tảng chỉ dành cho người từ 18 tuổi. Nếu bạn tiếp tục, tài khoản vừa tạo sẽ bị
            xoá, bạn được đăng xuất và hồ sơ không được lưu lại.
          </p>
          <button
            type="button"
            onClick={leaveAsMinor}
            disabled={busy}
            className="press inline-flex min-h-[50px] items-center justify-center rounded-xl bg-destructive px-6 text-[17px] font-semibold text-destructive-foreground disabled:opacity-60"
          >
            {busy ? "Đang xoá tài khoản…" : "Xoá tài khoản và thoát"}
          </button>
        </div>
      )}

      {error && (
        <p role="alert" className="t-foot text-destructive">
          {error}
        </p>
      )}

      {age !== "minor" && (
        <button
          type="button"
          onClick={accept}
          disabled={!canContinue || busy}
          className="press inline-flex min-h-[50px] items-center justify-center rounded-xl bg-primary px-6 text-[17px] font-semibold text-primary-foreground disabled:opacity-40"
        >
          {busy ? "Đang lưu…" : "Tiếp tục"}
        </button>
      )}
    </section>
  );
}
