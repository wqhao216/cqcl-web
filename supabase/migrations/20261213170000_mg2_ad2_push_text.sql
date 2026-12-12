-- Batch MG2: tin báo quản trị "Lượt cần vận hành quyết" đọc số giờ từ app_config.ops_hours.
-- Vì sao: ngày 12/12/2026 Hạo đổi app_config.ops_hours từ 120 xuống 48 (Batch MG1 sửa chữ giao diện). Tin AD2
-- (tg_notify_admin_ops, migration 20261212120000_ad2_admin_push.sql) ghi cứng "quá 120 giờ" nên báo sai mốc.
-- Chỉ thay đúng hàm này bằng create or replace. Thân hàm chép nguyên từ AD2, chỉ đổi câu chữ: "120" thành
-- public.fn__config('ops_hours'). Giữ nguyên: tiêu đề, link, dedupe 1 tin mỗi form mỗi giờ, người được loại trừ,
-- câu "Nhóm vận hành quyết trong 24 giờ", khối bắt lỗi, trigger turns_notify_admin_ops (không tạo lại).
-- Không đổi bảng, xu, ví, quỹ, lượt, đơn. Chạy lại nhiều lần không sao.

-- 5c. Lượt chuyển sang chờ vận hành (mốc ops_hours): gom theo form, mỗi form tối đa 1 tin mỗi giờ.
create or replace function public.tg_notify_admin_ops()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_title  text;
  v_poster uuid;
begin
  begin
    select coalesce(nullif(btrim(s.title), ''), 'Form không có tiêu đề'), s.poster_id into v_title, v_poster
      from public.surveys s where s.id = new.survey_id;
    perform public.fn__notify_admins('admin_ops_review', 'Lượt cần vận hành quyết',
      format('%sForm "%s" có lượt quá %s giờ chưa có quyết định. Nhóm vận hành quyết trong 24 giờ.',
             public.fn__admin_label(v_poster, new.survey_id), left(v_title, 120), public.fn__config('ops_hours')),
      '/admin',
      'admin:ops:' || new.survey_id || ':' || to_char(now() at time zone 'Asia/Ho_Chi_Minh', 'YYYYMMDDHH24'),
      array[v_poster]);
  exception when others then
    raise warning 'tg_notify_admin_ops %: % %', new.id, sqlstate, sqlerrm;
  end;
  return null;
end;
$$;

revoke all on function public.tg_notify_admin_ops() from public, anon, authenticated;
