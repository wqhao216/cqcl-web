// Batch GH1: trang Gia hạn form (form đã đóng) hay Thêm lượt (form đang mở, tạm dừng).
// Server đọc form (fn_my_surveys), ví (fn_my_wallet) và các chỗ chặn biết trước khi mở lại form đã đóng:
// form khác đang chiếm suất 1 form, lượt chờ quá 48 giờ chưa đối soát, form nháp cùng link. Database vẫn kiểm tra lại
// hết trong fn_extend_survey. Phần nhập liệu và hộp thoại xem lại ở components/poster/extend-survey-form.tsx.
// Batch GH2: form đã đóng có thêm khối "Sửa nội dung form (cần duyệt lại)": cần danh mục trường, nhóm ngành và câu bẫy
// (form có câu bẫy thì câu kiểm tra chú ý giữ nguyên). Đang có yêu cầu chờ duyệt thì quay về trang form.
// ?sua=1: mở lại với dữ liệu của yêu cầu bị trả về (gửi đi là một yêu cầu mới).
import Link from "next/link";
import { notFound, redirect } from "next/navigation";
import { Suspense } from "react";
import { ExtendSurveyForm, type ExtendEdit } from "@/components/poster/extend-survey-form";
import { loadCatalogs } from "@/lib/catalogs";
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
type Search = Promise<{ sua?: string | string[] }>;

export default function ExtendSurveyPage({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Search }) {
  return (
    <div className="mx-auto max-w-[760px] space-y-6">
      <Suspense fallback={<div className="h-96 animate-pulse rounded-3xl bg-muted" aria-busy="true" />}>
        <Body params={params} searchParams={searchParams} />
      </Suspense>
    </div>
  );
}

async function Body({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Search }) {
  const [{ id }, sp] = await Promise.all([params, searchParams]);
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
  // Batch GH2: đang có yêu cầu gia hạn chờ duyệt thì xem hoặc rút ở trang form
  if (s.extension_pending) redirect(`/poster/surveys/${s.id}`);

  const closed = s.status === "closed";
  // Form nháp hoặc trả về cùng link: chỉ chặn khi mở lại form đã đóng (giống fn__check_form_duplicate).
  const [dup, catalogs, traps] = await Promise.all([
    closed && s.form_url
      ? rpc<DupForm>(supabase, "fn_my_duplicate_form", {
          p_form_url: s.form_url,
          p_exclude: s.id,
          p_relay_form_id: s.relay_form_id ?? null,
        }).catch(() => null)
      : null,
    closed ? loadCatalogs() : null,
    // Lỗi đọc câu bẫy: coi như có câu bẫy để khóa câu kiểm tra chú ý (database vẫn kiểm tra lại)
    closed ? rpc<unknown[] | null>(supabase, "fn_get_survey_traps", { p_survey_id: s.id }).catch(() => null) : [],
  ]);
  const other = closed ? activeSurveyOf(list, s.id) : null;
  const draftDup = dup && ["draft", "returned"].includes(dup.status) ? { id: dup.id, title: dup.title } : null;

  // Hạn chót mặc định: hạn cũ nếu còn ở tương lai, không thì hạn muộn nhất của pilot
  const now = Date.now();
  const oldFuture = !!s.deadline && new Date(s.deadline).getTime() > now;
  let defaultDeadline = oldFuture ? vnLocalInput(s.deadline!) : MAX_DEADLINE_INPUT;

  // "Sửa yêu cầu": lấy lại dữ liệu của yêu cầu bị trả về hoặc không được duyệt
  const last = s.extension_last;
  const prefill = closed && sp.sua === "1" && last && ["returned", "rejected"].includes(last.status) ? last : null;
  if (prefill && new Date(prefill.new_deadline).getTime() > now) defaultDeadline = vnLocalInput(prefill.new_deadline);

  const edit: ExtendEdit | null =
    closed && catalogs
      ? {
          title: s.title,
          declared_minutes: s.declared_minutes,
          target_criteria: s.target_criteria ?? {},
          screening_questions: s.screening_questions ?? [],
          has_attention_check: s.has_attention_check,
          allowed_reject_reasons: s.allowed_reject_reasons ?? [],
          fill_mode: s.fill_mode ?? "link",
          has_traps: !Array.isArray(traps) || traps.length > 0,
          undecided: s.undecided_turns ?? 0,
          schools: catalogs.schools,
          majorGroups: catalogs.majorGroups,
          prefill: prefill ? { changes: prefill.changes ?? {} } : null,
        }
      : null;

  return (
    <>
      <div className="space-y-1">
        <Link href={`/poster/surveys/${s.id}`} className="t-foot font-semibold text-muted-foreground hover:text-foreground">
          ‹ {s.title || "Form của tôi"}
        </Link>
        <h1 className="t-lt">{closed ? "Gia hạn form" : "Thêm lượt"}</h1>
        <p className="t-sub c2">
          {closed
            ? "Thêm lượt, lùi hạn chót hay sửa mô tả: form mở lại ngay, không cần duyệt lại. Sửa tiêu đề, thời lượng hay người điền thì cần nhóm Fillback duyệt lại."
            : "Thêm lượt, lùi hạn chót hay sửa mô tả không cần duyệt lại."}
        </p>
      </div>
      {prefill?.review_note && (
        <div role="status" className="t-sub space-y-1 rounded-2xl bg-warning-soft px-4 py-3">
          <p className="font-semibold">Lý do yêu cầu trước bị trả về</p>
          <p>{prefill.review_note}</p>
        </div>
      )}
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
        initialAdd={prefill?.add_turns}
        initialObjective={prefill?.objective_changed ? (prefill.new_objective ?? "") : undefined}
        oldDeadlineInput={!closed && oldFuture ? vnLocalInput(s.deadline!) : null}
        blockers={{
          other: other ? { id: other.id, title: other.title } : null,
          stale: closed ? (s.stale_pending ?? 0) : 0,
          draftDup,
        }}
        edit={edit}
      />
    </>
  );
}
