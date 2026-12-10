// Batch FL1: kiểm tra lib/explore-filters.ts (đoán chủ đề, độ gấp, lọc, sắp xếp, đọc và ghi link).
// Chạy: node scripts/check-explore-filters.mjs   (Node 22.18 trở lên đọc thẳng file .ts chỉ có import type)
// Đạt: in "Tất cả đạt" và thoát mã 0. Không đạt: in dòng SAI và thoát mã 1.
import {
  guessTopic, urgencyOf, applyFilters, countAll, readFilter, writeFilter, isDefaultFilter, DEFAULT_FILTER,
} from "../lib/explore-filters.ts";

let bad = 0;
function check(name, got, want) {
  const ok = JSON.stringify(got) === JSON.stringify(want);
  if (!ok) {
    bad++;
    console.log(`SAI  ${name}\n     được: ${JSON.stringify(got)}\n     cần:  ${JSON.stringify(want)}`);
  }
}

// 1. Đoán chủ đề (tên form mẫu, viết lại theo kiểu form thật trên Khám phá)
const topicCases = [
  ["Ý kiến về bình giữ nhiệt: tiêu dùng bền vững và sản phẩm từ trấu", "mua_sam"],
  ["TÁC ĐỘNG CỦA QUẢNG CÁO AI TỚI XU HƯỚNG TIÊU DÙNG TRÊN SÀN THƯƠNG MẠI ĐIỆN TỬ", "mua_sam"],
  ["Dịch vụ mua trước trả sau (BNPL) và ý định mua sắm trực tuyến của Gen Z", "mua_sam"],
  ["AI và định hướng nghề nghiệp của học sinh lớp 11-12", "hoc_tap"],
  ["QUESTIONNAIRE SURVEY - RESEARCH THESIS", "khac"],
  ["Nhận thức giới trẻ với sản phẩm trang trí có hình thần tượng, nhân vật yêu thích", "giai_tri"],
  ["Yếu tố ảnh hưởng ý định chi tiền bình chọn idol", "giai_tri"],
  ["Tâm lý sưu tầm và hành vi mua sắm ấn phẩm độc quyền", "mua_sam"],
  ["Sẵn lòng chi trả cho sự kiện âm nhạc giải trí nội địa", "giai_tri"],
  ["Nhu cầu dịch vụ truyền thông của cửa hàng kinh doanh nhỏ", "kinh_doanh"],
  ["Thói quen tài chính cá nhân của sinh viên", "tai_chinh"],
  ["Ai cũng cần ngủ đủ: khảo sát giấc ngủ sinh viên", "suc_khoe"],
  ["Sinh viên dùng A.I. để làm bài tập", "cong_nghe"],
  ["Khảo sát ứng dụng ChatGPT trong học tập", "cong_nghe"],
  ["Tài xế công nghệ và thu nhập", "cong_nghe"],
  ["Mức độ hài lòng với căn tin trường", "khac"],
  ["", "khac"],
];
for (const [title, want] of topicCases) check(`chủ đề: ${title || "(trống)"}`, guessTopic(title, null), want);
check("mục tiêu cộng điểm khi tên không rõ", guessTopic("Khảo sát nhanh", "Tìm hiểu thói quen mua sắm trên Shopee"), "mua_sam");

// 2. Độ gấp
const NOW = Date.parse("2026-12-10T10:00:00Z");
const h = (n) => new Date(NOW + n * 3_600_000).toISOString();
const base = { id: "x", title: "t", objective: null, minutes: 5, xu: 1, fill_mode: "link", turns_needed: 20, filled: 0 };
check("hạn 10 giờ, thiếu lượt → gấp", urgencyOf({ ...base, deadline: h(10) }, NOW).urgent, true);
check("hạn 40 giờ, mới 30% → gấp", urgencyOf({ ...base, deadline: h(40), filled: 6 }, NOW).urgent, true);
check("hạn 40 giờ, đã 60% → không", urgencyOf({ ...base, deadline: h(40), filled: 12 }, NOW).urgent, false);
check("hạn 10 giờ nhưng đã đủ lượt → không", urgencyOf({ ...base, deadline: h(10), filled: 20 }, NOW).urgent, false);
check("hạn 100 giờ → không", urgencyOf({ ...base, deadline: h(100) }, NOW).urgent, false);
check("không có hạn → không", urgencyOf({ ...base, deadline: null }, NOW).urgent, false);
check("còn thiếu", urgencyOf({ ...base, deadline: h(10), filled: 7 }, NOW).missing, 13);
check("thiếu dữ liệu mục tiêu → missing null", urgencyOf({ ...base, turns_needed: null, deadline: h(10) }, NOW).missing, null);

// 3. Lọc và sắp xếp
const items = [
  { ...base, id: "a", title: "Bình chọn idol", minutes: 7, xu: 2, deadline: h(90), fill_mode: "relay" },
  { ...base, id: "b", title: "Mua sắm trực tuyến", minutes: 4, xu: 1, deadline: h(12), filled: 3 },
  { ...base, id: "c", title: "Ứng dụng ChatGPT", minutes: 5, xu: 4, deadline: h(30), filled: 2, fill_mode: "relay", helpedMe: true },
  { ...base, id: "d", title: "Âm nhạc nội địa", minutes: 8, xu: 2, deadline: h(5), filled: 20 },
  { ...base, id: "e", title: "Thói quen mua sắm", minutes: 3, xu: 1, deadline: null, topic: "giai_tri" },
];
const ids = (arr) => arr.map((x) => x.id);
check("mặc định giữ thứ tự", ids(applyFilters(items, DEFAULT_FILTER, NOW)), ["a", "b", "c", "d", "e"]);
check("chủ đề giải trí (có form quản trị gán)", ids(applyFilters(items, { ...DEFAULT_FILTER, topic: "giai_tri" }, NOW)), ["a", "d", "e"]);
check("chip Gấp", ids(applyFilters(items, { ...DEFAULT_FILTER, chips: ["gap"] }, NOW)), ["b", "c"]);
check("chip app + Từ 2 xu", ids(applyFilters(items, { ...DEFAULT_FILTER, chips: ["app", "xu2"] }, NOW)), ["a", "c"]);
check("chip Ngắn", ids(applyFilters(items, { ...DEFAULT_FILTER, chips: ["ngan"] }, NOW)), ["b", "c", "e"]);
check("chip Đã điền cho bạn", ids(applyFilters(items, { ...DEFAULT_FILTER, chips: ["da_dien"] }, NOW)), ["c"]);
check("tìm không dấu", ids(applyFilters(items, { ...DEFAULT_FILTER, q: "mua sam" }, NOW)), ["b", "e"]);
check("sắp xếp Gấp nhất", ids(applyFilters(items, { ...DEFAULT_FILTER, sort: "gap" }, NOW)), ["b", "c", "a", "e", "d"]);
check("sắp xếp Nhiều xu", ids(applyFilters(items, { ...DEFAULT_FILTER, sort: "xu" }, NOW)), ["c", "a", "d", "e", "b"]);
check("sắp xếp Nhanh nhất", ids(applyFilters(items, { ...DEFAULT_FILTER, sort: "nhanh" }, NOW)), ["e", "b", "c", "a", "d"]);
const counts = countAll(items, NOW);
check("đếm chip", counts.chips, { gap: 2, app: 2, ngan: 3, xu2: 3, da_dien: 1 });
check("đếm chủ đề giải trí", counts.topics.get("giai_tri"), 3);

// 4. Đọc và ghi link
const sp = (s) => new URLSearchParams(s);
check("đọc link đầy đủ", readFilter(sp("q=idol&chu_de=giai_tri&loc=gap,app,la&sap_xep=xu")), { q: "idol", topic: "giai_tri", chips: ["gap", "app"], sort: "xu" });
check("đọc link rác", readFilter(sp("chu_de=abc&sap_xep=zzz&loc=,,")), DEFAULT_FILTER);
check("ghi bỏ mặc định", writeFilter(DEFAULT_FILTER), "");
check("ghi giữ thứ tự chip", writeFilter({ q: " x ", topic: "khac", chips: ["xu2", "gap"], sort: "nhanh" }), "q=x&chu_de=khac&loc=gap%2Cxu2&sap_xep=nhanh");
check("mặc định", isDefaultFilter(DEFAULT_FILTER), true);

if (bad) {
  console.log(`${bad} trường hợp SAI`);
  process.exit(1);
}
console.log("Tất cả đạt");
