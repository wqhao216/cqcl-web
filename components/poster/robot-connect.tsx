"use client";

// Kết nối Google Form với robot Fillback.
// Người đăng chỉ làm 1 việc: thêm email robot làm cộng tác viên của form. Phần còn lại robot làm.
import { useState } from "react";
import { Icon } from "@/components/brand/icons";
import { cn } from "@/lib/utils";

const ROBOT = process.env.NEXT_PUBLIC_ROBOT_EMAIL ?? "";

export type ConnectResult = {
  connected: true;
  added: boolean;
  title: string;
  objective: string;
  formUrl: string;
  prefillUrl: string;
  questionCount?: number;
  estimatedMinutes?: number;
  items?: import("@/lib/form-schema").FormItem[];
};

export function RobotConnect({
  ensureSurveyId,
  connected: initialConnected,
  onConnected,
  compact,
}: {
  ensureSurveyId: () => Promise<string>;
  connected?: boolean;
  onConnected?: (r: ConnectResult) => void;
  compact?: boolean;
}) {
  const [editUrl, setEditUrl] = useState("");
  const [copied, setCopied] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [connected, setConnected] = useState(!!initialConnected);
  const [added, setAdded] = useState<boolean | null>(null);
  const looksLikeEdit = /docs\.google\.com\/forms\/d\/(?!e\/)[\w-]{20,}/.test(editUrl);

  async function copyRobot() {
    try {
      await navigator.clipboard.writeText(ROBOT);
      setCopied(true);
      setTimeout(() => setCopied(false), 1800);
    } catch {
      window.prompt("Sao chép email robot:", ROBOT);
    }
  }

  async function connect() {
    setBusy(true);
    setError(null);
    try {
      const surveyId = await ensureSurveyId();
      const res = await fetch("/api/google-form/connect", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ surveyId, editUrl }),
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error ?? "Không kết nối được");
      setConnected(true);
      setAdded(!!data.added);
      onConnected?.(data as ConnectResult);
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  if (connected) {
    return (
      <div className="flex items-start gap-3 rounded-2xl bg-success-soft px-4 py-3.5">
        <Icon name="robot" size={24} className="mt-0.5 flex-none text-success" />
        <div className="space-y-0.5">
          <p className="text-[15px] font-bold">Robot Fillback đã kết nối form</p>
          <p className="t-foot">
            {added === false ? "Form đã có sẵn câu Mã Fillback." : "Robot đã thêm câu “Mã Fillback” vào cuối form và tạo link điền sẵn."} Mỗi lượt gửi form sẽ
            được đối soát tự động.
          </p>
          {!compact && (
            <button type="button" onClick={() => setConnected(false)} className="t-foot font-semibold underline underline-offset-4">
              Kết nối form khác
            </button>
          )}
        </div>
      </div>
    );
  }

  return (
    <div className="space-y-4">
      <ol className="space-y-4">
        <li className="flex gap-3">
          <Step n={1} />
          <div className="min-w-0 flex-1 space-y-2">
            <p className="text-[15px] font-bold">Mở Google Form của bạn ở chế độ chỉnh sửa, bấm Chia sẻ (hoặc ⋮ → Thêm cộng tác viên)</p>
            <p className="t-foot c2">Dán email robot dưới đây vào, chọn quyền Người chỉnh sửa rồi bấm Gửi.</p>
            <div className="flex items-center gap-2 rounded-2xl bg-muted/70 p-1.5 pl-4">
              <span className="min-w-0 flex-1 truncate font-mono text-[13px]">{ROBOT || "Nhóm chưa cấu hình email robot"}</span>
              <button type="button" disabled={!ROBOT} onClick={copyRobot} className="press inline-flex h-9 items-center gap-1.5 rounded-full bg-card px-3.5 text-[13px] font-semibold shadow-sm disabled:opacity-50">
                <Icon name="copy" size={16} />
                {copied ? "Đã chép" : "Chép email"}
              </button>
            </div>
          </div>
        </li>
        <li className="flex gap-3">
          <Step n={2} />
          <div className="min-w-0 flex-1 space-y-2">
            <p className="text-[15px] font-bold">Dán link chỉnh sửa form</p>
            <p className="t-foot c2">Là link trên thanh địa chỉ khi bạn đang sửa form, có dạng docs.google.com/forms/d/…/edit</p>
            <input
              value={editUrl}
              onChange={(e) => setEditUrl(e.target.value)}
              placeholder="https://docs.google.com/forms/d/…/edit"
              className={cn(
                "h-12 w-full rounded-2xl border bg-card px-4 text-[15px] outline-none focus-visible:ring-2 focus-visible:ring-ring",
                editUrl && !looksLikeEdit ? "border-warning" : "border-input",
              )}
            />
            {editUrl && !looksLikeEdit && (
              <p className="t-foot text-warning">Đây có vẻ là link gửi cho người điền (có /d/e/ hoặc forms.gle). Vui lòng mở form ở chế độ chỉnh sửa rồi sao chép link trên thanh địa chỉ.</p>
            )}
          </div>
        </li>
        <li className="flex gap-3">
          <Step n={3} />
          <div className="min-w-0 flex-1 space-y-2">
            <p className="text-[15px] font-bold">Bấm kết nối, robot làm phần còn lại</p>
            <p className="t-foot c2">Robot đọc tiêu đề form, thêm câu “Mã Fillback”, tạo link điền sẵn và tự đối soát mỗi lượt gửi.</p>
            <button
              type="button"
              disabled={busy || !looksLikeEdit}
              onClick={connect}
              className="press inline-flex h-12 items-center gap-2 rounded-full bg-primary px-6 text-[15px] font-semibold text-primary-foreground disabled:opacity-50"
            >
              <Icon name="robot" size={20} />
              {busy ? "Robot đang kết nối..." : "Kết nối form"}
            </button>
          </div>
        </li>
      </ol>
      {error && (
        <p role="alert" className="t-sub rounded-2xl bg-destructive/10 px-4 py-3 text-destructive">
          {error}
        </p>
      )}
    </div>
  );
}

function Step({ n }: { n: number }) {
  return <span className="flex h-7 w-7 flex-none items-center justify-center rounded-full bg-primary text-[13px] font-extrabold text-primary-foreground">{n}</span>;
}
