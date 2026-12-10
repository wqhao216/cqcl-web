// Batch GH1: trang Gia hạn form (form đã đóng) hay Thêm lượt (form đang mở, tạm dừng).
// Server đọc form (fn_my_surveys), ví (fn_my_wallet) và các chỗ chặn biết trước khi mở lại form đã đóng:
// form khác đang chiếm suất 1 form, lượt chờ quá 48 giờ chưa đối soát, form nháp cùng link. Database vẫn kiểm tra lại
// hết trong fn_extend_survey. Phần nhập liệu và hộp thoại xem lại ở components/poster/extend-survey-form.tsx.
import Link from "next/link";
import { notFound, redirect } from "next/navigation";
import { Suspense } from "react";
import { ExtendSurveyForm } from "@/components/poster/extend-survey-form";
import {
  EXTENDABLE_STATUS,
  MAX_DEADLINE_INPUT,
  activeSurveyOf,
  beforeMaxDeadline,
  rpc,
  vnLocalInput,
  type MySurvey,
} from "@/lib/cqcl";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Gia hạn form" };

type DupForm = { id: string; title: string | null; status: string } | null;

export default function ExtendSurveyPage({ params }: { params: Promise<{ id: string }> }) {
  return (
    <div className="mx-auto max-w-[760px] space-y-6">
      <Suspense fallback={<div className="h-96 animate-pulse rounded-3xl bg-muted" aria-busy="true" />}>
        <Body params={params} />
      </Suspense>
    </div>
  );
}

async function Body({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await createClient();
  const [list, wallet] = await Promise.all([
    rpc<MySurvey[]>(supabase, "fn_my_surveys"),
    // Cùng wallet_available mà fn_extend_survey so. Lỗi thì không báo thiếu xu trước, database vẫn báo.
    rpc<{ available: number } | null>(supabase, "fn_my_wallet").catch(() => null),
  ]);
  const s = list.find((x) => x.id === id);
  if (!s) notFound();
  // Đọc giờ sau khi đã đọc dữ liệu (trang động). Qua hạn chót muộn nhất của pilot thì không gia hạn được nữa.
  if (!EXTENDABLE_STATUS.includes(s.status) || !beforeMaxDeadline()) redirect(`/poster/surveys/${s.id}`);

  const closed = s.status === "closed";
  // Form nháp hoặc trả về cùng link: chỉ chặn khi mở lại form đã đóng (giống fn__check_form_duplicate).
  const dup = closed && s.form_url
    ? await rpc<DupForm>(supabase, "fn_my_duplicate_form", {
        p_form_url: s.form_url,
        p_exclude: s.id,
        p_relay_form_id: s.relay_form_id ?? null,
      }).catch(() => null)
    : null;
  const other = closed ? activeSurveyOf(list, s.id) : null;
  const draftDup = dup && ["draft", "returned"].includes(dup.status) ? { id: dup.id, title: dup.title } : null;

  // Hạn chót mặc định: hạn cũ nếu còn ở tương lai, không thì hạn muộn nhất của pilot
  const oldFuture = !!s.deadline && new Date(s.deadline).getTime() > Date.now();
  const defaultDeadline = oldFuture ? vnLocalInput(s.deadline!) : MAX_DEADLINE_INPUT;

  return (
    <>
      <div className="space-y-1">
        <Link href={`/poster/surveys/${s.id}`} className="t-foot font-semibold text-muted-foreground hover:text-foreground">
          ‹ {s.title || "Form của tôi"}
        </Link>
        <h1 className="t-lt">{closed ? "Gia hạn form" : "Thêm lượt"}</h1>
        <p className="t-sub c2">
          {closed
            ? "Form mở lại ngay khi gia hạn, không cần duyệt lại."
            : "Thêm lượt, lùi hạn chót hay sửa mô tả không cần duyệt lại."}
        </p>
      </div>
      <ExtendSurveyForm
        survey={{
          id: s.id,
          status: s.status,
          title: s.title,
          objective: s.objective,
          form_url: s.form_url,
          accepted: s.accepted,
          inflight: s.inflight ?? s.pending,
          points: s.points_per_turn ?? s.points ?? 1,
          turns_needed: s.turns_needed ?? 0,
          deadline: s.deadline,
        }}
        available={wallet?.available ?? null}
        defaultDeadline={defaultDeadline}
        oldDeadlineInput={!closed && oldFuture ? vnLocalInput(s.deadline!) : null}
        blockers={{
          other: other ? { id: other.id, title: other.title } : null,
          stale: closed ? (s.stale_pending ?? 0) : 0,
          draftDup,
        }}
      />
    </>
  );
}
