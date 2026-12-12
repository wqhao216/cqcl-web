// Mốc đối soát hiển thị trên giao diện. Phải khớp public.app_config (Hạo đổi ngày 12/12/2026).
// Đổi app_config thì sửa luôn file này.
export const MOC_TU_DUYET_GIO = 24; // auto_accept_hours
export const MOC_NHAC_TAM_DUNG_GIO = 48; // pause_hours
export const MOC_VAN_HANH_GIO = 48; // ops_hours
export const VAN_HANH_QUYET_GIO = 24; // nhóm vận hành quyết trong

// Người điền có kết quả chậm nhất sau (mốc vận hành + thời gian vận hành quyết), tính theo ngày: 3 ngày.
export const CHAM_NHAT_NGAY = Math.ceil((MOC_VAN_HANH_GIO + VAN_HANH_QUYET_GIO) / 24);
