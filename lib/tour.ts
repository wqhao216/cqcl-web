// Batch UX1: hướng dẫn sử dụng từng bước (product tour). Xem docs/tour.md.
// File này chỉ chứa dữ liệu và hàm thuần: danh sách bước, khóa localStorage, hàm tìm phần tử đang hiển thị.
// Phần chạy driver.js ở components/tour/tour-launcher.tsx.
//
// Chữ trong tour đã đối chiếu với code và "Quy tắc sản phẩm" (CLAUDE.md): mức xu theo thời lượng,
// 10 xu khởi đầu hạn 30 ngày, giữ chỗ 60 phút, khiếu nại 48 giờ, 1 form một lúc, mốc 72 giờ.

/** Đổi v1 thành v2 thì mọi người xem lại tour một lần (khóa localStorage mới). */
export const TOUR_VERSION = "v1";

export type TourName = "chung" | "dang-form" | "tai-khoan" | "goi-tang-toc";

export type TourStep = {
  /** Giá trị data-tour của phần tử cần tô sáng. Bỏ trống: ô giải thích hiện giữa màn hình. */
  anchor?: string;
  title: string;
  body: string;
};

export type Tour = {
  /** Trang tự chạy tour lần đầu. */
  path: string;
  /** Neo báo nội dung trang (sau Suspense) đã tải xong; chờ neo này rồi mới bắt đầu. */
  ready: string;
  steps: TourStep[];
};

export const TOURS: Record<TourName, Tour> = {
  chung: {
    path: "/surveys",
    ready: "danh-sach",
    steps: [
      {
        title: "Chào mừng tới Fillback",
        body: "Ở đây bạn điền form của người khác để kiếm xu, rồi dùng xu tìm người điền form của mình. Mất chưa tới 1 phút để xem qua các nút chính.",
      },
      {
        anchor: "xu",
        title: "Số xu của bạn",
        body: "Tài khoản mới có sẵn 10 xu, dùng được ngay trong 30 ngày. Bấm vào đây để xem lịch sử xu.",
      },
      {
        anchor: "danh-sach",
        title: "Form hợp với bạn",
        body: "Mỗi thẻ ghi thời lượng và số xu bạn nhận: 3–5 phút được 1 xu, 6–10 phút được 2 xu, 11–15 phút được 3 xu.",
      },
      {
        anchor: "form-dau-tien",
        title: "Điền một form",
        // Câu sàng lọc không bắt buộc với người đăng, nên ghi "nếu có"
        body: "Bấm vào thẻ, trả lời câu sàng lọc nếu có rồi bấm Bắt đầu điền. Fillback giữ chỗ cho bạn 60 phút. Lượt được duyệt thì xu vào ví.",
      },
      {
        anchor: "dang-form",
        title: "Đăng form của bạn",
        // Chỉ Google Form đọc được mới tự điền tiêu đề và thời lượng; nền tảng khác người đăng tự nhập
        body: "Dán link form. Với Google Form, Fillback tự đọc tiêu đề và thời lượng. Nhóm Fillback mở thử và duyệt form trước khi cho người khác điền.",
      },
      {
        anchor: "nav-form",
        title: "Theo dõi form đã đăng",
        body: "Xem số lượt đã nhận và các lượt cần bạn xem. Mỗi tài khoản chạy 1 form tại một thời điểm.",
      },
      {
        anchor: "nav-luot",
        title: "Lượt bạn đã điền",
        body: "Xem lượt nào đang chờ, đã duyệt hay bị từ chối. Lượt bị từ chối được khiếu nại trong 48 giờ.",
      },
      {
        // Batch UX2: cho người mới biết trang Tài khoản có bảng giá và các thông tin khác
        anchor: "nav-tai-khoan",
        title: "Tài khoản",
        body: "Ví xu, bảng giá Gói Tăng tốc, hồ sơ, cài đặt và góp ý đều ở đây. Lần đầu mở, Fillback giới thiệu nhanh từng mục.",
      },
      {
        // Batch UX3 (hướng C): mục Gói Tăng tốc chỉ có khi đã mở thu tiền; không có thì launcher bỏ bước này
        anchor: "nav-goi",
        title: "Gói Tăng tốc",
        body: "Cần đủ mẫu gấp thì mua thêm lượt cho form đang mở. Đổi lượt bằng xu vẫn miễn phí, mua gói là tùy chọn. Lần đầu mở, Fillback giải thích từng bước mua.",
      },
      {
        anchor: "chuong",
        title: "Thông báo",
        body: "Fillback báo ở đây khi lượt của bạn được duyệt, form được mở, hoặc có việc cần bạn xử lý.",
      },
      {
        title: "Sẵn sàng rồi",
        body: "Bắt đầu bằng một form ngắn để kiếm xu đầu tiên. Bạn xem lại hướng dẫn này trong Cài đặt.",
      },
    ],
  },
  "dang-form": {
    path: "/poster/surveys/new",
    ready: "link-form",
    steps: [
      {
        anchor: "link-form",
        title: "Dán link form",
        // Chỉ Google Form đọc được mới điền sẵn được tiêu đề, mô tả, thời lượng
        body: "Dán link rồi bấm Kiểm tra. Fillback tự chọn cách điền phù hợp. Với Google Form đọc được, Fillback điền sẵn tiêu đề, mô tả và thời lượng.",
      },
      {
        anchor: "so-luot",
        title: "Thời lượng và số lượt",
        body: "Thời lượng quyết định số xu cho mỗi lượt. Số xu cần bằng số xu mỗi lượt nhân số lượt. Bạn thấy ngay mình đang có bao nhiêu xu ở dải bên dưới.",
      },
      {
        anchor: "doi-tuong",
        title: "Chọn người điền",
        body: "Không chọn gì nghĩa là mọi sinh viên đều điền được. Thêm câu sàng lọc nếu cần lọc kỹ hơn.",
      },
      {
        anchor: "chat-luong",
        title: "Giữ chất lượng câu trả lời",
        body: "Thêm câu kiểm tra sự tập trung để lọc người điền ẩu, và chọn các lý do bạn được phép từ chối lượt. Người điền thấy trước các điều kiện này.",
      },
      {
        anchor: "cam-ket",
        // Code: lượt có cờ KHÔNG được tự duyệt ở mốc 72 giờ (fn_run_deadlines, điều kiện 3 và 4),
        // tới 120 giờ chuyển nhóm vận hành. Lượt điền trên Fillback không cờ được duyệt ngay khi gửi.
        title: "Cam kết xem lượt trong 72 giờ",
        body: "Lượt điền ngay trên Fillback, không có cờ, được duyệt ngay khi gửi. Lượt có cờ (ví dụ điền quá nhanh) cần bạn xem trong 72 giờ, Fillback không tự duyệt lượt có cờ.",
      },
      {
        anchor: "gui-duyet",
        title: "Gửi duyệt",
        body: "Lưu nháp để làm tiếp sau. Gửi duyệt khi đã xong, nhóm Fillback thường duyệt trong vài giờ.",
      },
    ],
  },
  // Batch UX2 (nhóm chốt 06/12, hướng B): giới thiệu trang Tài khoản, nhất là dòng Bảng giá Gói Tăng tốc.
  // Chữ không ghi giá hay số lượt (dòng Bảng giá trên trang đã hiện, đọc từ lib/cqcl), nên đổi giá không phải sửa tour.
  // Bước "tk-don" chỉ có khi người dùng đã có đơn; không có thì launcher tự bỏ bước đó.
  "tai-khoan": {
    path: "/account",
    ready: "tk-bang-gia",
    steps: [
      {
        title: "Trang Tài khoản",
        body: "Đây là nơi xem xu, bảng giá Gói Tăng tốc, hồ sơ và các thông tin khác của Fillback. Xem nhanh từng mục nhé.",
      },
      {
        anchor: "tk-xu",
        title: "Xu của bạn",
        body: "Xu dùng được ngay để đăng form. Xu đang khóa là xu đang giữ cho form của bạn. Bấm Xem ví để xem lịch sử xu.",
      },
      {
        anchor: "tk-bang-gia",
        title: "Bảng giá Gói Tăng tốc",
        body: "Cần đủ mẫu gấp? Mở mục này để xem giá mỗi gói, số lượt theo độ dài form và chính sách hoàn tiền. Đổi lượt bằng xu vẫn miễn phí, mua gói là tùy chọn.",
      },
      {
        anchor: "tk-don",
        title: "Đơn Gói Tăng tốc của bạn",
        body: "Theo dõi đơn đã mua: trạng thái thanh toán, tiến độ giao lượt và tiền hoàn.",
      },
      {
        anchor: "tk-ho-so",
        title: "Hồ sơ",
        body: "Trường, năm học và nhóm ngành giúp Fillback chỉ hiện form đúng đối tượng của bạn.",
      },
      {
        anchor: "tk-cai-dat",
        title: "Cài đặt",
        body: "Chỉnh thông báo, quyền riêng tư và xem lại các hướng dẫn này bất cứ lúc nào.",
      },
      {
        anchor: "tk-ho-tro",
        title: "Góp ý, khiếu nại và chính sách",
        body: "Gửi góp ý hoặc khiếu nại cho nhóm Fillback, đọc Điều khoản sử dụng và Thông báo dữ liệu.",
      },
    ],
  },
  // Batch UX3 (Hạo chốt 06/12, hướng C): chạy lần đầu mở /pricing khi đã mở thu tiền. Chưa mở thu tiền thì trang
  // không có neo "goi-gia", tour không chạy và không bị đánh dấu đã xem.
  // Mọi con số lấy từ FAQ trang /pricing (đã ghi nguồn Product Document): 1–5 gói mỗi lần, gấp 2 số người phù hợp,
  // đối chiếu 2 giờ khung 08:00–22:00, giao tối đa 7 ngày, hoàn trong 7 ngày. Không ghi giá: thẻ gói đã hiện.
  // Mở /pricing?survey=… thì hộp mua tự mở, tour chờ lần sau (không chạy đè hộp thoại).
  "goi-tang-toc": {
    path: "/pricing",
    ready: "goi-gia",
    steps: [
      {
        title: "Gói Tăng tốc là gì",
        body: "Fillback bán lượt trả lời đã xác minh cho form của bạn, không bán xu. Đổi lượt bằng xu vẫn miễn phí; mua gói là tùy chọn khi cần đủ mẫu gấp.",
      },
      {
        anchor: "goi-gia",
        title: "Giá và số lượt",
        body: "Một gói có số lượt theo độ dài form nhóm Fillback chốt khi duyệt: form càng dài, gói càng ít lượt. Chỉ tính lượt được chấp nhận.",
      },
      {
        anchor: "goi-mua",
        title: "Mua cho form nào",
        body: "Chọn form và số gói, mỗi lần 1 đến 5 gói. Chỉ mua được cho form của bạn đã duyệt, đang mở hoặc tạm dừng, còn hạn chót. Fillback chỉ bán khi số người phù hợp ít nhất gấp 2 lần số lượt mua.",
      },
      {
        anchor: "goi-thanh-toan",
        title: "Thanh toán",
        body: "Chuyển khoản bằng mã QR rồi bấm “Tôi đã chuyển khoản”. Nhóm Fillback đối chiếu trong 2 giờ (khung 08:00–22:00) rồi mở lượt cho form. Ô này ghi rõ ai nhận tiền và chính sách hoàn tiền.",
      },
      {
        anchor: "goi-don",
        title: "Đơn của bạn",
        body: "Theo dõi trạng thái thanh toán, tiến độ giao lượt và tiền hoàn của từng đơn.",
      },
      {
        anchor: "goi-hoi-dap",
        title: "Giao lượt và hoàn tiền",
        body: "Mỗi đơn nhận lượt tối đa 7 ngày và không quá hạn chót. Lượt không giao được hoàn tiền theo đơn giá, chuyển trong 7 ngày sau khi quyết toán. Chi tiết ở các câu hỏi này.",
      },
    ],
  },
};

export function isTourName(v: string | null | undefined): v is TourName {
  return !!v && Object.prototype.hasOwnProperty.call(TOURS, v);
}

export function tourKey(name: TourName): string {
  return `fillback.tour.${TOUR_VERSION}.${name}`;
}

// localStorage có thể bị chặn (chế độ riêng tư, trình duyệt trong app). Khi đó coi như chưa xem,
// nhưng biến này giữ trong bộ nhớ để không chạy lại liên tục trong cùng phiên.
const seenInMemory = new Set<TourName>();

export function hasSeen(name: TourName): boolean {
  if (seenInMemory.has(name)) return true;
  try {
    return window.localStorage.getItem(tourKey(name)) === "1";
  } catch {
    return false;
  }
}

export function markSeen(name: TourName): void {
  seenInMemory.add(name);
  try {
    window.localStorage.setItem(tourKey(name), "1");
  } catch {
    // Không lưu được: đã nhớ trong bộ nhớ, đủ cho phiên này.
  }
}

/**
 * Phần tử đang hiển thị mang data-tour = anchor.
 * Thanh điều hướng có 2 bản (thanh bên trên máy tính, thanh dưới trên điện thoại) cùng mang một data-tour:
 * lấy cái đầu tiên thật sự đang vẽ trên màn hình (bản bị ẩn bằng display:none không có client rect).
 */
export function findVisible(anchor: string): Element | null {
  const list = document.querySelectorAll(`[data-tour="${anchor}"]`);
  for (const el of Array.from(list)) {
    if (el.getClientRects().length > 0) return el;
  }
  return null;
}

/** Trang đang có hộp thoại mở (góp ý, khiếu nại, mua gói…): không chạy tour đè lên. */
export function dialogOpen(): boolean {
  return !!document.querySelector('[role="dialog"], [role="alertdialog"], dialog[open]');
}
