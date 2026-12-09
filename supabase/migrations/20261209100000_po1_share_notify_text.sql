-- Batch PO1 · 09/12/2026 · Chữ thông báo "Form đã được duyệt" dẫn người đăng tới thẻ chia sẻ.
-- Chép public.tg_notify_survey() từ 20261206120000_a7_notifications.sql (bản mới nhất, không migration nào sau
-- định nghĩa lại), CHỈ ĐỔI nội dung nhánh survey_approved:
--   cũ: "<tiêu đề>" đang mở, người điền đã thấy form của bạn.
--   mới: "<tiêu đề>" đang mở. Bấm vào đây để lấy link chia sẻ cho bạn bè.
-- Link giữ /poster/surveys/<id> (trang này giờ có thẻ chia sẻ cho form đang mở). Ba nhánh còn lại giữ nguyên từng chữ.
-- Create or replace giữ nguyên trigger surveys_notify và quyền đã thu hồi ở A7. Không đổi xu, trạng thái lượt hay form.

create or replace function public.tg_notify_survey()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_title text := coalesce(nullif(btrim(new.title), ''), 'Form không có tiêu đề');
  v_stamp text := floor(extract(epoch from coalesce(new.reviewed_at, now())))::bigint::text;
begin
  begin
    if new.status = 'open' and old.status = 'pending_review' then
      perform public.fn__notify(new.poster_id, 'survey_approved',
        'Form đã được duyệt',
        format('"%s" đang mở. Bấm vào đây để lấy link chia sẻ cho bạn bè.', v_title),
        '/poster/surveys/' || new.id,
        'survey:' || new.id || ':approved');

    elsif new.status = 'returned' and old.status is distinct from 'returned' then
      perform public.fn__notify(new.poster_id, 'survey_returned',
        'Form bị trả về, cần sửa',
        format('"%s". Lý do: %s', v_title, coalesce(new.review_note, 'không ghi')),
        '/poster/surveys/' || new.id,
        'survey:' || new.id || ':returned:' || v_stamp);

    elsif new.status = 'rejected' and old.status is distinct from 'rejected' then
      perform public.fn__notify(new.poster_id, 'survey_rejected',
        'Form bị từ chối',
        format('"%s". Lý do: %s', v_title, coalesce(new.review_note, 'không ghi')),
        '/poster/surveys/' || new.id,
        'survey:' || new.id || ':rejected');

    elsif new.status = 'paused' and new.paused_reason = 'unreconciled_48h'
          and (old.status is distinct from 'paused' or old.paused_reason is distinct from 'unreconciled_48h') then
      -- now() cố định trong 1 giao dịch: cùng lần chạy không tạo 2 dòng; lần tạm dừng sau (sau khi mở lại) có dòng mới
      perform public.fn__notify(new.poster_id, 'survey_paused',
        'Form tạm dừng vì chưa đối soát',
        format('"%s" có lượt chờ quá %s giờ mà bạn chưa dán mã. Dán mã từ bảng phản hồi để form mở lại.',
               v_title, public.fn__config('pause_hours')),
        '/poster/surveys/' || new.id || '/reconcile',
        'survey:' || new.id || ':paused48:' || floor(extract(epoch from now()))::bigint::text);
    end if;
  exception when others then
    raise warning 'tg_notify_survey %: % %', new.id, sqlstate, sqlerrm;
  end;
  return null;
end;
$$;

revoke all on function public.tg_notify_survey() from public, anon, authenticated;
