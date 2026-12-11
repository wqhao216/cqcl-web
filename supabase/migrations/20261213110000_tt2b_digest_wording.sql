-- Batch TT2b: sửa câu mốc thời gian trong phần đối soát của bản tóm tắt v2 (TT2). Hạo chốt 11/12.
--
-- Vì sao: câu cũ "Từ <72 giờ>, lượt đủ điều kiện được tự chấp nhận." dễ khiến người đăng yên tâm chờ. Lượt chưa khớp mã
-- (người đăng chưa dán mã) KHÔNG được tự chấp nhận: tới mốc ops_hours (120 giờ) lượt chuyển sang nhóm vận hành.
-- Câu mới cho mỗi form có lượt chờ:
--   form điền trên form gốc (link):  "Dán mã từ bảng phản hồi để lượt được chấp nhận. Chưa dán thì từ <mốc 120 giờ> lượt
--                                     chuyển sang nhóm vận hành."
--   form điền trên Fillback (relay): "Xem và chấp nhận hoặc từ chối lượt. Chưa quyết thì từ <mốc 120 giờ> lượt chuyển sang
--                                     nhóm vận hành."  (không có mã để dán: lượt còn chờ ở đây là lượt bị gắn cờ)
-- <mốc 120 giờ> = lượt chờ lâu nhất của form + ops_hours, giờ VN, dạng HH:MI DD/MM.
-- Giữ nguyên mọi phần khác: tên form, số lượt, lượt chờ lâu nhất, "Form đang tạm dừng, đối soát để form chạy lại",
-- tiêu đề, link, điều kiện gửi, công tắc digest_reconcile_v2, giờ gửi, push_kinds, mốc 6/48/72/120 giờ.
-- Không đụng xu, tiền hay trạng thái lượt. Chạy lại nhiều lần không lỗi.
-- Không sửa file migration TT2: chỉ create or replace hàm fn__digest_reconcile ở đây.
-- Đã kiểm tra: chỉ 20261213100000_tt2_digest_reconcile.sql định nghĩa fn__digest_reconcile trước file này.


-- fn__digest_reconcile: chép từ 20261213100000_tt2_digest_reconcile.sql (Phần 2). Đổi (ghi "TT2b"):
--   * đọc thêm s.fill_mode;
--   * thay câu mốc tự chấp nhận / mốc vận hành bằng câu ở trên (bỏ biến v_acc_h, thêm v_ops).
create or replace function public.fn__digest_reconcile(p_user uuid, p_slot timestamptz)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_min_h   integer := public.fn__setting_int('digest_reconcile_min_hours', 6);
  v_max     integer := greatest(public.fn__setting_int('digest_reconcile_max_forms', 2), 1);
  v_ops_h   integer := public.fn__config('ops_hours');
  v_ops     text;
  f         record;
  v_i       integer := 0;
  v_pending integer := 0;
  v_forms   integer := 0;
  v_paused  integer := 0;
  v_stale   boolean := false;
  v_parts   text[] := '{}';
  v_title   text;
  v_age     integer;
  v_part    text;
  v_one     uuid;
begin
  for f in
    select s.id, s.title, s.status, s.paused_reason, s.fill_mode, count(*)::integer as n, min(t.submitted_at) as oldest
      from public.turns t join public.surveys s on s.id = t.survey_id
     where s.poster_id = p_user and not s.is_seed and not s.is_test and t.status = 'pending_review'
     group by s.id, s.title, s.status, s.paused_reason, s.fill_mode
     order by min(t.submitted_at), s.id
  loop
    v_i := v_i + 1;
    v_forms := v_forms + 1;
    v_pending := v_pending + f.n;
    v_one := f.id;
    if f.oldest < p_slot - make_interval(hours => v_min_h) then
      v_stale := true;
    end if;
    if f.status = 'paused' and f.paused_reason in ('unreconciled_48h', 'insufficient_fund') then
      v_paused := v_paused + 1;
    end if;
    continue when v_i > v_max;

    v_title := coalesce(nullif(btrim(f.title), ''), 'chưa có tiêu đề');
    if char_length(v_title) > 40 then
      v_title := btrim(left(v_title, 39)) || '…';
    end if;
    v_age := floor(extract(epoch from (p_slot - f.oldest)) / 3600)::integer;
    v_part := format('Form "%s": %s lượt chờ đối soát, lâu nhất %s.', v_title, f.n,
                     case when v_age < 1 then 'dưới 1 giờ' else v_age || ' giờ' end);
    -- TT2b: bỏ câu "lượt đủ điều kiện được tự chấp nhận" (lượt chưa khớp mã không tự chấp nhận). Nói việc cần làm
    -- và mốc chuyển nhóm vận hành (lượt chờ lâu nhất + ops_hours). Form điền trên Fillback không có mã để dán:
    -- lượt còn chờ ở đó là lượt bị gắn cờ, người đăng tự chấp nhận hoặc từ chối.
    v_ops := to_char((f.oldest + make_interval(hours => v_ops_h)) at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM');
    if f.fill_mode = 'relay' then
      v_part := v_part || format(' Xem và chấp nhận hoặc từ chối lượt. Chưa quyết thì từ %s lượt chuyển sang nhóm vận hành.', v_ops);
    else
      v_part := v_part || format(' Dán mã từ bảng phản hồi để lượt được chấp nhận. Chưa dán thì từ %s lượt chuyển sang nhóm vận hành.', v_ops);
    end if;
    if f.status = 'paused' and f.paused_reason in ('unreconciled_48h', 'insufficient_fund') then
      v_part := v_part || ' Form đang tạm dừng, đối soát để form chạy lại.';
    end if;
    v_parts := v_parts || v_part;
  end loop;

  if v_forms > v_max then
    v_parts := v_parts || format('Còn %s form khác có lượt chờ.', v_forms - v_max);
  end if;
  return jsonb_build_object(
    'pending', v_pending, 'forms', v_forms, 'stale', v_stale, 'paused', v_paused,
    'text', array_to_string(v_parts, ' '),
    'link', case when v_forms = 1 then '/poster/surveys/' || v_one::text || '/reconcile' else '/poster/surveys' end);
end;
$$;

revoke all on function public.fn__digest_reconcile(uuid, timestamptz) from public, anon, authenticated;
