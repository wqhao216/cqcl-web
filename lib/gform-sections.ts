// Batch RL2: lấy link ảnh của một phần sau phần đầu, đúng lúc người điền bấm "Tiếp" (chỉ chạy trên server).
// Google chỉ vẽ HTML của phần đang mở và dữ liệu JSON không có link ảnh. Muốn thấy ảnh phần 2, 3… phải đi qua từng
// phần giống trình duyệt: POST /formResponse kèm continue=1 và câu trả lời THẬT của người điền cho phần đó.
// Với continue=1 Google chỉ trả trang phần kế, KHÔNG ghi nhận câu trả lời (chỉ ghi khi gửi ở phần cuối, không có continue).
//
// Luật an toàn (bắt buộc, xem superprompt Batch RL2):
// 1. Công tắc duy nhất: biến môi trường server RELAY_IMAGE_WALK=1 (imageWalkEnabled). Mặc định TẮT.
// 2. Ngay trước mỗi lần POST, assertContinueBody kiểm tra body có continue=1, không thì throw (không gửi).
//    Không bao giờ POST từ phần cuối cùng của form (schema.sections.length - 1). Không bao giờ gửi body thiếu continue.
//    File này không gọi submitToGoogle và submitToGoogle không gọi file này; chỉ dùng chung appendAnswers để dựng câu trả lời.
// 3. Mỗi lần gọi tối đa 8 lần POST, mỗi request 5 giây, tổng 10 giây. Mỗi lần gọi tải trang viewform mới (fbzx riêng).
// 4. Sau mỗi POST phải thấy trang của phần kế (có FB_PUBLIC_LOAD_DATA_ và có mục của phần kế). Không thấy (Google
//    trả lại trang cũ vì câu trả lời chưa hợp lệ, hay trang xác nhận) thì dừng, trả { ok: false, reason }.
// 5. Không ghi log, không lưu câu trả lời ở đâu: câu trả lời chỉ nằm trong body gửi tới Google rồi bỏ.
// 6. Chỉ lưu kết quả THÀNH CÔNG và ĐỦ ảnh, theo (formId, phần), 10 phút. Không bao giờ lưu lỗi hay kết quả rỗng/thiếu.
import { missingImage, type Answers, type FormSchema } from "@/lib/form-schema";
import { UA, appendAnswers, imageUrlsByItem } from "@/lib/gform-public";

const MAX_POSTS = 8;
const REQUEST_MS = 5_000;
const TOTAL_MS = 10_000;
const CACHE_MS = 10 * 60_000;
const CACHE_MAX = 500;

export function imageWalkEnabled(): boolean {
  return process.env.RELAY_IMAGE_WALK === "1";
}

export type SectionImages =
  | { ok: true; images: Record<string, string[]>; posts: number; cached: boolean }
  | { ok: false; reason: SectionImagesFail; posts: number };

/** off: công tắc tắt · bad_pages: đường đi không hợp lệ · not_form: không đọc được trang form ·
 *  rejected: Google không chuyển sang phần kế (câu trả lời chưa hợp lệ) · timeout · network */
export type SectionImagesFail = "off" | "bad_pages" | "not_form" | "rejected" | "timeout" | "network";

/** Link ảnh theo mục của từng (formId, phần) đã lấy đủ. Chỉ kết quả thành công và đủ ảnh mới vào đây. */
const imageCache = new Map<string, { at: number; images: Record<string, string[]> }>();

/** Luật 2: body gửi Google từ file này phải có continue=1. Gọi ngay trước mỗi POST. */
export function assertContinueBody(body: URLSearchParams): void {
  if (body.get("continue") !== "1") throw new Error("gform-sections: thiếu continue=1, không gửi");
}

/**
 * Link ảnh của phần pages[pages.length - 1] (phần đích). pages là đường người điền đã đi, bắt đầu từ phần 0.
 * Đi bằng câu trả lời thật của người điền cho từng phần trước phần đích (đã lọc ở route).
 * deadlineMs: thời gian tối đa cho cả lần gọi (mili giây, không quá 10 000).
 */
export async function fetchSectionImages(
  schema: FormSchema,
  answers: Answers,
  other: Record<string, string>,
  pages: number[],
  deadlineMs: number = TOTAL_MS,
): Promise<SectionImages> {
  if (!imageWalkEnabled()) return { ok: false, reason: "off", posts: 0 };
  const last = schema.sections.length - 1;
  const target = pages[pages.length - 1];
  // Đường đi hợp lệ: từ phần 0, không lặp phần, tối đa 8 bước, và không bước nào đi TỪ phần cuối (luật 2)
  if (
    pages.length < 2 ||
    pages.length - 1 > MAX_POSTS ||
    pages[0] !== 0 ||
    new Set(pages).size !== pages.length ||
    pages.some((p) => !Number.isInteger(p) || p < 0 || p > last) ||
    pages.slice(0, -1).includes(last)
  ) {
    return { ok: false, reason: "bad_pages", posts: 0 };
  }

  const targetItems = schema.items.filter((it) => it.section === target);
  const key = `${schema.formId}:${target}`;
  const hit = imageCache.get(key);
  if (hit && Date.now() - hit.at < CACHE_MS) return { ok: true, images: hit.images, posts: 0, cached: true };

  const deadline = Date.now() + Math.min(deadlineMs, TOTAL_MS);
  let posts = 0;
  try {
    // Trang viewform mới cho mỗi lần gọi (fbzx riêng, không dùng chung với trang khác)
    const first = await timed(
      `https://docs.google.com/forms/d/e/${schema.formId}/viewform`,
      { headers: { "user-agent": UA, "accept-language": "vi,en;q=0.8" } },
      deadline,
    );
    let html = await first.text();
    if (!/FB_PUBLIC_LOAD_DATA_/.test(html)) return { ok: false, reason: "not_form", posts };

    for (let i = 0; i < pages.length - 1; i++) {
      const from = pages[i];
      const to = pages[i + 1];
      if (from === last) throw new Error("gform-sections: không POST từ phần cuối"); // luật 2 (đã chặn ở trên)
      if (posts >= MAX_POSTS) return { ok: false, reason: "bad_pages", posts };

      const h = hiddenFields(html);
      const body = new URLSearchParams();
      appendAnswers(body, schema, answersOfSection(schema, answers, from), other);
      body.append("fvv", "1");
      body.append("partialResponse", h.partialResponse ?? JSON.stringify([null, null, h.fbzx ?? null]));
      body.append("pageHistory", h.pageHistory ?? pages.slice(0, i + 1).join(","));
      if (h.fbzx) body.append("fbzx", h.fbzx);
      body.append("continue", "1");

      assertContinueBody(body);
      posts++;
      const res = await timed(
        `https://docs.google.com/forms/d/e/${schema.formId}/formResponse`,
        {
          method: "POST",
          headers: { "content-type": "application/x-www-form-urlencoded", "user-agent": UA },
          body: body.toString(),
        },
        deadline,
      );
      const next = await res.text();
      if (!isSectionPage(schema, next, to, pages.slice(0, i + 2))) return { ok: false, reason: "rejected", posts };
      html = next;
    }

    const urls = imageUrlsByItem(html);
    const images: Record<string, string[]> = {};
    let complete = true;
    for (const it of targetItems) {
      if (!missingImage(it)) continue;
      const got = urls.get(it.id) ?? [];
      if (got.length) images[it.id] = got;
      if (got.length < slotsOf(it)) complete = false;
    }
    // Luật 6: chỉ lưu khi có ảnh và đủ ảnh cho mọi chỗ chờ ảnh của phần đích
    if (complete && Object.keys(images).length) {
      if (imageCache.size >= CACHE_MAX) imageCache.delete(imageCache.keys().next().value!);
      imageCache.set(key, { at: Date.now(), images });
    }
    return { ok: true, images, posts, cached: false };
  } catch (e) {
    const name = (e as Error).name;
    if (name === "TimeoutError" || name === "AbortError" || (e as Error).message === "timeout") {
      return { ok: false, reason: "timeout", posts };
    }
    // Luật 2 chặn (throw trước khi gửi): không có gì được gửi đi, báo đường đi không hợp lệ
    if ((e as Error).message.startsWith("gform-sections:")) return { ok: false, reason: "bad_pages", posts };
    return { ok: false, reason: "network", posts };
  }
}

/** Câu trả lời thuộc các mục của phần s (cả hàng của câu lưới), thêm email ở phần đầu. */
function answersOfSection(schema: FormSchema, answers: Answers, s: number): Answers {
  const keep = new Set<string>(s === 0 ? ["emailAddress"] : []);
  for (const it of schema.items) {
    if (it.section !== s) continue;
    if (it.entry) keep.add(it.entry);
    for (const r of it.rows ?? []) keep.add(r.entry);
  }
  // Batch FM1: câu "Mã Fillback" không nằm trong items; route đã thêm mã (withCodeAnswer) thì gửi kèm ở đúng phần của nó
  const code = schema.codeQuestion;
  if (code?.exactName && code.entry && code.section === s) keep.add(code.entry);
  const out: Answers = {};
  for (const [k, v] of Object.entries(answers)) if (keep.has(k)) out[k] = v;
  return out;
}

/** Số chỗ chờ ảnh của một mục (ảnh câu hỏi + ảnh từng lựa chọn). */
function slotsOf(it: FormSchema["items"][number]): number {
  return (it.image === "" ? 1 : 0) + (it.options ?? []).filter((o) => o.image === "").length;
}

/** Trang Google trả về là trang của phần to: có dữ liệu form, không phải trang xác nhận, và có mục của phần to
 *  (phần không có mục nào thì dựa vào pageHistory). */
function isSectionPage(schema: FormSchema, html: string, to: number, history: number[]): boolean {
  if (!/FB_PUBLIC_LOAD_DATA_/.test(html)) return false;
  if (/usp=form_confirm|freebirdFormviewerViewResponseConfirmationMessage|vHW8K/.test(html)) return false;
  const want = schema.items.filter((it) => it.section === to).map((it) => it.id);
  if (want.length) {
    const ids = imageUrlsByItem(html);
    return want.some((id) => ids.has(id));
  }
  return hiddenFields(html).pageHistory === history.join(",");
}

/** Các ô ẩn của trang form (fbzx, partialResponse, pageHistory…), đọc được bất kể thứ tự thuộc tính. */
function hiddenFields(html: string): Record<string, string | undefined> {
  const out: Record<string, string | undefined> = {};
  for (const m of html.matchAll(/<input\b[^>]*\btype="hidden"[^>]*>/g)) {
    const name = m[0].match(/\bname="([^"]*)"/)?.[1];
    const value = m[0].match(/\bvalue="([^"]*)"/)?.[1];
    if (name && value !== undefined) {
      out[name] = value.replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&");
    }
  }
  return out;
}

async function timed(url: string, init: RequestInit, deadline: number): Promise<Response> {
  const left = deadline - Date.now();
  if (left <= 0) throw new Error("timeout");
  return fetch(url, { ...init, cache: "no-store", signal: AbortSignal.timeout(Math.min(REQUEST_MS, left)) });
}

// ---------------------------------------------------------------------------
// Giới hạn số lần gọi theo người dùng (trong bộ nhớ của từng máy chủ): 30 lần mỗi 10 phút
// ---------------------------------------------------------------------------
const RATE_LIMIT = 30;
const RATE_WINDOW_MS = 10 * 60_000;
const calls = new Map<string, number[]>();

/** true = còn được gọi (và tính 1 lần), false = quá giới hạn. */
export function takeImageCall(userId: string): boolean {
  const now = Date.now();
  const recent = (calls.get(userId) ?? []).filter((t) => now - t < RATE_WINDOW_MS);
  if (recent.length >= RATE_LIMIT) {
    calls.set(userId, recent);
    return false;
  }
  recent.push(now);
  calls.set(userId, recent);
  if (calls.size > 5_000) {
    for (const [k, v] of calls) if (!v.some((t) => now - t < RATE_WINDOW_MS)) calls.delete(k);
  }
  return true;
}

export const IMAGE_RATE_MESSAGE = "Bạn tải lại hình nhiều quá. Đợi vài phút rồi thử lại, trong lúc đó bạn vẫn trả lời bình thường.";
