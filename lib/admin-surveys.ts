// Batch AD1: kiểu dữ liệu của fn_admin_list_surveys và nhãn lý do form không hiện trong Khám phá của người quản trị.
// Dùng chung cho khối "Tất cả form" (/admin) và khối "Form ngoài tiêu chí của bạn" (/surveys).
import type { Criteria } from "@/lib/cqcl";

export type AdminSurveyRow = {
  id: string;
  share_slug: string | null;
  title: string | null;
  status: string;
  paused_reason: string | null;
  close_reason: string | null;
  fill_mode: "link" | "relay" | null;
  approved_minutes: number | null;
  declared_minutes: number | null;
  points_per_turn: number | null;
  turns_needed: number | null;
  deadline: string | null;
  submitted_at: string | null;
  opened_at: string | null;
  target_criteria: Criteria;
  is_test: boolean;
  is_seed: boolean;
  poster_email: string;
  is_self: boolean;
  accepted: number;
  pending: number;
  fund_free: number;
  boost_left: number;
  mismatch: string[];
  /** Batch FD1: người đăng đã bỏ form (Nháp/Trả về). null: chưa bỏ. */
  discarded_at?: string | null;
  /** Batch FD1: các form khác cùng mã form (của bất kỳ ai, trừ form đã bỏ). */
  duplicates?: AdminDuplicate[];
  /** Batch FL1: chủ đề quản trị gán (surveys.topic). null hoặc thiếu: Khám phá tự đoán theo từ khóa. */
  topic?: string | null;
};

/** Batch FD1: một form trùng link, chỉ quản trị thấy. */
export type AdminDuplicate = { id: string; title: string | null; status: string; poster_email: string };

/** Lý do form không hiện trong Khám phá của chính người quản trị. Khớp mảng mismatch của fn_admin_list_surveys. */
export const MISMATCH_LABEL: Record<string, string> = {
  school: "Khác trường",
  year: "Khác năm học",
  major: "Khác nhóm ngành",
  taken: "Bạn đã điền",
  screened_out: "Đã trượt sàng lọc",
  excluded: "Email bị loại",
  no_slot: "Hết suất",
  expired: "Quá hạn",
  filled_before: "Đã điền đợt trước",
};
