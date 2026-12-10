"use client";

// Batch FL1: danh sách "Hợp với bạn" ở trang Khám phá, kèm bộ lọc chạy ngay trên trình duyệt (vài chục form, không gọi
// lại máy chủ khi bấm). Lựa chọn lưu trên link (?q=…&chu_de=…&loc=…&sap_xep=…) nên tải lại trang vẫn giữ. Ghi link bằng
// window.history.replaceState: không thêm mục lịch sử nên bấm Quay lại không bị kẹt.
// Logic lọc, sắp xếp, đoán chủ đề nằm ở lib/explore-filters.ts.
// Lọc chỉ là cách xem: không thêm, không ẩn form nào ngoài lựa chọn của người dùng. Thứ tự "Gợi ý" là thứ tự máy chủ trả.
// Ghi sự kiện explore_filter (fn_track) khi người dùng tự đổi lựa chọn: không gửi chữ tìm kiếm, chỉ gửi độ dài.
import Link from "next/link";
import { useSearchParams } from "next/navigation";
import { useEffect, useMemo, useRef, useState } from "react";
import { Icon, type IconName } from "@/components/brand/icons";
import { Button } from "@/components/ui/button";
import { boostBonus, criteriaText, formatDate, lengthTier, rpc, type Criteria } from "@/lib/cqcl";
import { BOOST_LABEL } from "@/lib/boost";
import {
  CHIPS,
  DEFAULT_FILTER,
  SORTS,
  TOPICS,
  TOPIC_LABEL,
  applyFilters,
  countAll,
  isDefaultFilter,
  readFilter,
  topicOf,
  urgencyOf,
  writeFilter,
  type ChipKey,
  type FilterItem,
  type FilterState,
  type SortKey,
  type TopicKey,
} from "@/lib/explore-filters";
import { createClient } from "@/lib/supabase/client";
import { cn } from "@/lib/utils";

export type ExploreItem = {
  id: string;
  share_slug: string;
  title: string;
  objective: string | null;
  minutes: number;
  points: number;
  target_criteria: Criteria;
  deadline: string | null;
  boosted?: boolean;
  fill_mode?: "link" | "relay";
  topic?: string | null;
  turns_needed?: number | null;
  filled?: number | null;
  accepted?: number | null;
};

type Props = { items: ExploreItem[]; helpedMeIds: string[]; serverNow: number };

type Row = FilterItem & { src: ExploreItem };

/** Thanh lọc chỉ hiện khi có từ chừng này form trở lên. Ít hơn thì danh sách như cũ, không áp bộ lọc nào. */
const MIN_FOR_FILTERS = 4;
/** Chờ ngừng gõ rồi mới cập nhật link (lọc thì chạy ngay khi gõ). */
const URL_DELAY_TYPING = 300;
/** Chờ người dùng ngừng đổi lựa chọn rồi mới ghi sự kiện explore_filter. */
const TRACK_DELAY = 1500;

const TINTS = ["bg-butter-soft", "bg-peri-soft", "bg-peach-soft"];
const ICONS: IconName[] = ["post", "explore", "forms"];

/** Dạng chuẩn của một bộ lọc trên link (bỏ giá trị mặc định, bỏ tham số rác). */
function keyOf(sp: { get(name: string): string | null }): string {
  return writeFilter(readFilter(sp));
}

export function ExploreList({ items, helpedMeIds, serverNow }: Props) {
  const searchParams = useSearchParams();
  const urlKey = keyOf(searchParams);

  const [filter, setFilter] = useState<FilterState>(() => readFilter(searchParams));
  // Bộ lọc đang nằm trên link (do mình ghi hoặc do mình đã đọc). Link đổi từ bên ngoài (bấm "Khám phá" ở thanh bên
  // khi đang lọc, mở link có sẵn bộ lọc) thì đọc lại bộ lọc theo link. Next giữ state của trang khi chuyển trang
  // (Cache Components), nên không có bước này thì bộ lọc cũ còn nguyên dù link đã về /surveys.
  const [synced, setSynced] = useState(urlKey);
  const [seenUrl, setSeenUrl] = useState(urlKey);
  if (urlKey !== seenUrl) {
    setSeenUrl(urlKey);
    if (urlKey !== synced) {
      setSynced(urlKey);
      setFilter(readFilter(searchParams));
    }
  }

  // Lần vẽ đầu dùng giờ của máy chủ để HTML máy chủ và trình duyệt khớp nhau; sau đó dùng giờ máy, cập nhật mỗi phút.
  const [now, setNow] = useState(serverNow);
  useEffect(() => {
    const tick = () => setNow(Date.now());
    const first = setTimeout(tick, 0);
    const every = setInterval(tick, 60_000);
    return () => {
      clearTimeout(first);
      clearInterval(every);
    };
  }, []);

  const rows: Row[] = useMemo(() => {
    const helped = new Set(helpedMeIds);
    return items.map((s) => ({
      id: s.id,
      title: s.title,
      objective: s.objective,
      minutes: s.minutes,
      xu: s.points + (s.boosted ? boostBonus(s.points) : 0),
      deadline: s.deadline,
      fill_mode: s.fill_mode ?? null,
      topic: s.topic ?? null,
      turns_needed: s.turns_needed ?? null,
      filled: s.filled ?? null,
      helpedMe: helped.has(s.id),
      src: s,
    }));
  }, [items, helpedMeIds]);

  const showBar = rows.length >= MIN_FOR_FILTERS;
  // Không có thanh lọc thì không áp bộ lọc nào (kể cả bộ lọc còn trên link cũ), để không ẩn form mà không có nút gỡ.
  const active = showBar ? filter : DEFAULT_FILTER;
  const filtering = !isDefaultFilter(active);
  const shown = useMemo(() => applyFilters(rows, active, now), [rows, active, now]);
  const counts = useMemo(() => countAll(rows, now), [rows, now]);

  // Ghi bộ lọc lên link. Đổi chip, chủ đề, sắp xếp: ghi ngay. Chỉ đổi chữ tìm: chờ ngừng gõ.
  // Dùng window.history.replaceState (Next 16 nối lệnh này vào router, useSearchParams vẫn cập nhật) thay cho
  // router.replace: router.replace tải lại phần máy chủ của trang (5 hàm database) mỗi lần bấm, và kết quả về chậm
  // có thể đè lên chữ đang gõ. replaceState không thêm mục lịch sử nên bấm Quay lại không bị kẹt.
  const nextKey = writeFilter(filter);
  useEffect(() => {
    if (!showBar || nextKey === synced) return;
    const onlyQ = writeFilter({ ...readFilter(new URLSearchParams(synced)), q: "" }) === writeFilter({ ...filter, q: "" });
    const t = setTimeout(() => {
      setSynced(nextKey);
      // Đường dẫn hiện tại (trên trang Khám phá là /surveys), chỉ thay phần ?…
      const path = window.location.pathname;
      window.history.replaceState(null, "", nextKey ? `${path}?${nextKey}` : path);
    }, onlyQ ? URL_DELAY_TYPING : 0);
    return () => clearTimeout(t);
  }, [showBar, nextKey, synced, filter]);

  // Ghi sự kiện explore_filter khi người dùng tự đổi lựa chọn (không ghi lúc mở trang bằng link có sẵn bộ lọc).
  const touched = useRef(false);
  const lastSent = useRef("");
  useEffect(() => {
    if (!touched.current || isDefaultFilter(active)) return;
    const props = {
      topic: active.topic,
      chips: active.chips,
      sort: active.sort,
      q_len: active.q.trim().length,
      shown: shown.length,
      total: rows.length,
    };
    const key = JSON.stringify(props);
    if (key === lastSent.current) return;
    const t = setTimeout(() => {
      lastSent.current = key;
      // Đo lường không được làm hỏng trang (ví dụ database chưa chạy migration FL1): lỗi thì bỏ qua
      rpc(createClient(), "fn_track", { p_name: "explore_filter", p_survey_id: null, p_props: props }).catch(() => {});
    }, TRACK_DELAY);
    return () => clearTimeout(t);
  }, [active, shown.length, rows.length]);

  // Hàng chip cuộn ngang trên điện thoại: chip đang bật nằm khuất (mở link có sẵn chủ đề "Khác", bấm chip ở mép màn)
  // thì cuộn NGANG trong hàng cho chip hiện ra. Không cuộn trang.
  const chipRow = useRef<HTMLDivElement>(null);
  const topicRow = useRef<HTMLDivElement>(null);
  const chipsKey = filter.chips.join(",");
  useEffect(() => revealPressed(chipRow.current), [chipsKey, showBar]);
  useEffect(() => revealPressed(topicRow.current), [filter.topic, showBar]);

  function update(next: Partial<FilterState>) {
    touched.current = true;
    setFilter((f) => ({ ...f, ...next }));
  }
  function toggleChip(c: ChipKey) {
    touched.current = true;
    setFilter((f) => ({ ...f, chips: f.chips.includes(c) ? f.chips.filter((x) => x !== c) : [...f.chips, c] }));
  }
  function pickTopic(t: TopicKey | null) {
    touched.current = true;
    setFilter((f) => ({ ...f, topic: t === null || f.topic === t ? null : t }));
  }
  function reset() {
    setFilter(DEFAULT_FILTER);
  }

  // Chủ đề có ít nhất 1 form, nhiều form trước, "Khác" luôn cuối. Chủ đề đang chọn mà không còn form vẫn hiện để gỡ được.
  const topicList = TOPICS.filter((t) => (counts.topics.get(t.key) ?? 0) > 0 || filter.topic === t.key).sort((a, b) => {
    if (a.key === "khac" || b.key === "khac") return a.key === "khac" ? 1 : -1;
    return (counts.topics.get(b.key) ?? 0) - (counts.topics.get(a.key) ?? 0);
  });
  const chipList = CHIPS.filter((c) => counts.chips[c.key] > 0 || filter.chips.includes(c.key));

  return (
    <div className="space-y-3">
      <div className="flex items-baseline justify-between gap-3">
        <h2 className="t-t2">Hợp với bạn</h2>
        <span className="flex flex-none items-baseline gap-3">
          <span className="t-foot c2">{filtering ? `${shown.length}/${rows.length} form` : `${rows.length} form`}</span>
          {filtering && (
            <button type="button" onClick={reset} className="text-sm font-semibold underline-offset-2 hover:underline">
              Xóa bộ lọc
            </button>
          )}
        </span>
      </div>

      {showBar && (
        <div className="space-y-2.5">
          <div className="flex items-center gap-2">
            <div className="relative min-w-0 flex-1">
              <svg
                width="18"
                height="18"
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                strokeWidth="2"
                strokeLinecap="round"
                strokeLinejoin="round"
                className="pointer-events-none absolute left-3 top-1/2 -translate-y-1/2 text-muted-foreground"
                aria-hidden
              >
                <circle cx="11" cy="11" r="7" />
                <path d="M20 20l-3.5-3.5" />
              </svg>
              <input
                type="search"
                enterKeyHint="search"
                value={filter.q}
                maxLength={80}
                onChange={(e) => update({ q: e.target.value })}
                placeholder="Tìm theo tên form"
                aria-label="Tìm form theo tên"
                className={cn(
                  "h-11 w-full rounded-full border border-border bg-card pl-9 text-[15px] outline-none focus-visible:ring-2 focus-visible:ring-ring [&::-webkit-search-cancel-button]:hidden [&::-webkit-search-decoration]:hidden",
                  // Chừa chỗ cho nút × chỉ khi có chữ, để chữ gợi ý không bị cắt ở màn 360px
                  filter.q ? "pr-10" : "pr-3",
                )}
              />
              {filter.q && (
                <button
                  type="button"
                  onClick={() => update({ q: "" })}
                  aria-label="Xóa ô tìm"
                  className="absolute right-1 top-1/2 flex h-9 w-9 -translate-y-1/2 items-center justify-center rounded-full text-muted-foreground outline-none hover:bg-muted focus-visible:ring-2 focus-visible:ring-ring"
                >
                  <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" aria-hidden>
                    <path d="M6 6l12 12M18 6L6 18" />
                  </svg>
                </button>
              )}
            </div>
            <div className="relative flex-none">
              <select
                value={filter.sort}
                onChange={(e) => update({ sort: e.target.value as SortKey })}
                aria-label="Sắp xếp"
                className="h-11 max-w-[9.5rem] appearance-none truncate rounded-full border border-border bg-card pl-3.5 pr-7 text-sm font-semibold outline-none focus-visible:ring-2 focus-visible:ring-ring min-[400px]:max-w-none min-[400px]:pl-4 min-[400px]:pr-8"
              >
                {SORTS.map((s) => (
                  <option key={s.key} value={s.key}>
                    {s.label}
                  </option>
                ))}
              </select>
              <svg
                width="14"
                height="14"
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                strokeWidth="2.4"
                strokeLinecap="round"
                strokeLinejoin="round"
                className="pointer-events-none absolute right-2.5 top-1/2 -translate-y-1/2 min-[400px]:right-3"
                aria-hidden
              >
                <path d="M6 9l6 6 6-6" />
              </svg>
            </div>
          </div>

          {chipList.length > 0 && (
            <div ref={chipRow} role="group" aria-label="Lọc nhanh" className="no-scrollbar flex gap-2 overflow-x-auto pb-1 lg:flex-wrap lg:overflow-visible">
              {chipList.map((c) => {
                const on = filter.chips.includes(c.key);
                return (
                  <button
                    key={c.key}
                    type="button"
                    aria-pressed={on}
                    onClick={() => toggleChip(c.key)}
                    className={cn(
                      "press inline-flex h-9 flex-none items-center gap-1.5 whitespace-nowrap rounded-full border px-3.5 text-sm font-semibold outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-peri",
                      on ? "border-foreground bg-foreground text-white" : "border-border bg-card",
                    )}
                  >
                    {c.key === "gap" && <span className="h-2 w-2 rounded-full bg-warning" aria-hidden />}
                    {c.label}
                    <span className={cn("font-medium", on ? "text-white/70" : "text-muted-foreground")}>· {counts.chips[c.key]}</span>
                  </button>
                );
              })}
            </div>
          )}

          <div ref={topicRow} role="group" aria-label="Chủ đề" className="no-scrollbar flex gap-2 overflow-x-auto pb-1 lg:flex-wrap lg:overflow-visible">
            <TopicChip on={filter.topic === null} onClick={() => pickTopic(null)} label="Tất cả chủ đề" />
            {topicList.map((t) => (
              <TopicChip
                key={t.key}
                on={filter.topic === t.key}
                onClick={() => pickTopic(t.key)}
                label={t.label}
                count={counts.topics.get(t.key) ?? 0}
              />
            ))}
          </div>
        </div>
      )}

      {shown.length ? (
        <div className="grid grid-cols-1 gap-3 lg:grid-cols-2">
          {shown.map((r, i) => (
            <SurveyRow key={r.id} row={r} i={i} now={now} />
          ))}
        </div>
      ) : (
        <div className="shadow-soft flex flex-col items-center gap-3 rounded-3xl bg-card px-6 py-10 text-center">
          <div className="space-y-1">
            <p className="t-hl">Không có form khớp bộ lọc</p>
            <p className="t-sub c2">Bỏ bớt điều kiện hoặc chọn chủ đề khác.</p>
          </div>
          <Button variant="outline" size="sm" onClick={reset}>
            Xóa bộ lọc
          </Button>
        </div>
      )}
    </div>
  );
}

/** Cuộn ngang hàng chip cho chip đang bật cuối cùng nằm trọn trong tầm nhìn. Hàng không tràn (máy tính) thì không làm gì. */
function revealPressed(row: HTMLElement | null) {
  if (!row || row.scrollWidth <= row.clientWidth) return;
  const pressed = row.querySelectorAll<HTMLElement>('[aria-pressed="true"]');
  const on = pressed[pressed.length - 1];
  if (!on) return;
  const r = row.getBoundingClientRect();
  const b = on.getBoundingClientRect();
  if (b.left < r.left) row.scrollLeft -= r.left - b.left + 16;
  else if (b.right > r.right) row.scrollLeft += b.right - r.right + 16;
}

function TopicChip({ on, onClick, label, count }: { on: boolean; onClick: () => void; label: string; count?: number }) {
  return (
    <button
      type="button"
      aria-pressed={on}
      onClick={onClick}
      className={cn(
        "press inline-flex h-9 flex-none items-center gap-1.5 whitespace-nowrap rounded-full border px-3.5 text-sm font-semibold outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-peri",
        on ? "border-peri bg-peri-soft" : "border-border bg-card",
      )}
    >
      {label}
      {count !== undefined && <span className="font-medium text-muted-foreground">· {count}</span>}
    </button>
  );
}

/** Thẻ form (chuyển từ app/(app)/surveys/page.tsx, giữ giao diện cũ). FL1 thêm "còn thiếu N lượt", nhãn Gấp, nhãn chủ đề. */
function SurveyRow({ row, i, now }: { row: Row; i: number; now: number }) {
  const s = row.src;
  const u = urgencyOf(row, now);
  return (
    <Link
      href={`/s/${s.share_slug}`}
      data-tour={i === 0 ? "form-dau-tien" : undefined}
      className="press shadow-soft group flex items-center gap-3.5 rounded-3xl bg-card p-3.5 pr-4 transition-shadow hover:shadow-md"
    >
      <span className={`flex h-12 w-12 flex-none items-center justify-center rounded-full ${TINTS[i % 3]}`}>
        <Icon name={ICONS[i % 3]} size={22} />
      </span>
      <span className="min-w-0 flex-1 space-y-0.5">
        <span className="line-clamp-2 block text-[15px] font-bold leading-snug">{s.title}</span>
        <span className="t-foot c2 block truncate">
          Form {lengthTier(s.minutes).name.toLowerCase()} · {s.minutes} phút · {criteriaText(s.target_criteria)}
        </span>
        <span className="t-foot c2 block">
          Hạn {formatDate(s.deadline)}
          {/* Batch FM1: ghi rõ cách điền */}
          {s.fill_mode === "relay" ? <span className="font-semibold text-success"> · điền ngay trong app</span> : " · mở form gốc"}
          {u.missing != null && u.missing > 0 && <> · còn thiếu {u.missing} lượt</>}
        </span>
        <span className="flex flex-wrap gap-1.5 pt-1">
          {u.urgent && (
            <span className="t-cap inline-flex items-center gap-1 rounded-full bg-warning-soft px-2.5 py-0.5">
              <span className="h-1.5 w-1.5 rounded-full bg-warning" aria-hidden />
              Gấp
            </span>
          )}
          <span className="t-cap rounded-full bg-muted px-2.5 py-0.5">{TOPIC_LABEL[topicOf(row)]}</span>
          {row.helpedMe && <span className="t-cap rounded-full bg-peach-soft px-2.5 py-0.5">Đã điền cho bạn</span>}
        </span>
      </span>
      <span className="flex flex-none flex-col items-end gap-2">
        <span className={`rounded-full px-2.5 py-1 text-[13px] font-extrabold ${s.boosted ? "bg-butter" : "bg-butter-soft"}`}>
          +{row.xu} xu
        </span>
        {s.boosted && <span className="t-cap whitespace-nowrap rounded-full bg-foreground px-2 py-0.5 text-white">⚡ {BOOST_LABEL}</span>}
        <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" className="text-muted-foreground transition-transform group-hover:-translate-y-0.5 group-hover:translate-x-0.5" aria-hidden>
          <path d="M7 17L17 7M9 7h8v8" />
        </svg>
      </span>
    </Link>
  );
}
