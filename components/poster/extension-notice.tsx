// Batch GH2: tình trạng yêu cầu gia hạn kèm sửa nội dung của một form đã đóng (danh sách Form của tôi và trang form).
// - Đang chờ duyệt: nhãn "Đang chờ duyệt gia hạn", tóm tắt yêu cầu, nút "Rút yêu cầu".
// - Bị trả về: lý do và nút "Sửa yêu cầu" (mở trang Gia hạn với dữ liệu cũ, gửi đi là yêu cầu mới).
// - Không được duyệt: lý do. Form vẫn gia hạn ngay được (không sửa nội dung) bằng nút Gia hạn form.
// Kết quả cũ chỉ hiện khi có sau lần đóng form gần nhất (form mở lại rồi đóng tiếp thì thôi hiện).
import Link from "next/link";
import { CancelExtensionButton } from "@/components/poster/cancel-extension-button";
import { EXTENSION_FIELD_LABEL, formatDate, type ExtensionChanges, type MySurvey } from "@/lib/cqcl";

export const EXTENSION_PENDING_LABEL = "Đang chờ duyệt gia hạn";

function changedLabels(c: ExtensionChanges | null | undefined): string {
  return (Object.keys(EXTENSION_FIELD_LABEL) as (keyof ExtensionChanges)[])
    .filter((k) => c && k in c)
    .map((k) => EXTENSION_FIELD_LABEL[k].toLowerCase())
    .join(", ");
}

/** Kết quả yêu cầu gần nhất còn đáng hiện: bị trả về hoặc không được duyệt, sau lần đóng form gần nhất. */
export function extensionOutcome(s: MySurvey) {
  const last = s.extension_last;
  if (s.status !== "closed" || s.extension_pending || !last) return null;
  if (last.status !== "returned" && last.status !== "rejected") return null;
  const at = last.reviewed_at ?? last.created_at;
  if (s.closed_at && new Date(at).getTime() < new Date(s.closed_at).getTime()) return null;
  return last;
}

export function ExtensionNotice({ s, canExtend }: { s: MySurvey; canExtend: boolean }) {
  const p = s.extension_pending;
  if (s.status === "closed" && p) {
    const labels = changedLabels(p.changes);
    return (
      <div role="status" className="t-sub space-y-3 rounded-2xl bg-peri-soft px-4 py-3">
        <div className="space-y-1">
          <p className="font-semibold">{EXTENSION_PENDING_LABEL}</p>
          <p>
            Thêm {p.add_turns} lượt, hạn mới {formatDate(p.new_deadline)}
            {labels ? `, sửa ${labels}` : ""}. Gửi lúc {formatDate(p.created_at)}.
          </p>
          <p className="t-foot c2">Form giữ nguyên trạng thái Đã đóng tới khi nhóm Fillback duyệt, thường trong 12 giờ (08:00–22:00).</p>
        </div>
        <CancelExtensionButton extensionId={p.id} />
      </div>
    );
  }

  const last = extensionOutcome(s);
  if (!last) return null;
  const returned = last.status === "returned";
  return (
    <div role="status" className="t-sub space-y-3 rounded-2xl bg-warning-soft px-4 py-3">
      <div className="space-y-1">
        <p className="font-semibold">{returned ? "Yêu cầu gia hạn bị trả về" : "Yêu cầu gia hạn không được duyệt"}</p>
        {last.review_note && <p>Lý do: {last.review_note}</p>}
        <p className="t-foot c2">
          {returned
            ? "Sửa theo lý do trên rồi gửi lại. Form cũ giữ nguyên trạng thái Đã đóng."
            : "Form cũ giữ nguyên trạng thái Đã đóng. Bạn vẫn gia hạn được nếu không sửa nội dung."}
        </p>
      </div>
      {returned && canExtend && (
        <Link
          href={`/poster/surveys/${s.id}/extend?sua=1`}
          className="press inline-flex h-10 items-center rounded-full bg-primary px-4 text-sm font-semibold text-primary-foreground"
        >
          Sửa yêu cầu
        </Link>
      )}
    </div>
  );
}
