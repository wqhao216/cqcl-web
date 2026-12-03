export const metadata = { title: "Điều khoản sử dụng" };

export default function Page() {
  return (
    <>
      <h1 className="t-lt">Điều khoản sử dụng</h1>
      <p className="t-cap inline-flex w-fit items-center rounded-full bg-secondary px-2.5 py-1 text-secondary-foreground">
        Bản nháp · chờ nội dung chính thức
      </p>
      <p className="t-sub c2">
        Đây là trang giữ chỗ để màn hình đồng ý có link dẫn tới đúng chỗ. Nội dung dưới đây
        chỉ là khung mục, chưa phải văn bản có hiệu lực. Người phụ trách pháp lý của nhóm
        điền nội dung thật trước khi mở cho người dùng ngoài nhóm.
      </p>

      <h2 className="t-t2 mt-2">Khung mục cần viết</h2>
      <ol className="t-sub flex list-decimal flex-col gap-2 pl-5">
        <li>Phạm vi dịch vụ: nền tảng trao đổi lượt điền khảo sát giữa sinh viên bằng xu.</li>
        <li>Điều kiện tham gia: từ 18 tuổi, 1 người 1 tài khoản.</li>
        <li>Xu: cách nhận, cách dùng, 10 xu khởi đầu tặng khi tạo tài khoản, thời hạn của lô xu.</li>
        <li>Nghĩa vụ của người điền: điền thật, nộp mã, không điền hộ.</li>
        <li>Nghĩa vụ của người đăng bài: nội dung hợp pháp, đối soát trong 48 giờ.</li>
        <li>Hành vi bị cấm và hệ quả: hạn chế tài khoản, từ chối lượt, khoá tài khoản.</li>
        <li>Đối soát, từ chối lượt và khiếu nại: mốc thời gian, cách mở tranh chấp.</li>
        <li>Gói trả phí, hoàn tiền và cam kết 7 ngày.</li>
        <li>Giới hạn trách nhiệm của nhóm vận hành.</li>
        <li>Thay đổi điều khoản và cách thông báo.</li>
        <li>Liên hệ và cơ chế giải quyết khiếu nại.</li>
      </ol>
    </>
  );
}
