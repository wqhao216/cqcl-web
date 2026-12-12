// Batch FG: Điều khoản sử dụng, văn bản nhóm đã chốt ngày 06/12/2026 (Product Document 9.2, cổng Free GO).
// Giữ nguyên câu chữ. Muốn sửa nội dung thì nhóm duyệt bản mới và đổi ngày cập nhật.
// Đối chiếu với code: docs/legal-fact-check.md.
// Batch MG1: mốc đối soát đổi ngày 12/12/2026 (tự chấp nhận 24 giờ, nhắc và chuyển vận hành 48 giờ), Hạo chốt.
// Số trong văn bản giữ dạng chữ, phải khớp lib/moc-doi-soat.ts.
import type { Metadata } from "next";
import { LegalLinks } from "@/components/legal-links";

export const metadata: Metadata = { title: "Điều khoản sử dụng" };

const UPDATED = "12/12/2026";

const SECTIONS: { title: string; paragraphs: string[] }[] = [
  {
    title: "Fillback là gì",
    paragraphs: [
      "Fillback là website giúp sinh viên tìm người trả lời khảo sát bằng cách trao đổi xu. Bạn điền form của người khác để nhận xu, rồi dùng xu để tuyển lượt trả lời cho form của mình. Fillback là dự án của một nhóm sinh viên trong một môn học về khởi nghiệp, đang chạy thử từ ngày 06/12 đến ngày 15/12/2026. Fillback giúp bạn có thêm lượt trả lời đúng đối tượng, nhưng không cam kết mẫu khảo sát đại diện về mặt thống kê.",
    ],
  },
  {
    title: "Ai được sử dụng",
    paragraphs: [
      "Bạn phải từ đủ 18 tuổi. Mỗi người chỉ dùng một tài khoản và đăng nhập bằng tài khoản Google của chính mình. Trường học, năm học và nhóm ngành trong hồ sơ phải đúng sự thật, vì Fillback dùng các thông tin này để ghép bạn với form phù hợp. Nếu bạn chọn chưa đủ 18 tuổi ở bước đăng ký, tài khoản vừa tạo sẽ bị xóa.",
    ],
  },
  {
    title: "Xu",
    paragraphs: [
      "Xu là đơn vị trao đổi nội bộ của Fillback. Xu không mua được bằng tiền, không đổi ra tiền và không chuyển giữa các tài khoản. Khi hoàn tất hồ sơ, bạn nhận 10 xu khởi đầu, dùng được ngay và có hạn 30 ngày. Xu nhận từ lượt điền được chấp nhận có hạn 24 tháng. Khi bạn dùng xu, hệ thống trừ xu gần hết hạn trước. Mỗi lượt điền được chấp nhận nhận 1 xu với form Ngắn từ 3 đến 5 phút, 2 xu với form Vừa từ 6 đến 10 phút và 3 xu với form Dài từ 11 đến 15 phút.",
    ],
  },
  {
    title: "Khi bạn đăng form",
    paragraphs: [
      "Mỗi tài khoản chỉ có một form ở trạng thái chờ duyệt, đang mở hoặc tạm dừng. Hạn chót của form không muộn hơn 23:59 ngày 15/12/2026. Nhóm vận hành duyệt mọi form trước khi mở, chạy thử để chốt thời lượng và mức xu, và có thể trả về hoặc từ chối form kèm lý do. Form phải dành cho sinh viên, có nội dung hợp pháp và không hỏi thông tin nhạy cảm. Khi form được duyệt, số xu bằng số lượt nhân với mức xu được giữ trước trong quỹ của form. Bạn chịu trách nhiệm về nội dung form và dữ liệu thu được trong Google Form của mình.",
    ],
  },
  {
    title: "Khi bạn điền form",
    paragraphs: [
      "Bạn tự điền, điền thật và chỉ điền một lượt cho mỗi form. Khi bạn bấm Bắt đầu, chỗ của bạn được giữ trong 60 phút. Với form dùng Mã Fillback, bạn điền đúng mã lượt Fillback cấp cho bạn vào câu Mã Fillback trong form và không sửa mã đó, vì người đăng dùng mã này để đối chiếu lượt của bạn.",
    ],
  },
  {
    title: "Đối soát, chấp nhận và từ chối lượt",
    paragraphs: [
      "Người đăng chỉ được từ chối lượt vì một trong ba lý do: mã không có trong bảng phản hồi; không đúng tiêu chí đã hỏi ở câu sàng lọc hoặc đã có trong hồ sơ; trượt câu kiểm tra chú ý đã công bố. Với form điền ngay trong Fillback, lượt gửi thành công tới Google, không có cờ và trả lời đúng câu kiểm tra được chấp nhận ngay; trả lời sai câu kiểm tra từ mức quy định trở lên thì lượt bị loại tự động. Với form dùng Mã Fillback, sau 24 giờ, lượt đã khớp mã và đủ điều kiện được tự chấp nhận. Sau 48 giờ, người đăng được nhắc, và form bị tạm dừng nếu người đăng chưa dán mã lần nào kể từ khi lượt được báo gửi. Sau 48 giờ, lượt chưa có quyết định được chuyển cho nhóm vận hành quyết định trong 24 giờ. Lượt có cờ điền nhanh bất thường, hoặc là lượt thứ 21 trở đi trong ngày của một người, không được tự chấp nhận và cũng không bị tự từ chối. Các mốc này áp dụng từ ngày 12/12/2026.",
    ],
  },
  {
    title: "Khiếu nại",
    paragraphs: [
      "Nếu lượt của bạn bị từ chối, bạn được khiếu nại một lần trong 48 giờ kể từ lúc từ chối, bằng nút Khiếu nại ở trang Lượt đã điền, mục góp ý trong ứng dụng hoặc email fillback.team@gmail.com. Nhóm vận hành trả lời trong 48 giờ và đó là quyết định cuối cùng. Nếu khiếu nại được chấp nhận, bạn nhận xu của lượt đó đúng một lần.",
    ],
  },
  {
    title: "Gói Tăng tốc",
    paragraphs: [
      "Gói Tăng tốc là dịch vụ trả phí bán lượt trả lời đã xác minh cho một form, chỉ mở bán khi Fillback thông báo. Giá, cách giao lượt và hoàn tiền được nêu ở trang Chính sách thanh toán và hoàn tiền. Form có Gói Tăng tốc được ưu tiên hiển thị, xếp xen kẽ với form thường trong danh sách Hợp với bạn. Người điền lượt Tăng tốc được chấp nhận nhận thêm số xu thưởng bằng số xu cơ bản của lượt đó.",
    ],
  },
  {
    title: "Hành vi bị cấm",
    paragraphs: [
      "Không dùng nhiều tài khoản, điền bừa, điền hộ, chia sẻ hay mua bán mã lượt, tạo phản hồi giả, hoặc đăng form lừa đảo, quảng cáo hay thu thập thông tin nhạy cảm. Khi phát hiện, nhóm vận hành có thể từ chối lượt, gỡ form, hạn chế hoặc khóa tài khoản. Nhóm vận hành ghi lại người quyết định, thời điểm và lý do cho mỗi quyết định.",
    ],
  },
  {
    title: "Giới hạn trách nhiệm",
    paragraphs: [
      "Fillback đang chạy thử nên có thể gián đoạn hoặc có lỗi. Với lượt dùng xu, Fillback không bảo đảm form nhận đủ số lượt trước hạn chót. Fillback không chịu trách nhiệm về nội dung form và cách người đăng dùng dữ liệu trong Google Form của họ. Khi phát hiện sai sót về xu, nhóm sửa bằng một giao dịch điều chỉnh có ghi lý do, không xóa lịch sử giao dịch.",
    ],
  },
  {
    title: "Thay đổi điều khoản",
    paragraphs: [
      "Khi điều khoản thay đổi, Fillback đăng bản mới trên trang này kèm ngày cập nhật trước khi áp dụng. Nếu bạn tiếp tục dùng Fillback sau ngày áp dụng, nghĩa là bạn đồng ý với bản mới.",
    ],
  },
  {
    title: "Liên hệ",
    paragraphs: ["Email: fillback.team@gmail.com. Bạn cũng có thể gửi góp ý ngay trong ứng dụng."],
  },
];

export default function Page() {
  return (
    <>
      <h1 className="t-lt">Điều khoản sử dụng</h1>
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

      <LegalLinks current="/legal/terms" />
    </>
  );
}
