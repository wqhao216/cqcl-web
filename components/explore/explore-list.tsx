"use client";

// Batch FL1: danh sách "Hợp với bạn" ở trang Khám phá, kèm bộ lọc chạy ngay trên trình duyệt (vài chục form, không gọi
// lại máy chủ khi bấm). Lựa chọn lưu trên link (?q=…&loc=…&sap_xep=…) nên tải lại trang vẫn giữ. Ghi link bằng
// window.history.replaceState: không thêm mục lịch sử nên bấm Quay lại không bị kẹt.
// Batch FL1b (Hạo chốt 10/12): bỏ lọc theo chủ đề; gom sắp xếp và lọc vào MỘT nút "Lọc" bên phải ô tìm (menu thả
// xuống), không còn hàng chip tràn xuống. Chỉ giữ 4 lọc cơ bản: Gấp, Điền ngay trong app, Ngắn, Từ 2 xu. Bỏ lọc
// "Đã điền cho bạn" (dải "Có qua có lại" phía trên đã dẫn tới đúng danh sách đó). Link cũ có chu_de hay loc=da_dien:
// bỏ qua phần đó. Thẻ form vẫn hiện nhãn chủ đề (quản trị sửa ở /admin).
// Logic lọc, sắp xếp nằm ở lib/explore-filters.ts.
// Lọc chỉ là cách xem: không thêm, không ẩn form nào ngoài lựa chọn của người dùng. Thứ tự "Gợi ý" là thứ tự máy chủ trả.
// Ghi sự kiện explore_filter (fn_track) khi người dùng tự đổi lựa chọn: không gửi chữ tìm kiếm, chỉ gửi độ dài.
import Link from "next/link";
import { useSearchParams } from "next/navigation";
import { useEffect, useMemo, useRef, useState } from "react";
import { Icon, type IconName } from "@/components/brand/icons";
import { Button } from "@/components/ui/button";
import {
  DropdownMenu,
  DropdownMenuCheckboxItem,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuLabel,
  DropdownMenuRadioGroup,
  DropdownMenuRadioItem,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
} from "@/components/ui/dropdown-menu";
import { boostBonus, criteriaText, formatDate, lengthTier, rpc, type Criteria } from "@/lib/cqcl";
import { BOOST_LABEL } from "@/lib/boost";
import {
  CHIPS,
  DEFAULT_FILTER,
  SORTS,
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

/** Ô tìm và nút Lọc chỉ hiện khi có từ chừng này form trở lên. Ít hơn thì danh sách như cũ, không áp bộ lọc nào. */
const MIN_FOR_FILTERS = 4;
/** Chờ ngừng gõ rồi mới cập nhật link (lọc thì chạy ngay khi gõ). */
const URL_DELAY_TYPING = 300;
/** Chờ người dùng ngừng đổi lựa chọn rồi mới ghi sự kiện explore_filter. */
const TRACK_DELAY = 1500;

/** FL1b: 4 lọc cơ bản trong menu. */
const MENU_CHIPS = CHIPS.filter((c) => c.key !== "da_dien");
const MENU_KEYS = new Set<ChipKey>(MENU_CHIPS.map((c) => c.key));

const TINTS = ["bg-butter-soft", "bg-peri-soft", "bg-peach-soft"];
const ICONS: IconName[] = ["post", "explore", "forms"];

/** Bộ lọc đọc từ link, bỏ phần FL1b không còn dùng (chủ đề, "Đã điền cho bạn"). */
function readClean(sp: { get(name: string): string | null }): FilterState {
  const f = readFilter(sp);
  return { ...f, topic: null, chips: f.chips.filter((c) => MENU_KEYS.has(c)) };
}

/** Dạng chuẩn của một bộ lọc trên link (bỏ giá trị mặc định, bỏ tham số rác và tham số không còn dùng). */
function keyOf(sp: { get(name: string): string | null }): string {
  return writeFilter(readClean(sp));
}

export function ExploreList({ items, helpedMeIds, serverNow }: Props) {
  const searchParams = useSearchParams();
  const urlKey = keyOf(searchParams);

  const [filter, setFilter] = useState<FilterState>(() => readClean(searchParams));
  // Bộ lọc đang nằm trên link (do mình ghi hoặc do mình đã đọc). Link đổi từ bên ngoài (bấm "Khám phá" ở thanh bên
  // khi đang lọc, mở link có sẵn bộ lọc) thì đọc lại bộ lọc theo link. Next giữ state của trang khi chuyển trang
  // (Cache Components), nên không có bước này thì bộ lọc cũ còn nguyên dù link đã về /surveys.
  const [synced, setSynced] = useState(urlKey);
  const [seenUrl, setSeenUrl] = useState(urlKey);
  if (urlKey !== seenUrl) {
    setSeenUrl(urlKey);
    if (urlKey !== synced) {
      setSynced(urlKey);
      setFilter(readClean(searchParams));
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
  // Không có ô lọc thì không áp bộ lọc nào (kể cả bộ lọc còn trên link cũ), để không ẩn form mà không có nút gỡ.
  const active = showBar ? filter : DEFAULT_FILTER;
  const filtering = !isDefaultFilter(active);
  const shown = useMemo(() => applyFilters(rows, active, now), [rows, active, now]);
  const counts = useMemo(() => countAll(rows, now), [rows, now]);
  /** Số lựa chọn đang bật trong menu (lọc + sắp xếp khác Gợi ý), hiện trên nút Lọc. */
  const menuOn = filter.chips.length + (filter.sort !== "goi_y" ? 1 : 0);

  // Ghi bộ lọc lên link. Đổi lọc, sắp xếp: ghi ngay. Chỉ đổi chữ tìm: chờ ngừng gõ.
  // Dùng window.history.replaceState (Next 16 nối lệnh này vào router, useSearchParams vẫn cập nhật) thay cho
  // router.replace: router.replace tải lại phần máy chủ của trang (5 hàm database) mỗi lần bấm, và kết quả về chậm
  // có thể đè lên chữ đang gõ. replaceState không thêm mục lịch sử nên bấm Quay lại không bị kẹt.
  const nextKey = writeFilter(filter);
  useEffect(() => {
    if (!showBar || nextKey === synced) return;
    const onlyQ = writeFilter({ ...readClean(new URLSearchParams(synced)), q: "" }) === writeFilter({ ...filter, q: "" });
    const t = setTimeout(() => {
      setSynced(nextKey);
      // Đường dẫn hiện tại (trên trang Khám phá là /surveys), chỉ thay phần ?…
      const path = window.location.pathname;
      window.history.replaceState(null, "", nextKey ? `${path}?${nextKey}` : path);
    }, onlyQ ? URL_DELAY_TYPING : 0);
    return () => clearTimeout(t);
  }, [showBar, nextKey, synced, filter]);

  // Ghi sự kiện explore_filter khi người dùng tự đổi lựa chọn (không ghi lúc mở trang bằng link có sẵn bộ lọc).
  // topic luôn null từ FL1b (fn_track vẫn nhận khóa này).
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

  function update(next: Partial<FilterState>) {
    touched.current = true;
    setFilter((f) => ({ ...f, ...next }));
  }
  function toggleChip(c: ChipKey) {
    touched.current = true;
    setFilter((f) => ({ ...f, chips: f.chips.includes(c) ? f.chips.filter((x) => x !== c) : [...f.chips, c] }));
  }
  function reset() {
    setFilter(DEFAULT_FILTER);
  }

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
          <FilterMenu
            filter={filter}
            counts={counts.chips}
            menuOn={menuOn}
            onSort={(sort) => update({ sort })}
            onChip={toggleChip}
            onReset={() => update({ chips: [], sort: "goi_y" })}
          />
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
            <p className="t-sub c2">Bỏ bớt điều kiện lọc hoặc đổi chữ tìm.</p>
          </div>
          <Button variant="outline" size="sm" onClick={reset}>
            Xóa bộ lọc
          </Button>
        </div>
      )}
    </div>
  );
}

const MENU_ITEM = "min-h-10 cursor-pointer rounded-xl pr-3 text-sm";

/** FL1b: nút "Lọc" bên phải ô tìm. Menu gồm Sắp xếp (chọn 1) và Lọc (chọn nhiều, form phải thỏa tất cả). Chọn xong
 *  menu vẫn mở để chọn tiếp; bấm ra ngoài hoặc Esc thì đóng. */
function FilterMenu({
  filter,
  counts,
  menuOn,
  onSort,
  onChip,
  onReset,
}: {
  filter: FilterState;
  counts: Record<ChipKey, number>;
  menuOn: number;
  onSort: (s: SortKey) => void;
  onChip: (c: ChipKey) => void;
  onReset: () => void;
}) {
  return (
    <DropdownMenu modal={false}>
      <DropdownMenuTrigger asChild>
        <button
          type="button"
          aria-label={menuOn ? `Lọc và sắp xếp, đang bật ${menuOn}` : "Lọc và sắp xếp"}
          className={cn(
            "press inline-flex h-11 flex-none items-center gap-2 rounded-full border px-4 text-sm font-semibold outline-none focus-visible:ring-2 focus-visible:ring-ring",
            menuOn ? "border-foreground bg-card" : "border-border bg-card",
          )}
        >
          <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" aria-hidden>
            <path d="M4 6h10M18 6h2M4 12h4M12 12h8M4 18h12M20 18h0" />
            <circle cx="16" cy="6" r="2" />
            <circle cx="10" cy="12" r="2" />
            <circle cx="18" cy="18" r="2" />
          </svg>
          Lọc
          {menuOn > 0 && (
            <span className="flex h-5 min-w-5 items-center justify-center rounded-full bg-foreground px-1.5 text-xs font-bold text-white">
              {menuOn}
            </span>
          )}
        </button>
      </DropdownMenuTrigger>
      <DropdownMenuContent align="end" className="w-[min(17rem,calc(100vw-2rem))] rounded-2xl p-1.5">
        <DropdownMenuLabel className="px-3 pt-2 text-xs font-medium text-muted-foreground">Sắp xếp</DropdownMenuLabel>
        <DropdownMenuRadioGroup value={filter.sort} onValueChange={(v) => onSort(v as SortKey)}>
          {SORTS.map((s) => (
            <DropdownMenuRadioItem key={s.key} value={s.key} className={MENU_ITEM} onSelect={(e) => e.preventDefault()}>
              {s.label}
            </DropdownMenuRadioItem>
          ))}
        </DropdownMenuRadioGroup>
        <DropdownMenuSeparator />
        <DropdownMenuLabel className="px-3 pt-2 text-xs font-medium text-muted-foreground">Lọc</DropdownMenuLabel>
        {MENU_CHIPS.map((c) => {
          const on = filter.chips.includes(c.key);
          return (
            <DropdownMenuCheckboxItem
              key={c.key}
              checked={on}
              // Không còn form nào khớp thì khóa, trừ khi đang bật (để tắt được)
              disabled={!on && counts[c.key] === 0}
              onCheckedChange={() => onChip(c.key)}
              onSelect={(e) => e.preventDefault()}
              className={MENU_ITEM}
            >
              {c.key === "gap" && <span className="mr-1.5 h-2 w-2 flex-none rounded-full bg-warning" aria-hidden />}
              <span className="min-w-0 flex-1">{c.label}</span>
              <span className="ml-3 text-muted-foreground">{counts[c.key]}</span>
            </DropdownMenuCheckboxItem>
          );
        })}
        {menuOn > 0 && (
          <>
            <DropdownMenuSeparator />
            <DropdownMenuItem className={cn(MENU_ITEM, "px-3 font-semibold")} onSelect={onReset}>
              Bỏ lọc và sắp xếp
            </DropdownMenuItem>
          </>
        )}
      </DropdownMenuContent>
    </DropdownMenu>
  );
}

/** Thẻ form (chuyển từ app/(app)/surveys/page.tsx, giữ giao diện cũ). FL1 thêm "còn thiếu N lượt", nhãn Gấp, nhãn chủ đề.
 *  Batch BT1: form Gói Tăng tốc có dải nhãn "Tăng tốc" riêng ở đầu thẻ (không còn nằm chung cột với "+N xu" nữa,
 *  vì tiêu đề dài nhiều dòng sẽ đẩy nhãn đó trôi xuống giữa thẻ, trông tách rời). Viền vàng quanh thẻ để nhận ra
 *  ngay cả khi lướt nhanh. */
function SurveyRow({ row, i, now }: { row: Row; i: number; now: number }) {
  const s = row.src;
  const u = urgencyOf(row, now);
  return (
    <Link
      href={`/s/${s.share_slug}`}
      data-tour={i === 0 ? "form-dau-tien" : undefined}
      className={`press shadow-soft group flex flex-col gap-2 rounded-3xl bg-card p-3.5 pr-4 transition-shadow hover:shadow-md ${
        s.boosted ? "ring-2 ring-butter" : ""
      }`}
    >
      {s.boosted && (
        <span className="t-cap inline-flex w-fit items-center gap-1 rounded-full bg-foreground px-2.5 py-1 font-bold text-white">
          ⚡ {BOOST_LABEL}
        </span>
      )}
      <span className="flex items-center gap-3.5">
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
          <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" className="text-muted-foreground transition-transform group-hover:-translate-y-0.5 group-hover:translate-x-0.5" aria-hidden>
            <path d="M7 17L17 7M9 7h8v8" />
          </svg>
        </span>
      </span>
    </Link>
  );
}
