"use client";

// Batch FL1: quản trị sửa chủ đề của một form (khối "Tất cả form" trang /admin) khi Khám phá đoán sai.
// Chọn "Tự đoán" thì gửi chuỗi rỗng: database đặt topic = null, Khám phá đoán lại theo từ khóa.
// fn_admin_set_survey_topic chỉ ghi cột topic và audit_log: không đổi trạng thái form, không bắn thông báo.
// Danh sách quản trị không có mục tiêu (objective) của form nên nhãn "Tự đoán" ở đây chỉ đoán theo tên form;
// Khám phá đoán theo cả tên và mục tiêu, nên hiếm khi hai bên khác nhau. Chọn hẳn một chủ đề thì hai bên luôn khớp.
import { useRouter } from "next/navigation";
import { useState } from "react";
import { rpc } from "@/lib/cqcl";
import { TOPICS, TOPIC_LABEL, guessTopic, isTopicKey } from "@/lib/explore-filters";
import { createClient } from "@/lib/supabase/client";

export function AdminTopicSelect({ surveyId, title, topic }: { surveyId: string; title: string | null; topic: string | null }) {
  const router = useRouter();
  const [value, setValue] = useState(isTopicKey(topic) ? topic : "");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function change(next: string) {
    const prev = value;
    setValue(next);
    setBusy(true);
    setError(null);
    try {
      await rpc(createClient(), "fn_admin_set_survey_topic", { p_survey_id: surveyId, p_topic: next });
      router.refresh();
    } catch (e) {
      setValue(prev);
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  return (
    <span className="inline-flex flex-wrap items-center gap-2">
      <select
        value={value}
        disabled={busy}
        onChange={(e) => change(e.target.value)}
        aria-label="Chủ đề của form"
        className="h-8 max-w-full rounded-full border border-border bg-card px-3 text-xs font-semibold outline-none focus-visible:ring-2 focus-visible:ring-ring disabled:opacity-60"
      >
        <option value="">Tự đoán: {TOPIC_LABEL[guessTopic(title)]}</option>
        {TOPICS.map((t) => (
          <option key={t.key} value={t.key}>
            {t.label}
          </option>
        ))}
      </select>
      {error && (
        <span role="alert" className="text-xs font-semibold text-destructive">
          {error}
        </span>
      )}
    </span>
  );
}
