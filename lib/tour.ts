// Batch UX1: hướng dẫn sử dụng từng bước (product tour). Xem docs/tour.md.
// File này chỉ chứa dữ liệu và hàm thuần: danh sách bước, khóa localStorage, hàm tìm phần tử đang hiển thị.
// Phần chạy driver.js ở components/tour/tour-launcher.tsx.
//
// Chữ trong tour đã đối chiếu với code và "Quy tắc sản phẩm" (CLAUDE.md): mức xu theo thời lượng,
// 10 xu khởi đầu hạn 30 ngày, giữ chỗ 60 phút, khiếu nại 48 giờ, 1 form một lúc, mốc đối soát.
// Batch MG1: số giờ của mốc đối soát lấy từ lib/moc-doi-soat.ts (tự duyệt 24 giờ, nhắc và chuyển vận hành 48 giờ).

import { MOC_NHAC_TAM_DUNG_GIO, MOC_TU_DUYET_GIO, MOC_VAN_HANH_GIO } from "@/lib/moc-doi-soat";

/** Đổi v1 thành v2 thì mọi người xem lại tour một lần (khóa localStorage mới). */
export const TOUR_VERSION = "v1";

export type TourName =
  | "chung" | "dang-form" | "tai-khoan" | "goi-tang-toc" | "dien-ma" | "doi-soat" | "co-qua-co-lai" | "cach-dien" | "dien-ngay";

export type TourStep = {
  /** Giá trị data-tour của phần tử cần tô sáng. Bỏ trống: ô giải thích hiện giữa màn hình. */
  anchor?: string;
  title: string;
  /** Chữ của bước. Dạng hàm thì đọc lúc tour chạy (ví dụ theo data- của neo), dùng khi chữ đổi theo giao diện. */
  body: string | (() => string);
};

export type Tour = {
  /** Trang tự chạy tour lần đầu. Tour có match thì path chỉ để ghi tài liệu, khớp trang bằng match. */
  path: string;
  /** Batch UX4: khớp trang có tham số (ví dụ /s/[slug]). Không có thì so khớp đúng path như cũ. */
  match?: RegExp;
  /** Batch UX4: "event" = không tự chạy khi vào trang, chỉ chạy khi component gọi requestTour(tên). */
  trigger?: "event";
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
        // Câu sàng lọc không bắt buộc với người đăng, nên ghi "nếu có".
        // Batch FM1: thẻ ghi "điền ngay trong app" hoặc "mở form gốc" (app/(app)/surveys/page.tsx)
        body: "Bấm vào thẻ, trả lời câu sàng lọc nếu có rồi bấm Bắt đầu điền. Fillback giữ chỗ cho bạn 60 phút. Lượt được duyệt thì xu vào ví. Có form điền ngay trong Fillback, có form mở trang gốc và dùng Mã Fillback; thẻ ghi rõ cách điền.",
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
        // Chỉ Google Form đọc được mới điền sẵn được tiêu đề, mô tả, thời lượng. Batch FM1: gợi ý cách điền ở bước 2.
        body: "Dán link rồi bấm Kiểm tra. Fillback đọc form, điền sẵn tiêu đề, mô tả, thời lượng và gợi ý cách người điền làm form.",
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
        // Code: lượt có cờ KHÔNG được tự duyệt ở mốc auto_accept_hours (fn_run_deadlines, điều kiện 3 và 4),
        // tới ops_hours chuyển nhóm vận hành. Lượt điền trên Fillback không cờ được duyệt ngay khi gửi.
        title: `Cam kết xem lượt trong ${MOC_VAN_HANH_GIO} giờ`,
        body: `Lượt điền ngay trên Fillback, không có cờ, được duyệt ngay khi gửi. Lượt có cờ (ví dụ điền quá nhanh) cần bạn xem trong ${MOC_VAN_HANH_GIO} giờ, Fillback không tự duyệt lượt có cờ. Quá ${MOC_VAN_HANH_GIO} giờ, nhóm Fillback sẽ quyết định.`,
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
  // Batch UX4: hướng dẫn Mã Fillback cho người điền. Chạy khi thẻ "Mã lượt của bạn" hiện lần đầu
  // (components/participant/start-turn-panel.tsx gọi requestTour), không chạy ở form điền ngay trong Fillback.
  // Đối chiếu code: giữ chỗ 60 phút (fn_start_turn), tự duyệt sau auto_accept_hours khi mã đã khớp và không cờ (fn_run_deadlines),
  // khiếu nại 48 giờ (Batch A4).
  "dien-ma": {
    path: "/s/[slug]",
    match: /^\/s\/[^/]+$/,
    trigger: "event",
    ready: "ma-luot",
    steps: [
      {
        title: "Form này dùng Mã Fillback",
        // Batch FM1: người đăng chọn form gốc thường vì form có hình, video (lib/fill-mode.ts)
        body: "Form mở ở trang gốc của người đăng, để bạn thấy đủ hình ảnh và nội dung. Fillback cần một mã để nhận ra câu trả lời của bạn. Xem nhanh các bước nhé.",
      },
      {
        anchor: "ma-luot",
        title: "Mã của riêng bạn",
        body: "Mỗi lượt có một mã 6 ký tự riêng, Fillback lưu mã này cùng lượt của bạn. Bấm Sao chép mã. Quên mã thì xem lại ở trang Lượt đã điền.",
      },
      {
        anchor: "mo-form",
        title: "Dán mã vào form",
        // Cùng điều kiện với bước 1 trên thẻ: link mở form đã chứa mã thì mã được điền sẵn (data-prefilled="1")
        body: () =>
          findVisible("mo-form")?.getAttribute("data-prefilled") === "1"
            ? "Mã đã được điền sẵn ở câu Mã Fillback cuối form. Đừng xóa hay sửa mã."
            : "Tới câu Mã Fillback ở cuối form, dán đúng mã vào. Không sửa mã: thiếu mã hoặc sai mã thì người đăng không tìm thấy lượt của bạn.",
      },
      {
        anchor: "da-gui",
        title: "Gửi form rồi quay lại đây",
        body: "Bấm Gửi ở form, rồi quay lại bấm Tôi đã gửi form trong thời gian giữ chỗ 60 phút. Người đăng đối chiếu mã với bảng câu trả lời của họ.",
      },
      {
        title: "Khi nào nhận xu",
        body: `Người đăng có thể duyệt sớm. Lượt khớp mã và không có cờ được Fillback tự duyệt sau ${MOC_TU_DUYET_GIO} giờ, xu vào ví. Lượt có cờ cần người đăng xem kỹ hơn; quá ${MOC_VAN_HANH_GIO} giờ chưa quyết thì nhóm Fillback quyết định. Bị từ chối thì bạn khiếu nại được trong 48 giờ.`,
      },
    ],
  },
  // Batch UX4: hướng dẫn đối soát cho người đăng ở Quản lý lượt. Form điền trong Fillback không có khối dán mã
  // (không có neo "ds-dan-ma"), nên tour không chạy và không bị đánh dấu đã xem.
  // Đối chiếu code: fn_reconcile bỏ mọi khoảng trắng và đổi sang chữ hoa; robot đọc mỗi 5 phút; nhắc và tạm dừng
  // sau pause_hours nếu chưa dán mã kể từ lúc lượt báo gửi; tự duyệt sau auto_accept_hours; chuyển vận hành sau ops_hours.
  "doi-soat": {
    path: "/poster/surveys/[id]/reconcile",
    match: /^\/poster\/surveys\/[^/]+\/reconcile$/,
    ready: "ds-dan-ma",
    steps: [
      {
        title: "Mã Fillback dùng để làm gì",
        body: "Mỗi người điền từ Fillback có một mã 6 ký tự và dán vào câu Mã Fillback cuối form của bạn. Mã giúp bạn biết dòng nào trong Sheet là lượt Fillback, và cho Fillback biết lượt nào đã thật sự gửi form.",
      },
      {
        anchor: "ds-robot",
        title: "Robot tự đối soát",
        body: "Google Form đã kết nối robot thì Fillback tự đọc câu trả lời mỗi 5 phút và duyệt ngay lượt khớp mã không có cờ. Khi đó bạn không cần dán mã nữa.",
      },
      {
        anchor: "ds-cho-xem",
        title: "Lượt đang chờ",
        body: "Danh sách lượt người điền đã báo gửi, kèm mã của từng lượt. Lượt có cờ (ví dụ điền quá nhanh) cần bạn xem kỹ trong Sheet trước khi duyệt.",
      },
      {
        anchor: "ds-dan-ma",
        title: "Dán cả cột Mã Fillback",
        body: "Mở Sheet hoặc file kết quả, chọn cả cột Mã Fillback, sao chép rồi dán vào đây và bấm Đối soát. Chữ thường và khoảng trắng vẫn khớp. Fillback chia kết quả thành Khớp, Có cờ, Ghi nhận bổ sung và Chưa thấy mã.",
      },
      {
        title: "Hạn xem lượt",
        body: `Sau ${MOC_TU_DUYET_GIO} giờ, lượt khớp mã và không có cờ được tự duyệt. Lượt chờ quá ${MOC_NHAC_TAM_DUNG_GIO} giờ thì Fillback nhắc bạn; nếu từ lúc lượt đó báo gửi bạn chưa dán mã lần nào, form tạm dừng cho tới khi bạn dán. Quá ${MOC_VAN_HANH_GIO} giờ chưa có quyết định, nhóm Fillback sẽ quyết định.`,
      },
    ],
  },
  // Batch FM1: bước 2 "Cách người điền làm form" ở trang Đăng form và trang sửa form Nháp, Trả về (cùng SurveyForm).
  // survey-form.tsx gọi requestTour lần đầu bước 2 hiện ra (sau khi bấm Kiểm tra). Bước 3 chỉ có khi chọn form gốc
  // (neo cach-dien-chuan-bi của link-mode-checklist.tsx), không có neo thì launcher bỏ bước.
  // Đối chiếu code: luật gợi ý ở lib/fill-mode.ts (adviseFillMode); link điền sẵn mã khi câu Mã Fillback đúng tên, trả lời ngắn.
  "cach-dien": {
    path: "/poster/surveys/new",
    match: /^\/poster\/surveys\/[^/]+$/,
    trigger: "event",
    ready: "cach-dien",
    steps: [
      {
        anchor: "cach-dien-goi-y",
        title: "Fillback gợi ý cách điền",
        body: "Gợi ý dựa trên form của bạn: form có hình, video nên để người điền làm trên form gốc cho thấy đủ hình; form chữ thì điền ngay trên Fillback, bạn khỏi đối soát.",
      },
      {
        anchor: "cach-dien-the",
        title: "Bạn quyết định",
        body: "Bạn chọn được cách khác với gợi ý. Mỗi thẻ ghi người điền làm gì, bạn phải làm gì.",
      },
      {
        anchor: "cach-dien-chuan-bi",
        title: "Chuẩn bị form gốc",
        body: "Thêm câu Mã Fillback và tin nhắn xác nhận. Fillback kiểm tra hộ câu mã và điền sẵn mã cho người điền.",
      },
    ],
  },
  // Batch FM1: người điền lần đầu điền một form ngay trong Fillback. start-turn-panel.tsx gọi requestTour khi form
  // đã tải (RelayForm onLoaded). Đối chiếu code: /api/form/relay gửi câu trả lời thẳng tới Google Form của người đăng,
  // kèm mã lượt vào câu Mã Fillback nếu form có; nút "Thử tải lại hình" ở relay-form.tsx.
  "dien-ngay": {
    path: "/s/[slug]",
    match: /^\/s\/[^/]+$/,
    trigger: "event",
    ready: "dien-ngay-form",
    steps: [
      {
        anchor: "dien-ngay-form",
        title: "Điền ngay trong Fillback",
        body: "Câu trả lời của bạn gửi thẳng tới Google Form của người đăng, bạn không cần mã. Gửi xong là lượt được ghi nhận.",
      },
      {
        title: "Hình chưa hiện?",
        body: "Bấm Thử tải lại hình. Đừng gửi ở form gốc: câu trả lời gửi ở đó không có Mã Fillback nên không được tính xu.",
      },
    ],
  },
  // Batch CQ1: trang Có qua có lại. Bước "Điền lại" chỉ hiện khi có ít nhất 1 form điền được (neo cq-dien-lai).
  // Đối chiếu code: không có xu thưởng riêng (Hạo chốt 09/12), lượt điền lại đi đúng đường fn_start_turn như mọi lượt;
  // fn_reciprocity_for_me không trả id, email hay hồ sơ; thông báo cho người kia không ghi mã lượt.
  "co-qua-co-lai": {
    path: "/co-qua-co-lai",
    ready: "cq-tieu-de",
    steps: [
      {
        anchor: "cq-tieu-de",
        title: "Form của người từng điền cho bạn",
        body: "Đây là form đang mở của những người đã điền form cho bạn. Chỉ hiện form bạn điền được: đúng tiêu chí hồ sơ, còn suất và bạn chưa điền.",
      },
      {
        anchor: "cq-dien-lai",
        title: "Điền lại như bình thường",
        body: "Bấm Điền lại để điền như mọi form khác: vẫn nhận xu khi lượt được chấp nhận, vẫn phải đúng tiêu chí và trả lời nghiêm túc.",
      },
      {
        anchor: "cq-rieng-tu",
        title: "Hai bên không thấy nhau",
        body: "Bạn chỉ thấy form và số lượt người đó đã điền cho bạn, không thấy họ là ai. Họ cũng không biết bạn là ai.",
      },
    ],
  },
};

/** Tour có chạy ở trang này không: theo match nếu có, không thì đúng path. */
export function tourMatches(name: TourName, pathname: string): boolean {
  const t = TOURS[name];
  return t.match ? t.match.test(pathname) : t.path === pathname;
}

/** Sự kiện component phát để xin chạy tour (Batch UX4). TourLauncher lắng nghe. */
export const TOUR_EVENT = "fillback:tour";
export type TourRequest = { name: TourName; force?: boolean };

/** Xin chạy tour name ở trang hiện tại. force = chạy dù đã xem (nút "Xem hướng dẫn"). */
export function requestTour(name: TourName, force = false): void {
  window.dispatchEvent(new CustomEvent<TourRequest>(TOUR_EVENT, { detail: { name, force } }));
}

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
