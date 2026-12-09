// Batch RL1: lấy link ảnh của các phần sau phần đầu (chỉ chạy trên server).
// Google chỉ vẽ HTML của phần đang mở và dữ liệu JSON không có link ảnh, nên muốn thấy ảnh phần 2, 3… phải đi qua
// từng phần giống nút "Tiếp" của trình duyệt: POST /formResponse kèm continue=1. Với continue=1 Google chỉ trả
// trang phần kế, KHÔNG ghi nhận câu trả lời (câu trả lời chỉ được ghi khi gửi ở phần cuối, không có continue).
//
// Luật an toàn (bắt buộc, xem superprompt Batch RL1):
// 1. Chỉ chạy khi biến môi trường server RELAY_IMAGE_WALK=1. Mặc định TẮT.
// 2. Ngay trước mỗi lần POST kiểm tra body có continue=1, không thì throw. Không bao giờ POST từ phần cuối cùng.
//    Không dùng chung đường với submitToGoogle (file này không gọi và không bị submitToGoogle gọi;
//    route POST /api/form/relay không gọi file này).
// 3. Google trả lại đúng trang cũ (đáp án giả không qua xác thực) thì dừng; mục còn lại giữ "" (thẻ "Mở form gốc").
// 4. Tối đa 12 lần POST, mỗi request 5 giây, tổng 12 giây. Chỉ đi khi còn mục chờ ảnh ở phần sau.
//    Lưu link ảnh theo formId trong bộ nhớ 30 phút.
// 5. Đáp án giả do server tự sinh, không dính tới lượt nào, không lưu ở đâu. Mỗi lần đi tải trang viewform mới
//    (fbzx riêng), không dùng lại trang của người điền.
import type { FormItem, FormSchema } from "@/lib/form-schema";
import { UA, fillItemImages, imageUrlsByItem, missingImage } from "@/lib/gform-public";

const MAX_POSTS = 12;
const REQUEST_MS = 5_000;
const TOTAL_MS = 12_000;
const CACHE_MS = 30 * 60_000;

/** Link ảnh đã lấy được theo từng mục (cùng thứ tự như imageUrlsByItem), lưu theo formId. */
const imageCache = new Map<string, { at: number; urls: Map<string, string[]> }>();
const inflight = new Map<string, Promise<Map<string, string[]>>>();

export function imageWalkEnabled(): boolean {
  return process.env.RELAY_IMAGE_WALK === "1";
}

/**
 * Điền link ảnh cho mục ở phần 2 trở đi (đang là ""). Sửa thẳng vào schema. Không làm gì nếu biến môi trường
 * RELAY_IMAGE_WALK chưa bật hoặc không còn mục chờ ảnh. Lỗi mạng hay Google đổi giao diện: bỏ qua, không throw.
 */
export async function fillSectionImages(schema: FormSchema): Promise<void> {
  if (!imageWalkEnabled()) return;
  if (!schema.items.some((it) => it.section > 0 && missingImage(it))) return;
  let urls: Map<string, string[]>;
  const hit = imageCache.get(schema.formId);
  if (hit && Date.now() - hit.at < CACHE_MS) {
    urls = hit.urls;
  } else {
    let p = inflight.get(schema.formId);
    if (!p) {
      p = walkSections(schema)
        .catch((e) => {
          console.warn("gform-sections: dừng đi qua phần", schema.formId, (e as Error).message);
          return new Map<string, string[]>();
        })
        .finally(() => inflight.delete(schema.formId));
      inflight.set(schema.formId, p);
    }
    urls = await p;
    imageCache.set(schema.formId, { at: Date.now(), urls });
  }
  for (const it of schema.items) {
    if (it.section > 0 && missingImage(it)) fillItemImages(it, urls.get(it.id) ?? []);
  }
}

// ---------------------------------------------------------------------------
// Đường đi giữa các phần: cùng luật với nextSection() của components/participant/relay-form.tsx
// ---------------------------------------------------------------------------

/** Phần kế mặc định sau phần s (cài đặt cuối phần, không thì phần kế). -1 = gửi form. */
function defaultNext(schema: FormSchema, s: number): number {
  const after = schema.sections[s + 1]?.goTo;
  if (after !== null && after !== undefined) return after;
  return s + 1 < schema.sections.length ? s + 1 : -1;
}

/** Câu chuyển phần theo câu trả lời trong phần s (chọn 1 hoặc danh sách có lựa chọn "chuyển tới phần …"). */
function branchItem(schema: FormSchema, s: number): FormItem | undefined {
  return schema.items.find(
    (it) =>
      it.section === s &&
      (it.kind === "radio" || it.kind === "dropdown") &&
      it.entry &&
      (it.options ?? []).some((o) => !o.other && o.goTo !== null && o.goTo !== undefined),
  );
}

type Edge = { to: number; choice: string | null };

function edges(schema: FormSchema, s: number): Edge[] {
  const b = branchItem(schema, s);
  if (!b) return [{ to: defaultNext(schema, s), choice: null }];
  return (b.options ?? [])
    .filter((o) => !o.other && o.label)
    .map((o) => ({ to: o.goTo !== null && o.goTo !== undefined ? o.goTo : defaultNext(schema, s), choice: o.label }));
}

/** Đường ngắn nhất từ phần from tới một phần trong targets (không đi qua -1). null nếu không tới được. */
function pathTo(schema: FormSchema, from: number, targets: Set<number>): { section: number; edge: Edge }[] | null {
  const prev = new Map<number, { section: number; edge: Edge }>();
  const seen = new Set([from]);
  const queue = [from];
  while (queue.length) {
    const s = queue.shift()!;
    if (s !== from && targets.has(s)) {
      const path: { section: number; edge: Edge }[] = [];
      for (let x = s; x !== from; ) {
        const p = prev.get(x)!;
        path.unshift(p);
        x = p.section;
      }
      return path;
    }
    // Không đi tiếp từ phần cuối cùng (luật 2)
    if (s === schema.sections.length - 1) continue;
    for (const e of edges(schema, s)) {
      if (e.to < 0 || e.to >= schema.sections.length || seen.has(e.to)) continue;
      seen.add(e.to);
      prev.set(e.to, { section: s, edge: e });
      queue.push(e.to);
    }
  }
  return null;
}

// ---------------------------------------------------------------------------
// Đáp án giả cho câu bắt buộc của phần đang đứng (không gửi về Google như một câu trả lời: chỉ để qua phần)
// ---------------------------------------------------------------------------
function fakeAnswers(schema: FormSchema, s: number, choice: string | null, body: URLSearchParams) {
  const b = choice ? branchItem(schema, s) : undefined;
  for (const it of schema.items.filter((x) => x.section === s)) {
    if (b && it.id === b.id && it.entry) {
      body.append(`entry.${it.entry}`, choice!);
      continue;
    }
    if (!it.required) continue;
    const plain = (it.options ?? []).filter((o) => !o.other && o.label);
    // Lựa chọn không chuyển phần, để đi đúng đường đã tính
    const stay = plain.find((o) => o.goTo === null || o.goTo === undefined) ?? plain[0];
    if ((it.kind === "short" || it.kind === "paragraph") && it.entry) body.append(`entry.${it.entry}`, "1");
    else if (["radio", "dropdown", "checkbox", "scale", "rating"].includes(it.kind) && it.entry && stay)
      body.append(`entry.${it.entry}`, stay.label);
    else if (it.rows && it.columns?.length) for (const r of it.rows) body.append(`entry.${r.entry}`, it.columns[0]);
    else if (it.kind === "date" && it.entry) {
      if (it.date?.year !== false) body.append(`entry.${it.entry}_year`, "2026");
      body.append(`entry.${it.entry}_month`, "1");
      body.append(`entry.${it.entry}_day`, "1");
      if (it.date?.time) {
        body.append(`entry.${it.entry}_hour`, "10");
        body.append(`entry.${it.entry}_minute`, "00");
      }
    } else if (it.kind === "time" && it.entry) {
      body.append(`entry.${it.entry}_hour`, "10");
      body.append(`entry.${it.entry}_minute`, "00");
    }
  }
  if (s === 0 && schema.askEmail) body.append("emailAddress", "fillback.preview@example.com");
}

function hidden(html: string, name: string): string | null {
  const m = html.match(new RegExp(`name="${name}"\\s+value="([^"]*)"`));
  return m ? m[1].replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&amp;/g, "&") : null;
}

/** Mã các mục có khối HTML trong trang (theo thứ tự). */
function itemIdsIn(html: string): string[] {
  return [...imageUrlsByItem(html).keys()];
}

async function timed(url: string, init: RequestInit, deadline: number): Promise<Response> {
  const left = deadline - Date.now();
  if (left <= 0) throw new Error("hết 12 giây");
  return fetch(url, { ...init, cache: "no-store", signal: AbortSignal.timeout(Math.min(REQUEST_MS, left)) });
}

/** POST sang phần kế. Luật 2: body phải có continue=1, không thì throw trước khi gửi. */
async function postContinue(formId: string, body: URLSearchParams, deadline: number): Promise<string> {
  if (body.get("continue") !== "1") throw new Error("gform-sections: thiếu continue=1, không gửi");
  const res = await timed(
    `https://docs.google.com/forms/d/e/${formId}/formResponse`,
    { method: "POST", headers: { "content-type": "application/x-www-form-urlencoded", "user-agent": UA }, body: body.toString() },
    deadline,
  );
  return res.text();
}

/** Đi qua các phần có mục chờ ảnh, trả link ảnh theo mục. */
async function walkSections(schema: FormSchema): Promise<Map<string, string[]>> {
  const deadline = Date.now() + TOTAL_MS;
  const found = new Map<string, string[]>();
  const sectionItems = (s: number) => schema.items.filter((it) => it.section === s);
  const targets = new Set(
    schema.items.filter((it) => it.section > 0 && missingImage(it)).map((it) => it.section),
  );
  let posts = 0;
  let restarts = 0;

  while (targets.size && posts < MAX_POSTS && restarts < 3) {
    restarts++;
    // Trang viewform mới cho mỗi lần đi (fbzx riêng, không dùng chung với người điền)
    const first = await timed(
      `https://docs.google.com/forms/d/e/${schema.formId}/viewform`,
      { headers: { "user-agent": UA, "accept-language": "vi,en;q=0.8" } },
      deadline,
    );
    let html = await first.text();
    if (!/FB_PUBLIC_LOAD_DATA_/.test(html)) break;
    let cur = 0;
    const history = [0];
    let progressed = false;

    for (let path = pathTo(schema, cur, targets); path && path.length; path = pathTo(schema, cur, targets)) {
      for (const step of path) {
        if (posts >= MAX_POSTS) return found;
        if (step.section !== cur) return found; // không khớp đường đi: dừng cho an toàn
        if (cur === schema.sections.length - 1) return found; // luật 2: không POST từ phần cuối
        const fbzx = hidden(html, "fbzx");
        const body = new URLSearchParams();
        fakeAnswers(schema, cur, step.edge.choice, body);
        body.append("fvv", "1");
        body.append("partialResponse", hidden(html, "partialResponse") ?? JSON.stringify([null, null, fbzx]));
        body.append("pageHistory", hidden(html, "pageHistory") ?? history.join(","));
        if (fbzx) body.append("fbzx", fbzx);
        body.append("continue", "1");
        posts++;
        const next = await postContinue(schema.formId, body, deadline);

        // Phải là trang của phần kế: có dữ liệu form và có mục của phần step.edge.to.
        // Không phải (trang cũ do đáp án giả không qua xác thực, hay trang xác nhận): dừng.
        const want = new Set(sectionItems(step.edge.to).map((it) => it.id));
        const ids = itemIdsIn(next);
        if (!/FB_PUBLIC_LOAD_DATA_/.test(next) || !ids.some((id) => want.has(id))) {
          if (/usp=form_confirm|vHW8K/.test(next)) console.warn("gform-sections: Google trả trang xác nhận", schema.formId);
          return found;
        }
        html = next;
        cur = step.edge.to;
        history.push(cur);
        const urls = imageUrlsByItem(html);
        for (const it of sectionItems(cur)) if (urls.has(it.id)) found.set(it.id, urls.get(it.id)!);
        targets.delete(cur);
        progressed = true;
      }
    }
    // Còn phần chờ ảnh nhưng không tới được từ chỗ đang đứng: đi lại từ đầu nếu lần này có tiến triển
    if (!progressed) break;
    if (![...targets].some((t) => pathTo(schema, 0, new Set([t])))) break;
  }
  return found;
}
