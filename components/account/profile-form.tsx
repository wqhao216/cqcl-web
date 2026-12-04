"use client";

// Sửa hồ sơ sau onboarding: 9 trường client được sửa (docs/contracts.md mục 1).
import { useRouter } from "next/navigation";
import { useState } from "react";
import { createClient } from "@/lib/supabase/client";
import { ptMessage } from "@/lib/errors";
import type { Option } from "@/lib/cqcl";
import { cn } from "@/lib/utils";

export type ProfileValues = {
  school: string | null;
  school_other: string | null;
  year_of_study: number | null;
  major_group: string | null;
  gender: string | null;
  age_range: string | null;
  employment_status: string | null;
  intent: string | null;
  accepts_invites: boolean;
};

const YEARS: Option[] = [1, 2, 3, 4, 5].map((y) => ({ code: String(y), label: y === 5 ? "Năm 5+" : `Năm ${y}` }));
const GENDERS: Option[] = [
  { code: "female", label: "Nữ" },
  { code: "male", label: "Nam" },
  { code: "other", label: "Khác" },
  { code: "na", label: "Không muốn nói" },
];
const AGES: Option[] = [
  { code: "18_19", label: "18–19" },
  { code: "20_21", label: "20–21" },
  { code: "22_23", label: "22–23" },
  { code: "24_plus", label: "24+" },
];
const JOBS: Option[] = [
  { code: "none", label: "Chưa đi làm" },
  { code: "part_time", label: "Làm thêm" },
  { code: "full_time", label: "Toàn thời gian" },
];
const INTENTS: Option[] = [
  { code: "fill", label: "Chủ yếu điền" },
  { code: "post", label: "Chủ yếu đăng" },
  { code: "both", label: "Cả hai" },
];

const selectCls =
  "h-12 w-full appearance-none rounded-2xl border border-input bg-card px-4 text-[15px] outline-none focus-visible:ring-2 focus-visible:ring-ring";

function Pills({ options, value, onChange, allowEmpty }: { options: Option[]; value: string; onChange: (v: string) => void; allowEmpty?: boolean }) {
  return (
    <div className="flex flex-wrap gap-2">
      {options.map((o) => (
        <button
          key={o.code}
          type="button"
          aria-pressed={value === o.code}
          onClick={() => onChange(allowEmpty && value === o.code ? "" : o.code)}
          className={cn(
            "press h-10 rounded-full border px-4 text-sm font-semibold outline-none transition-colors focus-visible:ring-2 focus-visible:ring-ring",
            value === o.code ? "border-primary bg-primary text-primary-foreground" : "border-border bg-card",
          )}
        >
          {o.label}
        </button>
      ))}
    </div>
  );
}

function Field({ label, hint, children }: { label: string; hint?: string; children: React.ReactNode }) {
  return (
    <div className="space-y-2">
      <div>
        <p className="text-[15px] font-bold">{label}</p>
        {hint && <p className="t-foot c2">{hint}</p>}
      </div>
      {children}
    </div>
  );
}

export function ProfileForm({ userId, initial, schools, majorGroups }: { userId: string; initial: ProfileValues; schools: Option[]; majorGroups: Option[] }) {
  const router = useRouter();
  const [v, setV] = useState({
    school: initial.school ?? "",
    school_other: initial.school_other ?? "",
    year: initial.year_of_study ? String(initial.year_of_study) : "",
    major: initial.major_group ?? "",
    gender: initial.gender ?? "",
    age: initial.age_range ?? "",
    job: initial.employment_status ?? "",
    intent: initial.intent ?? "",
  });
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  const set = (k: keyof typeof v) => (val: string) => setV((x) => ({ ...x, [k]: val }));
  const canSave = v.school && v.year && v.major && (v.school !== "OTHER" || v.school_other.trim());

  async function save() {
    if (!canSave) return;
    setBusy(true);
    setMsg(null);
    const { error } = await (createClient() as unknown as {
      from: (t: string) => { update: (p: object) => { eq: (k: string, val: string) => PromiseLike<{ error: { code?: string; message?: string } | null }> } };
    })
      .from("profiles")
      .update({
        school: v.school,
        school_other: v.school === "OTHER" ? v.school_other.trim() : null,
        year_of_study: Number(v.year),
        major_group: v.major,
        gender: v.gender || null,
        age_range: v.age || null,
        employment_status: v.job || null,
        intent: v.intent || null,
      })
      .eq("id", userId);
    setBusy(false);
    if (error) setMsg({ ok: false, text: ptMessage(error, "Không lưu được hồ sơ, mời bạn thử lại.") });
    else {
      setMsg({ ok: true, text: "Đã lưu hồ sơ. Danh sách form hợp với bạn sẽ cập nhật theo." });
      router.refresh();
    }
  }

  return (
    <div className="space-y-4">
      <section className="card-soft space-y-5 p-6">
        <div>
          <p className="t-hl">Thông tin để ghép form</p>
          <p className="t-foot c2">Bắt buộc. Fillback chỉ cho bạn thấy form đúng đối tượng.</p>
        </div>
        <Field label="Trường">
          <select className={selectCls} value={v.school} onChange={(e) => set("school")(e.target.value)}>
            <option value="">Chọn trường</option>
            {schools.map((o) => (
              <option key={o.code} value={o.code}>
                {o.label}
              </option>
            ))}
          </select>
        </Field>
        {v.school === "OTHER" && (
          <Field label="Tên trường của bạn">
            <input className={selectCls} value={v.school_other} maxLength={120} onChange={(e) => set("school_other")(e.target.value)} />
          </Field>
        )}
        <Field label="Năm học">
          <Pills options={YEARS} value={v.year} onChange={set("year")} />
        </Field>
        <Field label="Nhóm ngành">
          <select className={selectCls} value={v.major} onChange={(e) => set("major")(e.target.value)}>
            <option value="">Chọn nhóm ngành</option>
            {majorGroups.map((o) => (
              <option key={o.code} value={o.code}>
                {o.label}
              </option>
            ))}
          </select>
        </Field>
      </section>

      <section className="card-soft space-y-5 p-6">
        <div>
          <p className="t-hl">Thông tin thêm</p>
          <p className="t-foot c2">Không bắt buộc. Có thêm thông tin thì bạn hợp với nhiều form hơn. Bấm lại để bỏ chọn.</p>
        </div>
        <Field label="Giới tính">
          <Pills options={GENDERS} value={v.gender} onChange={set("gender")} allowEmpty />
        </Field>
        <Field label="Độ tuổi">
          <Pills options={AGES} value={v.age} onChange={set("age")} allowEmpty />
        </Field>
        <Field label="Đi làm">
          <Pills options={JOBS} value={v.job} onChange={set("job")} allowEmpty />
        </Field>
        <Field label="Bạn dùng Fillback để">
          <Pills options={INTENTS} value={v.intent} onChange={set("intent")} allowEmpty />
        </Field>
      </section>

      <div className="flex flex-wrap items-center gap-3">
        <button
          type="button"
          disabled={busy || !canSave}
          onClick={save}
          className="press h-12 rounded-full bg-primary px-7 text-[15px] font-semibold text-primary-foreground disabled:opacity-50"
        >
          {busy ? "Đang lưu..." : "Lưu hồ sơ"}
        </button>
        {msg && (
          <p role="status" className={cn("t-sub", msg.ok ? "text-success" : "text-destructive")}>
            {msg.text}
          </p>
        )}
      </div>
    </div>
  );
}
