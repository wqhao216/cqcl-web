export const metadata = { title: "Thông báo xử lý dữ liệu cá nhân" };

export default function Page() {
  return (
    <>
      <h1 className="t-lt">Thông báo xử lý dữ liệu cá nhân</h1>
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
        <li>Bên xử lý dữ liệu: tên nhóm, cách liên hệ.</li>
        <li>
          Dữ liệu thu thập: email từ Google; trường học, năm học, nhóm ngành; các trường không
          bắt buộc (giới tính, độ tuổi, tình trạng đi làm, nhu cầu, đồng ý nhận lời mời khảo sát);
          lịch sử lượt điền và sổ điểm.
        </li>
        <li>Mục đích: nhận ra người dùng, ghép bài khớp tiêu chí, đối soát lượt, chống gian lận.</li>
        <li>Cơ sở xử lý: sự đồng ý của người dùng tại bước này.</li>
        <li>
          Ai thấy được gì: người đăng bài không thấy danh tính người điền; nhóm vận hành chỉ
          xem khi xử lý tranh chấp.
        </li>
        <li>Nơi lưu và thời gian lưu dữ liệu.</li>
        <li>
          Quyền của người dùng: xem, sửa, rút đồng ý, yêu cầu xoá tài khoản và cách thực hiện.
        </li>
        <li>Dữ liệu nằm trong Google Forms của người đăng bài: do người đăng bài chịu trách nhiệm.</li>
        <li>Cách thông báo khi thông báo này thay đổi.</li>
      </ol>
    </>
  );
}
