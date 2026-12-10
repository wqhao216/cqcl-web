"use client";

// Điền ngay trên Fillback: hiện lại Google Form trong app, gửi hộ câu trả lời về form gốc.
// Hỗ trợ: trả lời ngắn, đoạn văn, chọn 1, chọn nhiều, danh sách, thang điểm, đánh giá sao, lưới,
// ngày, giờ, nhiều phần, chuyển phần theo câu trả lời, ảnh trong câu hỏi và trong từng lựa chọn.
// Batch RL2: ảnh của phần 2 trở đi lấy lúc bấm "Tiếp" (máy chủ đi tới phần đó bằng câu trả lời của người điền,
// không gửi câu trả lời). Đang tải thì hiện khung chờ, không chặn nút Tiếp/Gửi. Không lấy được hay ảnh tải lỗi thì
// hiện thẻ "Hình của câu này chưa tải được" có nút thử lại. Mục video YouTube có link xem video.
import { useEffect, useMemo, useRef, useState } from "react";
import { Formi } from "@/components/brand/formi";
import { missingImage as hasMissingImage, withSectionImages, type Answers, type FormItem, type FormSchema, type QOption } from "@/lib/form-schema";
import { cn } from "@/lib/utils";

export type RelayResult = { result: string; reason?: string; answers?: Answers };

const input =
  "w-full rounded-2xl border border-input bg-card px-4 text-[15px] outline-none focus-visible:ring-2 focus-visible:ring-ring";

/** previewUrl: chế độ xem thử của người đăng — đọc form từ link, không gửi gì, trả câu trả lời qua onDone. */
export function RelayForm({
  surveyId,
  previewUrl,
  onDone,
  onLoaded,
}: {
  surveyId?: string;
  previewUrl?: string;
  onDone: (r: RelayResult) => void;
  /** Batch FM1: form đã tải xong (start-turn-panel xin chạy hướng dẫn "dien-ngay" lúc này) */
  onLoaded?: () => void;
}) {
  const [schema, setSchema] = useState<FormSchema | null>(null);
  const [loadError, setLoadError] = useState<string | null>(null);
  const [answers, setAnswers] = useState<Answers>({});
  const [other, setOther] = useState<Record<string, string>>({});
  const [history, setHistory] = useState<number[]>([0]);
  const [showErrors, setShowErrors] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  // Batch RL2: máy chủ có bật lấy ảnh phần sau không, và trạng thái tải ảnh theo phần
  const [imageSteps, setImageSteps] = useState(false);
  const [imageState, setImageState] = useState<Record<number, "loading" | "failed">>({});
  const [imageNote, setImageNote] = useState<string | null>(null);
  // Batch FM1: giữ hàm onLoaded mới nhất mà không tải lại form khi component cha vẽ lại
  const onLoadedRef = useRef(onLoaded);
  useEffect(() => {
    onLoadedRef.current = onLoaded;
  }, [onLoaded]);
  // Batch MB2: neo đầu form, và lý do cần cuộn. Chỉ cuộn sau khi bấm Tiếp hoặc Quay lại, không cuộn lúc form vừa tải.
  const rootRef = useRef<HTMLDivElement>(null);
  const scrollAfter = useRef<"next" | "back" | null>(null);

  useEffect(() => {
    let alive = true;
    const src = previewUrl
      ? `/api/form/preview?url=${encodeURIComponent(previewUrl)}`
      : `/api/form/relay?surveyId=${encodeURIComponent(surveyId ?? "")}`;
    fetch(src)
      .then(async (r) => {
        const d = await r.json();
        if (!alive) return;
        if (!r.ok) setLoadError(d.error ?? "Không tải được form.");
        else {
          setSchema(d.schema as FormSchema);
          setImageSteps(d.imageSteps === true);
          onLoadedRef.current?.();
        }
      })
      .catch(() => alive && setLoadError("Không tải được form. Bạn kiểm tra mạng rồi tải lại trang."));
    return () => {
      alive = false;
    };
  }, [surveyId, previewUrl]);

  const cur = history[history.length - 1];
  const items = useMemo(() => (schema ? schema.items.filter((i) => i.section === cur) : []), [schema, cur]);

  // Batch MB2: cuộn SAU khi phần mới đã vẽ xong.
  // Không có hàm dọn (cleanup) để chạy đúng cả khi React StrictMode chạy effect 2 lần lúc npm run dev:
  // jump() tự kiểm tra rootRef, component đã gỡ thì không làm gì.
  useEffect(() => {
    const why = scrollAfter.current;
    if (!why) return;
    scrollAfter.current = null;
    const phone = window.matchMedia("(max-width: 1023px)").matches;
    if (!phone) {
      // Máy tính: giữ đúng hành vi cũ, chỉ khi bấm Tiếp, cuộn mượt lên đầu trang
      if (why === "next") window.scrollTo({ top: 0, behavior: "smooth" });
      return;
    }
    // Điện thoại: đóng bàn phím trước, vì bàn phím đang mở làm khung nhìn đổi cỡ và cắt ngang lần cuộn
    const focused = document.activeElement;
    if (focused instanceof HTMLElement) focused.blur();
    const jump = () => {
      const el = rootRef.current;
      if (!el) return;
      // 72 = thanh đầu trang dính 64px (app/s/[slug] và khung app) + 8px khoảng thở
      const top = el.getBoundingClientRect().top + window.scrollY - 72;
      window.scrollTo({ top: Math.max(0, top), behavior: "auto" });
    };
    window.requestAnimationFrame(jump);
    // Bàn phím đóng xong khoảng 300ms sau: cuộn lại một lần nữa cho chắc
    window.setTimeout(jump, 350);
  }, [history]);

  if (loadError) {
    return (
      <div className="flex items-center gap-4 rounded-3xl bg-muted/60 p-4">
        <Formi state="sleep" size={64} className="flex-none" />
        <p className="t-sub">{loadError}</p>
      </div>
    );
  }
  if (!schema) {
    return <div className="h-64 animate-pulse rounded-3xl bg-muted" aria-busy="true" aria-label="Đang tải form" />;
  }

  const set = (entry: string, values: string[]) => setAnswers((a) => ({ ...a, [entry]: values }));

  function missingIn(list: FormItem[]): Set<string> {
    const miss = new Set<string>();
    for (const it of list) {
      if (!it.required) continue;
      if (it.rows) {
        if (it.rows.some((r) => !(answers[r.entry]?.length))) miss.add(it.id);
      } else if (it.entry) {
        const v = answers[it.entry] ?? [];
        if (!v.some((x) => x.trim())) miss.add(it.id);
        else if (v.includes("__other_option__") && !(other[it.entry] ?? "").trim()) miss.add(it.id);
      }
    }
    if (cur === 0 && schema!.askEmail && !(answers.emailAddress?.[0] ?? "").includes("@")) miss.add("emailAddress");
    return miss;
  }
  const missing = missingIn(items);

  // Phần tiếp theo: theo lựa chọn có "chuyển tới phần", rồi theo cài đặt cuối phần, mặc định phần kế. -1 = gửi.
  function nextSection(): number {
    for (const it of items) {
      if ((it.kind === "radio" || it.kind === "dropdown") && it.entry) {
        const v = answers[it.entry]?.[0];
        const opt = it.options?.find((o) => (o.other ? v === "__other_option__" : o.label === v));
        if (opt && opt.goTo !== null && opt.goTo !== undefined) return opt.goTo;
      }
    }
    const after = schema!.sections[cur + 1]?.goTo;
    if (after !== null && after !== undefined) return after;
    return cur + 1 < schema!.sections.length ? cur + 1 : -1;
  }
  const next = nextSection();

  /** Batch RL2: lấy ảnh của phần cuối trong path (đường đã đi). Một hàm cho cả xem thử và điền thật. */
  async function loadSectionImages(path: number[], replace = false) {
    const target = path[path.length - 1];
    setImageState((s) => ({ ...s, [target]: "loading" }));
    setImageNote(null);
    let ok = false;
    try {
      const res = await fetch(previewUrl ? "/api/form/preview/section-images" : "/api/form/relay/section-images", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ ...(previewUrl ? { url: previewUrl } : { surveyId }), answers, other, pages: path }),
      });
      const d = (await res.json().catch(() => ({}))) as { images?: Record<string, string[]>; error?: string };
      if (res.status === 429 && d.error) setImageNote(d.error);
      const images = d.images ?? {};
      if (res.ok && Object.keys(images).length && schema) {
        ok = true;
        setSchema((s) => (s ? withSectionImages(s, images, replace) : s));
        // Còn mục chờ ảnh trong phần này thì vẫn hiện thẻ thử lại cho mục đó
        const stillMissing = withSectionImages(schema, images, replace).items.some(
          (it) => it.section === target && hasMissingImage(it),
        );
        setImageState((st) => {
          const copy = { ...st };
          if (stillMissing) copy[target] = "failed";
          else delete copy[target];
          return copy;
        });
      }
    } catch {
      // mạng lỗi: hiện thẻ thử lại
    }
    if (!ok) setImageState((s) => ({ ...s, [target]: "failed" }));
  }

  async function submit() {
    if (previewUrl) {
      onDone({ result: "preview", answers });
      return;
    }
    setBusy(true);
    setError(null);
    try {
      const res = await fetch("/api/form/relay", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ surveyId, answers, other, pages: history }),
      });
      const d = await res.json();
      if (!res.ok) setError(d.error ?? "Chưa gửi được câu trả lời. Vui lòng thử lại.");
      else onDone(d as RelayResult);
    } catch {
      setError("Kết nối mạng không ổn định nên câu trả lời chưa được gửi. Vui lòng bấm gửi lại.");
    } finally {
      setBusy(false);
    }
  }

  function goNext() {
    if (missing.size) {
      setShowErrors(true);
      document.getElementById(`q-${[...missing][0]}`)?.scrollIntoView({ behavior: "smooth", block: "center" });
      return;
    }
    setShowErrors(false);
    if (next === -1) void submit();
    else {
      const path = [...history, next];
      setHistory(path);
      scrollAfter.current = "next"; // Batch MB2: cuộn trong useEffect sau khi phần mới đã vẽ
      // Batch RL2: hiện phần mới ngay, ảnh tải sau. Ảnh đã có thì không tải lại.
      const needs = schema!.items.some((it) => it.section === next && hasMissingImage(it));
      if (imageSteps && needs && imageState[next] !== "loading") void loadSectionImages(path);
    }
  }

  const section = schema.sections[cur];
  const total = schema.sections.length;

  return (
    // Batch FM1: neo của hướng dẫn "dien-ngay" (chỉ khi điền thật, không phải bản xem thử của người đăng)
    <div ref={rootRef} className="space-y-4" data-tour={previewUrl ? undefined : "dien-ngay-form"}>
      <div className="space-y-2">
        {total > 1 && (
          <div className="flex items-center gap-3">
            <div className="h-1.5 flex-1 overflow-hidden rounded-full bg-muted">
              <div className="h-full rounded-full bg-primary transition-all" style={{ width: `${((cur + 1) / total) * 100}%` }} />
            </div>
            <span className="t-cap c2">
              Phần {cur + 1}/{total}
            </span>
          </div>
        )}
        {cur === 0 ? (
          <>
            <p className="t-hl">{schema.title}</p>
            {schema.description && <p className="t-sub c2 whitespace-pre-line">{schema.description}</p>}
          </>
        ) : (
          <>
            {section?.title && <p className="t-hl">{section.title}</p>}
            {section?.description && <p className="t-sub c2 whitespace-pre-line">{section.description}</p>}
          </>
        )}
      </div>

      {cur === 0 && schema.askEmail && (
        <Card id="emailAddress" title="Email" required error={showErrors && missing.has("emailAddress")}>
          <input
            type="email"
            className={cn(input, "h-12")}
            value={answers.emailAddress?.[0] ?? ""}
            onChange={(e) => set("emailAddress", [e.target.value])}
            placeholder="email@example.com"
            autoComplete="email"
          />
        </Card>
      )}

      {items.map((it) => (
        <Question
          key={it.id}
          it={it}
          answers={answers}
          other={other}
          set={set}
          setOther={(e, v) => setOther((o) => ({ ...o, [e]: v }))}
          error={showErrors && missing.has(it.id)}
          viewUrl={`https://docs.google.com/forms/d/e/${schema.formId}/viewform`}
          section={cur}
          imageLoading={imageState[cur] === "loading"}
          imageNote={imageNote}
          onRetryImages={imageSteps && cur > 0 ? () => void loadSectionImages(history, true) : undefined}
        />
      ))}

      {error && (
        <p role="alert" className="t-sub rounded-2xl bg-destructive/10 px-4 py-3 text-destructive">
          {error}
        </p>
      )}

      <div className="flex flex-wrap items-center gap-2 pt-1">
        {history.length > 1 && (
          <button
            type="button"
            disabled={busy}
            onClick={() => {
              scrollAfter.current = "back"; // Batch MB2: điện thoại cũng lên đầu form khi quay lại phần trước
              setHistory((h) => h.slice(0, -1));
            }}
            className="press inline-flex h-12 items-center rounded-full border border-border bg-card px-6 text-[15px] font-semibold disabled:opacity-50"
          >
            Quay lại
          </button>
        )}
        <button
          type="button"
          disabled={busy}
          onClick={goNext}
          className="press inline-flex h-12 items-center rounded-full bg-primary px-7 text-[15px] font-semibold text-primary-foreground disabled:opacity-50"
        >
          {busy ? "Đang gửi..." : next === -1 ? (previewUrl ? "Gửi thử" : "Gửi câu trả lời") : "Tiếp"}
        </button>
        {showErrors && missing.size > 0 && <span className="t-foot text-destructive">Còn {missing.size} câu bắt buộc</span>}
      </div>
      <p className="t-cap c2">Câu trả lời được gửi thẳng về Google Form của người đăng. Fillback không lưu nội dung câu trả lời.</p>
    </div>
  );
}

/** Batch RL2: khung chờ trong lúc máy chủ lấy ảnh của phần này. Không chặn nút Tiếp/Gửi. */
function ImageLoading() {
  return (
    <div className="flex h-40 animate-pulse items-center justify-center rounded-2xl bg-muted" aria-busy="true">
      <span className="t-foot c2">Đang tải hình…</span>
    </div>
  );
}

/** Batch RL2: thẻ thay cho hình chưa tải được (lấy ảnh lỗi hoặc ảnh tải lỗi). Có nút thử lại tại chỗ. */
function ImageUnavailable({
  viewUrl,
  section,
  note,
  onRetry,
}: {
  viewUrl: string;
  section: number;
  note?: string | null;
  onRetry?: () => void;
}) {
  return (
    <div className="space-y-2 rounded-2xl bg-muted/60 px-4 py-3">
      <p className="t-foot font-semibold">Hình của câu này chưa tải được. Bạn vẫn trả lời bình thường.</p>
      {onRetry && (
        <button
          type="button"
          onClick={onRetry}
          className="press inline-flex h-9 items-center rounded-full border border-border bg-card px-4 text-[13px] font-semibold"
        >
          Thử tải lại hình
        </button>
      )}
      {note && <p className="t-foot text-destructive">{note}</p>}
      <p className="t-cap c2">
        {section > 0
          ? "Form gốc luôn mở từ phần 1; muốn xem hình ở phần này ở đó, bạn phải điền tới phần này và đừng bấm Gửi (câu trả lời gửi ở form gốc không có Mã Fillback nên không được tính xu). "
          : "Bạn có thể xem hình ở form gốc, nhưng đừng bấm Gửi ở đó (câu trả lời gửi ở form gốc không có Mã Fillback nên không được tính xu). "}
        <a href={viewUrl} target="_blank" rel="noopener noreferrer" className="font-semibold underline underline-offset-2">
          Mở form gốc
        </a>{" "}
        (mở ở phần 1).
      </p>
    </div>
  );
}

/** Ảnh trong form. Tải lỗi thì gọi onFail để hiện thẻ "Hình của câu này chưa tải được". */
function FormImage({ src, className, onFail }: { src: string; className: string; onFail: () => void }) {
  return (
    // eslint-disable-next-line @next/next/no-img-element
    <img src={src} alt="" referrerPolicy="no-referrer" loading="lazy" onError={onFail} className={className} />
  );
}

function Card({
  id,
  title,
  description,
  required,
  error,
  image,
  missingImage,
  imageLoading,
  imageNote,
  section = 0,
  onRetryImages,
  video,
  viewUrl,
  onImageFail,
  children,
}: {
  id: string;
  title: string;
  description?: string | null;
  required?: boolean;
  error?: boolean;
  image?: string | null;
  /** Có hình (câu hỏi hoặc lựa chọn) mà Fillback chưa hiện được */
  missingImage?: boolean;
  /** Đang lấy ảnh của phần này (Batch RL2): hiện khung chờ thay cho thẻ lỗi */
  imageLoading?: boolean;
  imageNote?: string | null;
  section?: number;
  onRetryImages?: () => void;
  video?: string | null;
  viewUrl?: string;
  onImageFail?: () => void;
  children?: React.ReactNode;
}) {
  return (
    <div id={`q-${id}`} className={cn("card-soft space-y-3 p-5", error && "ring-2 ring-destructive/60")}>
      <div className="space-y-1">
        <p className="text-[15px] font-bold leading-snug whitespace-pre-line">
          {title}
          {required && <span className="text-destructive"> *</span>}
        </p>
        {description && <p className="t-foot c2 whitespace-pre-line">{description}</p>}
      </div>
      {image && <FormImage src={image} onFail={() => onImageFail?.()} className="max-h-80 w-auto max-w-full rounded-2xl border border-border" />}
      {missingImage && imageLoading && <ImageLoading />}
      {missingImage && !imageLoading && viewUrl && (
        <ImageUnavailable viewUrl={viewUrl} section={section} note={imageNote} onRetry={onRetryImages} />
      )}
      {video && (
        <a
          href={`https://www.youtube.com/watch?v=${encodeURIComponent(video)}`}
          target="_blank"
          rel="noopener noreferrer"
          className="t-foot inline-flex font-semibold underline underline-offset-2"
        >
          Xem video trên YouTube
        </a>
      )}
      {children}
      {error && <p className="t-foot font-semibold text-destructive">Câu này bắt buộc</p>}
    </div>
  );
}

function Question({
  it,
  answers,
  other,
  set,
  setOther,
  error,
  viewUrl,
  section,
  imageLoading,
  imageNote,
  onRetryImages,
}: {
  it: FormItem;
  answers: Answers;
  other: Record<string, string>;
  set: (entry: string, v: string[]) => void;
  setOther: (entry: string, v: string) => void;
  error: boolean;
  viewUrl: string;
  section: number;
  imageLoading: boolean;
  imageNote: string | null;
  onRetryImages?: () => void;
}) {
  const e = it.entry ?? "";
  const v = answers[e] ?? [];
  // Ảnh tải lỗi (link hết hạn, mạng chặn): ẩn ảnh đó, hiện thẻ "Hình của câu này chưa tải được"
  const [failed, setFailed] = useState<Set<string>>(() => new Set());
  const fail = (src: string) => setFailed((f) => new Set(f).add(src));
  const shownImage = it.image && !failed.has(it.image) ? it.image : null;
  const optionImage = (o: QOption) => (o.image && !failed.has(o.image) ? o.image : null);
  const missingImage =
    it.image === "" ||
    (!!it.image && failed.has(it.image)) ||
    (it.options ?? []).some((o) => o.image === "" || (!!o.image && failed.has(o.image)));
  const common = {
    id: it.id,
    title: it.title,
    description: it.description,
    required: it.required,
    error,
    image: shownImage,
    missingImage,
    imageLoading,
    imageNote,
    section,
    // Thử lại: hiện lại ảnh đã lỗi và lấy link mới cho cả phần
    onRetryImages: onRetryImages
      ? () => {
          setFailed(new Set());
          onRetryImages();
        }
      : undefined,
    video: it.video,
    viewUrl,
    onImageFail: () => it.image && fail(it.image),
  };

  switch (it.kind) {
    case "text":
    case "image":
    case "video":
      return (
        <Card {...common} required={false} error={false}>
          {it.kind === "video" && !it.video && <p className="t-foot c2">Câu này có video trong form gốc.</p>}
        </Card>
      );
    case "short":
      return (
        <Card {...common}>
          <input className={cn(input, "h-12")} value={v[0] ?? ""} onChange={(x) => set(e, [x.target.value])} placeholder="Câu trả lời của bạn" />
        </Card>
      );
    case "paragraph":
      return (
        <Card {...common}>
          <textarea className={cn(input, "py-3")} rows={4} value={v[0] ?? ""} onChange={(x) => set(e, [x.target.value])} placeholder="Câu trả lời của bạn" />
        </Card>
      );
    case "radio":
    case "checkbox": {
      const multi = it.kind === "checkbox";
      return (
        <Card {...common}>
          <div className="space-y-2" role={multi ? "group" : "radiogroup"} aria-label={it.title}>
            {it.options?.map((o) => {
              const value = o.other ? "__other_option__" : o.label;
              const on = v.includes(value);
              return (
                <div key={value} className="space-y-2">
                  <button
                    type="button"
                    role={multi ? "checkbox" : "radio"}
                    aria-checked={on}
                    onClick={() => set(e, multi ? (on ? v.filter((x) => x !== value) : [...v, value]) : on && !it.required ? [] : [value])}
                    className={cn(
                      "press flex w-full items-center gap-3 rounded-2xl border px-4 py-3 text-left text-[15px] transition-colors",
                      on ? "border-primary bg-peri-soft" : "border-border bg-card",
                    )}
                  >
                    <span
                      className={cn(
                        "flex h-5 w-5 flex-none items-center justify-center border-2",
                        multi ? "rounded-md" : "rounded-full",
                        on ? "border-primary bg-primary text-primary-foreground" : "border-muted-foreground/40",
                      )}
                      aria-hidden
                    >
                      {on && (multi ? "✓" : <span className="h-2 w-2 rounded-full bg-primary-foreground" />)}
                    </span>
                    <span className="min-w-0 space-y-2">
                      <span className="block">{o.label}</span>
                      {/* Batch RL1: ảnh của lựa chọn nằm trong nút, bấm vào ảnh vẫn chọn được */}
                      {optionImage(o) && (
                        <FormImage
                          src={optionImage(o)!}
                          onFail={() => o.image && fail(o.image)}
                          className="block max-h-48 w-auto max-w-full rounded-xl border border-border"
                        />
                      )}
                    </span>
                  </button>
                  {o.other && on && (
                    <input className={cn(input, "h-11")} value={other[e] ?? ""} onChange={(x) => setOther(e, x.target.value)} placeholder="Ghi rõ…" />
                  )}
                </div>
              );
            })}
          </div>
        </Card>
      );
    }
    case "dropdown":
      return (
        <Card {...common}>
          <select className={cn(input, "h-12")} value={v[0] ?? ""} onChange={(x) => set(e, x.target.value ? [x.target.value] : [])}>
            <option value="">Chọn</option>
            {it.options?.map((o) => (
              <option key={o.label} value={o.label}>
                {o.label}
              </option>
            ))}
          </select>
        </Card>
      );
    case "scale":
    case "rating":
      return (
        <Card {...common}>
          <div className="space-y-2">
            <div className="flex flex-wrap gap-2" role="radiogroup" aria-label={it.title}>
              {it.options?.map((o, i) => {
                const on = it.kind === "rating" ? v[0] !== undefined && Number(o.label) <= Number(v[0]) : v[0] === o.label;
                return (
                  <button
                    key={o.label}
                    type="button"
                    role="radio"
                    aria-checked={v[0] === o.label}
                    aria-label={o.label}
                    onClick={() => set(e, [o.label])}
                    className={cn(
                      "press flex h-11 min-w-11 items-center justify-center rounded-full border px-3 text-[15px] font-bold",
                      on ? "border-primary bg-primary text-primary-foreground" : "border-border bg-card",
                    )}
                  >
                    {it.kind === "rating" ? "★" : o.label || i + 1}
                  </button>
                );
              })}
            </div>
            {(it.scale?.minLabel || it.scale?.maxLabel) && (
              <div className="t-cap c2 flex justify-between">
                <span>{it.scale?.minLabel}</span>
                <span>{it.scale?.maxLabel}</span>
              </div>
            )}
          </div>
        </Card>
      );
    case "grid_radio":
    case "grid_checkbox": {
      const multi = it.kind === "grid_checkbox";
      return (
        <Card {...common}>
          <div className="-mx-1 overflow-x-auto">
            <table className="w-full min-w-[420px] border-separate border-spacing-y-1 text-sm">
              <thead>
                <tr>
                  <th />
                  {it.columns?.map((c) => (
                    <th key={c} className="t-cap px-1 pb-1 text-center font-semibold c2">
                      {c}
                    </th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {it.rows?.map((r) => {
                  const rv = answers[r.entry] ?? [];
                  return (
                    <tr key={r.entry} className="bg-muted/50">
                      <td className="rounded-l-xl px-3 py-2 font-medium">{r.label}</td>
                      {it.columns?.map((c, ci) => {
                        const on = rv.includes(c);
                        return (
                          <td key={c} className={cn("px-1 py-2 text-center", ci === (it.columns?.length ?? 0) - 1 && "rounded-r-xl")}>
                            <button
                              type="button"
                              role={multi ? "checkbox" : "radio"}
                              aria-checked={on}
                              aria-label={`${r.label}: ${c}`}
                              onClick={() => set(r.entry, multi ? (on ? rv.filter((x) => x !== c) : [...rv, c]) : [c])}
                              className={cn(
                                "inline-flex h-6 w-6 items-center justify-center border-2",
                                multi ? "rounded-md" : "rounded-full",
                                on ? "border-primary bg-primary text-primary-foreground" : "border-muted-foreground/40 bg-card",
                              )}
                            >
                              {on && (multi ? "✓" : <span className="h-2 w-2 rounded-full bg-primary-foreground" />)}
                            </button>
                          </td>
                        );
                      })}
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        </Card>
      );
    }
    case "date":
      return (
        <Card {...common}>
          <input
            type={it.date?.time ? "datetime-local" : "date"}
            className={cn(input, "h-12")}
            value={v[0] ?? ""}
            onChange={(x) => set(e, [x.target.value])}
          />
        </Card>
      );
    case "time":
      return (
        <Card {...common}>
          <input type="time" className={cn(input, "h-12")} value={v[0] ?? ""} onChange={(x) => set(e, [x.target.value])} />
        </Card>
      );
    default:
      return (
        <Card {...common} required={false} error={false}>
          <p className="t-foot c2">Fillback chưa hiển thị được loại câu này.</p>
        </Card>
      );
  }
}
