-- Batch TT2 (tăng trưởng, mục b): làm mạnh bản tóm tắt 08:00 và 20:00 (NT1) cho phần đối soát.
--
-- Hạo chốt 11/12 (thay cho tin nhắc đối soát riêng 8:30 và 20:00 trong kế hoạch tăng trưởng):
--   * KHÔNG thêm tin mới, KHÔNG đổi giờ gửi (digest_hours_vn), KHÔNG đổi push_kinds, KHÔNG đổi mốc 6/48/72/120 giờ.
--   * Bản tóm tắt mới (gọi là "v2") nói rõ phần đối soát cho từng form: tên form, số lượt chờ, lượt chờ lâu nhất,
--     mốc tự chấp nhận (72 giờ kể từ lượt chờ lâu nhất), link vào thẳng trang đối soát của form. Form đang tạm dừng
--     vì chờ đối soát thì ghi "đối soát để form chạy lại".
--   * Bản v2 còn gửi cho người đăng có lượt chờ đối soát quá digest_reconcile_min_hours (6 giờ) dù không có lượt mới
--     (bản cũ "v1" chỉ gửi khi có lượt mới hoặc có người cần điền lại, nên người có lượt chờ lâu không được nhắc).
--
-- AN TOÀN KHI TRIỂN KHAI: công tắc app_settings.digest_reconcile_v2 mặc định 'off'. Khi tắt, fn__run_digest gửi ĐÚNG
-- bản v1 như NT1 (cùng người nhận, cùng chữ, cùng link). Hạo xem kết quả chạy thử (fn__digest_preview) rồi mới bật:
--   update public.app_settings set value = 'on' where name = 'digest_reconcile_v2';
-- Chưa bật trước giờ gửi thì giờ đó vẫn gửi bản cũ.
--
-- Mục lục:
--   Phần 1. Cấu hình (3 dòng app_settings) và cột digest_log.variant.
--   Phần 2. fn__digest_reconcile: phần đối soát của một người đăng (chỉ đọc).
--   Phần 3. fn__digest_compose: soạn tin tóm tắt v1 hoặc v2 cho một người (chỉ đọc).
--   Phần 4. fn__run_digest: viết lại để dùng fn__digest_compose. Công tắc tắt thì kết quả y như NT1.
--   Phần 5. fn__digest_preview: chạy thử, chỉ đọc, chỉ trả số lượng và 3 nội dung mẫu (không email, không mã người dùng).
--   Phần 6. Quyền: mọi hàm mới là hàm nội bộ, không cấp cho client.
--
-- Không đụng xu, tiền hay trạng thái lượt. Chạy lại nhiều lần không lỗi.
-- Đã kiểm tra trước khi viết: chỉ 20261212110000_nt1_push_digest.sql định nghĩa fn__run_digest và bảng digest_log
-- (AD2 có tóm tắt quản trị riêng: fn__run_admin_digest, không dính tới hàm này).


-- ============================================================================
-- Phần 1. Cấu hình và cột nhật ký
-- ============================================================================
insert into public.app_settings (name, value) values
  ('digest_reconcile_v2', 'off'),          -- 'on' thì gửi bản tóm tắt v2; giá trị khác thì gửi bản v1 (NT1)
  ('digest_reconcile_min_hours', '6'),     -- v2: gửi cho người có lượt chờ đối soát quá số giờ này dù không có lượt mới
  ('digest_reconcile_max_forms', '2')      -- v2: số form được kể chi tiết trong một tin; còn lại gộp "Còn N form khác"
on conflict (name) do nothing;

-- Bản nào đã được gửi (để so trước và sau khi bật v2). Dòng cũ là v1.
alter table public.digest_log add column if not exists variant text not null default 'v1';
do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'digest_log_variant_check' and conrelid = 'public.digest_log'::regclass) then
    alter table public.digest_log add constraint digest_log_variant_check check (variant in ('v1', 'v2'));
  end if;
end;
$$;

-- Đọc số nguyên trong app_settings, sai định dạng thì dùng giá trị mặc định
create or replace function public.fn__setting_int(p_name text, p_default integer)
returns integer language sql stable security definer set search_path = '' as $$
  select coalesce((select case when btrim(a.value) ~ '^\d{1,4}$' then btrim(a.value)::integer end
                     from public.app_settings a where a.name = p_name), p_default)
$$;


-- ============================================================================
-- Phần 2. Phần đối soát của một người đăng (bản v2)
-- ============================================================================
-- Lượt chờ đối soát = lượt pending_review trên form của người đăng (không tính form seed, test), cùng điều kiện
-- n_pending của bản v1. Mỗi form: số lượt, lượt chờ lâu nhất (giờ, tính tới mốc gửi), mốc tự chấp nhận
-- (lượt lâu nhất + auto_accept_hours; đã qua mốc thì nói mốc chuyển nhóm vận hành = lượt lâu nhất + ops_hours).
-- Trả về:
--   pending  tổng lượt chờ;  forms  số form có lượt chờ;  stale  có lượt chờ quá digest_reconcile_min_hours;
--   paused   số form đang tạm dừng mà còn lượt chờ;  text  câu cho thân tin;  link  trang đối soát (1 form) hoặc danh sách.
create or replace function public.fn__digest_reconcile(p_user uuid, p_slot timestamptz)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_min_h   integer := public.fn__setting_int('digest_reconcile_min_hours', 6);
  v_max     integer := greatest(public.fn__setting_int('digest_reconcile_max_forms', 2), 1);
  v_acc_h   integer := public.fn__config('auto_accept_hours');
  v_ops_h   integer := public.fn__config('ops_hours');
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
    select s.id, s.title, s.status, s.paused_reason, count(*)::integer as n, min(t.submitted_at) as oldest
      from public.turns t join public.surveys s on s.id = t.survey_id
     where s.poster_id = p_user and not s.is_seed and not s.is_test and t.status = 'pending_review'
     group by s.id, s.title, s.status, s.paused_reason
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
    if f.oldest + make_interval(hours => v_acc_h) > p_slot then
      v_part := v_part || format(' Từ %s, lượt đủ điều kiện được tự chấp nhận.',
                                 to_char((f.oldest + make_interval(hours => v_acc_h)) at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM'));
    else
      v_part := v_part || format(' Lượt chưa có quyết định chuyển nhóm vận hành xét từ %s.',
                                 to_char((f.oldest + make_interval(hours => v_ops_h)) at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM'));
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


-- ============================================================================
-- Phần 3. Soạn tin tóm tắt cho một người (chỉ đọc, không ghi gì)
-- ============================================================================
-- p_v2 = false: ĐÚNG logic bản v1 của NT1 (chép nguyên văn từ thân vòng lặp fn__run_digest, 20261212110000):
--   cùng điều kiện gửi (lượt mới, hoặc có người cần điền lại và 24 giờ qua chưa nhắc), cùng tiêu đề, thân, link.
-- p_v2 = true: như v1, thêm:
--   * điều kiện gửi: có lượt chờ đối soát quá digest_reconcile_min_hours (dù không có lượt mới);
--   * câu "N lượt đang chờ bạn đối soát." thay bằng phần đối soát từng form (fn__digest_reconcile);
--   * tiêu đề khi không có lượt mới mà có lượt chờ: "N lượt đang chờ bạn đối soát", hoặc "Đối soát để form chạy lại"
--     khi có form đang tạm dừng;
--   * link: còn lượt chờ ở đúng 1 form thì vào thẳng trang đối soát của form đó.
-- Trả về send (có gửi không), title, body, link, n_new, n_forms, n_pending, n_recip, và cho chạy thử: rec_forms, paused.
create or replace function public.fn__digest_compose(p_user uuid, p_slot timestamptz, p_prev timestamptz, p_from text, p_v2 boolean)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_new     integer;
  v_forms   integer;
  v_pending integer;
  v_recip   integer;
  v_rec     jsonb;
  v_stale   boolean := false;
  v_title   text;
  v_body    text;
  v_link    text;
begin
  -- Chép nguyên văn bản v1
  select count(*), count(distinct t.survey_id) into v_new, v_forms
    from public.turns t join public.surveys s on s.id = t.survey_id
   where s.poster_id = p_user and not s.is_seed and not s.is_test
     and t.status in ('pending_review', 'ops_review', 'accepted')
     and t.submitted_at > p_prev and t.submitted_at <= p_slot;
  select count(*) into v_recip from (select distinct a.helper_id from public.fn__reciprocity_available(p_user) a) x;
  if v_recip > 0 and v_new = 0 and exists (
       select 1 from public.digest_log d
        where d.user_id = p_user and d.n_recip > 0 and d.slot_at > p_slot - interval '24 hours' and d.slot_at < p_slot) then
    v_recip := 0;   -- đã nhắc điền lại trong 24 giờ qua: không tạo tin chỉ để nhắc lại
  end if;

  if p_v2 then
    v_rec := public.fn__digest_reconcile(p_user, p_slot);
    v_stale := (v_rec ->> 'stale')::boolean;
  end if;

  if v_new = 0 and v_recip = 0 and not v_stale then
    return jsonb_build_object('send', false);
  end if;

  select count(*) into v_pending
    from public.turns t join public.surveys s on s.id = t.survey_id
   where s.poster_id = p_user and not s.is_seed and not s.is_test and t.status = 'pending_review';

  if not p_v2 then
    -- Bản v1 (NT1), nguyên văn
    v_title := case when v_new > 0 then format('Form của bạn có %s lượt điền mới', v_new)
                    else 'Có người đang chờ bạn điền lại' end;
    v_body := concat_ws(' ',
      case when v_new > 0 then format('%s: %s lượt mới ở %s form.', p_from, v_new, v_forms) end,
      case when v_pending > 0 then format('%s lượt đang chờ bạn đối soát.', v_pending) end,
      case when v_recip > 0 then format('%s người từng điền cho bạn đang cần lượt, tranh thủ điền lại nha.', v_recip) end);
    v_link := case when v_pending > 0 then '/poster/surveys'
                   when v_recip > 0 then '/co-qua-co-lai'
                   else '/poster/surveys' end;
  else
    -- Bản v2
    v_title := case when v_new > 0 then format('Form của bạn có %s lượt điền mới', v_new)
                    when v_pending > 0 and (v_rec ->> 'paused')::integer > 0 then 'Đối soát để form chạy lại'
                    when v_pending > 0 then format('%s lượt đang chờ bạn đối soát', v_pending)
                    else 'Có người đang chờ bạn điền lại' end;
    v_body := concat_ws(' ',
      case when v_new > 0 then format('%s: %s lượt mới ở %s form.', p_from, v_new, v_forms) end,
      case when v_pending > 0 then nullif(v_rec ->> 'text', '') end,
      case when v_recip > 0 then format('%s người từng điền cho bạn đang cần lượt, tranh thủ điền lại nha.', v_recip) end);
    v_link := case when v_pending > 0 then v_rec ->> 'link'
                   when v_recip > 0 then '/co-qua-co-lai'
                   else '/poster/surveys' end;
  end if;

  return jsonb_build_object(
    'send', true, 'title', v_title, 'body', v_body, 'link', v_link,
    'n_new', v_new, 'n_forms', v_forms, 'n_pending', v_pending, 'n_recip', v_recip,
    'rec_forms', coalesce((v_rec ->> 'forms')::integer, 0), 'paused', coalesce((v_rec ->> 'paused')::integer, 0));
end;
$$;


-- ============================================================================
-- Phần 4. fn__run_digest (bản mới)
-- ============================================================================
-- Chép từ 20261212110000_nt1_push_digest.sql (Phần 6). Giữ nguyên: đọc giờ gửi, khóa tư vấn, tính mốc và mốc trước,
-- vòng lặp mọi người đã xong onboarding, khóa chống trùng digest:<người>:<ngày>:<giờ>, ghi digest_log, gọi fn__push_kick.
-- Đổi: thân vòng lặp gọi fn__digest_compose (v1 hoặc v2 theo công tắc), digest_log ghi thêm variant,
-- kết quả trả thêm variant. Công tắc tắt thì người nhận, chữ và link y như bản NT1.
create or replace function public.fn__run_digest(p_now timestamptz default now())
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_cfg     text;
  v_hours   integer[];
  v_local   timestamp := p_now at time zone 'Asia/Ho_Chi_Minh';
  v_h       integer := extract(hour from (p_now at time zone 'Asia/Ho_Chi_Minh'))::integer;
  v_prev_h  integer;
  v_slot    timestamptz;
  v_prev    timestamptz;
  v_from    text;
  v_v2      boolean := coalesce((select btrim(a.value) from public.app_settings a where a.name = 'digest_reconcile_v2'), '') = 'on';
  u         record;
  v_msg     jsonb;
  v_key     text;
  v_nid     bigint;
  v_users   integer := 0;
  v_made    integer := 0;
begin
  select value into v_cfg from public.app_settings where name = 'digest_hours_vn';
  select array_agg(distinct x::integer order by x::integer) into v_hours
    from unnest(string_to_array(regexp_replace(coalesce(v_cfg, ''), '\s', '', 'g'), ',')) x
   where x ~ '^\d{1,2}$' and x::integer between 0 and 23;
  if v_hours is null or not (v_h = any (v_hours)) then
    return jsonb_build_object('skipped', true, 'hour_vn', v_h);
  end if;
  if not pg_catalog.pg_try_advisory_xact_lock(pg_catalog.hashtext('fillback-digest')) then
    return jsonb_build_object('skipped', true, 'reason', 'locked');
  end if;

  v_slot := date_trunc('hour', v_local) at time zone 'Asia/Ho_Chi_Minh';
  select max(x) into v_prev_h from unnest(v_hours) x where x < v_h;
  if v_prev_h is not null then
    v_prev := (date_trunc('day', v_local) + make_interval(hours => v_prev_h)) at time zone 'Asia/Ho_Chi_Minh';
    v_from := format('Từ %s hôm nay', v_prev_h || ':00');
  else
    v_prev_h := v_hours[array_length(v_hours, 1)];
    v_prev := (date_trunc('day', v_local) - interval '1 day' + make_interval(hours => v_prev_h)) at time zone 'Asia/Ho_Chi_Minh';
    v_from := format('Từ %s hôm qua', v_prev_h || ':00');
  end if;

  for u in select p.id from public.profiles p where p.onboarded_at is not null order by p.id loop
    v_users := v_users + 1;
    v_msg := public.fn__digest_compose(u.id, v_slot, v_prev, v_from, v_v2);
    continue when not (v_msg ->> 'send')::boolean;

    v_key := format('digest:%s:%s:%s', u.id, to_char(v_slot at time zone 'Asia/Ho_Chi_Minh', 'YYYY-MM-DD'), v_h);
    if public.fn__notify(u.id, 'digest', v_msg ->> 'title', v_msg ->> 'body', v_msg ->> 'link', v_key) then
      select n.id into v_nid from public.notifications n where n.dedupe_key = v_key;
      insert into public.digest_log (user_id, slot_at, n_new, n_forms, n_pending, n_recip, notification_id, variant)
      values (u.id, v_slot, (v_msg ->> 'n_new')::integer, (v_msg ->> 'n_forms')::integer, (v_msg ->> 'n_pending')::integer,
              (v_msg ->> 'n_recip')::integer, v_nid, case when v_v2 then 'v2' else 'v1' end)
      on conflict (user_id, slot_at) do nothing;
      v_made := v_made + 1;
    end if;
  end loop;

  if v_made > 0 then
    begin
      perform public.fn__push_kick();   -- gửi ngay, không chờ lượt chạy 2 phút của fillback-push
    exception when others then
      raise warning 'fn__run_digest: kick lỗi (%)', sqlstate;
    end;
  end if;
  return jsonb_build_object('skipped', false, 'slot', v_slot, 'prev', v_prev, 'users', v_users, 'created', v_made,
                            'variant', case when v_v2 then 'v2' else 'v1' end);
end;
$$;
-- Lịch pg_cron 'fillback-digest' (đầu mỗi giờ) giữ nguyên: migration này không đặt lại lịch.


-- ============================================================================
-- Phần 5. Chạy thử (chỉ đọc)
-- ============================================================================
-- Tính như thể tới mốc gửi p_at (mặc định: mốc 08:00 hoặc 20:00 kế tiếp theo digest_hours_vn), cho CẢ v1 và v2,
-- không ghi thông báo, không ghi digest_log, không đẩy tin. Không trả email hay mã người dùng.
-- Trả về: mốc, công tắc hiện tại, số người nhận v1 và v2, số người chỉ nhận ở v2, số người có phần đối soát,
-- số người có form đang tạm dừng vì chờ đối soát, số người nhận v2 là người dùng thật (bỏ tài khoản nhóm và test),
-- và tối đa 3 tin mẫu v2 có phần đối soát (ưu tiên: có form tạm dừng, có nhiều form, còn lại).
-- Gọi ở SQL Editor:  select public.fn__digest_preview();
create or replace function public.fn__digest_preview(p_at timestamptz default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_cfg     text;
  v_hours   integer[];
  v_local   timestamp;
  v_h       integer;
  v_prev_h  integer;
  v_slot    timestamptz;
  v_prev    timestamptz;
  v_from    text;
  u         record;
  v1        jsonb;
  v2        jsonb;
  v_n1      integer := 0;
  v_n2      integer := 0;
  v_only2   integer := 0;
  v_rec     integer := 0;
  v_paused  integer := 0;
  v_real2   integer := 0;
  v_cand    jsonb := '[]'::jsonb;
  v_samples jsonb;
begin
  select value into v_cfg from public.app_settings where name = 'digest_hours_vn';
  select array_agg(distinct x::integer order by x::integer) into v_hours
    from unnest(string_to_array(regexp_replace(coalesce(v_cfg, ''), '\s', '', 'g'), ',')) x
   where x ~ '^\d{1,2}$' and x::integer between 0 and 23;
  if v_hours is null then
    return jsonb_build_object('error', 'digest_hours_vn trống');
  end if;
  -- Mốc gửi: p_at làm tròn xuống giờ; không truyền thì lấy mốc kế tiếp sau bây giờ
  if p_at is null then
    select min(c) at time zone 'Asia/Ho_Chi_Minh' into v_slot
      from (select date_trunc('day', now() at time zone 'Asia/Ho_Chi_Minh') + d * interval '1 day' + make_interval(hours => h) as c
              from unnest(v_hours) h, generate_series(0, 1) d) x
     where c > now() at time zone 'Asia/Ho_Chi_Minh';
  else
    v_slot := date_trunc('hour', p_at at time zone 'Asia/Ho_Chi_Minh') at time zone 'Asia/Ho_Chi_Minh';
  end if;
  v_local := v_slot at time zone 'Asia/Ho_Chi_Minh';
  v_h := extract(hour from v_local)::integer;
  if not (v_h = any (v_hours)) then
    return jsonb_build_object('error', format('%s giờ không phải giờ gửi tóm tắt (%s)', v_h, v_cfg));
  end if;
  -- Mốc trước: y như fn__run_digest
  select max(x) into v_prev_h from unnest(v_hours) x where x < v_h;
  if v_prev_h is not null then
    v_prev := (date_trunc('day', v_local) + make_interval(hours => v_prev_h)) at time zone 'Asia/Ho_Chi_Minh';
    v_from := format('Từ %s hôm nay', v_prev_h || ':00');
  else
    v_prev_h := v_hours[array_length(v_hours, 1)];
    v_prev := (date_trunc('day', v_local) - interval '1 day' + make_interval(hours => v_prev_h)) at time zone 'Asia/Ho_Chi_Minh';
    v_from := format('Từ %s hôm qua', v_prev_h || ':00');
  end if;

  for u in select p.id, (p.is_team_member or p.is_test) as excluded
             from public.profiles p where p.onboarded_at is not null order by p.id loop
    v1 := public.fn__digest_compose(u.id, v_slot, v_prev, v_from, false);
    v2 := public.fn__digest_compose(u.id, v_slot, v_prev, v_from, true);
    if (v1 ->> 'send')::boolean then v_n1 := v_n1 + 1; end if;
    continue when not (v2 ->> 'send')::boolean;
    v_n2 := v_n2 + 1;
    if not (v1 ->> 'send')::boolean then v_only2 := v_only2 + 1; end if;
    if not u.excluded then v_real2 := v_real2 + 1; end if;
    if (v2 ->> 'n_pending')::integer > 0 then
      v_rec := v_rec + 1;
      v_cand := v_cand || jsonb_build_array(jsonb_build_object(
        'title', v2 ->> 'title', 'body', v2 ->> 'body', 'link', v2 ->> 'link',
        'paused', (v2 ->> 'paused')::integer > 0, 'multi', (v2 ->> 'rec_forms')::integer > 1));
    end if;
    if (v2 ->> 'paused')::integer > 0 then v_paused := v_paused + 1; end if;
  end loop;

  -- 3 tin mẫu: tin đầu có form tạm dừng, tin sau có nhiều form, rồi các tin còn lại theo thứ tự
  select coalesce(jsonb_agg(x.c - 'paused' - 'multi' order by x.pick), '[]'::jsonb) into v_samples
    from (select c, row_number() over (order by case when (c ->> 'paused')::boolean then 0
                                                     when (c ->> 'multi')::boolean then 1 else 2 end, ord) as pick
            from jsonb_array_elements(v_cand) with ordinality e(c, ord)) x
   where x.pick <= 3;

  return jsonb_build_object(
    'slot_vn', to_char(v_local, 'HH24:MI DD/MM/YYYY'),
    'switch_now', coalesce((select a.value from public.app_settings a where a.name = 'digest_reconcile_v2'), 'off'),
    'v1_recipients', v_n1,
    'v2_recipients', v_n2,
    'v2_only_new_recipients', v_only2,
    'v2_with_reconcile', v_rec,
    'v2_with_paused_form', v_paused,
    'v2_real_users', v_real2,
    'samples_v2', v_samples);
end;
$$;


-- ============================================================================
-- Phần 6. Quyền: hàm nội bộ, chỉ chủ hàm (postgres, cũng là người chạy pg_cron và SQL Editor) gọi được
-- ============================================================================
revoke all on function public.fn__setting_int(text, integer) from public, anon, authenticated;
revoke all on function public.fn__digest_reconcile(uuid, timestamptz) from public, anon, authenticated;
revoke all on function public.fn__digest_compose(uuid, timestamptz, timestamptz, text, boolean) from public, anon, authenticated;
revoke all on function public.fn__run_digest(timestamptz) from public, anon, authenticated;
revoke all on function public.fn__digest_preview(timestamptz) from public, anon, authenticated;
