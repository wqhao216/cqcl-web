// Cấu trúc form dùng chung cho: điền trên Fillback, chọn câu bẫy, chấm câu bẫy (server và robot).
// Không chứa đáp án câu bẫy: đáp án chỉ nằm trong database và server.

export type QKind =
  | "short" | "paragraph" | "radio" | "checkbox" | "dropdown" | "scale" | "rating"
  | "grid_radio" | "grid_checkbox" | "date" | "time" | "text" | "image" | "video" | "upload" | "unknown";

/** image: link ảnh của lựa chọn; "" = lựa chọn có ảnh trong form gốc nhưng Fillback chưa lấy được link. */
export type QOption = { label: string; other?: boolean; goTo?: number | null; image?: string | null };

export type FormItem = {
  id: string;                 // mã mục trong form
  entry: string | null;       // entry.<số> để gửi câu trả lời (lưới: null, dùng rows)
  kind: QKind;
  title: string;
  description?: string | null;
  required: boolean;
  options?: QOption[];
  rows?: { entry: string; label: string }[];
  columns?: string[];
  scale?: { minLabel?: string | null; maxLabel?: string | null };
  date?: { time: boolean; year: boolean };
  image?: string | null;      // link ảnh; "" = có ảnh trong form gốc nhưng Fillback chưa lấy được link
  video?: string | null;      // mã video YouTube của mục video (Batch RL1)
  section: number;            // số thứ tự phần (0 = phần đầu)
};

export type FormSection = { id: string | null; title: string; description?: string | null; goTo?: number | null };

/**
 * Batch FM1: câu "Mã Fillback" trong form gốc.
 * exactName = true: tiêu đề đúng "Mã Fillback" (hoặc "Mã CQCL" cũ). Câu này KHÔNG có trong items (điền trên Fillback
 * thì server tự gửi mã lượt vào câu này). exactName = false: tiêu đề gần giống ("ma fillback", "fillback code"),
 * câu vẫn nằm trong items như mọi câu khác.
 */
export type CodeQuestion = { entry: string | null; kind: QKind; required: boolean; section: number; exactName: boolean };

export type FormSchema = {
  formId: string;             // mã /d/e/<id>
  title: string;
  description: string;
  askEmail: boolean;
  sections: FormSection[];
  items: FormItem[];
  blockers: string[];         // lý do không gửi hộ được (rỗng = gửi hộ được): upload, signin (Batch SG1), type_<số>…
  questionCount: number;
  estimatedMinutes: number;
  /** Batch FM1: câu Mã Fillback (null: form không có câu nào giống). Bản đọc cũ trong bộ nhớ đệm có thể chưa có. */
  codeQuestion?: CodeQuestion | null;
};

/** Câu bẫy người đăng chọn. entry là entry.<số> (với lưới là entry của một hàng). */
export type Trap = { entry: string; title: string; kind: "one" | "many"; answers: string[] };

/** Câu trả lời: mỗi entry là danh sách giá trị (chọn 1 thì 1 phần tử). */
export type Answers = Record<string, string[]>;

/**
 * Ứng viên làm câu bẫy: câu có đáp án cố định để máy chấm chính xác.
 * Batch TRAP1: CHỈ câu bắt buộc. countWrong tính bỏ trống là sai; câu không bắt buộc thì người điền được phép bỏ trống,
 * nên làm câu bẫy sẽ loại oan người điền (ca khiếu nại 12/12). Câu bắt buộc thì Fillback đã chặn gửi khi thiếu
 * (missingRequired), nên không thể bỏ trống. Lưới: `required` của mục là true khi có ít nhất 1 hàng bắt buộc, và khi
 * mục bắt buộc thì missingRequired đòi trả lời MỌI hàng, nên các hàng của lưới bắt buộc đều không bỏ trống được.
 */
export function trapCandidates(items: FormItem[]): { entry: string; title: string; kind: "one" | "many"; options: string[] }[] {
  const out: { entry: string; title: string; kind: "one" | "many"; options: string[] }[] = [];
  for (const it of items) {
    if (!it.required) continue;
    if (["radio", "dropdown", "scale", "rating"].includes(it.kind) && it.entry && it.options?.length) {
      out.push({ entry: it.entry, title: it.title, kind: "one", options: it.options.filter((o) => !o.other).map((o) => o.label) });
    } else if (it.kind === "checkbox" && it.entry && it.options?.length) {
      out.push({ entry: it.entry, title: it.title, kind: "many", options: it.options.filter((o) => !o.other).map((o) => o.label) });
    } else if ((it.kind === "grid_radio" || it.kind === "grid_checkbox") && it.rows?.length && it.columns?.length) {
      for (const r of it.rows) {
        out.push({ entry: r.entry, title: `${it.title} · ${r.label}`, kind: it.kind === "grid_radio" ? "one" : "many", options: it.columns });
      }
    }
  }
  return out;
}

/**
 * Batch TRAP1: câu bẫy đã lưu mà KHÔNG còn nằm trong danh sách ứng viên (câu không bắt buộc, hoặc câu đã bị xóa/đổi
 * khỏi form). Người đăng phải bỏ và chọn lại câu bắt buộc. Trả mảng rỗng khi chưa đọc được form (items = null).
 */
export function invalidTraps(items: FormItem[] | null, traps: Trap[]): Trap[] {
  if (!items) return [];
  const ok = new Set(trapCandidates(items).map((c) => c.entry));
  return traps.filter((t) => !ok.has(t.entry));
}

const norm = (s: string) => s.trim().replace(/\s+/g, " ").toLowerCase();

/** Đếm số câu bẫy trả lời sai. Chọn 1: đúng nếu nằm trong đáp án. Chọn nhiều: phải đúng y hệt tập đáp án. */
export function countWrong(traps: Trap[], answers: Answers): number {
  let wrong = 0;
  for (const t of traps) {
    const got = (answers[t.entry] ?? []).map(norm).filter(Boolean);
    const want = t.answers.map(norm);
    if (t.kind === "one") {
      if (got.length !== 1 || !want.includes(got[0])) wrong++;
    } else {
      const a = new Set(got);
      const b = new Set(want);
      if (a.size !== b.size || [...a].some((x) => !b.has(x))) wrong++;
    }
  }
  return wrong;
}

// Ước tính thời lượng (giây): trắc nghiệm 10, thang đo 8, trả lời ngắn 20, đoạn văn 45, lưới mỗi hàng 8,
// đoạn chữ 5, cộng 30 giây mở đầu. Làm tròn lên, giới hạn 3–15 phút.
export function estimateItems(items: FormItem[]): { questionCount: number; estimatedMinutes: number } {
  let sec = 30;
  let n = 0;
  for (const it of items) {
    if (it.kind === "text" || it.kind === "image" || it.kind === "video") {
      sec += 5;
    } else if (it.kind === "grid_radio" || it.kind === "grid_checkbox") {
      const rows = it.rows?.length ?? 1;
      n += rows;
      sec += rows * 8;
    } else if (it.kind !== "unknown") {
      n += 1;
      sec += it.kind === "paragraph" ? 45 : it.kind === "short" ? 20 : it.kind === "scale" || it.kind === "rating" ? 8 : 10;
    }
  }
  return { questionCount: n, estimatedMinutes: Math.min(15, Math.max(3, Math.ceil(sec / 60))) };
}

export function isGoogleFormUrl(url: string): boolean {
  return /^https:\/\/(docs\.google\.com\/forms\/|forms\.gle\/)/i.test(url.trim());
}

/**
 * Điền link ảnh cho các chỗ đang chờ ảnh ("") của một mục: ảnh câu hỏi trước, rồi ảnh lựa chọn theo thứ tự
 * (cùng thứ tự với imageUrlsByItem trong lib/gform-public.ts). Thiếu link thì giữ "". Sửa thẳng vào item,
 * trả về số chỗ đã điền. Trên giao diện dùng withSectionImages (không sửa schema đang hiện).
 */
export function fillItemImages(item: FormItem, urls: string[]): number {
  let k = 0;
  let filled = 0;
  if (item.image === "" && urls[k]) {
    item.image = urls[k++];
    filled++;
  }
  for (const o of item.options ?? []) {
    if (o.image === "" && urls[k]) {
      o.image = urls[k++];
      filled++;
    }
  }
  return filled;
}

/** Mục còn chỗ chờ ảnh (ảnh câu hỏi hoặc ảnh lựa chọn chưa có link). */
export function missingImage(item: FormItem): boolean {
  return item.image === "" || (item.options ?? []).some((o) => o.image === "");
}

/**
 * Batch RL2: schema mới có link ảnh cho các mục trong images (mã mục → link theo thứ tự). Không sửa schema cũ.
 * replace = true: đặt lại mọi chỗ có ảnh của các mục đó rồi điền link mới (dùng khi "Thử tải lại hình" sau khi ảnh tải lỗi).
 */
export function withSectionImages(schema: FormSchema, images: Record<string, string[]>, replace = false): FormSchema {
  const items = schema.items.map((it) => {
    const urls = images[it.id];
    if (!urls?.length) return it;
    const slot = (v: string | null | undefined) => (replace && typeof v === "string" ? "" : v);
    const copy: FormItem = {
      ...it,
      image: slot(it.image),
      options: it.options?.map((o) => (o.image === undefined ? o : { ...o, image: slot(o.image) })),
    };
    if (!it.options) delete copy.options;
    fillItemImages(copy, urls);
    return copy;
  });
  return { ...schema, items };
}
