// TỰ SINH từ lib/form-schema.ts + lib/gform-public.ts + lib/gform-sections.ts (đúng bộ đọc và gửi hộ của app). Đừng sửa tay.
// Dùng cho scripts/check-form.mjs, scripts/check-form-images.mjs chạy thử trên máy có mạng tới Google.
// Cấu trúc form dùng chung cho: điền trên Fillback, chọn câu bẫy, chấm câu bẫy (server và robot).
// Không chứa đáp án câu bẫy: đáp án chỉ nằm trong database và server.
/** Ứng viên làm câu bẫy: câu có đáp án cố định để máy chấm chính xác. */
export function trapCandidates(items) {
    const out = [];
    for (const it of items) {
        if (["radio", "dropdown", "scale", "rating"].includes(it.kind) && it.entry && it.options?.length) {
            out.push({ entry: it.entry, title: it.title, kind: "one", options: it.options.filter((o) => !o.other).map((o) => o.label) });
        }
        else if (it.kind === "checkbox" && it.entry && it.options?.length) {
            out.push({ entry: it.entry, title: it.title, kind: "many", options: it.options.filter((o) => !o.other).map((o) => o.label) });
        }
        else if ((it.kind === "grid_radio" || it.kind === "grid_checkbox") && it.rows?.length && it.columns?.length) {
            for (const r of it.rows) {
                out.push({ entry: r.entry, title: `${it.title} · ${r.label}`, kind: it.kind === "grid_radio" ? "one" : "many", options: it.columns });
            }
        }
    }
    return out;
}
const norm = (s) => s.trim().replace(/\s+/g, " ").toLowerCase();
/** Đếm số câu bẫy trả lời sai. Chọn 1: đúng nếu nằm trong đáp án. Chọn nhiều: phải đúng y hệt tập đáp án. */
export function countWrong(traps, answers) {
    let wrong = 0;
    for (const t of traps) {
        const got = (answers[t.entry] ?? []).map(norm).filter(Boolean);
        const want = t.answers.map(norm);
        if (t.kind === "one") {
            if (got.length !== 1 || !want.includes(got[0]))
                wrong++;
        }
        else {
            const a = new Set(got);
            const b = new Set(want);
            if (a.size !== b.size || [...a].some((x) => !b.has(x)))
                wrong++;
        }
    }
    return wrong;
}
// Ước tính thời lượng (giây): trắc nghiệm 10, thang đo 8, trả lời ngắn 20, đoạn văn 45, lưới mỗi hàng 8,
// đoạn chữ 5, cộng 30 giây mở đầu. Làm tròn lên, giới hạn 3–15 phút.
export function estimateItems(items) {
    let sec = 30;
    let n = 0;
    for (const it of items) {
        if (it.kind === "text" || it.kind === "image" || it.kind === "video") {
            sec += 5;
        }
        else if (it.kind === "grid_radio" || it.kind === "grid_checkbox") {
            const rows = it.rows?.length ?? 1;
            n += rows;
            sec += rows * 8;
        }
        else if (it.kind !== "unknown") {
            n += 1;
            sec += it.kind === "paragraph" ? 45 : it.kind === "short" ? 20 : it.kind === "scale" || it.kind === "rating" ? 8 : 10;
        }
    }
    return { questionCount: n, estimatedMinutes: Math.min(15, Math.max(3, Math.ceil(sec / 60))) };
}
export function isGoogleFormUrl(url) {
    return /^https:\/\/(docs\.google\.com\/forms\/|forms\.gle\/)/i.test(url.trim());
}
// Đọc Google Form công khai và gửi hộ câu trả lời (chỉ chạy trên server).
// Google không công bố hai cơ chế này: Fillback đọc dữ liệu form nhúng trong trang viewform
// (FB_PUBLIC_LOAD_DATA_) và gửi câu trả lời tới /formResponse giống trình duyệt.
// Form bắt đăng nhập, có câu tải tệp, hoặc đã đóng → không gửi hộ được, chuyển sang robot.
export const UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36";
const KIND = {
    0: "short", 1: "paragraph", 2: "radio", 3: "dropdown", 4: "checkbox", 5: "scale", 6: "text",
    7: "grid_radio", 9: "date", 10: "time", 11: "image", 12: "video", 13: "upload", 18: "rating",
};
/** Chuẩn hóa link: forms.gle, /d/e/<id>/viewform, /d/<id>/edit → link viewform để đọc. */
export function toViewUrl(input) {
    const url = input.trim();
    if (/^https:\/\/forms\.gle\/[A-Za-z0-9_-]+/i.test(url))
        return url.split("?")[0];
    const pub = url.match(/docs\.google\.com\/forms\/(?:u\/\d+\/)?d\/e\/([A-Za-z0-9_-]{20,})/);
    if (pub)
        return `https://docs.google.com/forms/d/e/${pub[1]}/viewform`;
    const edit = url.match(/docs\.google\.com\/forms\/(?:u\/\d+\/)?d\/([A-Za-z0-9_-]{20,})/);
    if (edit)
        return `https://docs.google.com/forms/d/${edit[1]}/viewform`;
    return null;
}
export function publicIdFromUrl(url) {
    return url.match(/\/forms\/(?:u\/\d+\/)?d\/e\/([A-Za-z0-9_-]{20,})/)?.[1] ?? null;
}
/** Trang trung gian của link rút gọn (forms.gle → proxy.link.app): không có dữ liệu form, chuyển tiếp bằng JavaScript. */
export function shortlinkNext(html) {
    if (/FB_PUBLIC_LOAD_DATA_/.test(html))
        return null;
    const desk = html.match(/data-desktop-link="([^"]+)"/)?.[1];
    if (desk)
        return desk.replace(/&amp;/g, "&");
    const direct = html.match(/https:\/\/docs\.google\.com\/forms\/(?:u\/\d+\/)?d\/(?:e\/)?[A-Za-z0-9_-]{20,}\/viewform[^"'\s<\\]*/)?.[0];
    return direct ? direct.replace(/&amp;/g, "&") : null;
}
/** Tải trang form. Đi theo tối đa 3 lần chuyển tiếp của trang trung gian forms.gle. */
export async function fetchFormPage(viewUrl) {
    let url = viewUrl;
    for (let hop = 0; hop < 4; hop++) {
        let res;
        try {
            res = await fetch(url, {
                redirect: "follow",
                cache: "no-store",
                headers: { "user-agent": UA, "accept-language": "vi,en;q=0.8" },
            });
        }
        catch {
            return { ok: false, reason: "network" };
        }
        const finalUrl = res.url || url;
        if (/accounts\.google\.com|ServiceLogin/i.test(finalUrl))
            return { ok: false, reason: "login", finalUrl };
        if (/closedform/i.test(finalUrl))
            return { ok: false, reason: "closed", finalUrl };
        if (res.status === 404)
            return { ok: false, reason: "not_found", finalUrl };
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
const cache = new Map();
/** Đọc form. Lưu tạm 3 phút theo link để nhiều người mở cùng lúc không gọi Google liên tục. */
export async function readPublicForm(input, opts = {}) {
    const viewUrl = toViewUrl(input);
    if (!viewUrl)
        return { ok: false, reason: "not_found" };
    const hit = cache.get(viewUrl);
    if (!opts.fresh && hit && Date.now() - hit.at < 180_000)
        return hit.value;
    const page = await fetchFormPage(viewUrl);
    let value;
    if (page.ok === true)
        value = parseHtml(page.html, page.finalUrl);
    else
        value = { ok: false, reason: page.reason, viewUrl: page.finalUrl };
    cache.set(viewUrl, { at: Date.now(), value });
    return value;
}
const arr = (x) => (Array.isArray(x) ? x : []);
const str = (x) => (typeof x === "string" ? x : "");
// Batch RL1: link ảnh trong trang form. Google hiện trả ảnh ở docs.google.com/forms-images-rt/…, form cũ dùng
// lh*.googleusercontent.com. Dữ liệu JSON (FB_PUBLIC_LOAD_DATA_) chỉ có mã blob, không có link, nên phải đọc từ HTML.
const IMAGE_URL = /https:\/\/(?:docs\.google\.com\/forms-images-rt\/|lh\d+(?:-[a-z]+)?\.googleusercontent\.com\/)[^"'\s\\)<>]+/g;
// Mở đầu khối HTML của một mục: mục hình ảnh, video, đoạn chữ dùng data-item-id; câu hỏi dùng data-params="%.@.[<id>,…
const ITEM_START = /data-item-id="(\d+)"|data-params="%\.@\.\[(\d+),/g;
/**
 * Link ảnh của từng mục trong một trang form, theo đúng thứ tự xuất hiện trong khối HTML của mục:
 * ảnh câu hỏi (nếu có) trước, rồi ảnh của từng lựa chọn. Google chỉ vẽ HTML của phần đang mở,
 * nên trang viewform chỉ có ảnh của phần đầu; trang các phần sau lấy qua lib/gform-sections.ts.
 */
export function imageUrlsByItem(html) {
    const starts = [...html.matchAll(ITEM_START)].map((m) => ({ id: m[1] ?? m[2], at: m.index ?? 0 }));
    const map = new Map();
    for (let i = 0; i < starts.length; i++) {
        const { id, at } = starts[i];
        if (map.has(id))
            continue;
        const block = html.slice(at, i + 1 < starts.length ? starts[i + 1].at : html.length);
        const urls = [...block.matchAll(IMAGE_URL)].map((m) => m[0].replace(/&amp;/g, "&"));
        map.set(id, [...new Set(urls)]);
    }
    return map;
}
/**
 * Điền link ảnh cho các chỗ đang chờ ảnh ("") của một mục: ảnh câu hỏi trước, rồi ảnh lựa chọn theo thứ tự.
 * Thiếu link thì giữ "" (giao diện hiện thẻ "Mở form gốc để xem hình"). Trả về số chỗ đã điền.
 */
export function fillItemImages(item, urls) {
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
export function missingImage(item) {
    return item.image === "" || (item.options ?? []).some((o) => o.image === "");
}
const hasImageBlob = (x) => arr(x).some((v) => typeof v === "string" && v.includes("IMAGE"));
const LOGIN_WALL = /accounts\.google\.com(?:\/|&#47;)ServiceLogin|class="sign-in-button|class="document-root loading"/;
export function parseHtml(html, finalUrl) {
    const m = html.match(/FB_PUBLIC_LOAD_DATA_\s*=\s*([\s\S]*?);\s*<\/script>/);
    if (!m) {
        if (/closedform|không còn chấp nhận|no longer accepting/i.test(html))
            return { ok: false, reason: "closed" };
        // Trang "Đăng nhập vào Tài khoản Google" hiện ngay trên link viewform (form giới hạn trong tổ chức, ví dụ chỉ UEH)
        if (LOGIN_WALL.test(html))
            return { ok: false, reason: "login" };
        return { ok: false, reason: "unreadable" };
    }
    let data;
    try {
        data = JSON.parse(m[1]);
    }
    catch {
        return { ok: false, reason: "unreadable" };
    }
    const formId = publicIdFromUrl(finalUrl) ?? str(arr(data)[14]);
    if (!formId)
        return { ok: false, reason: "unreadable" };
    const fbzx = html.match(/name="fbzx"\s+value="([^"]+)"/)?.[1] ?? null;
    const askEmail = /name="emailAddress"/.test(html);
    const images = imageUrlsByItem(html);
    const body = arr(data[1]);
    const rawItems = arr(body[1]);
    // Mã mục của các phần (section) để dịch "chuyển tới phần …"
    const sectionIds = rawItems.filter((it) => arr(it)[3] === 8).map((it) => String(arr(it)[0]));
    const goToIndex = (v) => {
        if (typeof v !== "number")
            return null;
        if (v === -3)
            return -1; // gửi form
        if (v === -2)
            return null; // phần tiếp theo
        const i = sectionIds.indexOf(String(v));
        return i >= 0 ? i + 1 : null;
    };
    const sections = [{ id: null, title: "", description: null, goTo: null }];
    const items = [];
    const blockers = new Set();
    for (const raw of rawItems) {
        const it = arr(raw);
        const id = String(it[0] ?? "");
        const title = str(it[1]);
        const description = str(it[2]) || null;
        const type = typeof it[3] === "number" ? it[3] : -1;
        const entries = arr(it[4]);
        if (type === 8) {
            sections.push({ id, title, description, goTo: goToIndex(it[5]) });
            continue;
        }
        // Câu "Mã Fillback" do robot thêm trước đây: không cần khi điền trên Fillback
        if (/^(mã fillback|mã cqcl)$/i.test(title.trim()))
            continue;
        const section = sections.length - 1;
        let kind = KIND[type] ?? "unknown";
        const e0 = arr(entries[0]);
        const base = {
            id, entry: e0[0] != null ? String(e0[0]) : null, kind, title, description,
            required: entries.some((e) => arr(e)[2] === 1), section, image: null,
        };
        // Mục có ảnh: mục Hình ảnh (it[6] có mã blob IMAGE) hoặc câu hỏi có ảnh (it[9]). Đánh dấu "" (chờ ảnh),
        // link lấy từ HTML ở cuối vòng lặp; phần sau không có trong trang đầu thì còn "" (Batch RL1).
        if (type === 11 || arr(it[9]).length || hasImageBlob(it[6]))
            base.image = "";
        // Mục video YouTube: it[6] = [null, 1, [rộng, cao], "<mã video>"]
        if (type === 12) {
            const yt = str(arr(it[6])[3]);
            if (/^[A-Za-z0-9_-]{6,20}$/.test(yt))
                base.video = yt;
        }
        if (kind === "upload")
            blockers.add("upload");
        if (kind === "radio" || kind === "dropdown" || kind === "checkbox" || kind === "scale" || kind === "rating") {
            base.options = arr(e0[1]).map((o) => {
                const op = arr(o);
                const other = op[4] === 1;
                // Lựa chọn có ảnh: op[5] = ["s-blob-v1-IMAGE-…", …] (Batch RL1)
                const opt = {
                    label: other ? "Mục khác" : str(op[0]), other, goTo: goToIndex(op[2]),
                };
                if (!other && hasImageBlob(op[5]))
                    opt.image = "";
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
        if (kind === "unknown")
            blockers.add(`type_${type}`);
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
        },
    };
}
/** Lỗi câu bắt buộc trong các phần đã đi qua (Google cũng kiểm tra lại). */
export function missingRequired(schema, answers, pages) {
    const seen = new Set(pages);
    const out = [];
    for (const it of schema.items) {
        if (!it.required || !seen.has(it.section))
            continue;
        if (it.rows) {
            if (it.rows.some((r) => !(answers[r.entry]?.length)))
                out.push(it.title);
        }
        else if (it.entry && !(answers[it.entry] ?? []).some((v) => v.trim() !== "")) {
            out.push(it.title);
        }
    }
    if (schema.askEmail && !(answers.emailAddress?.[0] ?? "").includes("@"))
        out.push("Email");
    return out;
}
/** Gửi hộ câu trả lời về Google Form. Trả về true khi Google nhận. */
export async function submitToGoogle(schema, answers, other, pages, fbzx) {
    const body = new URLSearchParams();
    const kinds = new Map(schema.items.flatMap((it) => (it.entry ? [[it.entry, it]] : [])));
    for (const [entry, values] of Object.entries(answers)) {
        if (entry === "emailAddress") {
            if (values[0])
                body.append("emailAddress", values[0]);
            continue;
        }
        if (!/^\d+$/.test(entry))
            continue;
        const it = kinds.get(entry);
        if (it?.kind === "date") {
            const m = (values[0] ?? "").match(/^(\d{4})-(\d{2})-(\d{2})(?:T(\d{2}):(\d{2}))?/);
            if (m) {
                if (it.date?.year !== false)
                    body.append(`entry.${entry}_year`, m[1]);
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
            if (v === "")
                continue;
            body.append(`entry.${entry}`, v);
            if (v === "__other_option__")
                body.append(`entry.${entry}.other_option_response`, other[entry] ?? "");
        }
    }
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
    return { ok: res.status === 200 && looksAccepted(text), status: res.status };
}
/** Trang Google trả về sau khi gửi: trang xác nhận có link "Gửi câu trả lời khác" (usp=form_confirm).
 *  Câu trả lời không hợp lệ thì Google trả lại chính form để sửa (có FB_PUBLIC_LOAD_DATA_, không có trang xác nhận). */
export function looksAccepted(html) {
    if (/usp=form_confirm|freebirdFormviewerViewResponseConfirmationMessage|vHW8K/.test(html))
        return true;
    return !/FB_PUBLIC_LOAD_DATA_/.test(html);
}
export const READ_REASON = {
    login: "Form đang bắt người điền đăng nhập Google (thường do giới hạn trong trường/tổ chức, bật “Giới hạn 1 câu trả lời” hoặc thu email đã xác minh).",
    closed: "Form đang tắt nhận câu trả lời.",
    unreadable: "Fillback chưa đọc được form này.",
    not_found: "Link không phải Google Form hoặc form không tồn tại.",
    network: "Không kết nối được tới Google, bạn thử lại sau ít phút.",
    upload: "Form có câu tải tệp lên, cần đăng nhập Google.",
    shortlink: "Fillback chưa mở được link rút gọn forms.gle này. Vui lòng dán link đầy đủ của form (bắt đầu bằng docs.google.com/forms).",
};
const MAX_POSTS = 12;
const REQUEST_MS = 5_000;
const TOTAL_MS = 12_000;
const CACHE_MS = 30 * 60_000;
/** Link ảnh đã lấy được theo từng mục (cùng thứ tự như imageUrlsByItem), lưu theo formId. */
const imageCache = new Map();
const inflight = new Map();
export function imageWalkEnabled() {
    return process.env.RELAY_IMAGE_WALK === "1";
}
/**
 * Điền link ảnh cho mục ở phần 2 trở đi (đang là ""). Sửa thẳng vào schema. Không làm gì nếu biến môi trường
 * RELAY_IMAGE_WALK chưa bật hoặc không còn mục chờ ảnh. Lỗi mạng hay Google đổi giao diện: bỏ qua, không throw.
 */
export async function fillSectionImages(schema) {
    if (!imageWalkEnabled())
        return;
    if (!schema.items.some((it) => it.section > 0 && missingImage(it)))
        return;
    let urls;
    const hit = imageCache.get(schema.formId);
    if (hit && Date.now() - hit.at < CACHE_MS) {
        urls = hit.urls;
    }
    else {
        let p = inflight.get(schema.formId);
        if (!p) {
            p = walkSections(schema)
                .catch((e) => {
                console.warn("gform-sections: dừng đi qua phần", schema.formId, e.message);
                return new Map();
            })
                .finally(() => inflight.delete(schema.formId));
            inflight.set(schema.formId, p);
        }
        urls = await p;
        imageCache.set(schema.formId, { at: Date.now(), urls });
    }
    for (const it of schema.items) {
        if (it.section > 0 && missingImage(it))
            fillItemImages(it, urls.get(it.id) ?? []);
    }
}
// ---------------------------------------------------------------------------
// Đường đi giữa các phần: cùng luật với nextSection() của components/participant/relay-form.tsx
// ---------------------------------------------------------------------------
/** Phần kế mặc định sau phần s (cài đặt cuối phần, không thì phần kế). -1 = gửi form. */
function defaultNext(schema, s) {
    const after = schema.sections[s + 1]?.goTo;
    if (after !== null && after !== undefined)
        return after;
    return s + 1 < schema.sections.length ? s + 1 : -1;
}
/** Câu chuyển phần theo câu trả lời trong phần s (chọn 1 hoặc danh sách có lựa chọn "chuyển tới phần …"). */
function branchItem(schema, s) {
    return schema.items.find((it) => it.section === s &&
        (it.kind === "radio" || it.kind === "dropdown") &&
        it.entry &&
        (it.options ?? []).some((o) => !o.other && o.goTo !== null && o.goTo !== undefined));
}
function edges(schema, s) {
    const b = branchItem(schema, s);
    if (!b)
        return [{ to: defaultNext(schema, s), choice: null }];
    return (b.options ?? [])
        .filter((o) => !o.other && o.label)
        .map((o) => ({ to: o.goTo !== null && o.goTo !== undefined ? o.goTo : defaultNext(schema, s), choice: o.label }));
}
/** Đường ngắn nhất từ phần from tới một phần trong targets (không đi qua -1). null nếu không tới được. */
function pathTo(schema, from, targets) {
    const prev = new Map();
    const seen = new Set([from]);
    const queue = [from];
    while (queue.length) {
        const s = queue.shift();
        if (s !== from && targets.has(s)) {
            const path = [];
            for (let x = s; x !== from;) {
                const p = prev.get(x);
                path.unshift(p);
                x = p.section;
            }
            return path;
        }
        // Không đi tiếp từ phần cuối cùng (luật 2)
        if (s === schema.sections.length - 1)
            continue;
        for (const e of edges(schema, s)) {
            if (e.to < 0 || e.to >= schema.sections.length || seen.has(e.to))
                continue;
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
function fakeAnswers(schema, s, choice, body) {
    const b = choice ? branchItem(schema, s) : undefined;
    for (const it of schema.items.filter((x) => x.section === s)) {
        if (b && it.id === b.id && it.entry) {
            body.append(`entry.${it.entry}`, choice);
            continue;
        }
        if (!it.required)
            continue;
        const plain = (it.options ?? []).filter((o) => !o.other && o.label);
        // Lựa chọn không chuyển phần, để đi đúng đường đã tính
        const stay = plain.find((o) => o.goTo === null || o.goTo === undefined) ?? plain[0];
        if ((it.kind === "short" || it.kind === "paragraph") && it.entry)
            body.append(`entry.${it.entry}`, "1");
        else if (["radio", "dropdown", "checkbox", "scale", "rating"].includes(it.kind) && it.entry && stay)
            body.append(`entry.${it.entry}`, stay.label);
        else if (it.rows && it.columns?.length)
            for (const r of it.rows)
                body.append(`entry.${r.entry}`, it.columns[0]);
        else if (it.kind === "date" && it.entry) {
            if (it.date?.year !== false)
                body.append(`entry.${it.entry}_year`, "2026");
            body.append(`entry.${it.entry}_month`, "1");
            body.append(`entry.${it.entry}_day`, "1");
            if (it.date?.time) {
                body.append(`entry.${it.entry}_hour`, "10");
                body.append(`entry.${it.entry}_minute`, "00");
            }
        }
        else if (it.kind === "time" && it.entry) {
            body.append(`entry.${it.entry}_hour`, "10");
            body.append(`entry.${it.entry}_minute`, "00");
        }
    }
    if (s === 0 && schema.askEmail)
        body.append("emailAddress", "fillback.preview@example.com");
}
function hidden(html, name) {
    const m = html.match(new RegExp(`name="${name}"\\s+value="([^"]*)"`));
    return m ? m[1].replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&amp;/g, "&") : null;
}
/** Mã các mục có khối HTML trong trang (theo thứ tự). */
function itemIdsIn(html) {
    return [...imageUrlsByItem(html).keys()];
}
async function timed(url, init, deadline) {
    const left = deadline - Date.now();
    if (left <= 0)
        throw new Error("hết 12 giây");
    return fetch(url, { ...init, cache: "no-store", signal: AbortSignal.timeout(Math.min(REQUEST_MS, left)) });
}
/** POST sang phần kế. Luật 2: body phải có continue=1, không thì throw trước khi gửi. */
async function postContinue(formId, body, deadline) {
    if (body.get("continue") !== "1")
        throw new Error("gform-sections: thiếu continue=1, không gửi");
    const res = await timed(`https://docs.google.com/forms/d/e/${formId}/formResponse`, { method: "POST", headers: { "content-type": "application/x-www-form-urlencoded", "user-agent": UA }, body: body.toString() }, deadline);
    return res.text();
}
/** Đi qua các phần có mục chờ ảnh, trả link ảnh theo mục. */
async function walkSections(schema) {
    const deadline = Date.now() + TOTAL_MS;
    const found = new Map();
    const sectionItems = (s) => schema.items.filter((it) => it.section === s);
    const targets = new Set(schema.items.filter((it) => it.section > 0 && missingImage(it)).map((it) => it.section));
    let posts = 0;
    let restarts = 0;
    while (targets.size && posts < MAX_POSTS && restarts < 3) {
        restarts++;
        // Trang viewform mới cho mỗi lần đi (fbzx riêng, không dùng chung với người điền)
        const first = await timed(`https://docs.google.com/forms/d/e/${schema.formId}/viewform`, { headers: { "user-agent": UA, "accept-language": "vi,en;q=0.8" } }, deadline);
        let html = await first.text();
        if (!/FB_PUBLIC_LOAD_DATA_/.test(html))
            break;
        let cur = 0;
        const history = [0];
        let progressed = false;
        for (let path = pathTo(schema, cur, targets); path && path.length; path = pathTo(schema, cur, targets)) {
            for (const step of path) {
                if (posts >= MAX_POSTS)
                    return found;
                if (step.section !== cur)
                    return found; // không khớp đường đi: dừng cho an toàn
                if (cur === schema.sections.length - 1)
                    return found; // luật 2: không POST từ phần cuối
                const fbzx = hidden(html, "fbzx");
                const body = new URLSearchParams();
                fakeAnswers(schema, cur, step.edge.choice, body);
                body.append("fvv", "1");
                body.append("partialResponse", hidden(html, "partialResponse") ?? JSON.stringify([null, null, fbzx]));
                body.append("pageHistory", hidden(html, "pageHistory") ?? history.join(","));
                if (fbzx)
                    body.append("fbzx", fbzx);
                body.append("continue", "1");
                posts++;
                const next = await postContinue(schema.formId, body, deadline);
                // Phải là trang của phần kế: có dữ liệu form và có mục của phần step.edge.to.
                // Không phải (trang cũ do đáp án giả không qua xác thực, hay trang xác nhận): dừng.
                const want = new Set(sectionItems(step.edge.to).map((it) => it.id));
                const ids = itemIdsIn(next);
                if (!/FB_PUBLIC_LOAD_DATA_/.test(next) || !ids.some((id) => want.has(id))) {
                    if (/usp=form_confirm|vHW8K/.test(next))
                        console.warn("gform-sections: Google trả trang xác nhận", schema.formId);
                    return found;
                }
                html = next;
                cur = step.edge.to;
                history.push(cur);
                const urls = imageUrlsByItem(html);
                for (const it of sectionItems(cur))
                    if (urls.has(it.id))
                        found.set(it.id, urls.get(it.id));
                targets.delete(cur);
                progressed = true;
            }
        }
        // Còn phần chờ ảnh nhưng không tới được từ chỗ đang đứng: đi lại từ đầu nếu lần này có tiến triển
        if (!progressed)
            break;
        if (![...targets].some((t) => pathTo(schema, 0, new Set([t]))))
            break;
    }
    return found;
}
