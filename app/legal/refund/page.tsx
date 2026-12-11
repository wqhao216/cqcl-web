// Batch B2: Chính sách thanh toán và hoàn tiền (Product Document mục 6 dòng VB, 9.2 cổng Paid GO: phải công bố trước khi thu tiền).
// Trang khung: nhóm Thanh toán và trưởng nhóm điền nội dung thật vào từng chỗ trống đánh dấu bằng hằng số FILL (grep chuỗi đó để đếm chỗ còn phải điền).
// Mục nào còn chỗ trống thì hiện dòng hướng dẫn và nguồn đối chiếu; điền xong thì dòng hướng dẫn tự ẩn.
// Còn bất kỳ chỗ trống nào thì trang có noindex và nhãn "Bản nháp". Link ở trang Cài đặt chỉ hiện khi bật NEXT_PUBLIC_PAID_ENABLED.
// Không viết cam kết pháp lý, số tiền hay mốc thời gian vào phần nội dung: các con số trong dòng hướng dẫn chỉ là gợi ý để nhóm đối chiếu.
import type { Metadata } from "next";
import { LegalLinks } from "@/components/legal-links";
import { COURSE_PROJECT_NOTE, payeeNote } from "@/lib/boost";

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
    body: "Gói Tăng tốc là lượt trả lời đã xác minh cho một form cụ thể của bạn. Fillback không bán xu và không đổi xu ra tiền. Lượt Tăng tốc được giao cho sinh viên phù hợp với tiêu chí của form. Mỗi lượt chỉ tính khi được chấp nhận, nghĩa là mã của người điền đã khớp và lượt không bị từ chối.",
    guide:
      "Mô tả Gói Tăng tốc là gì: bán lượt đã xác minh cho một form cụ thể, không bán xu, không đổi xu ra tiền; nói rõ người mua không bị trừ xu và người điền nhận xu do hệ thống cấp.",
    source: "Tóm tắt; mục 3.2; mục 3.4 (nhãn và thứ tự hiển thị)",
  },
  {
    title: "Giá",
    body: "Mỗi gói giá 45.000đ cho một form. Gói Ngắn có 30 lượt, gói Vừa có 15 lượt, gói Dài có 10 lượt, theo mức thời lượng của form. Mỗi lần mua được từ 1 đến 5 gói. Giá mỗi lượt là 1.500đ với form Ngắn, 3.000đ với form Vừa và 4.500đ với form Dài.",
    guide:
      "Ghi giá mỗi gói, số lượt trong một gói theo từng loại form (Ngắn, Vừa, Dài), giá mỗi lượt và số gói được mua mỗi lần, đúng như bảng giá nhóm đã chốt.",
    source: "Mục 3.2, Bảng 5; dòng Bảng giá ở phần Tóm tắt",
  },
  {
    title: "Thời gian giao lượt",
    body: "Lượt được giao tối đa 7 ngày kể từ khi đơn được xác nhận thanh toán, và không quá hạn chót của form. Fillback không đảm bảo giao đủ số lượt đã mua. Lượt nào không giao được sẽ được hoàn tiền theo mục dưới đây.",
    guide:
      "Ghi khi nào đơn bắt đầu nhận lượt, nhận tối đa bao lâu và khi nào ngừng nhận lượt mới. Gợi ý theo cơ chế đã làm ở B1a: tối đa 7 ngày kể từ khi kích hoạt và không quá hạn chót form; ngừng khi đủ lượt hoặc form đóng.",
    source: "Mục 3.4 (gạch cuối); Bảng 10, bước E4 và E5",
  },
  {
    title: "Quyết toán",
    body: "Đơn được quyết toán khi mọi lượt Tăng tốc của đơn đã có kết quả cuối. Lượt có kết quả cuối khi đã được chấp nhận, hoặc đã bị từ chối và hết 48 giờ khiếu nại, hoặc đã có quyết định khiếu nại. Quyết toán chạy sau khi hết 7 ngày giao, khi tới hạn chót của form, khi giao đủ lượt hoặc khi form đóng, tùy mốc nào đến trước.",
    guide:
      "Ghi khi nào một đơn được quyết toán và người mua được báo kết quả thế nào. Gợi ý: khi mọi lượt của đơn đã có kết quả cuối (được chấp nhận, bị từ chối và hết hạn khiếu nại, hoặc đã có quyết định khiếu nại).",
    source: "Mục 3.5 (đoạn đầu); Bảng 10, bước E6",
  },
  {
    title: "Công thức tiền hoàn",
    body: "Tiền hoàn bằng số lượt đã mua trừ số lượt Tăng tốc được chấp nhận, nhân với giá mỗi lượt. Ví dụ: bạn mua 1 gói Ngắn 30 lượt, giao được 23 lượt được chấp nhận. Bạn được hoàn (30 − 23) × 1.500đ = 10.500đ. Lượt đã giao hợp lệ thì không hoàn. Tiền hoàn là tiền thật, không đổi thành xu.",
    guide:
      "Ghi cách tính tiền hoàn và những gì không được hoàn. Gợi ý theo cơ chế đã làm ở B1a: (số lượt đã mua − số lượt Tăng tốc được chấp nhận) × giá mỗi lượt; lượt đã giao hợp lệ không hoàn; tiền hoàn không đổi thành xu. Nên kèm một ví dụ tính.",
    source: "Mục 3.5 (công thức và bảng ví dụ); tình huống T19 ở mục 9.3",
  },
  {
    title: "Thời hạn hoàn tiền",
    body: "Fillback hoàn tiền trong 7 ngày kể từ ngày quyết toán, vào đúng tài khoản bạn đã dùng để chuyển khoản, và lưu chứng từ chuyển. Trường hợp dài nhất là lượt báo gửi lúc 23:59 ngày 15/12, đi hết mốc xử lý và khiếu nại, thì hoàn tiền chậm nhất ngày 01/01/2027. Nếu bạn chuyển khoản sai số tiền hoặc sai nội dung, đơn không được kích hoạt. Fillback sẽ liên hệ trong 2 giờ trong khung 08:00 đến 22:00. Nếu không xử lý được, Fillback hoàn khoản đã nhận trong 7 ngày. Nếu mã QR đã hết hạn sau 25 phút mà bạn đã chuyển khoản, hãy gửi mã chuyển khoản về email bên dưới để được hoàn.",
    guide:
      "Ghi thời hạn chuyển tiền hoàn, hoàn vào tài khoản nào và trường hợp chuyển khoản sai số tiền hoặc sai nội dung. Gợi ý: hoàn trong 7 ngày kể từ ngày quyết toán, vào tài khoản đã thanh toán, có lưu chứng từ; chuyển sai thì liên hệ trong 2 giờ (08:00–22:00). Nhóm cân nhắc có công bố mốc hoàn chậm nhất của đợt pilot hay không.",
    source: "Mục 3.5 (đoạn cuối và dòng chuyển khoản sai); Bảng 13, vai trò Thanh toán",
  },
  // Batch PG (06/12): người nhận tiền đọc từ biến NEXT_PUBLIC_BANK_* (gắn lúc build), không ghi cứng tên hay số tài khoản.
  {
    title: "Đơn vị bán và tài khoản nhận tiền",
    body: [
      COURSE_PROJECT_NOTE,
      payeeNote() ?? "Tài khoản nhận tiền hiện trong mã QR của từng đơn.",
      "Fillback không nhắn tin hay gọi điện yêu cầu chuyển khoản. Mọi khoản thanh toán đều đi qua mã QR trong ứng dụng, mỗi đơn có một nội dung chuyển khoản riêng. Người phụ trách thanh toán cũng là người chuyển tiền hoàn, vào đúng tài khoản bạn đã dùng để thanh toán.",
    ].join(" "),
    guide:
      "Ghi rõ Fillback là dự án môn học của nhóm sinh viên, tiền chuyển vào tài khoản cá nhân của thành viên nhóm phụ trách thanh toán (tên đọc từ biến môi trường), và Fillback chỉ nhận tiền qua mã QR trong ứng dụng.",
    source: "Bảng 13 vai trò Thanh toán; Bảng 16 điều kiện giảng viên",
  },
  {
    title: "Kênh liên hệ",
    body: "Email: fillback.team@gmail.com. Bạn cũng có thể gửi góp ý ngay trong ứng dụng. Khi liên hệ, vui lòng ghi mã chuyển khoản của đơn. Fillback xác nhận chuyển khoản trong 2 giờ, tính trong khung 08:00 đến 22:00 mỗi ngày.",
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

      <LegalLinks current="/legal/refund" />
    </>
  );
}
