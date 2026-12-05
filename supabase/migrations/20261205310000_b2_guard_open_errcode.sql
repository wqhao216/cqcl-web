-- Batch B2 (bổ sung) · 05/12/2026 · Trả lại mã lỗi FB019 cho trigger chặn mở form khi quỹ chưa đủ.
--
-- Vì sao: migration growth_features (03/12) viết lại tg_surveys_guard_open nhưng làm rơi mất
-- "using errcode = 'PT019'", nên trigger báo mã mặc định P0001. Khối "exception when sqlstate 'FB019'"
-- trong fn_review_survey (trả form về khi quỹ đã bị hoàn hết) vì thế không bao giờ bắt được, thao tác
-- duyệt báo lỗi thay vì trả form về cho người đăng. Thân hàm giữ nguyên bản growth_features, chỉ thêm errcode.
-- Create or replace giữ nguyên trigger surveys_guard_open đang gắn và quyền của hàm.

create or replace function public.tg_surveys_guard_open()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_points integer := case when new.approved_minutes is null then 99
                           when new.approved_minutes <= 5 then 1
                           when new.approved_minutes <= 10 then 2 else 3 end;
begin
  if new.status = 'open' and old.status is distinct from 'open'
     and public.fund_free_points(new.id) < v_points then
    raise exception 'SURVEY_OPEN_NEEDS_FUND: chỉ mở bài qua fn_review_survey sau khi đã giữ trước điểm'
      using errcode = 'FB019';
  end if;
  return new;
end;
$$;
