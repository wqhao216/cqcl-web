"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { createClient } from "@/lib/supabase/client";
import { ptMessage } from "@/lib/errors";
import type { Database } from "@/lib/database.types";

export type Option = { code: string; label: string };

type UserIntent = Database["public"]["Enums"]["user_intent"];

const YEAR_OPTIONS = [
  { value: "1", label: "Năm 1" },
  { value: "2", label: "Năm 2" },
  { value: "3", label: "Năm 3" },
  { value: "4", label: "Năm 4" },
  { value: "5", label: "Năm 5 trở lên" },
];

const GENDER_OPTIONS: Option[] = [
  { code: "female", label: "Nữ" },
  { code: "male", label: "Nam" },
  { code: "other", label: "Khác" },
  { code: "na", label: "Không muốn nói" },
];

const AGE_OPTIONS: Option[] = [
  { code: "18_19", label: "18 – 19" },
  { code: "20_21", label: "20 – 21" },
  { code: "22_23", label: "22 – 23" },
  { code: "24_plus", label: "24 trở lên" },
];

const EMPLOYMENT_OPTIONS: Option[] = [
  { code: "none", label: "Chưa đi làm" },
  { code: "part_time", label: "Làm thêm" },
  { code: "full_time", label: "Làm toàn thời gian" },
];

const INTENT_OPTIONS: Option[] = [
  { code: "fill", label: "Chủ yếu điền khảo sát" },
  { code: "post", label: "Chủ yếu đăng khảo sát" },
  { code: "both", label: "Cả hai" },
];

const SELECT_CLASS =
  "min-h-[50px] w-full appearance-none rounded-xl border border-input bg-card px-4 text-[17px] text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring disabled:opacity-60";

const INPUT_CLASS =
  "min-h-[50px] w-full rounded-xl border border-input bg-card px-4 text-[17px] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring disabled:opacity-60";

function Field({
  label,
  hint,
  htmlFor,
  children,
}: {
  label: string;
  hint?: string;
  htmlFor: string;
  children: React.ReactNode;
}) {
  return (
    <div className="flex flex-col gap-1.5">
      <label htmlFor={htmlFor} className="t-hl">
        {label}
      </label>
      {hint && <span className="t-foot c2">{hint}</span>}
      {children}
    </div>
  );
}

/**
 * M2-01 · Hồ sơ sàng lọc.
 * Bắt buộc: trường học, năm học, nhóm ngành (và tên trường khi chọn "Trường khác").
 * Không bắt buộc: giới tính, độ tuổi, tình trạng đi làm, nhu cầu, nhận lời mời khảo sát.
 * Lưu 9 trường mà client được sửa, rồi gọi fn_complete_onboarding. Hàm đó tự tạo ví và
 * lô 10 xu khởi đầu (M2-02, từ bản growth_features dùng được ngay), nên ở đây không làm lại việc đó.
 */
export function ProfileStep({
  userId,
  next,
  schools,
  majorGroups,
}: {
  userId: string;
  next: string;
  schools: Option[];
  majorGroups: Option[];
}) {
  const router = useRouter();
  const [school, setSchool] = useState("");
  const [schoolOther, setSchoolOther] = useState("");
  const [year, setYear] = useState("");
  const [majorGroup, setMajorGroup] = useState("");
  const [gender, setGender] = useState("");
  const [ageRange, setAgeRange] = useState("");
  const [employment, setEmployment] = useState("");
  const [intent, setIntent] = useState("");
  const [acceptsInvites, setAcceptsInvites] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const needsSchoolOther = school === "OTHER";
  const canSubmit =
    school !== "" &&
    year !== "" &&
    majorGroup !== "" &&
    (!needsSchoolOther || schoolOther.trim().length > 0);

  const submit = async (event: React.FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    if (!canSubmit || busy) return;
    setBusy(true);
    setError(null);

    const supabase = createClient();
    const payload: Database["public"]["Tables"]["profiles"]["Update"] = {
      school,
      school_other: needsSchoolOther ? schoolOther.trim() : null,
      year_of_study: Number(year),
      major_group: majorGroup,
      gender: gender || null,
      age_range: ageRange || null,
      employment_status: employment || null,
      intent: intent ? (intent as UserIntent) : null,
      accepts_invites: acceptsInvites,
    };

    const { error: updateError } = await supabase
      .from("profiles")
      .update(payload)
      .eq("id", userId);
    if (updateError) {
      setError(ptMessage(updateError, "Không lưu được hồ sơ, mời bạn thử lại."));
      setBusy(false);
      return;
    }

    const { error: rpcError } = await supabase.rpc("fn_complete_onboarding");
    if (rpcError) {
      setError(ptMessage(rpcError));
      setBusy(false);
      return;
    }

    router.replace(next);
    router.refresh();
  };

  return (
    <form onSubmit={submit} className="flex flex-col gap-6">
      <section className="flex flex-col gap-5 rounded-2xl bg-card p-6">
        <div className="flex flex-col gap-1.5">
          <span className="t-cap c2">Bước 2 trên 2</span>
          <h1 className="t-t2">Hồ sơ của bạn</h1>
          <p className="t-sub c2">
            Ba thông tin bắt buộc dùng để ghép bạn với bài khảo sát đúng đối tượng.
          </p>
        </div>

        <Field label="Trường học" htmlFor="school">
          <select
            id="school"
            required
            value={school}
            onChange={(e) => setSchool(e.target.value)}
            disabled={busy}
            className={SELECT_CLASS}
          >
            <option value="">Chọn trường</option>
            {schools.map((item) => (
              <option key={item.code} value={item.code}>
                {item.label}
              </option>
            ))}
          </select>
        </Field>

        {needsSchoolOther && (
          <Field label="Tên trường của bạn" htmlFor="school-other">
            <input
              id="school-other"
              required
              value={schoolOther}
              onChange={(e) => setSchoolOther(e.target.value)}
              disabled={busy}
              maxLength={120}
              placeholder="Ví dụ: Đại học Sư phạm Kỹ thuật TP.HCM"
              className={INPUT_CLASS}
            />
          </Field>
        )}

        <Field label="Năm học" htmlFor="year">
          <select
            id="year"
            required
            value={year}
            onChange={(e) => setYear(e.target.value)}
            disabled={busy}
            className={SELECT_CLASS}
          >
            <option value="">Chọn năm học</option>
            {YEAR_OPTIONS.map((item) => (
              <option key={item.value} value={item.value}>
                {item.label}
              </option>
            ))}
          </select>
        </Field>

        <Field label="Nhóm ngành" htmlFor="major-group">
          <select
            id="major-group"
            required
            value={majorGroup}
            onChange={(e) => setMajorGroup(e.target.value)}
            disabled={busy}
            className={SELECT_CLASS}
          >
            <option value="">Chọn nhóm ngành</option>
            {majorGroups.map((item) => (
              <option key={item.code} value={item.code}>
                {item.label}
              </option>
            ))}
          </select>
        </Field>
      </section>

      <section className="flex flex-col gap-5 rounded-2xl bg-card p-6">
        <div className="flex flex-col gap-1.5">
          <h2 className="t-t2">Không bắt buộc</h2>
          <p className="t-sub c2">
            Bỏ trống cũng được, bạn sửa lại ở trang Hồ sơ bất cứ lúc nào.
          </p>
        </div>

        <Field label="Giới tính" htmlFor="gender">
          <select
            id="gender"
            value={gender}
            onChange={(e) => setGender(e.target.value)}
            disabled={busy}
            className={SELECT_CLASS}
          >
            <option value="">Không chọn</option>
            {GENDER_OPTIONS.map((item) => (
              <option key={item.code} value={item.code}>
                {item.label}
              </option>
            ))}
          </select>
        </Field>

        <Field label="Độ tuổi" htmlFor="age-range">
          <select
            id="age-range"
            value={ageRange}
            onChange={(e) => setAgeRange(e.target.value)}
            disabled={busy}
            className={SELECT_CLASS}
          >
            <option value="">Không chọn</option>
            {AGE_OPTIONS.map((item) => (
              <option key={item.code} value={item.code}>
                {item.label}
              </option>
            ))}
          </select>
        </Field>

        <Field label="Tình trạng đi làm" htmlFor="employment">
          <select
            id="employment"
            value={employment}
            onChange={(e) => setEmployment(e.target.value)}
            disabled={busy}
            className={SELECT_CLASS}
          >
            <option value="">Không chọn</option>
            {EMPLOYMENT_OPTIONS.map((item) => (
              <option key={item.code} value={item.code}>
                {item.label}
              </option>
            ))}
          </select>
        </Field>

        <Field label="Nhu cầu của bạn" htmlFor="intent">
          <select
            id="intent"
            value={intent}
            onChange={(e) => setIntent(e.target.value)}
            disabled={busy}
            className={SELECT_CLASS}
          >
            <option value="">Không chọn</option>
            {INTENT_OPTIONS.map((item) => (
              <option key={item.code} value={item.code}>
                {item.label}
              </option>
            ))}
          </select>
        </Field>

        <label className="flex cursor-pointer items-start gap-3">
          <input
            type="checkbox"
            checked={acceptsInvites}
            onChange={(e) => setAcceptsInvites(e.target.checked)}
            disabled={busy}
            className="mt-0.5 h-5 w-5 flex-none accent-primary"
          />
          <span className="t-sub">Tôi đồng ý nhận lời mời khảo sát qua email.</span>
        </label>
      </section>

      {error && (
        <p role="alert" className="t-foot text-destructive">
          {error}
        </p>
      )}

      <button
        type="submit"
        disabled={!canSubmit || busy}
        className="press inline-flex min-h-[50px] items-center justify-center rounded-xl bg-primary px-6 text-[17px] font-semibold text-primary-foreground disabled:opacity-40"
      >
        {busy ? "Đang lưu…" : "Hoàn tất hồ sơ"}
      </button>
    </form>
  );
}
