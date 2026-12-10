"use client";

// Batch ED1: hộp thoại "Kiểm tra lại trước khi gửi". Tóm tắt các thông tin dễ sai trước khi gửi duyệt:
// link và cách điền, thời lượng và xu mỗi lượt, số lượt, số xu cần, hạn chót, người điền, câu sàng lọc, câu kiểm tra chú ý.
// Cùng kiểu hộp thoại với components/participant/appeal-button.tsx (lớp phủ, card-soft, role="dialog"), đóng bằng Esc.
// Batch GH1: trang Gia hạn dùng lại hộp thoại này với tiêu đề, câu dưới tiêu đề, chữ trên nút riêng (props tùy chọn)
// và phần children (câu báo lỗi, nút thử lại) đặt dưới bảng tóm tắt.
import { useEffect, useRef, useState } from "react";

export type ReviewRow = {
  label: string;
  /** Dạng hàm thì nhận giờ hiện tại (dòng hạn chót ghi "còn bao lâu") */
  value: React.ReactNode | ((now: number) => React.ReactNode);
  /** id phần của bộ sửa để nút "Sửa" cuộn tới */
  target?: string;
};

export function SubmitReviewDialog({
  rows,
  busy,
  onEdit,
  onConfirm,
  title = "Kiểm tra lại trước khi gửi",
  note = "Sau khi được duyệt, form không sửa được thời lượng hay tiêu chí người điền. Số lượt và hạn chót thì thêm, lùi được bằng nút Thêm lượt.",
  confirmLabel = "Gửi duyệt",
  busyLabel = "Đang gửi...",
  children,
}: {
  rows: ReviewRow[];
  busy: boolean;
  /** Đóng hộp thoại; target: id phần cần cuộn tới */
  onEdit: (target?: string) => void;
  onConfirm: () => void;
  title?: string;
  note?: string;
  confirmLabel?: string;
  busyLabel?: string;
  children?: React.ReactNode;
}) {
  const box = useRef<HTMLDivElement>(null);
  // Đếm "còn bao lâu" theo giờ hiện tại, cập nhật mỗi 30 giây khi hộp thoại mở lâu
  const [now, setNow] = useState(() => Date.now());

  // Mở hộp thoại: đưa tiêu điểm vào hộp (đọc màn hình đọc tiêu đề), cập nhật "còn bao lâu" mỗi 30 giây
  useEffect(() => {
    box.current?.focus();
    const tick = setInterval(() => setNow(Date.now()), 30000);
    return () => clearInterval(tick);
  }, []);

  // Esc = Sửa lại (không đóng khi đang gửi)
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape" && !busy) onEdit();
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [busy, onEdit]);

  return (
    <div
      className="fixed inset-0 z-50 flex items-end justify-center bg-black/30 p-3 sm:items-center"
      role="dialog"
      aria-modal="true"
      aria-labelledby="submit-review-title"
      onClick={() => !busy && onEdit()}
    >
      <div
        ref={box}
        tabIndex={-1}
        className="card-soft max-h-[90vh] w-full max-w-[560px] space-y-4 overflow-y-auto p-6 outline-none"
        onClick={(e) => e.stopPropagation()}
      >
        <div className="space-y-1">
          <p id="submit-review-title" className="t-t2">
            {title}
          </p>
          <p className="t-sub c2">{note}</p>
        </div>

        <dl className="divide-y divide-border rounded-2xl bg-muted/50 px-4">
          {rows.map((r) => (
            <div key={r.label} className="flex items-start gap-3 py-3">
              <dt className="t-foot c2 w-[118px] flex-none pt-0.5">{r.label}</dt>
              <dd className="t-sub min-w-0 flex-1 break-words">
                {typeof r.value === "function" ? r.value(now) : r.value}
              </dd>
              {r.target && (
                <button
                  type="button"
                  disabled={busy}
                  onClick={() => onEdit(r.target)}
                  className="t-foot flex-none font-semibold underline underline-offset-4 disabled:opacity-50"
                >
                  Sửa
                </button>
              )}
            </div>
          ))}
        </dl>

        {children}

        <div className="flex flex-wrap justify-end gap-2">
          <button
            type="button"
            disabled={busy}
            onClick={() => onEdit()}
            className="press h-11 rounded-full border border-border bg-card px-5 text-[15px] font-semibold disabled:opacity-50"
          >
            Sửa lại
          </button>
          <button
            type="button"
            disabled={busy}
            onClick={onConfirm}
            className="press h-11 rounded-full bg-primary px-6 text-[15px] font-semibold text-primary-foreground disabled:opacity-50"
          >
            {busy ? busyLabel : confirmLabel}
          </button>
        </div>
      </div>
    </div>
  );
}
