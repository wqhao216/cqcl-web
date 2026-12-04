// Robot Google Form của Fillback (chỉ chạy trên server).
// Dùng tài khoản dịch vụ Google (service account). Chủ form thêm email robot làm cộng tác viên,
// robot thêm câu "Mã Fillback", tạo link điền sẵn và đọc câu trả lời để tự đối soát.
// Biến môi trường (Vercel và .env.local, KHÔNG có tiền tố NEXT_PUBLIC_ trừ email):
//   GOOGLE_SA_EMAIL            email robot, ví dụ fillback-robot@ten-du-an.iam.gserviceaccount.com
//   GOOGLE_SA_PRIVATE_KEY      khóa riêng trong file JSON (giữ nguyên các ký tự \n)
//   NEXT_PUBLIC_ROBOT_EMAIL    cùng email robot, để hiện cho người dùng sao chép
import { createSign } from "node:crypto";
import type { Answers, FormItem as SchemaItem } from "@/lib/form-schema";

const SCOPES = [
  "https://www.googleapis.com/auth/forms.body",
  "https://www.googleapis.com/auth/forms.responses.readonly",
].join(" ");

export const CODE_TITLE = "Mã Fillback";
const CODE_TITLES = [/^mã fillback$/i, /^mã cqcl$/i];

let cached: { token: string; exp: number } | null = null;

export function robotConfigured(): boolean {
  return !!process.env.GOOGLE_SA_EMAIL && !!process.env.GOOGLE_SA_PRIVATE_KEY;
}

function b64url(input: string | Buffer): string {
  return Buffer.from(input).toString("base64").replace(/=+$/, "").replace(/\+/g, "-").replace(/\//g, "_");
}

async function accessToken(): Promise<string> {
  if (cached && cached.exp > Date.now() + 60_000) return cached.token;
  const email = process.env.GOOGLE_SA_EMAIL;
  const key = process.env.GOOGLE_SA_PRIVATE_KEY?.replace(/\\n/g, "\n");
  if (!email || !key) throw new Error("ROBOT_NOT_CONFIGURED");
  const now = Math.floor(Date.now() / 1000);
  const header = b64url(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claim = b64url(JSON.stringify({ iss: email, scope: SCOPES, aud: "https://oauth2.googleapis.com/token", iat: now, exp: now + 3600 }));
  const signer = createSign("RSA-SHA256");
  signer.update(`${header}.${claim}`);
  const jwt = `${header}.${claim}.${b64url(signer.sign(key))}`;
  const res = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion: jwt }),
    cache: "no-store",
  });
  const data = (await res.json()) as { access_token?: string; expires_in?: number; error_description?: string };
  if (!res.ok || !data.access_token) throw new Error(`GOOGLE_AUTH: ${data.error_description ?? res.status}`);
  cached = { token: data.access_token, exp: Date.now() + (data.expires_in ?? 3600) * 1000 };
  return data.access_token;
}

async function api<T>(path: string, init?: RequestInit): Promise<T> {
  const token = await accessToken();
  const res = await fetch(`https://forms.googleapis.com/v1/${path}`, {
    ...init,
    headers: { authorization: `Bearer ${token}`, "content-type": "application/json", ...(init?.headers ?? {}) },
    cache: "no-store",
  });
  const data = (await res.json().catch(() => ({}))) as T & { error?: { message?: string; status?: string } };
  if (!res.ok) {
    if (res.status === 403 || res.status === 404) throw new Error("NO_ACCESS");
    throw new Error(`GOOGLE_API: ${data.error?.message ?? res.status}`);
  }
  return data;
}

/** Lấy mã form từ link chỉnh sửa: https://docs.google.com/forms/d/<ID>/edit */
export function parseEditFormId(url: string): string | null {
  const m = url.trim().match(/docs\.google\.com\/forms\/d\/(?!e\/)([a-zA-Z0-9_-]{20,})/);
  return m ? m[1] : null;
}

type FormItem = { itemId: string; title?: string; questionItem?: { question: { questionId: string; textQuestion?: object } } };
type Form = {
  formId: string;
  info: { title?: string; documentTitle?: string; description?: string };
  responderUri: string;
  items?: FormItem[];
  /** Form tạo theo cách xuất bản mới của Google (từ 2025). Không có trường này = form cũ, luôn mở. */
  publishSettings?: { publishState?: { isPublished?: boolean; isAcceptingResponses?: boolean } };
};

/** Form chưa xuất bản hoặc đang tắt nhận câu trả lời thì người điền không mở được link điền sẵn. */
function publishProblem(form: Form): "NOT_PUBLISHED" | "NOT_ACCEPTING" | null {
  const st = form.publishSettings?.publishState;
  if (st?.isPublished === false) return "NOT_PUBLISHED";
  if (st?.isAcceptingResponses === false) return "NOT_ACCEPTING";
  return null;
}

function findCodeQuestion(form: Form): string | null {
  const item = (form.items ?? []).find(
    (i) => i.questionItem?.question?.textQuestion && CODE_TITLES.some((re) => re.test((i.title ?? "").trim())),
  );
  return item?.questionItem?.question.questionId ?? null;
}

export type ConnectResult = {
  formId: string;
  questionId: string;
  prefillUrl: string;
  formUrl: string;
  title: string;
  description: string;
  added: boolean;
  questionCount: number;
  estimatedMinutes: number;
  /** Câu hỏi của form (dạng chung) để người đăng chọn câu bẫy. entry = parseInt(questionId, 16). */
  items: SchemaItem[];
};

type ApiQuestion = {
  questionId: string;
  required?: boolean;
  choiceQuestion?: { type?: string; options?: { value?: string; isOther?: boolean }[] };
  scaleQuestion?: { low?: number; high?: number };
  ratingQuestion?: { ratingScaleLevel?: number };
  rowQuestion?: { title?: string };
};
type ApiItem = {
  itemId: string;
  title?: string;
  questionItem?: { question?: ApiQuestion };
  questionGroupItem?: { questions?: ApiQuestion[]; grid?: { columns?: { type?: string; options?: { value?: string }[] } } };
};

const toEntry = (qid: string) => String(parseInt(qid, 16));

/** Đổi cấu trúc Forms API sang dạng chung (chỉ phần cần để chọn và chấm câu bẫy). */
function toSchemaItems(form: Form): SchemaItem[] {
  const out: SchemaItem[] = [];
  for (const raw of (form.items ?? []) as ApiItem[]) {
    if (CODE_TITLES.some((re) => re.test((raw.title ?? "").trim()))) continue;
    const q = raw.questionItem?.question;
    if (q?.choiceQuestion) {
      const t = q.choiceQuestion.type;
      out.push({
        id: raw.itemId, entry: toEntry(q.questionId), section: 0, title: raw.title ?? "", required: !!q.required,
        kind: t === "CHECKBOX" ? "checkbox" : t === "DROP_DOWN" ? "dropdown" : "radio",
        options: (q.choiceQuestion.options ?? []).map((o) => ({ label: o.isOther ? "Mục khác" : (o.value ?? ""), other: !!o.isOther })),
      });
    } else if (q?.scaleQuestion) {
      const lo = q.scaleQuestion.low ?? 1;
      const hi = q.scaleQuestion.high ?? 5;
      out.push({
        id: raw.itemId, entry: toEntry(q.questionId), section: 0, title: raw.title ?? "", required: !!q.required, kind: "scale",
        options: Array.from({ length: hi - lo + 1 }, (_, i) => ({ label: String(lo + i) })),
      });
    } else if (q?.ratingQuestion) {
      const n = q.ratingQuestion.ratingScaleLevel ?? 5;
      out.push({
        id: raw.itemId, entry: toEntry(q.questionId), section: 0, title: raw.title ?? "", required: !!q.required, kind: "rating",
        options: Array.from({ length: n }, (_, i) => ({ label: String(i + 1) })),
      });
    } else if (raw.questionGroupItem?.questions?.length) {
      const g = raw.questionGroupItem;
      out.push({
        id: raw.itemId, entry: null, section: 0, title: raw.title ?? "", required: false,
        kind: g.grid?.columns?.type === "CHECKBOX" ? "grid_checkbox" : "grid_radio",
        columns: (g.grid?.columns?.options ?? []).map((o) => o.value ?? ""),
        rows: (g.questions ?? []).map((r) => ({ entry: toEntry(r.questionId), label: r.rowQuestion?.title ?? "" })),
      });
    }
  }
  return out;
}

// Ước tính thời lượng từ loại câu hỏi (giây): trắc nghiệm 10, thang đo 8, trả lời ngắn 20, đoạn văn 45,
// lưới mỗi hàng 8, đoạn chữ hướng dẫn 5, cộng 30 giây mở đầu. Làm tròn lên, giới hạn 3–15 phút.
function estimate(form: Form): { questionCount: number; estimatedMinutes: number } {
  let sec = 30;
  let n = 0;
  for (const raw of form.items ?? []) {
    const i = raw as FormItem & {
      textItem?: unknown;
      questionGroupItem?: { questions?: unknown[] };
      questionItem?: { question?: { choiceQuestion?: unknown; scaleQuestion?: unknown; textQuestion?: { paragraph?: boolean } } };
    };
    if (CODE_TITLES.some((re) => re.test((i.title ?? "").trim()))) continue;
    const q = i.questionItem?.question;
    if (q) {
      n += 1;
      sec += q.textQuestion ? (q.textQuestion.paragraph ? 45 : 20) : q.scaleQuestion ? 8 : 10;
    } else if (i.questionGroupItem) {
      const rows = i.questionGroupItem.questions?.length ?? 1;
      n += rows;
      sec += rows * 8;
    } else if (i.textItem) {
      sec += 5;
    }
  }
  return { questionCount: n, estimatedMinutes: Math.min(15, Math.max(3, Math.ceil(sec / 60))) };
}

/** Đọc form, thêm câu Mã Fillback nếu chưa có, trả link điền sẵn có chữ CQCLCODE. */
export async function connectForm(formId: string): Promise<ConnectResult> {
  let form = await api<Form>(`forms/${formId}`);
  let questionId = findCodeQuestion(form);
  let added = false;
  if (!questionId) {
    await api(`forms/${formId}:batchUpdate`, {
      method: "POST",
      body: JSON.stringify({
        requests: [
          {
            createItem: {
              item: {
                title: CODE_TITLE,
                description: "Nếu bạn đến từ Fillback, mã đã được điền sẵn, vui lòng không xóa. Nếu không, hãy để trống.",
                questionItem: { question: { required: false, textQuestion: { paragraph: false } } },
              },
              location: { index: (form.items ?? []).length },
            },
          },
        ],
      }),
    });
    form = await api<Form>(`forms/${formId}`);
    questionId = findCodeQuestion(form);
    added = true;
  }
  if (!questionId) throw new Error("GOOGLE_API: không thêm được câu Mã Fillback");
  const problem = publishProblem(form);
  if (problem) throw new Error(problem);
  const entry = parseInt(questionId, 16);
  const formUrl = form.responderUri.split("?")[0];
  return {
    formId,
    questionId,
    prefillUrl: `${formUrl}?usp=pp_url&entry.${entry}=CQCLCODE`,
    formUrl,
    title: form.info.title ?? form.info.documentTitle ?? "",
    description: form.info.description ?? "",
    added,
    ...estimate(form),
    items: toSchemaItems(form),
  };
}

type FormResponse = { responseId: string; lastSubmittedTime: string; answers?: Record<string, { textAnswers?: { answers?: { value?: string }[] } }> };

/** Câu trả lời có mã, gửi sau mốc since (nếu có). answers theo entry (số thập phân) để chấm câu bẫy. */
export async function listCodes(
  formId: string,
  questionId: string,
  since?: string | null,
): Promise<{ code: string; submittedAt: string; answers: Answers }[]> {
  const out: { code: string; submittedAt: string; answers: Answers }[] = [];
  let pageToken: string | undefined;
  // Lùi 10 phút để không sót câu trả lời gửi sát lúc đọc lần trước
  const filter = since ? `timestamp >= ${new Date(new Date(since).getTime() - 10 * 60_000).toISOString()}` : undefined;
  do {
    const qs = new URLSearchParams({ pageSize: "500" });
    if (filter) qs.set("filter", filter);
    if (pageToken) qs.set("pageToken", pageToken);
    const data = await api<{ responses?: FormResponse[]; nextPageToken?: string }>(`forms/${formId}/responses?${qs}`);
    for (const r of data.responses ?? []) {
      const value = r.answers?.[questionId]?.textAnswers?.answers?.[0]?.value?.trim();
      if (!value) continue;
      const answers: Answers = {};
      for (const [qid, a] of Object.entries(r.answers ?? {})) {
        answers[toEntry(qid)] = (a.textAnswers?.answers ?? []).map((x) => x.value ?? "");
      }
      out.push({ code: value, submittedAt: r.lastSubmittedTime, answers });
    }
    pageToken = data.nextPageToken;
  } while (pageToken);
  return out;
}
