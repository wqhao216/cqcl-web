// Đọc Google Form công khai và gửi hộ câu trả lời (chỉ chạy trên server).
// Google không công bố hai cơ chế này: Fillback đọc dữ liệu form nhúng trong trang viewform
// (FB_PUBLIC_LOAD_DATA_) và gửi câu trả lời tới /formResponse giống trình duyệt.
// Form bắt đăng nhập, có câu tải tệp, hoặc đã đóng → không gửi hộ được, chuyển sang robot.
// Batch SG1: form mở được không cần đăng nhập nhưng Google bắt đăng nhập lúc bấm Gửi (Giới hạn ở 1 câu trả lời,
// thu email đã xác minh…) → blocker "signin": không điền trên Fillback được, chỉ điền trên form gốc.
import { estimateItems, fillItemImages, type Answers, type CodeQuestion, type FormItem, type FormSchema, type FormSection, type QKind } from "@/lib/form-schema";
import { READ_REASON, isLooseCodeTitle } from "@/lib/fill-mode";

export { READ_REASON };

export const UA =
  "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36";

const KIND: Record<number, QKind> = {
  0: "short", 1: "paragraph", 2: "radio", 3: "dropdown", 4: "checkbox", 5: "scale", 6: "text",
  7: "grid_radio", 9: "date", 10: "time", 11: "image", 12: "video", 13: "upload", 18: "rating",
};

export type ReadResult =
  | { ok: true; schema: FormSchema; fbzx: string | null; viewUrl: string }
  | { ok: false; reason: ReadFail; viewUrl?: string };

export type ReadFail = "login" | "closed" | "unreadable" | "not_found" | "network" | "shortlink";

/** Chuẩn hóa link: forms.gle, /d/e/<id>/viewform, /d/<id>/edit → link viewform để đọc. */
export function toViewUrl(input: string): string | null {
  const url = input.trim();
  if (/^https:\/\/forms\.gle\/[A-Za-z0-9_-]+/i.test(url)) return url.split("?")[0];
  const pub = url.match(/docs\.google\.com\/forms\/(?:u\/\d+\/)?d\/e\/([A-Za-z0-9_-]{20,})/);
  if (pub) return `https://docs.google.com/forms/d/e/${pub[1]}/viewform`;
  const edit = url.match(/docs\.google\.com\/forms\/(?:u\/\d+\/)?d\/([A-Za-z0-9_-]{20,})/);
  if (edit) return `https://docs.google.com/forms/d/${edit[1]}/viewform`;
  return null;
}

export function publicIdFromUrl(url: string): string | null {
  return url.match(/\/forms\/(?:u\/\d+\/)?d\/e\/([A-Za-z0-9_-]{20,})/)?.[1] ?? null;
}

/** Trang trung gian của link rút gọn (forms.gle → proxy.link.app): không có dữ liệu form, chuyển tiếp bằng JavaScript. */
export function shortlinkNext(html: string): string | null {
  if (/FB_PUBLIC_LOAD_DATA_/.test(html)) return null;
  const desk = html.match(/data-desktop-link="([^"]+)"/)?.[1];
  if (desk) return desk.replace(/&amp;/g, "&");
  const direct = html.match(/https:\/\/docs\.google\.com\/forms\/(?:u\/\d+\/)?d\/(?:e\/)?[A-Za-z0-9_-]{20,}\/viewform[^"'\s<\\]*/)?.[0];
  return direct ? direct.replace(/&amp;/g, "&") : null;
}

export type FormPage =
  | { ok: true; html: string; finalUrl: string; status: number }
  | { ok: false; reason: ReadFail; finalUrl?: string; html?: string };

/** Tải trang form. Đi theo tối đa 3 lần chuyển tiếp của trang trung gian forms.gle. */
export async function fetchFormPage(viewUrl: string): Promise<FormPage> {
  let url = viewUrl;
  for (let hop = 0; hop < 4; hop++) {
    let res: Response;
    try {
      res = await fetch(url, {
        redirect: "follow",
        cache: "no-store",
        headers: { "user-agent": UA, "accept-language": "vi,en;q=0.8" },
      });
    } catch {
      return { ok: false, reason: "network" };
    }
    const finalUrl = res.url || url;
    if (/accounts\.google\.com|ServiceLogin/i.test(finalUrl)) return { ok: false, reason: "login", finalUrl };
    if (/closedform/i.test(finalUrl)) return { ok: false, reason: "closed", finalUrl };
    if (res.status === 404) return { ok: false, reason: "not_found", finalUrl };
    const html = await res.text();
    const onGoogleForms = /^https:\/\/docs\.google\.com\//.test(finalUrl);
    const next = onGoogleForms ? null : shortlinkNext(html);
    if (!next || next === url) {
      const stuck = !/FB_PUBLIC_LOAD_DATA_/.test(html) && /proxy\.link\.app|DurableDeepLink/.test(html);
      return stuck ? { ok: false, reason: "shortlink", finalUrl, html } : { ok: true, html, finalUrl, status: res.status };
    }
    url = next;
  }
  return { ok: false, reason: "shortlink" };
}

const cache = new Map<string, { at: number; value: ReadResult }>();

/** Đọc form. Lưu tạm 3 phút theo link để nhiều người mở cùng lúc không gọi Google liên tục. */
export async function readPublicForm(input: string, opts: { fresh?: boolean } = {}): Promise<ReadResult> {
  const viewUrl = toViewUrl(input);
  if (!viewUrl) return { ok: false, reason: "not_found" };
  const hit = cache.get(viewUrl);
  if (!opts.fresh && hit && Date.now() - hit.at < 180_000) return hit.value;

  const page = await fetchFormPage(viewUrl);
  let value: ReadResult;
  if (page.ok === true) value = parseHtml(page.html, page.finalUrl);
  else value = { ok: false, reason: (page as Extract<FormPage, { ok: false }>).reason, viewUrl: page.finalUrl };
  cache.set(viewUrl, { at: Date.now(), value });
  return value;
}

type Raw = unknown[];
const arr = (x: unknown): Raw => (Array.isArray(x) ? x : []);
const str = (x: unknown): string => (typeof x === "string" ? x : "");

// Batch RL1: link ảnh trong trang form. Google hiện trả ảnh ở docs.google.com/forms-images-rt/…, form cũ dùng
// lh*.googleusercontent.com. Dữ liệu JSON (FB_PUBLIC_LOAD_DATA_) chỉ có mã blob, không có link, nên phải đọc từ HTML.
const IMAGE_URL = /https:\/\/(?:docs\.google\.com\/forms-images-rt\/|lh\d+(?:-[a-z]+)?\.googleusercontent\.com\/)[^"'\s\\)<>]+/g;
// Mở đầu khối HTML của một mục: mục hình ảnh, video, đoạn chữ dùng data-item-id; câu hỏi dùng data-params="%.@.[<id>,…
const ITEM_START = /data-item-id="(\d+)"|data-params="%\.@\.\[(\d+),/g;

/**
 * Link ảnh của từng mục trong một trang form, theo đúng thứ tự xuất hiện trong khối HTML của mục:
 * ảnh câu hỏi (nếu có) trước, rồi ảnh của từng lựa chọn. Google chỉ vẽ HTML của phần đang mở,
 * nên trang viewform chỉ có ảnh của phần đầu; ảnh phần sau lấy qua lib/gform-sections.ts (Batch RL2).
 */
export function imageUrlsByItem(html: string): Map<string, string[]> {
  const starts = [...html.matchAll(ITEM_START)].map((m) => ({ id: m[1] ?? m[2], at: m.index ?? 0 }));
  const map = new Map<string, string[]>();
  for (let i = 0; i < starts.length; i++) {
    const { id, at } = starts[i];
    if (map.has(id)) continue;
    const block = html.slice(at, i + 1 < starts.length ? starts[i + 1].at : html.length);
    const urls = [...block.matchAll(IMAGE_URL)].map((m) => m[0].replace(/&amp;/g, "&"));
    map.set(id, [...new Set(urls)]);
  }
  return map;
}

const hasImageBlob = (x: unknown): boolean => arr(x).some((v) => typeof v === "string" && v.includes("IMAGE"));

const LOGIN_WALL = /accounts\.google\.com(?:\/|&#47;)ServiceLogin|class="sign-in-button|class="document-root loading"/;

/**
 * Batch SG1: trang form có cờ Google bắt đăng nhập lúc bấm Gửi. Hai cờ nằm trong HTML trang viewform:
 *   data-sign-in-to-continue="true"            → cần đăng nhập mới gửi được (gặp khi bật "Giới hạn ở 1 câu trả lời")
 *   data-email-from-recipient-required="true"  → "Thu thập địa chỉ email: Đã xác minh"
 * Form bình thường không có hai thuộc tính này. Fillback gửi hộ không đăng nhập nên Google từ chối câu trả lời.
 */
export function requiresSignIn(html: string): boolean {
  return /data-sign-in-to-continue="true"|data-email-from-recipient-required="true"/.test(html);
}

export function parseHtml(html: string, finalUrl: string): ReadResult {
  const m = html.match(/FB_PUBLIC_LOAD_DATA_\s*=\s*([\s\S]*?);\s*<\/script>/);
  if (!m) {
    if (/closedform|không còn chấp nhận|no longer accepting/i.test(html)) return { ok: false, reason: "closed" };
    // Trang "Đăng nhập vào Tài khoản Google" hiện ngay trên link viewform (form giới hạn trong tổ chức, ví dụ chỉ UEH)
    if (LOGIN_WALL.test(html)) return { ok: false, reason: "login" };
    return { ok: false, reason: "unreadable" };
  }
  let data: Raw;
  try {
    data = JSON.parse(m[1]);
  } catch {
    return { ok: false, reason: "unreadable" };
  }
  const formId = publicIdFromUrl(finalUrl) ?? str(arr(data)[14]);
  if (!formId) return { ok: false, reason: "unreadable" };
  const fbzx = html.match(/name="fbzx"\s+value="([^"]+)"/)?.[1] ?? null;
  // Form bắt người trả lời tự nhập email: trang mới của Google không còn name="emailAddress" trong HTML (ô email chỉ có
  // type="email"), nên đọc thêm cài đặt thu email trong dữ liệu form (data[1][10][6] === 3). Thiếu ô này thì Google từ
  // chối câu trả lời ở bước gửi.
  const askEmail = /name="emailAddress"/.test(html) || arr(arr(arr(data)[1])[10])[6] === 3;
  const images = imageUrlsByItem(html);

  const body = arr(data[1]);
  const rawItems = arr(body[1]);
  // Mã mục của các phần (section) để dịch "chuyển tới phần …"
  const sectionIds = rawItems.filter((it) => arr(it)[3] === 8).map((it) => String(arr(it)[0]));
  const goToIndex = (v: unknown): number | null => {
    if (typeof v !== "number") return null;
    if (v === -3) return -1; // gửi form
    if (v === -2) return null; // phần tiếp theo
    const i = sectionIds.indexOf(String(v));
    return i >= 0 ? i + 1 : null;
  };

  const sections: FormSection[] = [{ id: null, title: "", description: null, goTo: null }];
  const items: FormItem[] = [];
  const blockers = new Set<string>();
  // Batch SG1: vẫn đọc hết cấu trúc form (để dùng cho form gốc: câu Mã Fillback, số câu, thời lượng), chỉ chặn gửi hộ
  if (requiresSignIn(html)) blockers.add("signin");
  // Batch FM1: câu Mã Fillback (ưu tiên câu đúng tên; câu gần giống chỉ ghi khi chưa thấy câu đúng tên)
  let codeQuestion: CodeQuestion | null = null;

  for (const raw of rawItems) {
    const it = arr(raw);
    const id = String(it[0] ?? "");
    const title = str(it[1]);
    const description = str(it[2]) || null;
    const type = typeof it[3] === "number" ? (it[3] as number) : -1;
    const entries = arr(it[4]);

    if (type === 8) {
      sections.push({ id, title, description, goTo: goToIndex(it[5]) });
      continue;
    }
    const section = sections.length - 1;
    // Câu "Mã Fillback": không hiện khi điền trên Fillback (server tự gửi mã lượt vào câu này, Batch FM1).
    // Ghi lại trước khi bỏ qua để biết form gốc đã có câu mã chưa, đúng dạng chưa.
    if (/^(mã fillback|mã cqcl)$/i.test(title.trim())) {
      if (!codeQuestion?.exactName) codeQuestion = codeQuestionOf(entries, type, section, true);
      continue;
    }
    if (!codeQuestion && type !== 6 && type !== 11 && type !== 12 && isLooseCodeTitle(title)) {
      codeQuestion = codeQuestionOf(entries, type, section, false);
    }
    let kind: QKind = KIND[type] ?? "unknown";
    const e0 = arr(entries[0]);
    const base: FormItem = {
      id, entry: e0[0] != null ? String(e0[0]) : null, kind, title, description,
      required: entries.some((e) => arr(e)[2] === 1), section, image: null,
    };
    // Mục có ảnh: mục Hình ảnh (it[6] có mã blob IMAGE) hoặc câu hỏi có ảnh (it[9]). Đánh dấu "" (chờ ảnh),
    // link lấy từ HTML ở cuối vòng lặp; phần sau không có trong trang đầu thì còn "" (Batch RL1).
    if (type === 11 || arr(it[9]).length || hasImageBlob(it[6])) base.image = "";
    // Mục video YouTube: it[6] = [null, 1, [rộng, cao], "<mã video>"]
    if (type === 12) {
      const yt = str(arr(it[6])[3]);
      if (/^[A-Za-z0-9_-]{6,20}$/.test(yt)) base.video = yt;
    }

    if (kind === "upload") blockers.add("upload");
    if (kind === "radio" || kind === "dropdown" || kind === "checkbox" || kind === "scale" || kind === "rating") {
      base.options = arr(e0[1]).map((o) => {
        const op = arr(o);
        const other = op[4] === 1;
        // Lựa chọn có ảnh: op[5] = ["s-blob-v1-IMAGE-…", …] (Batch RL1)
        const opt: { label: string; other: boolean; goTo: number | null; image?: string } = {
          label: other ? "Mục khác" : str(op[0]), other, goTo: goToIndex(op[2]),
        };
        if (!other && hasImageBlob(op[5])) opt.image = "";
        return opt;
      }).filter((o) => o.other || o.label !== "");
      if (kind === "scale") {
        const labels = arr(e0[3]);
        base.scale = { minLabel: str(labels[0]) || null, maxLabel: str(labels[1]) || null };
      }
    }
    if (kind === "grid_radio") {
      const isCheckbox = arr(e0[11])[0] === 1;
      kind = isCheckbox ? "grid_checkbox" : "grid_radio";
      base.kind = kind;
      base.entry = null;
      base.columns = arr(e0[1]).map((o) => str(arr(o)[0])).filter(Boolean);
      base.rows = entries.map((e) => ({ entry: String(arr(e)[0]), label: str(arr(arr(e)[3])[0]) }));
    }
    if (kind === "date") {
      const flags = arr(e0[7]);
      base.date = { time: flags[0] === 1, year: flags[1] !== 0 };
    }
    if (kind === "unknown") blockers.add(`type_${type}`);
    fillItemImages(base, images.get(id) ?? []);
    items.push(base);
  }

  const { questionCount, estimatedMinutes } = estimateItems(items);
  return {
    ok: true,
    fbzx,
    viewUrl: finalUrl,
    schema: {
      formId,
      title: str(body[8]) || str(data[3]) || "Google Form",
      description: str(body[0]),
      askEmail,
      sections,
      items,
      blockers: [...blockers],
      questionCount,
      estimatedMinutes,
      codeQuestion,
    },
  };
}

/** Batch FM1: thông tin câu Mã Fillback từ dữ liệu thô của mục. */
function codeQuestionOf(entries: Raw, type: number, section: number, exactName: boolean): CodeQuestion {
  const e0 = arr(entries[0]);
  return {
    entry: e0[0] != null ? String(e0[0]) : null,
    kind: KIND[type] ?? "unknown",
    required: entries.some((e) => arr(e)[2] === 1),
    section,
    exactName,
  };
}

/**
 * Batch FM1: thêm mã lượt vào câu "Mã Fillback" khi điền trên Fillback. Câu này bị bỏ khỏi items nên người điền
 * không thấy; nếu là câu bắt buộc mà không gửi kèm, Google có thể từ chối câu trả lời. Chỉ áp dụng câu đúng tên
 * (exactName) có entry. Trả bản sao, không sửa answers gốc. Gọi SAU cleanRelayInput (client không tự gửi được câu này).
 */
export function withCodeAnswer(schema: FormSchema, answers: Answers, code: string): Answers {
  const q = schema.codeQuestion;
  if (!q?.exactName || !q.entry || !code) return answers;
  return { ...answers, [q.entry]: [code] };
}

/** Lỗi câu bắt buộc trong các phần đã đi qua (Google cũng kiểm tra lại). */
export function missingRequired(schema: FormSchema, answers: Answers, pages: number[]): string[] {
  const seen = new Set(pages);
  const out: string[] = [];
  for (const it of schema.items) {
    if (!it.required || !seen.has(it.section)) continue;
    if (it.rows) {
      if (it.rows.some((r) => !(answers[r.entry]?.length))) out.push(it.title);
    } else if (it.entry && !(answers[it.entry] ?? []).some((v) => v.trim() !== "")) {
      out.push(it.title);
    }
  }
  if (schema.askEmail && !(answers.emailAddress?.[0] ?? "").includes("@")) out.push("Email");
  return out;
}

/**
 * Thêm câu trả lời vào body gửi Google, đúng cách trình duyệt gửi (ngày tách năm/tháng/ngày, giờ tách giờ/phút,
 * "Mục khác" kèm other_option_response). Dùng chung cho submitToGoogle và lib/gform-sections.ts (Batch RL2).
 * Không ghi log, không lưu.
 */
export function appendAnswers(body: URLSearchParams, schema: FormSchema, answers: Answers, other: Record<string, string>): void {
  const kinds = new Map(schema.items.flatMap((it) => (it.entry ? [[it.entry, it] as const] : [])));
  for (const [entry, values] of Object.entries(answers)) {
    if (entry === "emailAddress") {
      if (values[0]) body.append("emailAddress", values[0]);
      continue;
    }
    if (!/^\d+$/.test(entry)) continue;
    const it = kinds.get(entry);
    if (it?.kind === "date") {
      const m = (values[0] ?? "").match(/^(\d{4})-(\d{2})-(\d{2})(?:T(\d{2}):(\d{2}))?/);
      if (m) {
        if (it.date?.year !== false) body.append(`entry.${entry}_year`, m[1]);
        body.append(`entry.${entry}_month`, String(Number(m[2])));
        body.append(`entry.${entry}_day`, String(Number(m[3])));
        if (m[4]) {
          body.append(`entry.${entry}_hour`, m[4]);
          body.append(`entry.${entry}_minute`, m[5]);
        }
      }
      continue;
    }
    if (it?.kind === "time") {
      const m = (values[0] ?? "").match(/^(\d{2}):(\d{2})/);
      if (m) {
        body.append(`entry.${entry}_hour`, m[1]);
        body.append(`entry.${entry}_minute`, m[2]);
      }
      continue;
    }
    for (const v of values) {
      if (v === "") continue;
      body.append(`entry.${entry}`, v);
      if (v === "__other_option__") body.append(`entry.${entry}.other_option_response`, other[entry] ?? "");
    }
  }
}

/**
 * Gửi hộ câu trả lời về Google Form. ok = true khi Google nhận.
 * Batch SG1: Google từ chối thì `signin` cho biết có phải vì Google bắt đăng nhập lúc gửi không
 * (bị chuyển sang trang đăng nhập, hoặc trang Google trả lại có cờ đăng nhập).
 */
export async function submitToGoogle(
  schema: FormSchema,
  answers: Answers,
  other: Record<string, string>,
  pages: number[],
  fbzx: string | null,
): Promise<{ ok: boolean; status: number; signin?: boolean }> {
  const body = new URLSearchParams();
  appendAnswers(body, schema, answers, other);
  body.append("fvv", "1");
  body.append("pageHistory", (pages.length ? pages : [0]).join(","));
  if (fbzx) {
    body.append("fbzx", fbzx);
    body.append("partialResponse", JSON.stringify([null, null, fbzx]));
  }
  const res = await fetch(`https://docs.google.com/forms/d/e/${schema.formId}/formResponse`, {
    method: "POST",
    cache: "no-store",
    headers: { "content-type": "application/x-www-form-urlencoded", "user-agent": UA },
    body: body.toString(),
  });
  const text = await res.text();
  // Bị chuyển sang trang đăng nhập Google: trang đó không có FB_PUBLIC_LOAD_DATA_ nên looksAccepted sẽ tưởng là đã nhận.
  // Phải coi là CHƯA nhận, không thì lượt bị ghi đã gửi trong khi Google không có câu trả lời.
  const toLogin = /accounts\.google\.com|ServiceLogin/i.test(res.url || "");
  const ok = !toLogin && res.status === 200 && looksAccepted(text);
  if (ok) return { ok, status: res.status };
  return { ok, status: res.status, signin: toLogin || requiresSignIn(text) };
}

/** Trang Google trả về sau khi gửi: trang xác nhận có link "Gửi câu trả lời khác" (usp=form_confirm).
 *  Câu trả lời không hợp lệ thì Google trả lại chính form để sửa (có FB_PUBLIC_LOAD_DATA_, không có trang xác nhận). */
export function looksAccepted(html: string): boolean {
  if (/usp=form_confirm|freebirdFormviewerViewResponseConfirmationMessage|vHW8K/.test(html)) return true;
  return !/FB_PUBLIC_LOAD_DATA_/.test(html);
}

