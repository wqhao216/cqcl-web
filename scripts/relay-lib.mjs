// TỰ SINH bằng scripts/gen-relay-lib.mjs từ lib/form-schema.ts + lib/fill-mode.ts + lib/gform-public.ts + lib/gform-sections.ts (đúng bộ đọc và gửi hộ của app). Đừng sửa tay.
// Dùng cho scripts/check-form.mjs, scripts/check-form-images.mjs chạy thử trên máy có mạng tới Google.
// ---- lib/form-schema.ts ----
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
/**
 * Điền link ảnh cho các chỗ đang chờ ảnh ("") của một mục: ảnh câu hỏi trước, rồi ảnh lựa chọn theo thứ tự
 * (cùng thứ tự với imageUrlsByItem trong lib/gform-public.ts). Thiếu link thì giữ "". Sửa thẳng vào item,
 * trả về số chỗ đã điền. Trên giao diện dùng withSectionImages (không sửa schema đang hiện).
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
/**
 * Batch RL2: schema mới có link ảnh cho các mục trong images (mã mục → link theo thứ tự). Không sửa schema cũ.
 * replace = true: đặt lại mọi chỗ có ảnh của các mục đó rồi điền link mới (dùng khi "Thử tải lại hình" sau khi ảnh tải lỗi).
 */
export function withSectionImages(schema, images, replace = false) {
    const items = schema.items.map((it) => {
        const urls = images[it.id];
        if (!urls?.length)
            return it;
        const slot = (v) => (replace && typeof v === "string" ? "" : v);
        const copy = {
            ...it,
            image: slot(it.image),
            options: it.options?.map((o) => (o.image === undefined ? o : { ...o, image: slot(o.image) })),
        };
        if (!it.options)
            delete copy.options;
        fillItemImages(copy, urls);
        return copy;
    });
    return { ...schema, items };
}
// ---- lib/fill-mode.ts ----
// Batch FM1: chọn cách người điền làm form (fill mode). Hàm thuần, không gọi mạng: dùng được ở server
// (app/api/form/inspect/route.ts) và trình duyệt (components/poster/survey-form.tsx, link-mode-checklist.tsx).
//   relay: điền ngay trên Fillback (câu trả lời gửi hộ về Google Form)
//   link:  điền trên form gốc, dùng Mã Fillback
// Luật gợi ý Hạo chốt 10/12 (CLAUDE.md, mục "Cách điền"): form có hình hoặc video thì đề xuất form gốc.
/** Lý do Fillback không đọc được Google Form (chuyển từ lib/gform-public.ts, file đó xuất lại hằng này). */
export const READ_REASON = {
    login: "Form đang bắt người điền đăng nhập Google (thường do giới hạn trong trường/tổ chức, bật “Giới hạn 1 câu trả lời” hoặc thu email đã xác minh).",
    closed: "Form đang tắt nhận câu trả lời.",
    unreadable: "Fillback chưa đọc được form này.",
    not_found: "Link không phải Google Form hoặc form không tồn tại.",
    network: "Không kết nối được tới Google, bạn thử lại sau ít phút.",
    upload: "Form có câu tải tệp lên, cần đăng nhập Google.",
    shortlink: "Fillback chưa mở được link rút gọn forms.gle này. Vui lòng dán link đầy đủ của form (bắt đầu bằng docs.google.com/forms).",
    // Batch SG1: form mở được không cần đăng nhập, nhưng Google bắt đăng nhập lúc bấm Gửi
    signin: "Google Form đang bắt người điền đăng nhập tài khoản Google lúc bấm Gửi (thường do bật “Giới hạn ở 1 câu trả lời” hoặc “Thu thập địa chỉ email: Đã xác minh”), nên Fillback không gửi hộ câu trả lời được.",
};
/**
 * Batch SG1: cách tắt các cài đặt khiến Google bắt đăng nhập lúc gửi. Dùng chung cho gợi ý khi bấm Kiểm tra link,
 * thẻ duyệt của người quản trị và thông báo gửi người đăng (bản SQL trong migration sg1 giữ cùng nội dung).
 */
export const SIGNIN_FIX = "Vào Google Form → Cài đặt → Câu trả lời: tắt “Giới hạn ở 1 câu trả lời”; ở “Thu thập địa chỉ email” chọn “Không thu thập”; nếu form chỉ cho người trong trường hoặc tổ chức trả lời thì tắt giới hạn đó.";
/** Batch SG1: câu báo người điền khi form điền trên Fillback bị Google bắt đăng nhập lúc gửi. */
export const SIGNIN_FILLER_MESSAGE = "Form gốc đang yêu cầu đăng nhập Google khi gửi nên Fillback chưa gửi hộ được câu trả lời. Đây không phải lỗi của bạn: Fillback đã báo người đăng tắt cài đặt đó. Bạn không bị trừ xu, chỗ giữ sẽ tự hết hạn. Bạn điền form khác trước nhé.";
const REVIEW_RETURN = "Nhóm duyệt sẽ trả về form cần đăng nhập hoặc đang đóng. Bạn sửa cài đặt rồi bấm Kiểm tra lại.";
/** Gợi ý cách gỡ, theo lý do Fillback chưa đọc được form (chuyển từ survey-form.tsx). */
export function blockedHint(reason) {
    if (reason === "shortlink")
        return "Bạn dán link đầy đủ rồi bấm Kiểm tra lại để người điền làm ngay trong app được.";
    if (reason === "closed")
        return "Bạn mở lại nhận câu trả lời trong Google Forms rồi bấm Kiểm tra lại.";
    if (reason === "signin")
        return `${SIGNIN_FIX} Sau đó bấm Kiểm tra lại để người điền làm ngay trên Fillback được.`;
    if (reason === "login" || reason === "upload")
        return "Bạn tắt cài đặt đó (hoặc bỏ câu tải tệp) rồi bấm Kiểm tra lại để người điền làm ngay trong app được.";
    return "Bạn có thể bấm Kiểm tra lại sau ít phút.";
}
/** Đếm hình và video của form (mục đã đọc được). */
export function summarizeMedia(items) {
    let images = 0;
    let optionImages = 0;
    let videos = 0;
    let laterSectionImages = false;
    for (const it of items) {
        const hasImage = (it.image !== null && it.image !== undefined) || it.kind === "image";
        const hasOptionImage = (it.options ?? []).some((o) => o.image !== null && o.image !== undefined);
        const hasVideo = !!it.video || it.kind === "video";
        if (hasImage)
            images++;
        if (hasOptionImage)
            optionImages++;
        if (hasVideo)
            videos++;
        if (it.section > 0 && (hasImage || hasOptionImage || hasVideo))
            laterSectionImages = true;
    }
    return { images, optionImages, videos, laterSectionImages };
}
/** Gợi ý cách điền theo kết quả bấm Kiểm tra. Luật xét đúng thứ tự (superprompt FM1, mục 1b). */
export function adviseFillMode(input) {
    // 1. Form ngoài Google
    if (input.platform === "other") {
        return { relayAvailable: false, recommended: "link", strength: "required", reasons: ["Form ngoài Google chỉ điền được trên form gốc."] };
    }
    // 2. Google Form không đọc được hoặc không gửi hộ được
    if (!input.readable) {
        const reason = input.blockReason ?? "unreadable";
        const reasons = [READ_REASON[reason] ?? READ_REASON.unreadable];
        if (reason === "login" || reason === "upload" || reason === "closed")
            reasons.push(REVIEW_RETURN);
        // Batch SG1: link vẫn mở được, chỉ lúc gửi mới cần đăng nhập, nên form gốc vẫn dùng được (người điền tự đăng nhập)
        if (reason === "signin")
            reasons.push("Bạn vẫn đăng được bằng cách Điền trên form gốc: người điền đăng nhập Google rồi gửi.");
        return { relayAvailable: false, recommended: "link", strength: "required", reasons, fixHint: blockedHint(reason) };
    }
    const m = input.media ?? { images: 0, optionImages: 0, videos: 0, laterSectionImages: false };
    // 3, 4. Có hình hoặc video
    if (m.images > 0 || m.optionImages > 0 || m.videos > 0) {
        const parts = [];
        if (m.images)
            parts.push(`${m.images} hình`);
        if (m.optionImages)
            parts.push(`${m.optionImages} câu chọn bằng hình`);
        if (m.videos)
            parts.push(`${m.videos} video`);
        const media = m.videos && !m.images && !m.optionImages ? "video" : m.videos ? "hình và video" : "hình";
        return {
            relayAvailable: true,
            recommended: "link",
            strength: m.optionImages > 0 || m.videos > 0 ? "strong" : "normal",
            reasons: [
                `Form có ${parts.join(", ")}.`,
                `Trên Fillback, ${media} có thể tải chậm hoặc không hiện${m.laterSectionImages ? ", nhất là ở phần sau" : ""}. Người điền thấy đủ ${media} khi làm trên form gốc.`,
            ],
        };
    }
    // 5. Chỉ có chữ
    return {
        relayAvailable: true,
        recommended: "relay",
        strength: "normal",
        reasons: ["Form chỉ có chữ, điền ngay trên Fillback nhanh nhất và bạn khỏi đối soát."],
    };
}
/** Lời khuyên khi kiểm tra link lỗi và người đăng chọn "Đăng bằng mã lượt, không cần kiểm tra". */
export const UNCHECKED_ADVICE = {
    relayAvailable: false,
    recommended: "link",
    strength: "required",
    reasons: ["Fillback chưa kiểm tra được link này."],
};
/** Link điền sẵn mã cho form gốc. fn_start_turn thay CQCLCODE bằng mã lượt (ràng buộc surveys_prefill_has_placeholder). */
export function buildPrefillUrl(formId, entry) {
    return `https://docs.google.com/forms/d/e/${formId}/viewform?usp=pp_url&entry.${entry}=CQCLCODE`;
}
/** Link do buildPrefillUrl tạo (để phân biệt với link điền sẵn cũ người đăng tự dán, kiểu "legacy"). */
export const AUTO_PREFILL_RE = /^https:\/\/docs\.google\.com\/forms\/d\/e\/[A-Za-z0-9_-]{20,}\/viewform\?usp=pp_url&entry\.\d+=CQCLCODE$/;
export function codeQuestionStatus(formRead, q) {
    if (!formRead)
        return "manual";
    if (!q)
        return "missing";
    if (!q.exactName)
        return "fix_name";
    if (q.kind !== "short" || !q.required)
        return "fix_kind";
    return "ok";
}
/** Giá trị code_question của sự kiện fill_mode_choice. */
export function codeStatusForTrack(s) {
    return s === "fix_kind" || s === "fix_name" ? "fix" : s;
}
/** Chữ thường, bỏ dấu tiếng Việt (đ → d). */
function fold(s) {
    return s.toLowerCase().normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/đ/g, "d");
}
/** Tiêu đề gần giống câu Mã Fillback (bỏ dấu, chữ thường, chứa "ma fillback" hoặc "fillback code"). */
export function isLooseCodeTitle(title) {
    const t = fold(title).replace(/\s+/g, " ");
    return t.includes("ma fillback") || t.includes("fillback code");
}
export const FILL_MODE_LABEL = {
    relay: "Điền ngay trên Fillback",
    link: "Điền trên form gốc",
};
// ---- lib/gform-public.ts ----
// Đọc Google Form công khai và gửi hộ câu trả lời (chỉ chạy trên server).
// Google không công bố hai cơ chế này: Fillback đọc dữ liệu form nhúng trong trang viewform
// (FB_PUBLIC_LOAD_DATA_) và gửi câu trả lời tới /formResponse giống trình duyệt.
// Form bắt đăng nhập, có câu tải tệp, hoặc đã đóng → không gửi hộ được, chuyển sang robot.
// Batch SG1: form mở được không cần đăng nhập nhưng Google bắt đăng nhập lúc bấm Gửi (Giới hạn ở 1 câu trả lời,
// thu email đã xác minh…) → blocker "signin": không điền trên Fillback được, chỉ điền trên form gốc.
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
 * nên trang viewform chỉ có ảnh của phần đầu; ảnh phần sau lấy qua lib/gform-sections.ts (Batch RL2).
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
const hasImageBlob = (x) => arr(x).some((v) => typeof v === "string" && v.includes("IMAGE"));
const LOGIN_WALL = /accounts\.google\.com(?:\/|&#47;)ServiceLogin|class="sign-in-button|class="document-root loading"/;
/**
 * Batch SG1: trang form có cờ Google bắt đăng nhập lúc bấm Gửi. Hai cờ nằm trong HTML trang viewform:
 *   data-sign-in-to-continue="true"            → cần đăng nhập mới gửi được (gặp khi bật "Giới hạn ở 1 câu trả lời")
 *   data-email-from-recipient-required="true"  → "Thu thập địa chỉ email: Đã xác minh"
 * Form bình thường không có hai thuộc tính này. Fillback gửi hộ không đăng nhập nên Google từ chối câu trả lời.
 */
export function requiresSignIn(html) {
    return /data-sign-in-to-continue="true"|data-email-from-recipient-required="true"/.test(html);
}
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
    // Batch SG1: vẫn đọc hết cấu trúc form (để dùng cho form gốc: câu Mã Fillback, số câu, thời lượng), chỉ chặn gửi hộ
    if (requiresSignIn(html))
        blockers.add("signin");
    // Batch FM1: câu Mã Fillback (ưu tiên câu đúng tên; câu gần giống chỉ ghi khi chưa thấy câu đúng tên)
    let codeQuestion = null;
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
        const section = sections.length - 1;
        // Câu "Mã Fillback": không hiện khi điền trên Fillback (server tự gửi mã lượt vào câu này, Batch FM1).
        // Ghi lại trước khi bỏ qua để biết form gốc đã có câu mã chưa, đúng dạng chưa.
        if (/^(mã fillback|mã cqcl)$/i.test(title.trim())) {
            if (!codeQuestion?.exactName)
                codeQuestion = codeQuestionOf(entries, type, section, true);
            continue;
        }
        if (!codeQuestion && type !== 6 && type !== 11 && type !== 12 && isLooseCodeTitle(title)) {
            codeQuestion = codeQuestionOf(entries, type, section, false);
        }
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
            codeQuestion,
        },
    };
}
/** Batch FM1: thông tin câu Mã Fillback từ dữ liệu thô của mục. */
function codeQuestionOf(entries, type, section, exactName) {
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
export function withCodeAnswer(schema, answers, code) {
    const q = schema.codeQuestion;
    if (!q?.exactName || !q.entry || !code)
        return answers;
    return { ...answers, [q.entry]: [code] };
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
/**
 * Thêm câu trả lời vào body gửi Google, đúng cách trình duyệt gửi (ngày tách năm/tháng/ngày, giờ tách giờ/phút,
 * "Mục khác" kèm other_option_response). Dùng chung cho submitToGoogle và lib/gform-sections.ts (Batch RL2).
 * Không ghi log, không lưu.
 */
export function appendAnswers(body, schema, answers, other) {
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
}
/**
 * Gửi hộ câu trả lời về Google Form. ok = true khi Google nhận.
 * Batch SG1: Google từ chối thì `signin` cho biết có phải vì Google bắt đăng nhập lúc gửi không
 * (bị chuyển sang trang đăng nhập, hoặc trang Google trả lại có cờ đăng nhập).
 */
export async function submitToGoogle(schema, answers, other, pages, fbzx) {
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
    if (ok)
        return { ok, status: res.status };
    return { ok, status: res.status, signin: toLogin || requiresSignIn(text) };
}
/** Trang Google trả về sau khi gửi: trang xác nhận có link "Gửi câu trả lời khác" (usp=form_confirm).
 *  Câu trả lời không hợp lệ thì Google trả lại chính form để sửa (có FB_PUBLIC_LOAD_DATA_, không có trang xác nhận). */
export function looksAccepted(html) {
    if (/usp=form_confirm|freebirdFormviewerViewResponseConfirmationMessage|vHW8K/.test(html))
        return true;
    return !/FB_PUBLIC_LOAD_DATA_/.test(html);
}
// ---- lib/gform-sections.ts ----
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
const MAX_POSTS = 8;
const REQUEST_MS = 5_000;
const TOTAL_MS = 10_000;
const CACHE_MS = 10 * 60_000;
const CACHE_MAX = 500;
export function imageWalkEnabled() {
    return process.env.RELAY_IMAGE_WALK === "1";
}
/** Link ảnh theo mục của từng (formId, phần) đã lấy đủ. Chỉ kết quả thành công và đủ ảnh mới vào đây. */
const imageCache = new Map();
/** Luật 2: body gửi Google từ file này phải có continue=1. Gọi ngay trước mỗi POST. */
export function assertContinueBody(body) {
    if (body.get("continue") !== "1")
        throw new Error("gform-sections: thiếu continue=1, không gửi");
}
/**
 * Link ảnh của phần pages[pages.length - 1] (phần đích). pages là đường người điền đã đi, bắt đầu từ phần 0.
 * Đi bằng câu trả lời thật của người điền cho từng phần trước phần đích (đã lọc ở route).
 * deadlineMs: thời gian tối đa cho cả lần gọi (mili giây, không quá 10 000).
 */
export async function fetchSectionImages(schema, answers, other, pages, deadlineMs = TOTAL_MS) {
    if (!imageWalkEnabled())
        return { ok: false, reason: "off", posts: 0 };
    const last = schema.sections.length - 1;
    const target = pages[pages.length - 1];
    // Đường đi hợp lệ: từ phần 0, không lặp phần, tối đa 8 bước, và không bước nào đi TỪ phần cuối (luật 2)
    if (pages.length < 2 ||
        pages.length - 1 > MAX_POSTS ||
        pages[0] !== 0 ||
        new Set(pages).size !== pages.length ||
        pages.some((p) => !Number.isInteger(p) || p < 0 || p > last) ||
        pages.slice(0, -1).includes(last)) {
        return { ok: false, reason: "bad_pages", posts: 0 };
    }
    const targetItems = schema.items.filter((it) => it.section === target);
    const key = `${schema.formId}:${target}`;
    const hit = imageCache.get(key);
    if (hit && Date.now() - hit.at < CACHE_MS)
        return { ok: true, images: hit.images, posts: 0, cached: true };
    const deadline = Date.now() + Math.min(deadlineMs, TOTAL_MS);
    let posts = 0;
    try {
        // Trang viewform mới cho mỗi lần gọi (fbzx riêng, không dùng chung với trang khác)
        const first = await timed(`https://docs.google.com/forms/d/e/${schema.formId}/viewform`, { headers: { "user-agent": UA, "accept-language": "vi,en;q=0.8" } }, deadline);
        let html = await first.text();
        if (!/FB_PUBLIC_LOAD_DATA_/.test(html))
            return { ok: false, reason: "not_form", posts };
        for (let i = 0; i < pages.length - 1; i++) {
            const from = pages[i];
            const to = pages[i + 1];
            if (from === last)
                throw new Error("gform-sections: không POST từ phần cuối"); // luật 2 (đã chặn ở trên)
            if (posts >= MAX_POSTS)
                return { ok: false, reason: "bad_pages", posts };
            const h = hiddenFields(html);
            const body = new URLSearchParams();
            appendAnswers(body, schema, answersOfSection(schema, answers, from), other);
            body.append("fvv", "1");
            body.append("partialResponse", h.partialResponse ?? JSON.stringify([null, null, h.fbzx ?? null]));
            body.append("pageHistory", h.pageHistory ?? pages.slice(0, i + 1).join(","));
            if (h.fbzx)
                body.append("fbzx", h.fbzx);
            body.append("continue", "1");
            assertContinueBody(body);
            posts++;
            const res = await timed(`https://docs.google.com/forms/d/e/${schema.formId}/formResponse`, {
                method: "POST",
                headers: { "content-type": "application/x-www-form-urlencoded", "user-agent": UA },
                body: body.toString(),
            }, deadline);
            const next = await res.text();
            if (!isSectionPage(schema, next, to, pages.slice(0, i + 2)))
                return { ok: false, reason: "rejected", posts };
            html = next;
        }
        const urls = imageUrlsByItem(html);
        const images = {};
        let complete = true;
        for (const it of targetItems) {
            if (!missingImage(it))
                continue;
            const got = urls.get(it.id) ?? [];
            if (got.length)
                images[it.id] = got;
            if (got.length < slotsOf(it))
                complete = false;
        }
        // Luật 6: chỉ lưu khi có ảnh và đủ ảnh cho mọi chỗ chờ ảnh của phần đích
        if (complete && Object.keys(images).length) {
            if (imageCache.size >= CACHE_MAX)
                imageCache.delete(imageCache.keys().next().value);
            imageCache.set(key, { at: Date.now(), images });
        }
        return { ok: true, images, posts, cached: false };
    }
    catch (e) {
        const name = e.name;
        if (name === "TimeoutError" || name === "AbortError" || e.message === "timeout") {
            return { ok: false, reason: "timeout", posts };
        }
        // Luật 2 chặn (throw trước khi gửi): không có gì được gửi đi, báo đường đi không hợp lệ
        if (e.message.startsWith("gform-sections:"))
            return { ok: false, reason: "bad_pages", posts };
        return { ok: false, reason: "network", posts };
    }
}
/** Câu trả lời thuộc các mục của phần s (cả hàng của câu lưới), thêm email ở phần đầu. */
function answersOfSection(schema, answers, s) {
    const keep = new Set(s === 0 ? ["emailAddress"] : []);
    for (const it of schema.items) {
        if (it.section !== s)
            continue;
        if (it.entry)
            keep.add(it.entry);
        for (const r of it.rows ?? [])
            keep.add(r.entry);
    }
    // Batch FM1: câu "Mã Fillback" không nằm trong items; route đã thêm mã (withCodeAnswer) thì gửi kèm ở đúng phần của nó
    const code = schema.codeQuestion;
    if (code?.exactName && code.entry && code.section === s)
        keep.add(code.entry);
    const out = {};
    for (const [k, v] of Object.entries(answers))
        if (keep.has(k))
            out[k] = v;
    return out;
}
/** Số chỗ chờ ảnh của một mục (ảnh câu hỏi + ảnh từng lựa chọn). */
function slotsOf(it) {
    return (it.image === "" ? 1 : 0) + (it.options ?? []).filter((o) => o.image === "").length;
}
/** Trang Google trả về là trang của phần to: có dữ liệu form, không phải trang xác nhận, và có mục của phần to
 *  (phần không có mục nào thì dựa vào pageHistory). */
function isSectionPage(schema, html, to, history) {
    if (!/FB_PUBLIC_LOAD_DATA_/.test(html))
        return false;
    if (/usp=form_confirm|freebirdFormviewerViewResponseConfirmationMessage|vHW8K/.test(html))
        return false;
    const want = schema.items.filter((it) => it.section === to).map((it) => it.id);
    if (want.length) {
        const ids = imageUrlsByItem(html);
        return want.some((id) => ids.has(id));
    }
    return hiddenFields(html).pageHistory === history.join(",");
}
/** Các ô ẩn của trang form (fbzx, partialResponse, pageHistory…), đọc được bất kể thứ tự thuộc tính. */
function hiddenFields(html) {
    const out = {};
    for (const m of html.matchAll(/<input\b[^>]*\btype="hidden"[^>]*>/g)) {
        const name = m[0].match(/\bname="([^"]*)"/)?.[1];
        const value = m[0].match(/\bvalue="([^"]*)"/)?.[1];
        if (name && value !== undefined) {
            out[name] = value.replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&");
        }
    }
    return out;
}
async function timed(url, init, deadline) {
    const left = deadline - Date.now();
    if (left <= 0)
        throw new Error("timeout");
    return fetch(url, { ...init, cache: "no-store", signal: AbortSignal.timeout(Math.min(REQUEST_MS, left)) });
}
// ---------------------------------------------------------------------------
// Giới hạn số lần gọi theo người dùng (trong bộ nhớ của từng máy chủ): 30 lần mỗi 10 phút
// ---------------------------------------------------------------------------
const RATE_LIMIT = 30;
const RATE_WINDOW_MS = 10 * 60_000;
const calls = new Map();
/** true = còn được gọi (và tính 1 lần), false = quá giới hạn. */
export function takeImageCall(userId) {
    const now = Date.now();
    const recent = (calls.get(userId) ?? []).filter((t) => now - t < RATE_WINDOW_MS);
    if (recent.length >= RATE_LIMIT) {
        calls.set(userId, recent);
        return false;
    }
    recent.push(now);
    calls.set(userId, recent);
    if (calls.size > 5_000) {
        for (const [k, v] of calls)
            if (!v.some((t) => now - t < RATE_WINDOW_MS))
                calls.delete(k);
    }
    return true;
}
export const IMAGE_RATE_MESSAGE = "Bạn tải lại hình nhiều quá. Đợi vài phút rồi thử lại, trong lúc đó bạn vẫn trả lời bình thường.";
