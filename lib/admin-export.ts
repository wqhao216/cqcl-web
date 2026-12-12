// Batch EX1: danh sách loại dữ liệu xuất ở trang Quản trị, dùng chung cho menu, route /api/admin/export và file ZIP.
// Tên cột trong `columns` khớp từng chữ, đúng thứ tự với cột hàm public.fn_admin_export trả về
// (supabase/migrations/20261210130000_ex1_admin_export.sql; Batch EX2 thêm cột cuối của form, nguoi_dung trong
// 20261213160000_ex2_extension_repost_metrics.sql).
import { toCsv } from "@/lib/csv";

export const EXPORT_KINDS = [
  "tong_hop",
  "nguoi_dung",
  "form",
  "luot_dien",
  "so_xu",
  "khieu_nai",
  "don_goi",
  "gop_y",
  "nhat_ky",
] as const;

export type ExportKind = (typeof EXPORT_KINDS)[number];

export function isExportKind(x: unknown): x is ExportKind {
  return typeof x === "string" && (EXPORT_KINDS as readonly string[]).includes(x);
}

export type ExportDef = {
  /** Nhãn trên menu */
  label: string;
  /** Phần giữa của tên file: fillback_<file>_<mốc>.csv */
  file: string;
  /** Số thứ tự trong file ZIP: 01_so_lieu_tong.csv … */
  order: string;
  /** Mô tả từng cột, đúng thứ tự cột SQL */
  columns: Record<string, string>;
};

const MA_NGUOI = "Mã người dùng (U + 8 ký tự), giống nhau ở mọi file để nối bảng";
const MA_FORM = "Mã form (F + 8 ký tự), giống nhau ở mọi file";
const MA_LUOT = "Mã lượt (L + 8 ký tự), không phải mã điền";
const LUC = "Giờ Việt Nam, dạng YYYY-MM-DD HH:MM:SS";

export const EXPORT_DEFS: Record<ExportKind, ExportDef> = {
  tong_hop: {
    label: "Số liệu tổng",
    file: "so_lieu_tong",
    order: "01",
    columns: {
      nhom: "Khối: KPI, Số liệu nền, Gia hạn và đăng lại, Có qua có lại, Chẩn đoán nguồn cung, Theo ngày, Theo ngày (gia hạn)",
      ma: "Mã chỉ số (AC1, H5…, EXT1…EXT8 của khối Gia hạn và đăng lại), tên cột của câu Q12 (c02…c37) hoặc tên số đếm theo ngày",
      ten: "Tên chỉ số",
      ngay: "Ngày (chỉ khối Theo ngày), YYYY-MM-DD giờ Việt Nam",
      gia_tri: "Giá trị. Tỷ lệ tính theo %, 1 chữ số thập phân. Trống nếu không có số hoặc nhập tay",
      don_vi: "Đơn vị của gia_tri",
      tu_so: "Tử số gốc (số đếm)",
      mau_so: "Mẫu số gốc (số đếm)",
      chieu: ">= hoặc <=: giá trị phải lớn hơn hoặc nhỏ hơn ngưỡng",
      nguong: "Ngưỡng đã chốt (tab 4 KPI & ngưỡng)",
      mau_toi_thieu: "Mẫu tối thiểu để kết luận",
      ket_luan_tu: "Ngày bắt đầu được kết luận",
      dat: "dat, chua_dat, chua_du_mau, khong_co_so (mẫu số 0), tham_chieu, nhap_tay",
      ghi_chu: "Nhóm KPI và ghi chú cách tính",
    },
  },
  nguoi_dung: {
    label: "Người dùng & xu",
    file: "nguoi_dung",
    order: "02",
    columns: {
      ma_nguoi_dung: MA_NGUOI,
      ma_tv: "Mã thành viên nhóm (TV + 6 ký tự), khớp tab Forms tracking; trống nếu không phải thành viên nhóm",
      email_che: "4 ký tự đầu của email kèm ***, không phải email thật",
      la_nhom: "TRUE nếu là tài khoản thành viên nhóm",
      la_test: "TRUE nếu là tài khoản test",
      la_admin: "TRUE nếu là người quản trị",
      bi_han_che: "TRUE nếu tài khoản bị hạn chế",
      truong: "Mã trường",
      nam_hoc: "Năm học (5 = năm 5 trở lên)",
      nhom_nganh: "Mã nhóm ngành",
      gioi_tinh: "female, male, other, na",
      do_tuoi: "18_19, 20_21, 22_23, 24_plus",
      viec_lam: "none, part_time, full_time",
      muc_dich: "fill, post, both",
      nhan_loi_moi: "TRUE nếu đồng ý nhận lời mời",
      dang_ky_luc: `Lúc tạo tài khoản. ${LUC}`,
      hoan_tat_ho_so_luc: `Lúc hoàn tất hồ sơ. ${LUC}`,
      so_form_da_gui_duyet: "Số form đã gửi duyệt",
      so_form_da_mo: "Số form đã mở",
      so_luot_bat_dau: "Số lượt đã bắt đầu",
      so_luot_da_gui: "Số lượt đã báo gửi",
      so_luot_chap_nhan: "Số lượt được chấp nhận",
      so_luot_bi_tu_choi: "Số lượt bị từ chối (kể cả đang khiếu nại)",
      so_luot_khieu_nai: "Số khiếu nại đã gửi",
      so_du_xu: "Số dư xu = tổng sổ xu của người này",
      xu_kiem_duoc: "Xu kiếm từ lượt điền (earn, paid_grant), số dương",
      xu_giu_cho_form: "Xu chuyển vào quỹ form (hold), số âm",
      xu_mua: "Xu mua (purchase), số dương",
      xu_admin_dieu_chinh: "Xu quản trị cộng hoặc trừ (admin_adjust)",
      xu_het_han: "Xu hết hạn (expire), số âm; hiện chưa nơi nào ghi nên bằng 0",
      lech_so_xu: "Số dư trừ xu còn trong các lô, phải bằng 0",
      // Batch EX2. Có từ 11/12/2026.
      so_form_da_gia_han: "Số form khác nhau của người này có ít nhất 1 lần gia hạn có hiệu lực, 0 nếu chưa",
      so_lan_gia_han: "Tổng số lần gia hạn có hiệu lực trên các form của người này, 0 nếu chưa",
      so_lan_dang_lai_cung_ma:
        "Số lần đăng lại cùng link: với mỗi link có từ 2 form, đếm số form trừ form đầu tiên (kể cả form đã bỏ), 0 nếu chưa",
    },
  },
  form: {
    label: "Form",
    file: "form",
    order: "03",
    columns: {
      ma_form: MA_FORM,
      share_slug: "Đường dẫn chia sẻ /s/<slug>",
      tieu_de: "Tiêu đề form (đã che email, SĐT)",
      trang_thai: "draft, pending_review, returned, rejected, open, paused, closed",
      cach_dien: "relay (điền ngay trên Fillback) hoặc link (form gốc)",
      ma_nguoi_dang: MA_NGUOI,
      la_nhom_dang: "TRUE nếu người đăng là thành viên nhóm",
      la_test: "TRUE nếu là form test",
      la_seed: "TRUE nếu là form seed",
      da_bo: "TRUE nếu người đăng đã bỏ form",
      phut_khai: "Số phút người đăng khai",
      phut_duyet: "Số phút người duyệt chốt",
      xu_moi_luot: "Xu mỗi lượt",
      muc_tieu_luot: "Số lượt mục tiêu",
      han_chot: `Hạn chót. ${LUC}`,
      gui_duyet_luc: `Lúc gửi duyệt. ${LUC}`,
      duyet_luc: `Lúc duyệt. ${LUC}`,
      mo_luc: `Lúc mở. ${LUC}`,
      dong_luc: `Lúc đóng. ${LUC}`,
      ly_do_tam_dung: "insufficient_fund, unreconciled_48h",
      ly_do_dong: "quota_met, deadline, owner_closed, refund_7day",
      muc_tieu_truong: "Trường mục tiêu, nối bằng |",
      muc_tieu_nam: "Năm học mục tiêu, nối bằng |",
      muc_tieu_nganh: "Nhóm ngành mục tiêu, nối bằng |",
      so_cau_sang_loc: "Số câu sàng lọc",
      co_cau_kiem_tra: "TRUE nếu có câu kiểm tra chú ý",
      luot_bat_dau: "Số lượt đã bắt đầu",
      luot_da_gui: "Số lượt đã báo gửi",
      luot_cho_doi_soat: "Số lượt đang chờ đối soát (pending_review, ops_review)",
      luot_da_duyet: "Số lượt được chấp nhận",
      luot_bi_tu_choi: "Số lượt bị từ chối (kể cả đang khiếu nại)",
      luot_khieu_nai: "Số khiếu nại",
      luot_het_gio_giu: "Số lượt hết giờ giữ chỗ",
      luot_goi: "Số lượt thuộc Gói Tăng tốc",
      ty_le_duyet: "luot_da_duyet / luot_da_gui (%), trống nếu chưa có lượt gửi",
      phut_gui_toi_duyet: "Số phút từ lúc gửi duyệt tới lúc duyệt",
      gio_mo_toi_luot_dau: "Số giờ từ lúc mở tới lượt đầu tiên",
      gio_mo_toi_du_10: "Số giờ từ lúc mở tới lượt được chấp nhận thứ 10, trống nếu chưa đủ 10",
      dat_10_trong_72h: "Định nghĩa H9: đủ 10 lượt được chấp nhận trong 72 giờ; trống nếu form chưa đủ điều kiện",
      suat_free_con: "Số suất Free còn trong quỹ (0 nếu form không mở)",
      suat_goi_con: "Số suất Gói Tăng tốc còn giao",
      // Batch EX2. Gia hạn có hiệu lực = gia hạn ngay hoặc yêu cầu gia hạn kèm sửa đã được duyệt. Có từ 11/12/2026.
      so_lan_gia_han: "Số lần gia hạn có hiệu lực (gia hạn ngay, hoặc yêu cầu kèm sửa đã duyệt), 0 nếu chưa",
      so_lan_gia_han_dong: "Trong so_lan_gia_han: số lần gia hạn lúc form đang Đã đóng",
      luot_them_gia_han: "Tổng số lượt thêm qua các lần gia hạn có hiệu lực",
      gia_han_dau_luc: `Lúc lần gia hạn có hiệu lực đầu tiên (yêu cầu kèm sửa tính lúc duyệt), trống nếu chưa gia hạn. ${LUC}`,
      so_yeu_cau_gia_han_sua: "Số yêu cầu gia hạn kèm sửa đã gửi cho form này, mọi kết quả (chờ, duyệt, trả về, từ chối, đã rút)",
      luot_duyet_sau_gia_han: "Số lượt được chấp nhận (theo lúc quyết định) sau lần gia hạn đầu tiên, trống nếu chưa gia hạn",
      so_lan_rut_ve_nhap: "Số lần người đăng rút form về Nháp (có từ 09/12/2026)",
      so_form_cung_ma:
        "Số form của cùng người đăng có cùng link (mã form), kể cả form đã bỏ và chính form này, trong phạm vi đang xuất. 1 là không đăng lại, từ 2 là đăng lại; trống nếu form chưa có link",
    },
  },
  luot_dien: {
    label: "Lượt điền",
    file: "luot_dien",
    order: "04",
    columns: {
      ma_luot: MA_LUOT,
      ma_form: MA_FORM,
      ma_nguoi_dien: MA_NGUOI,
      la_nhom_dien: "TRUE nếu người điền là thành viên nhóm",
      ma_nguoi_dang: MA_NGUOI,
      la_seed_form: "TRUE nếu form là seed",
      la_test_form: "TRUE nếu form là test",
      cach_dien: "relay hoặc link",
      trang_thai: "filling, hold_expired, pending_review, accepted, rejected, ops_review, disputed",
      nguon: "free hoặc paid (Gói Tăng tốc)",
      ma_don: "Mã đơn Gói Tăng tốc (D + 8 ký tự)",
      xu: "Xu của lượt",
      bat_dau_luc: `Lúc bắt đầu. ${LUC}`,
      nop_luc: `Lúc báo gửi. ${LUC}`,
      cach_nop: "filler (người điền báo) hoặc reconcile (người đăng dán mã)",
      giay_dien: "Số giây điền",
      co_dien_nhanh: "TRUE nếu có cờ tốc độ",
      vuot_han_muc_ngay: "TRUE nếu là lượt thứ 21 trở đi trong ngày",
      khop_ma_luc: `Lúc khớp mã. ${LUC}`,
      ly_do_tu_choi: "code_not_found, criteria_mismatch, attention_check_failed",
      tu_choi_luc: `Lúc từ chối. ${LUC}`,
      quyet_dinh_boi: "poster, auto_72h, auto_120h, ops, auto_check",
      quyet_dinh_luc: `Lúc quyết định. ${LUC}`,
      han_khieu_nai: `Hạn khiếu nại. ${LUC}`,
      co_khieu_nai: "TRUE nếu đã khiếu nại",
      phut_nop_toi_quyet_dinh: "Số phút từ lúc báo gửi tới lúc quyết định",
    },
  },
  so_xu: {
    label: "Sổ xu",
    file: "so_xu",
    order: "05",
    columns: {
      id: "Số thứ tự giao dịch",
      luc: LUC,
      ma_nguoi_dung: MA_NGUOI,
      la_nhom: "TRUE nếu là thành viên nhóm",
      loai: "starter_grant, starter_unlock, earn, paid_grant, hold, release, purchase, admin_adjust, expire, refund_out",
      so_xu: "Số xu: dương là cộng vào ví, âm là trừ khỏi ví",
      so_du_luy_ke: "Số dư sau giao dịch, tính trên toàn sổ của người này",
      ma_form: MA_FORM,
      ma_luot: MA_LUOT,
      ly_do: "Lý do ghi sổ (đã che email, SĐT, mã chuyển khoản)",
      ma_nguoi_thuc_hien: "Mã người làm thao tác",
    },
  },
  khieu_nai: {
    label: "Khiếu nại",
    file: "khieu_nai",
    order: "06",
    columns: {
      id: "Số thứ tự khiếu nại",
      ma_luot: MA_LUOT,
      ma_form: MA_FORM,
      ma_nguoi_dien: MA_NGUOI,
      ma_nguoi_dang: MA_NGUOI,
      trang_thai: "open, accepted, rejected",
      tao_luc: `Lúc gửi khiếu nại. ${LUC}`,
      noi_dung: "Nội dung khiếu nại (đã che email, SĐT)",
      ly_do_tu_choi_goc: "Lý do lượt bị từ chối",
      quyet_dinh_boi: "Mã người quản trị quyết định",
      quyet_dinh_luc: `Lúc quyết định. ${LUC}`,
      ghi_chu_quyet_dinh: "Ghi chú quyết định (đã che email, SĐT)",
      gio_xu_ly: "Số giờ từ lúc gửi tới lúc quyết định",
    },
  },
  don_goi: {
    label: "Đơn Gói Tăng tốc",
    file: "don_goi",
    order: "07",
    columns: {
      ma_don: "Mã đơn (D + 8 ký tự)",
      ma_form: MA_FORM,
      ma_nguoi_mua: MA_NGUOI,
      trang_thai: "supply_check, supply_failed, awaiting_payment, payment_expired, awaiting_confirm, payment_mismatch, delivering, awaiting_settlement, refund_due, completed",
      so_goi: "Số gói",
      xu_moi_luot: "Xu mỗi lượt của form",
      so_luot: "Số lượt đã bán",
      don_gia_vnd: "Đơn giá mỗi lượt (đ)",
      so_tien_vnd: "Số tiền phải trả (đ)",
      tien_nhan_vnd: "Số tiền đã nhận (đ)",
      tao_luc: `Lúc tạo đơn. ${LUC}`,
      kiem_cung_luc: `Lúc kiểm nguồn cung. ${LUC}`,
      danh_dau_da_tra_luc: `Lúc người mua báo đã trả. ${LUC}`,
      xac_nhan_luc: `Lúc xác nhận tiền. ${LUC}`,
      kich_hoat_luc: `Lúc bắt đầu giao. ${LUC}`,
      het_giao_luc: `Hạn giao. ${LUC}`,
      quyet_toan_luc: `Lúc quyết toán. ${LUC}`,
      luot_da_giao: "Số lượt đã giao khi quyết toán",
      luot_paid_chap_nhan: "Số lượt của đơn được chấp nhận",
      ty_le_giao: "luot_paid_chap_nhan / so_luot (%)",
      tien_hoan_vnd: "Số tiền hoàn (đ)",
      hoan_luc: `Lúc hoàn tiền. ${LUC}`,
    },
  },
  gop_y: {
    label: "Góp ý",
    file: "gop_y",
    order: "08",
    columns: {
      id: "Số thứ tự góp ý",
      luc: LUC,
      ma_nguoi_dung: MA_NGUOI,
      la_nhom: "TRUE nếu là thành viên nhóm",
      loai: "turn (sau lượt, kể cả khiếu nại), general, nps",
      sao: "Số sao 1 tới 5",
      diem_nps: "Điểm NPS 0 tới 10",
      noi_dung: "Nội dung (đã che email, SĐT; mã điền thay bằng mã lượt)",
      ma_luot: MA_LUOT,
      ma_form: MA_FORM,
      trang: "Trang gửi góp ý",
    },
  },
  nhat_ky: {
    label: "Nhật ký quản trị",
    file: "nhat_ky",
    order: "09",
    columns: {
      id: "Số thứ tự",
      luc: LUC,
      ma_nguoi_thuc_hien: "Mã người làm thao tác, trống nếu do hệ thống",
      hanh_dong: "Tên thao tác",
      doi_tuong: "Loại đối tượng",
      ma_doi_tuong: "8 ký tự đầu của id đối tượng",
      ly_do: "Lý do (đã che email, SĐT)",
      chi_tiet: "Chi tiết dạng JSON, đã bỏ mã ngân hàng, link form, nguồn cung và che email, SĐT",
    },
  },
};

/** Mốc YYYYMMDD-HHmm theo giờ Việt Nam (không dùng toISOString vì lệch múi giờ). */
export function stamp(date: Date = new Date()): string {
  const parts = new Intl.DateTimeFormat("sv-SE", {
    timeZone: "Asia/Ho_Chi_Minh",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    hourCycle: "h23",
  }).formatToParts(date);
  const get = (t: Intl.DateTimeFormatPartTypes) => parts.find((p) => p.type === t)?.value ?? "00";
  return `${get("year")}${get("month")}${get("day")}-${get("hour")}${get("minute")}`;
}

/** Nội dung 00_doc_toi.txt trong file ZIP. */
export function readmeText({
  scope,
  generatedAt,
  files,
}: {
  scope: "real" | "all";
  generatedAt: string;
  files: { name: string; rows: number; truncated?: boolean }[];
}): string {
  const lines = [
    "Fillback · Dữ liệu xuất từ trang Quản trị",
    "",
    `Thời điểm xuất (giờ Việt Nam): ${generatedAt}`,
    `Phạm vi: ${
      scope === "all"
        ? "gồm cả tài khoản thành viên nhóm, tài khoản test, form test và form seed (lọc lại bằng cột la_nhom, la_test, la_seed)"
        : "chỉ dữ liệu thật (không tính tài khoản thành viên nhóm, tài khoản test, form test, form seed)"
    }`,
    "",
    "Các file:",
    "  00_doc_toi.txt: file này",
    "  00_mo_ta_cot.csv: ý nghĩa từng cột của từng file",
    ...files.map((f) => `  ${f.name}: ${f.rows} dòng${f.truncated ? " (đã cắt ở 20.000 dòng)" : ""}`),
    "",
    "Quy ước:",
    "  - Thời gian theo giờ Việt Nam, dạng YYYY-MM-DD HH:MM:SS.",
    "  - ma_nguoi_dung (U…), ma_form (F…), ma_luot (L…), ma_don (D…) giống nhau ở mọi file, dùng để nối bảng.",
    "  - Không có email thật: email_che chỉ giữ 4 ký tự đầu. Chữ người dùng tự gõ đã che email và số điện thoại.",
    "  - 01_so_lieu_tong.csv luôn tính theo phạm vi thật (đúng định nghĩa KPI), dù chọn phạm vi nào.",
    "  - 09_nhat_ky.csv luôn là toàn bộ nhật ký.",
    "  - Đúng/sai ghi TRUE/FALSE. Ô trống là không có giá trị.",
    "",
    "File có dữ liệu cá nhân. Không đăng công khai, không gửi ra ngoài nhóm.",
    "",
  ];
  return lines.join("\r\n");
}

/** Nội dung 00_mo_ta_cot.csv: mọi cột của mọi loại. */
export function dictionaryCsv(): string {
  const rows: string[][] = [];
  for (const kind of EXPORT_KINDS) {
    const def = EXPORT_DEFS[kind];
    for (const [col, meaning] of Object.entries(def.columns)) {
      rows.push([`${def.order}_${def.file}.csv`, col, meaning]);
    }
  }
  return toCsv(["file", "ten_cot", "y_nghia"], rows);
}
