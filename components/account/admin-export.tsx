// Batch EX1: thẻ "Xuất dữ liệu" ở trang Quản trị. Mỗi nút tải 1 file CSV, số liệu lấy ngay lúc bấm.
import { EXPORT_KINDS } from "@/lib/admin-export";

export function AdminExport() {
  return (
    <section className="card-soft space-y-4 p-6">
      <div className="space-y-1">
        <h2 className="t-hl">Xuất dữ liệu (CSV)</h2>
        <p className="t-sub c2">
          Số liệu realtime lúc bấm, gồm cả tài khoản nhóm và test (có cột để lọc). Các hàng chờ ở trên nằm ở cột “Hàng chờ quản trị” của file Lượt điền. Mở bằng Excel hoặc Google Sheets (Tệp, Nhập).
        </p>
      </div>
      <div className="grid gap-3 sm:grid-cols-2">
        {EXPORT_KINDS.map((k) => (
          <a
            key={k.kind}
            href={`/api/admin/export?kind=${k.kind}`}
            download
            className="rounded-2xl border p-4 transition hover:bg-muted"
          >
            <p className="font-bold">Tải {k.label}</p>
            <p className="t-sub c2">{k.note}</p>
          </a>
        ))}
      </div>
    </section>
  );
}
