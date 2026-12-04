"use client";

// Trang Quản trị · khung "Nhãn và điều chỉnh" (Batch A2):
// 1. Gắn nhãn team/test cho danh sách email.
// 2. Bật hoặc gỡ nhãn seed/test của một form theo ID.
// 3. Điều chỉnh xu tay, xác nhận 2 bước: bước 1 tra email và xem trước số dư, bước 2 mới ghi sổ.
import { useRouter } from "next/navigation";
import { useState } from "react";
import { rpc } from "@/lib/cqcl";
import { GATEWAY_ERROR_MESSAGE } from "@/lib/errors";
import { createClient } from "@/lib/supabase/client";
import { cn } from "@/lib/utils";

const INPUT =
  "h-11 w-full rounded-2xl border border-input bg-card px-4 text-[15px] outline-none focus-visible:ring-2 focus-visible:ring-ring";
const BTN_PRIMARY =
  "press h-11 rounded-full bg-primary px-5 text-[14px] font-semibold text-primary-foreground disabled:opacity-50";
const BTN_GHOST = "press h-11 rounded-full border border-border bg-card px-5 text-[14px] font-semibold disabled:opacity-50";
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

type Note = { kind: "ok" | "error"; text: string } | null;
type FoundUser = {
  id: string;
  email: string;
  available: number;
  is_team_member: boolean;
  is_test: boolean;
  is_admin: boolean;
  is_self: boolean;
};

function Message({ note }: { note: Note }) {
  if (!note) return null;
  return (
    <p
      role={note.kind === "error" ? "alert" : "status"}
      className={cn("t-sub rounded-2xl px-4 py-2.5", note.kind === "ok" ? "bg-success-soft" : "bg-destructive/10 text-destructive")}
    >
      {note.text}
    </p>
  );
}

export function AdminLabelsPanel() {
  return (
    <section className="card-soft space-y-6 p-6">
      <div className="space-y-1">
        <h2 className="t-hl">Nhãn và điều chỉnh</h2>
        <p className="t-foot c2">
          Tài khoản và form có nhãn không được tính vào số liệu chính. Form seed được tính riêng. Mọi thao tác ở đây được ghi nhật ký quản trị.
        </p>
      </div>
      <AccountLabels />
      <SurveyLabel />
      <AdjustPoints />
    </section>
  );
}

function AccountLabels() {
  const [emails, setEmails] = useState("");
  const [label, setLabel] = useState<"team" | "test">("test");
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState<Note>(null);
  const list = Array.from(new Set(emails.split(/[\s,;]+/).map((e) => e.trim().toLowerCase()).filter(Boolean)));

  async function run() {
    if (!list.length) return setNote({ kind: "error", text: "Dán ít nhất 1 email." });
    setBusy(true);
    setNote(null);
    try {
      const missing = await rpc<string[]>(createClient(), "fn_admin_label_accounts", { p_emails: list, p_label: label });
      const done = list.length - (missing?.length ?? 0);
      const name = label === "team" ? "thành viên nhóm" : "tài khoản test";
      setNote({
        kind: missing?.length ? "error" : "ok",
        text: `Đã gắn nhãn ${name} cho ${done} email.` + (missing?.length ? ` Không tìm thấy: ${missing.join(", ")}.` : ""),
      });
    } catch (e) {
      setNote({ kind: "error", text: (e as Error).message });
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="space-y-3 border-t border-border pt-5">
      <p className="text-[15px] font-bold">Gắn nhãn tài khoản</p>
      <textarea
        className="min-h-24 w-full rounded-2xl border border-input bg-card px-4 py-3 text-[15px] outline-none focus-visible:ring-2 focus-visible:ring-ring"
        placeholder="Dán email, mỗi dòng 1 email hoặc cách nhau bằng dấu phẩy"
        value={emails}
        onChange={(e) => setEmails(e.target.value)}
        aria-label="Danh sách email"
      />
      <div className="flex flex-wrap items-center gap-3">
        <select className={cn(INPUT, "w-auto")} value={label} onChange={(e) => setLabel(e.target.value as "team" | "test")} aria-label="Nhãn">
          <option value="test">Tài khoản test</option>
          <option value="team">Thành viên nhóm</option>
        </select>
        <button type="button" disabled={busy || !list.length} onClick={run} className={BTN_PRIMARY}>
          {busy ? "Đang gắn..." : `Gắn nhãn ${list.length || ""} email`}
        </button>
      </div>
      <p className="t-foot c2">Nhãn chỉ gắn thêm, không gỡ ở đây. Cần gỡ thì báo nhóm kỹ thuật.</p>
      <Message note={note} />
    </div>
  );
}

function SurveyLabel() {
  const [id, setId] = useState("");
  const [label, setLabel] = useState<"seed" | "test">("seed");
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState<Note>(null);
  const valid = UUID_RE.test(id.trim());

  async function run(on: boolean) {
    if (!valid) return setNote({ kind: "error", text: "ID form chưa đúng dạng." });
    setBusy(true);
    setNote(null);
    try {
      const r = await rpc<{ title: string | null; is_seed: boolean; is_test: boolean }>(createClient(), "fn_admin_set_survey_label", {
        p_survey_id: id.trim(),
        p_label: label,
        p_on: on,
      });
      const tags = [r.is_seed && "seed", r.is_test && "test"].filter(Boolean).join(", ") || "không có nhãn";
      setNote({ kind: "ok", text: `“${r.title || "Chưa đặt tên"}”: ${tags}.` });
    } catch (e) {
      // Mã lỗi PTxxx hiện chưa tới được trình duyệt (xem lib/errors.ts): lỗi hay gặp nhất ở đây là sai ID
      const msg = (e as Error).message;
      setNote({ kind: "error", text: msg === GATEWAY_ERROR_MESSAGE ? "Không gắn được nhãn. Kiểm tra lại ID form, có thể không có form này." : msg });
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="space-y-3 border-t border-border pt-5">
      <p className="text-[15px] font-bold">Nhãn form</p>
      <input
        className={cn(INPUT, "font-mono")}
        placeholder="ID form, ví dụ 9cf07bfa-2597-4443-8d24-4a444078a3a0"
        value={id}
        onChange={(e) => setId(e.target.value)}
        aria-label="ID form"
        aria-invalid={!!id.trim() && !valid}
      />
      <div className="flex flex-wrap items-center gap-3">
        <select className={cn(INPUT, "w-auto")} value={label} onChange={(e) => setLabel(e.target.value as "seed" | "test")} aria-label="Nhãn form">
          <option value="seed">Form seed</option>
          <option value="test">Form test</option>
        </select>
        <button type="button" disabled={busy || !valid} onClick={() => run(true)} className={BTN_PRIMARY}>
          Gắn nhãn
        </button>
        <button type="button" disabled={busy || !valid} onClick={() => run(false)} className={BTN_GHOST}>
          Gỡ nhãn
        </button>
      </div>
      <p className="t-foot c2">Form có tiêu đề bắt đầu bằng [TEST] tự có nhãn test.</p>
      <Message note={note} />
    </div>
  );
}

function AdjustPoints() {
  const router = useRouter();
  const [email, setEmail] = useState("");
  const [amount, setAmount] = useState("");
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState<Note>(null);
  // Bước 2: đã tra người dùng, chờ xác nhận. requestId sinh 1 lần cho mỗi lần xem trước,
  // bấm Xác nhận 2 lần vẫn cùng mã nên database chỉ ghi 1 lần.
  const [preview, setPreview] = useState<{ user: FoundUser; amount: number; reason: string; requestId: string } | null>(null);

  const n = Number(amount);
  const amountOk = Number.isInteger(n) && n !== 0 && Math.abs(n) <= 10000;
  const reasonOk = reason.trim().length >= 5;

  function edit<T>(set: (v: T) => void) {
    return (v: T) => {
      set(v);
      setPreview(null);
      setNote(null);
    };
  }

  async function check() {
    if (!amountOk) return setNote({ kind: "error", text: "Số xu phải là số nguyên khác 0, dùng dấu trừ để trừ xu." });
    if (!reasonOk) return setNote({ kind: "error", text: "Lý do cần ít nhất 5 ký tự." });
    setBusy(true);
    setNote(null);
    try {
      const user = await rpc<FoundUser | null>(createClient(), "fn_admin_find_user", { p_email: email.trim() });
      if (!user) return setNote({ kind: "error", text: "Không tìm thấy tài khoản với email này." });
      if (user.is_self) return setNote({ kind: "error", text: "Bạn không tự điều chỉnh xu cho chính mình được. Nhờ quản trị viên khác." });
      if (user.available + n < 0)
        return setNote({ kind: "error", text: `Tài khoản chỉ có ${user.available} xu dùng được, không trừ ${-n} xu được.` });
      setPreview({ user, amount: n, reason: reason.trim(), requestId: crypto.randomUUID() });
    } catch (e) {
      setNote({ kind: "error", text: (e as Error).message });
    } finally {
      setBusy(false);
    }
  }

  async function confirm() {
    if (!preview) return;
    setBusy(true);
    setNote(null);
    try {
      const r = await rpc<{ duplicate: boolean; available: number }>(createClient(), "fn_admin_adjust", {
        p_user_id: preview.user.id,
        p_amount: preview.amount,
        p_reason: preview.reason,
        p_request_id: preview.requestId,
      });
      setNote({
        kind: "ok",
        text: r.duplicate
          ? `Lần điều chỉnh này đã ghi trước đó, không ghi thêm. ${preview.user.email} đang có ${r.available} xu.`
          : `Đã ${preview.amount > 0 ? "cộng" : "trừ"} ${Math.abs(preview.amount)} xu. ${preview.user.email} còn ${r.available} xu dùng được.`,
      });
      setPreview(null);
      setAmount("");
      setReason("");
      router.refresh();
    } catch (e) {
      setNote({ kind: "error", text: (e as Error).message });
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="space-y-3 border-t border-border pt-5">
      <p className="text-[15px] font-bold">Điều chỉnh xu</p>
      <div className="grid gap-3 sm:grid-cols-[2fr_1fr]">
        <input className={INPUT} type="email" placeholder="Email người dùng" value={email} onChange={(e) => edit(setEmail)(e.target.value)} aria-label="Email người dùng" />
        <input
          className={INPUT}
          inputMode="numeric"
          placeholder="Số xu, ví dụ 5 hoặc -3"
          value={amount}
          onChange={(e) => edit(setAmount)(e.target.value)}
          aria-label="Số xu"
          aria-invalid={!!amount && !amountOk}
        />
      </div>
      <input className={INPUT} placeholder="Lý do (ít nhất 5 ký tự), ví dụ: seed, bù lượt lỗi kỹ thuật" value={reason} onChange={(e) => edit(setReason)(e.target.value)} aria-label="Lý do" />

      {preview ? (
        <div className="space-y-3 rounded-2xl bg-warning-soft px-4 py-3">
          <p className="t-sub">
            {preview.amount > 0 ? "Cộng" : "Trừ"} <b>{Math.abs(preview.amount)} xu</b> cho <b>{preview.user.email}</b>
            {preview.user.is_test ? " (tài khoản test)" : preview.user.is_team_member ? " (thành viên nhóm)" : ""}. Đang có{" "}
            {preview.user.available} xu, sau điều chỉnh còn <b>{preview.user.available + preview.amount} xu</b>. Lý do: “{preview.reason}”.
          </p>
          <p className="t-foot c2">Sổ xu không sửa hay xóa được. Kiểm tra kỹ trước khi xác nhận.</p>
          <div className="flex flex-wrap gap-3">
            <button type="button" disabled={busy} onClick={confirm} className={BTN_PRIMARY}>
              {busy ? "Đang ghi..." : `Xác nhận ${preview.amount > 0 ? "cộng" : "trừ"} ${Math.abs(preview.amount)} xu`}
            </button>
            <button type="button" disabled={busy} onClick={() => setPreview(null)} className={BTN_GHOST}>
              Sửa lại
            </button>
          </div>
        </div>
      ) : (
        <button type="button" disabled={busy || !email.trim() || !amount || !reason.trim()} onClick={check} className={BTN_GHOST}>
          {busy ? "Đang kiểm tra..." : "Kiểm tra trước"}
        </button>
      )}
      <Message note={note} />
    </div>
  );
}
