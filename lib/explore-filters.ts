// Batch FL1: bộ lọc trang Khám phá (chủ đề, độ gấp, xu, cách điền, thời lượng, tìm theo tên, sắp xếp).
// File thuần, KHÔNG import lúc chạy (chỉ import type), để scripts/check-explore-filters.mjs chạy thẳng bằng Node.
// Chủ đề: quản trị gán (surveys.topic) thì dùng; null thì đoán theo từ khóa trong tên form (x2 điểm) và mục tiêu (x1).

export type TopicKey = "mua_sam" | "giai_tri" | "cong_nghe" | "hoc_tap" | "kinh_doanh" | "tai_chinh" | "suc_khoe" | "khac";

/** Thứ tự = thứ tự ưu tiên khi hòa điểm. "khac" luôn cuối. */
export const TOPICS: { key: TopicKey; label: string; keywords: string[] }[] = [
  {
    key: "mua_sam",
    label: "Mua sắm & tiêu dùng",
    keywords: [
      "mua sam", "mua hang", "tieu dung", "nguoi tieu dung", "san pham", "thuong mai dien tu", "tmdt", "san thuong mai",
      "shopee", "lazada", "tiktok shop", "mua truc tuyen", "truc tuyen", "online shopping", "hanh vi mua", "y dinh mua",
      "quyet dinh mua", "thoi trang", "my pham", "lam dep", "do uong", "ca phe", "tra sua", "an uong", "do an", "thuc pham",
      "nha hang", "thuong hieu", "an pham", "binh giu nhiet",
    ],
  },
  {
    key: "giai_tri",
    label: "Giải trí & thần tượng",
    keywords: [
      "idol", "than tuong", "kpop", "k pop", "fan", "fandom", "binh chon", "am nhac", "ca nhac", "concert", "show", "su kien",
      "giai tri", "phim", "dien anh", "game", "tro choi", "esports", "nhan vat", "anime", "manga", "truyen", "suu tam",
      "du lich", "le hoi",
    ],
  },
  {
    key: "cong_nghe",
    label: "Công nghệ & AI",
    // "AI" xử lý riêng (phân biệt chữ hoa) trong guessTopic, để "Ai cũng…" không bị tính là AI
    keywords: [
      "tri tue nhan tao", "chatgpt", "gpt", "chatbot", "cong nghe", "ung dung", "app", "phan mem", "so hoa", "chuyen doi so",
      "digital", "blockchain", "thuc te ao", "vr", "smartphone", "dien thoai",
    ],
  },
  {
    key: "hoc_tap",
    label: "Học tập & nghề nghiệp",
    keywords: [
      "hoc tap", "hoc sinh", "giao duc", "dao tao", "nghe nghiep", "dinh huong", "viec lam", "tuyen dung", "thuc tap", "career",
      "sinh vien nam cuoi", "ky nang", "ngoai ngu", "tieng anh", "ielts",
    ],
  },
  {
    key: "kinh_doanh",
    label: "Kinh doanh & marketing",
    keywords: [
      "kinh doanh", "doanh nghiep", "cua hang", "khoi nghiep", "marketing", "quang cao", "truyen thong", "ban hang", "dich vu",
      "khach hang", "nhan su", "quan tri", "startup",
    ],
  },
  {
    key: "tai_chinh",
    label: "Tài chính & đầu tư",
    keywords: [
      "tai chinh", "dau tu", "chung khoan", "co phieu", "tien ao", "crypto", "tiet kiem", "ngan hang", "vi dien tu",
      "thanh toan", "bnpl", "mua truoc tra sau", "tra gop", "chi tieu", "chi tien", "chi tra", "bao hiem",
    ],
  },
  {
    key: "suc_khoe",
    label: "Sức khỏe & đời sống",
    keywords: [
      "suc khoe", "tam ly", "stress", "cang thang", "giac ngu", "the thao", "gym", "the duc", "dinh duong", "an kieng",
      "moi truong", "ben vung", "xanh", "tai che", "nhan thuc", "loi song", "cam xuc", "hanh phuc",
    ],
  },
  { key: "khac", label: "Khác", keywords: [] },
];

export const TOPIC_LABEL: Record<TopicKey, string> = Object.fromEntries(TOPICS.map((t) => [t.key, t.label])) as Record<TopicKey, string>;

export function isTopicKey(x: unknown): x is TopicKey {
  return typeof x === "string" && TOPICS.some((t) => t.key === x);
}

/** Bỏ dấu, chữ thường, chỉ giữ chữ và số, có khoảng trắng hai đầu để so trọn từ. */
export function normalize(s: string | null | undefined): string {
  const t = (s ?? "")
    .toLowerCase()
    .normalize("NFD")
    .replace(/[̀-ͯ]/g, "")
    .replace(/đ/g, "d")
    .replace(/[^a-z0-9]+/g, " ")
    .trim();
  return ` ${t} `;
}

const AI_WORD = /(^|[^A-Za-z0-9])(AI|A\.I\.?)(?![A-Za-z0-9])/;
const KW_CACHE = new Map<TopicKey, string[]>();
function keywordsOf(key: TopicKey, raw: string[]): string[] {
  let k = KW_CACHE.get(key);
  if (!k) {
    k = raw.map((w) => ` ${normalize(w).trim()} `);
    KW_CACHE.set(key, k);
  }
  return k;
}

export function guessTopic(title: string | null | undefined, objective?: string | null): TopicKey {
  const t = normalize(title);
  const o = normalize(objective);
  let best: TopicKey = "khac";
  let bestScore = 0;
  for (const tp of TOPICS) {
    if (tp.key === "khac") continue;
    let score = 0;
    if (tp.key === "cong_nghe") {
      if (AI_WORD.test(title ?? "")) score += 2;
      if (AI_WORD.test(objective ?? "")) score += 1;
    }
    for (const k of keywordsOf(tp.key, tp.keywords)) {
      if (t.includes(k)) score += 2;
      if (o.includes(k)) score += 1;
    }
    if (score > bestScore) {
      bestScore = score;
      best = tp.key;
    }
  }
  return best;
}

// ---------------------------------------------------------------------------
// Độ gấp, xu, bộ lọc, sắp xếp
// ---------------------------------------------------------------------------

/** Phần dữ liệu một form mà bộ lọc cần. xu = xu người điền thật sự nhận (đã cộng thưởng Gói Tăng tốc). */
export type FilterItem = {
  id: string;
  title: string | null;
  objective: string | null;
  minutes: number;
  xu: number;
  deadline: string | null;
  fill_mode?: "link" | "relay" | null;
  topic?: string | null;
  turns_needed?: number | null;
  filled?: number | null;
  helpedMe?: boolean;
};

export type Urgency = { urgent: boolean; missing: number | null; hoursLeft: number | null };

/** Gấp: còn thiếu lượt VÀ (hạn còn ≤ 24 giờ, hoặc hạn còn ≤ 48 giờ mà mới có dưới một nửa mục tiêu). */
export function urgencyOf(it: FilterItem, now: number): Urgency {
  const hoursLeft = it.deadline ? (new Date(it.deadline).getTime() - now) / 3_600_000 : null;
  const need = it.turns_needed ?? null;
  const missing = need == null ? null : Math.max(0, need - (it.filled ?? 0));
  const ratio = need ? (it.filled ?? 0) / need : 1;
  const urgent =
    missing !== 0 && hoursLeft != null && hoursLeft > 0 && (hoursLeft <= 24 || (hoursLeft <= 48 && ratio < 0.5));
  return { urgent, missing, hoursLeft };
}

export function topicOf(it: FilterItem): TopicKey {
  return isTopicKey(it.topic) ? it.topic : guessTopic(it.title, it.objective);
}

export type ChipKey = "gap" | "app" | "ngan" | "xu2" | "da_dien";
export const CHIPS: { key: ChipKey; label: string }[] = [
  { key: "gap", label: "Gấp" },
  { key: "app", label: "Điền ngay trong app" },
  { key: "ngan", label: "Ngắn (≤ 5 phút)" },
  { key: "xu2", label: "Từ 2 xu" },
  { key: "da_dien", label: "Đã điền cho bạn" },
];

export type SortKey = "goi_y" | "gap" | "xu" | "nhanh";
export const SORTS: { key: SortKey; label: string }[] = [
  { key: "goi_y", label: "Gợi ý" },
  { key: "gap", label: "Gấp nhất" },
  { key: "xu", label: "Nhiều xu nhất" },
  { key: "nhanh", label: "Nhanh nhất" },
];

export type FilterState = { q: string; topic: TopicKey | null; chips: ChipKey[]; sort: SortKey };
export const DEFAULT_FILTER: FilterState = { q: "", topic: null, chips: [], sort: "goi_y" };

export function matchChip(it: FilterItem, chip: ChipKey, now: number): boolean {
  switch (chip) {
    case "gap":
      return urgencyOf(it, now).urgent;
    case "app":
      return it.fill_mode === "relay";
    case "ngan":
      return it.minutes <= 5;
    case "xu2":
      return it.xu >= 2;
    case "da_dien":
      return !!it.helpedMe;
  }
}

/** Lọc (mọi điều kiện cùng đúng) rồi sắp xếp. Sắp xếp ổn định: hòa thì giữ thứ tự "Gợi ý" của máy chủ. */
export function applyFilters<T extends FilterItem>(items: T[], f: FilterState, now: number): T[] {
  const q = normalize(f.q).trim();
  const rows = items
    .map((it, i) => ({ it, i }))
    .filter(({ it }) => {
      if (f.topic && topicOf(it) !== f.topic) return false;
      for (const c of f.chips) if (!matchChip(it, c, now)) return false;
      if (q && !normalize(`${it.title ?? ""} ${it.objective ?? ""}`).includes(q)) return false;
      return true;
    });
  const cmp: Record<SortKey, (a: { it: T; i: number }, b: { it: T; i: number }) => number> = {
    goi_y: () => 0,
    gap: (a, b) => {
      const ua = urgencyOf(a.it, now);
      const ub = urgencyOf(b.it, now);
      // Form còn thiếu lượt trước form đã đủ người; rồi hạn gần trước; rồi thiếu nhiều trước
      const fa = ua.missing === 0 ? 1 : 0;
      const fb = ub.missing === 0 ? 1 : 0;
      if (fa !== fb) return fa - fb;
      const ha = ua.hoursLeft ?? Number.POSITIVE_INFINITY;
      const hb = ub.hoursLeft ?? Number.POSITIVE_INFINITY;
      if (ha !== hb) return ha - hb;
      return (ub.missing ?? 0) - (ua.missing ?? 0);
    },
    xu: (a, b) => b.it.xu - a.it.xu || a.it.minutes - b.it.minutes,
    nhanh: (a, b) => a.it.minutes - b.it.minutes || b.it.xu - a.it.xu,
  };
  return rows.sort((a, b) => cmp[f.sort](a, b) || a.i - b.i).map((r) => r.it);
}

/** Số form theo từng chủ đề và từng chip, đếm trên TOÀN danh sách (không phụ thuộc lựa chọn đang bật). */
export function countAll(items: FilterItem[], now: number) {
  const topics = new Map<TopicKey, number>();
  const chips: Record<ChipKey, number> = { gap: 0, app: 0, ngan: 0, xu2: 0, da_dien: 0 };
  for (const it of items) {
    const t = topicOf(it);
    topics.set(t, (topics.get(t) ?? 0) + 1);
    for (const c of CHIPS) if (matchChip(it, c.key, now)) chips[c.key]++;
  }
  return { topics, chips };
}

// ---------------------------------------------------------------------------
// Lưu lựa chọn trên link: ?q=…&chu_de=mua_sam&loc=gap,app&sap_xep=gap
// ---------------------------------------------------------------------------
type ParamsLike = { get(name: string): string | null };

export function readFilter(sp: ParamsLike): FilterState {
  const topic = sp.get("chu_de");
  const sort = sp.get("sap_xep");
  const chips = (sp.get("loc") ?? "")
    .split(",")
    .map((s) => s.trim())
    .filter((s): s is ChipKey => CHIPS.some((c) => c.key === s));
  return {
    q: (sp.get("q") ?? "").slice(0, 80),
    topic: isTopicKey(topic) ? topic : null,
    chips: Array.from(new Set(chips)),
    sort: SORTS.some((s) => s.key === sort) ? (sort as SortKey) : "goi_y",
  };
}

/** Chuỗi query (không có "?"), bỏ các giá trị mặc định. Rỗng nghĩa là không lọc gì. */
export function writeFilter(f: FilterState): string {
  const p = new URLSearchParams();
  if (f.q.trim()) p.set("q", f.q.trim().slice(0, 80));
  if (f.topic) p.set("chu_de", f.topic);
  if (f.chips.length) p.set("loc", CHIPS.filter((c) => f.chips.includes(c.key)).map((c) => c.key).join(","));
  if (f.sort !== "goi_y") p.set("sap_xep", f.sort);
  return p.toString();
}

export function isDefaultFilter(f: FilterState): boolean {
  return !f.q.trim() && !f.topic && f.chips.length === 0 && f.sort === "goi_y";
}
