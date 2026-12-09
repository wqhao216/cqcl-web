// Batch FG: Thông báo xử lý dữ liệu cá nhân, văn bản nhóm đã chốt ngày 06/12/2026 (Product Document 9.2, cổng Free GO).
// Giữ nguyên câu chữ. Muốn sửa nội dung thì nhóm duyệt bản mới và đổi ngày cập nhật.
// Đối chiếu với code: docs/legal-fact-check.md.
import type { Metadata } from "next";
import { LegalLinks } from "@/components/legal-links";

export const metadata: Metadata = { title: "Thông báo xử lý dữ liệu cá nhân" };

const UPDATED = "06/12/2026";

const SECTIONS: { title: string; paragraphs: string[] }[] = [
  {
    title: "Ai xử lý dữ liệu của bạn",
    paragraphs: [
      "Fillback do một nhóm sinh viên phát triển và vận hành trong một môn học về khởi nghiệp. Nhóm là bên quyết định mục đích và cách xử lý dữ liệu nêu trong thông báo này. Liên hệ: fillback.team@gmail.com.",
    ],
  },
  {
    title: "Dữ liệu Fillback thu thập",
    paragraphs: [
      "Từ tài khoản Google: địa chỉ email, tên hiển thị và ảnh đại diện do Google cung cấp khi bạn đăng nhập.",
      "Khi đăng ký: xác nhận bạn đủ 18 tuổi và thời điểm bạn đồng ý Điều khoản sử dụng và thông báo này.",
      "Hồ sơ bắt buộc: trường học, năm học, nhóm ngành. Hồ sơ không bắt buộc: giới tính, độ tuổi, tình trạng đi làm, nhu cầu và lựa chọn nhận lời mời khảo sát.",
      "Khi bạn dùng dịch vụ: form bạn đăng, kể cả danh sách email bạn muốn loại trừ; lượt bạn điền gồm Mã Fillback, thời điểm bắt đầu và báo đã gửi, kết quả câu sàng lọc và cờ kiểm tra; lịch sử xu; khiếu nại, góp ý và thông báo; một số sự kiện sử dụng như việc xem hoặc bấm vào lời chào Gói Tăng tốc.",
      "Khi bạn mua Gói Tăng tốc: mã chuyển khoản và số tiền. Để hoàn tiền đúng tài khoản đã chuyển, nhóm Thanh toán xem tên và số tài khoản chuyển tiền trên sao kê ngân hàng của Fillback và không nhập vào hệ thống.",
      "Fillback không thu số điện thoại, mã số sinh viên hay ảnh thẻ.",
    ],
  },
  {
    title: "Fillback không lưu câu trả lời khảo sát",
    paragraphs: [
      "Khi bạn điền ngay trong Fillback, câu trả lời đi qua máy chủ Fillback để gửi tới Google Form và chấm câu kiểm tra chú ý, rồi bị bỏ đi, không ghi vào cơ sở dữ liệu hay nhật ký. Khi bạn điền trên trang Google Form, câu trả lời đi thẳng tới Google Form của người đăng.",
    ],
  },
  {
    title: "Mục đích sử dụng",
    paragraphs: [
      "Fillback dùng dữ liệu để nhận ra bạn khi đăng nhập; ghép bạn với form khớp tiêu chí; đối soát lượt, ghi xu và chống gian lận; xử lý khiếu nại, thanh toán và hoàn tiền; gửi thông báo trong ứng dụng; và tính các chỉ số tổng hợp cho báo cáo môn học. Chỉ số trong báo cáo ở dạng tổng hợp, không nêu tên hay email của ai.",
    ],
  },
  {
    title: "Cơ sở xử lý",
    paragraphs: [
      "Fillback xử lý dữ liệu dựa trên sự đồng ý của bạn ở bước đăng ký. Bạn rút lại đồng ý được bất cứ lúc nào bằng cách gửi email. Khi đó Fillback ngừng xử lý dữ liệu của bạn và bạn sẽ không dùng tiếp được dịch vụ.",
    ],
  },
  {
    title: "Ai thấy dữ liệu của bạn",
    paragraphs: [
      "Người đăng form không thấy email hay hồ sơ của người điền, chỉ thấy mã lượt, trạng thái, thời gian điền, số xu và cờ kiểm tra. Ở mục Có qua có lại, người đăng thấy form đang mở của người đã điền cho mình và số lượt người đó đã điền, không thấy người đó là ai. Người điền không thấy email của người đăng. Nhóm vận hành xem dữ liệu khi duyệt form, đối soát, xử lý khiếu nại, thanh toán hoặc yêu cầu của bạn. Fillback không bán và không chia sẻ dữ liệu cho bên khác, trừ các nhà cung cấp hạ tầng: Supabase lưu cơ sở dữ liệu và xử lý đăng nhập, Vercel chạy website, Google cung cấp đăng nhập và nhận câu trả lời gửi tới Google Form. Khi bạn mua Gói Tăng tốc, mã QR chuyển khoản được tạo qua dịch vụ VietQR.",
    ],
  },
  {
    title: "Nơi lưu và thời gian lưu",
    paragraphs: [
      "Dữ liệu được lưu trên máy chủ của Supabase và Vercel, có thể đặt ngoài Việt Nam. Fillback giữ dữ liệu đến khi kết thúc môn học và hoàn tất mọi khoản hoàn tiền, chậm nhất đến ngày 31/03/2027, sau đó xóa hoặc ẩn danh. Lịch sử xu được ghi nối tiếp và không sửa từng dòng. Khi bạn yêu cầu xóa tài khoản, Fillback xóa hồ sơ và email của bạn, còn lịch sử xu được giữ ở dạng không gắn với danh tính của bạn.",
    ],
  },
  {
    title: "Quyền của bạn",
    paragraphs: [
      "Bạn xem và sửa hồ sơ ở trang Hồ sơ. Bạn có thể yêu cầu bản sao dữ liệu, sửa dữ liệu, xóa tài khoản hoặc rút đồng ý qua email fillback.team@gmail.com. Fillback xác nhận yêu cầu trong 72 giờ và thực hiện trong 7 ngày.",
    ],
  },
  {
    title: "Dữ liệu trong Google Form của người đăng",
    paragraphs: [
      "Câu trả lời bạn gửi tới Google Form thuộc quyền quản lý của người đăng form. Người đăng chịu trách nhiệm về cách thu thập và sử dụng dữ liệu đó. Fillback không đọc bảng phản hồi của người đăng; người đăng chỉ dán cột Mã Fillback vào trang Đối soát.",
    ],
  },
  {
    title: "Thay đổi thông báo",
    paragraphs: [
      "Khi thông báo này thay đổi, Fillback đăng bản mới trên trang này kèm ngày cập nhật trước khi áp dụng.",
    ],
  },
];

export default function Page() {
  return (
    <>
      <h1 className="t-lt">Thông báo xử lý dữ liệu cá nhân</h1>
      <p className="t-cap c2">Cập nhật ngày {UPDATED}</p>

      {SECTIONS.map((s, i) => (
        <section key={s.title} className="flex flex-col gap-2">
          <h2 className="t-t2 mt-2">
            {i + 1}. {s.title}
          </h2>
          {s.paragraphs.map((p) => (
            <p key={p} className="t-sub">
              {p}
            </p>
          ))}
        </section>
      ))}

      <LegalLinks current="/legal/data-notice" />
    </>
  );
}
