// Batch B2: Chính sách thanh toán và hoàn tiền (Product Document mục 6 dòng VB, 9.2 cổng Paid GO: phải công bố trước khi thu tiền).
// Trang khung: nhóm Thanh toán và trưởng nhóm điền nội dung thật vào từng chỗ trống đánh dấu bằng hằng số FILL (grep chuỗi đó để đếm chỗ còn phải điền).
// Mục nào còn chỗ trống thì hiện dòng hướng dẫn và nguồn đối chiếu; điền xong thì dòng hướng dẫn tự ẩn.
// Còn bất kỳ chỗ trống nào thì trang có noindex và nhãn "Bản nháp". Link ở trang Cài đặt chỉ hiện khi bật NEXT_PUBLIC_PAID_ENABLED.
// Không viết cam kết pháp lý, số tiền hay mốc thời gian vào phần nội dung: các con số trong dòng hướng dẫn chỉ là gợi ý để nhóm đối chiếu.
import type { Metadata } from "next";

type Section = {
  title: string;
  /** Nội dung công bố cho người mua. Nhóm thay chỗ trống bằng văn bản đã chốt. */
  body: string;
  /** Hướng dẫn cho nhóm: cần điền gì (chỉ hiện khi body còn chỗ trống). */
  guide: string;
  /** Nguồn trong Product Document 1.0 để đối chiếu. */
  source: string;
};

const FILL = "[Nhóm điền]";

const SECTIONS: Section[] = [
  {
    title: "Thứ được bán",
    body: "[Nhóm điền]",
    guide:
      "Mô tả Gói Tăng tốc là gì: bán lượt đã xác minh cho một form cụ thể, không bán xu, không đổi xu ra tiền; nói rõ người mua không bị trừ xu và người điền nhận xu do hệ thống cấp.",
    source: "Tóm tắt; mục 3.2; mục 3.4 (nhãn và thứ tự hiển thị)",
  },
  {
    title: "Giá",
    body: "[Nhóm điền]",
    guide:
      "Ghi giá mỗi gói, số lượt trong một gói theo từng loại form (Ngắn, Vừa, Dài), giá mỗi lượt và số gói được mua mỗi lần, đúng như bảng giá nhóm đã chốt.",
    source: "Mục 3.2, Bảng 5; dòng Bảng giá ở phần Tóm tắt",
  },
  {
    title: "Thời gian giao lượt",
    body: "[Nhóm điền]",
    guide:
      "Ghi khi nào đơn bắt đầu nhận lượt, nhận tối đa bao lâu và khi nào ngừng nhận lượt mới. Gợi ý theo cơ chế đã làm ở B1a: tối đa 7 ngày kể từ khi kích hoạt và không quá hạn chót form; ngừng khi đủ lượt hoặc form đóng.",
    source: "Mục 3.4 (gạch cuối); Bảng 10, bước E4 và E5",
  },
  {
    title: "Quyết toán",
    body: "[Nhóm điền]",
    guide:
      "Ghi khi nào một đơn được quyết toán và người mua được báo kết quả thế nào. Gợi ý: khi mọi lượt của đơn đã có kết quả cuối (được chấp nhận, bị từ chối và hết hạn khiếu nại, hoặc đã có quyết định khiếu nại).",
    source: "Mục 3.5 (đoạn đầu); Bảng 10, bước E6",
  },
  {
    title: "Công thức tiền hoàn",
    body: "[Nhóm điền]",
    guide:
      "Ghi cách tính tiền hoàn và những gì không được hoàn. Gợi ý theo cơ chế đã làm ở B1a: (số lượt đã mua − số lượt Tăng tốc được chấp nhận) × giá mỗi lượt; lượt đã giao hợp lệ không hoàn; tiền hoàn không đổi thành xu. Nên kèm một ví dụ tính.",
    source: "Mục 3.5 (công thức và bảng ví dụ); tình huống T19 ở mục 9.3",
  },
  {
    title: "Thời hạn hoàn tiền",
    body: "[Nhóm điền]",
    guide:
      "Ghi thời hạn chuyển tiền hoàn, hoàn vào tài khoản nào và trường hợp chuyển khoản sai số tiền hoặc sai nội dung. Gợi ý: hoàn trong 7 ngày kể từ ngày quyết toán, vào tài khoản đã thanh toán, có lưu chứng từ; chuyển sai thì liên hệ trong 2 giờ (08:00–22:00). Nhóm cân nhắc có công bố mốc hoàn chậm nhất của đợt pilot hay không.",
    source: "Mục 3.5 (đoạn cuối và dòng chuyển khoản sai); Bảng 13, vai trò Thanh toán",
  },
  {
    title: "Kênh liên hệ",
    body: "[Nhóm điền]",
    guide:
      "Ghi email hoặc kênh nhận yêu cầu về thanh toán và hoàn tiền, người mua cần gửi kèm gì (mã chuyển khoản của đơn) và thời gian phản hồi. Email phải là hộp thư có người đọc hằng ngày.",
    source: "Bảng 13, email hỗ trợ chính thức",
  },
];

const DRAFT = SECTIONS.some((s) => s.body.includes(FILL));

export const metadata: Metadata = {
  title: "Chính sách thanh toán và hoàn tiền",
  // Còn chỗ trống thì không cho công cụ tìm kiếm lập chỉ mục
  ...(DRAFT ? { robots: { index: false, follow: false } } : {}),
};

export default function Page() {
  return (
    <>
      <h1 className="t-lt">Chính sách thanh toán và hoàn tiền</h1>
      {DRAFT && (
        <>
          <p className="t-cap inline-flex w-fit items-center rounded-full bg-secondary px-2.5 py-1 text-secondary-foreground">
            Bản nháp · chờ nội dung chính thức
          </p>
          <p className="t-sub c2">
            Chính sách áp dụng cho Gói Tăng tốc. Trang đang là khung mục, chưa phải văn bản có hiệu lực. Nhóm Fillback điền nội dung đã chốt
            trước khi mở bán.
          </p>
        </>
      )}

      {SECTIONS.map((s, i) => {
        const open = s.body.includes(FILL);
        return (
          <section key={s.title} className="flex flex-col gap-2">
            <h2 className="t-t2 mt-2">
              {i + 1}. {s.title}
            </h2>
            <p className={open ? "t-sub font-semibold text-muted-foreground" : "t-sub whitespace-pre-line"}>{s.body}</p>
            {open && (
              <div className="t-cap c2 rounded-2xl border border-dashed border-border px-4 py-3">
                <p>
                  <b className="text-foreground">Hướng dẫn cho nhóm:</b> {s.guide}
                </p>
                <p className="mt-1">Nguồn: Product Document 1.0, {s.source}.</p>
              </div>
            )}
          </section>
        );
      })}
    </>
  );
}
