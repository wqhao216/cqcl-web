-- Batch A7: mục Thông báo trên web (pilot chưa có dịch vụ email, batch này KHÔNG gửi email).
-- 1. Bảng notifications. RLS: người dùng chỉ đọc thông báo của mình. Client không insert, không update trực tiếp:
--    đánh dấu đã đọc qua fn_mark_notifications_read, tạo thông báo chỉ qua hàm nội bộ fn__notify (không grant).
-- 2. dedupe_key unique: fn__notify dùng "on conflict do nothing", chạy lại sự kiện không tạo thông báo trùng.
-- 3. Trigger gắn vào đúng chỗ trạng thái đổi (mọi đường đi đều qua update, nên bắt được cả hàm cũ lẫn hàm mới):
--    surveys: được duyệt, bị trả về, bị từ chối (kèm lý do), tạm dừng vì chưa đối soát quá 48 giờ;
--    turns:   được chấp nhận (kèm số xu), bị từ chối (kèm lý do và hạn khiếu nại);
--    disputes: kết quả khiếu nại.
-- 4. fn_run_deadlines (chép từ a4_appeal) thêm khối g: báo lượt chờ đối soát (T0 + 6 giờ, gom theo form,
--    mỗi form tối đa 1 lần mỗi 6 giờ) và nhắc người đăng ở mốc 48 giờ.
-- Không đổi xu, không đổi trạng thái lượt hay form. Chạy lại nhiều lần không lỗi.

-- ============================================================================
-- Phần 1. Bảng notifications
-- ============================================================================
create table if not exists public.notifications (
  id         bigint generated always as identity primary key,
  user_id    uuid not null references public.profiles (id),
  kind       text not null check (kind in (
               'survey_approved', 'survey_returned', 'survey_rejected', 'survey_paused',
               'turns_pending', 'reconcile_reminder',
               'turn_accepted', 'turn_rejected', 'appeal_result')),
  title      text not null check (char_length(title) between 1 and 200),
  body       text not null default '' check (char_length(body) <= 1000),
  link       text check (link is null or link ~ '^/[A-Za-z0-9/_?=&-]*$'),
  read_at    timestamptz,
  created_at timestamptz not null default now(),
  dedupe_key text not null unique
);
create index if not exists notifications_user_created on public.notifications (user_id, created_at desc);
create index if not exists notifications_user_unread on public.notifications (user_id) where read_at is null;

alter table public.notifications enable row level security;
revoke all on public.notifications from public, anon, authenticated;
revoke all on sequence public.notifications_id_seq from public, anon, authenticated;
-- Chỉ quyền đọc; RLS lọc đúng dòng của mình. Không có quyền insert, update, delete.
grant select on public.notifications to authenticated;

drop policy if exists notifications_select_own on public.notifications;
create policy notifications_select_own on public.notifications
  for select to authenticated
  using (user_id = (select auth.uid()));

-- job_runs: đếm thông báo do tác vụ định kỳ tạo
alter table public.job_runs add column if not exists notifications_sent integer not null default 0;

-- ============================================================================
-- Phần 2. Hàm nội bộ tạo thông báo (không grant cho client)
-- Trả về true nếu vừa tạo, false nếu dedupe_key đã có (chạy lại sự kiện).
-- ============================================================================
create or replace function public.fn__notify(
  p_user  uuid,
  p_kind  text,
  p_title text,
  p_body  text,
  p_link  text,
  p_dedupe text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_n integer;
begin
  if p_user is null or p_dedupe is null then
    return false;
  end if;
  insert into public.notifications (user_id, kind, title, body, link, dedupe_key)
  values (p_user, p_kind, left(p_title, 200), left(coalesce(p_body, ''), 1000), p_link, p_dedupe)
  on conflict (dedupe_key) do nothing;
  get diagnostics v_n = row_count;
  return v_n > 0;
end;
$$;

-- Giờ Việt Nam cho chữ trong thông báo, ví dụ "14:30 08/12"
create or replace function public.fn__vn_time(p_at timestamptz)
returns text language sql stable security definer set search_path = '' as $$
  select to_char(p_at at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM');
$$;

-- Nhãn lý do từ chối, cùng chữ với REJECT_REASON trong lib/cqcl.ts
create or replace function public.fn__reject_label(p_reason text)
returns text language sql immutable security definer set search_path = '' as $$
  select case p_reason
    when 'code_not_found' then 'Câu trả lời không có mã lượt (mã điền sẵn trong form bị xóa hoặc sửa)'
    when 'criteria_mismatch' then 'Người điền không đúng đối tượng form cần'
    when 'attention_check_failed' then 'Trả lời sai câu kiểm tra sự tập trung'
    else coalesce(p_reason, 'không rõ') end;
$$;

-- ============================================================================
-- Phần 3. Trigger tạo thông báo. Lỗi khi tạo thông báo chỉ ghi warning, không làm hỏng thao tác chính
-- (duyệt form, chấp nhận lượt, ghi xu là việc chính; thông báo là việc phụ).
-- ============================================================================

-- 3a. Form: được duyệt, bị trả về, bị từ chối, tạm dừng vì chưa đối soát quá 48 giờ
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
        format('"%s" đang mở, người điền đã thấy form của bạn.', v_title),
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

drop trigger if exists surveys_notify on public.surveys;
create trigger surveys_notify
  after update of status, paused_reason on public.surveys
  for each row execute function public.tg_notify_survey();

-- 3b. Lượt: được chấp nhận, bị từ chối. Từ khiếu nại sang (disputed) thì không báo ở đây:
--     thông báo "kết quả khiếu nại" (3c) đã nói rõ, tránh 2 thông báo cho 1 việc.
create or replace function public.tg_notify_turn()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_title text;
  v_body  text;
begin
  begin
    select coalesce(nullif(btrim(s.title), ''), 'Form không có tiêu đề') into v_title
    from public.surveys s where s.id = new.survey_id;

    if new.status = 'accepted' and old.status not in ('accepted', 'disputed') then
      perform public.fn__notify(new.filler_id, 'turn_accepted',
        format('Lượt được chấp nhận, +%s xu', new.points),
        format('Lượt %s của form "%s" được chấp nhận. %s xu đã vào ví của bạn.', new.code, v_title, new.points),
        '/wallet',
        'turn:' || new.id || ':accepted');

    elsif new.status = 'rejected' and old.status not in ('rejected', 'disputed') then
      v_body := format('Lượt %s của form "%s" bị từ chối. Lý do: %s', new.code, v_title,
                       public.fn__reject_label(new.reject_reason::text));
      if new.dispute_until is not null and new.dispute_until > now() then
        v_body := v_body || format('. Bạn có thể khiếu nại tới %s.', public.fn__vn_time(new.dispute_until));
      else
        v_body := v_body || '.';
      end if;
      perform public.fn__notify(new.filler_id, 'turn_rejected',
        'Lượt bị từ chối', v_body, '/turns',
        'turn:' || new.id || ':rejected');
    end if;
  exception when others then
    raise warning 'tg_notify_turn %: % %', new.id, sqlstate, sqlerrm;
  end;
  return null;
end;
$$;

drop trigger if exists turns_notify on public.turns;
create trigger turns_notify
  after update of status on public.turns
  for each row execute function public.tg_notify_turn();

-- 3c. Kết quả khiếu nại (open → accepted hoặc rejected, mỗi khiếu nại 1 lần)
create or replace function public.tg_notify_dispute()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_t     public.turns%rowtype;
  v_title text;
  v_note  text;
begin
  begin
    if old.status = 'open' and new.status in ('accepted', 'rejected') then
      select * into v_t from public.turns where id = new.turn_id;
      select coalesce(nullif(btrim(s.title), ''), 'Form không có tiêu đề') into v_title
      from public.surveys s where s.id = new.survey_id;
      v_note := case when nullif(btrim(new.decision_note), '') is not null
                     then ' Ghi chú của nhóm vận hành: ' || btrim(new.decision_note) else '' end;
      if new.status = 'accepted' then
        perform public.fn__notify(new.filler_id, 'appeal_result',
          format('Khiếu nại được chấp nhận, +%s xu', v_t.points),
          format('Lượt %s của form "%s" được chấp nhận sau khiếu nại. %s xu đã vào ví của bạn.%s',
                 v_t.code, v_title, v_t.points, v_note),
          '/turns',
          'dispute:' || new.id || ':result');
      else
        perform public.fn__notify(new.filler_id, 'appeal_result',
          'Khiếu nại không được chấp nhận',
          format('Lượt %s của form "%s" giữ quyết định từ chối. Đây là quyết định cuối cùng.%s',
                 v_t.code, v_title, v_note),
          '/turns',
          'dispute:' || new.id || ':result');
      end if;
    end if;
  exception when others then
    raise warning 'tg_notify_dispute %: % %', new.id, sqlstate, sqlerrm;
  end;
  return null;
end;
$$;

drop trigger if exists disputes_notify on public.disputes;
create trigger disputes_notify
  after update of status on public.disputes
  for each row execute function public.tg_notify_dispute();

-- ============================================================================
-- Phần 4. Hàm cho client: đọc, đếm chưa đọc, đánh dấu đã đọc (chỉ thông báo của mình)
-- ============================================================================
create or replace function public.fn_my_notifications(p_limit integer default 50)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', n.id, 'kind', n.kind, 'title', n.title, 'body', n.body, 'link', n.link,
           'read_at', n.read_at, 'created_at', n.created_at)
         order by n.created_at desc, n.id desc), '[]'::jsonb)
  from (
    select * from public.notifications x
    where x.user_id = auth.uid()
    order by x.created_at desc, x.id desc
    limit greatest(1, least(coalesce(p_limit, 50), 200))
  ) n;
$$;

create or replace function public.fn_notifications_unread()
returns integer language sql stable security definer set search_path = '' as $$
  select count(*)::integer from public.notifications n
  where n.user_id = auth.uid() and n.read_at is null;
$$;

-- p_ids null: đánh dấu đã đọc hết. Id của người khác bị bỏ qua (không báo lỗi, không đổi gì).
create or replace function public.fn_mark_notifications_read(p_ids bigint[] default null)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_n   integer;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;
  update public.notifications n set read_at = now()
   where n.user_id = v_uid and n.read_at is null
     and (p_ids is null or n.id = any (p_ids));
  get diagnostics v_n = row_count;
  return v_n;
end;
$$;

-- ============================================================================
-- Phần 5. Tác vụ định kỳ: chép từ a4_appeal, thêm khối g (thông báo) và notifications_sent.
-- Các khối a, c, d, e, b, f giữ nguyên.
-- ============================================================================
create or replace function public.fn_run_deadlines(p_secret text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_old_sub   text := current_setting('request.jwt.claim.sub', true);
  v_old_all   text := current_setting('request.jwt.claims', true);
  v_run       bigint;
  v_err       text := '';
  v_n         integer;
  v_holds     integer := 0;
  v_paused    integer := 0;
  v_accepted  integer := 0;
  v_ops       integer := 0;
  v_closed    integer := 0;
  v_released  integer := 0;
  v_notified  integer := 0;
  v_paused0   uuid[];
  v_reasons   text[];
  v_r         jsonb;
  v_accept_h  interval;
  v_ops_h     interval;
  v_pause_h   interval;
  v_last      timestamptz;
  v_title     text;
  v_poster    uuid;
  r           record;
begin
  perform public.fn__check_plugin_secret(p_secret);
  insert into public.job_runs default values returning id into v_run;

  -- Form đang tạm dừng vì chưa dán mã lúc bắt đầu chạy (để đếm form mới bị tạm dừng trong lần chạy này)
  v_paused0 := array(select s.id from public.surveys s
                     where s.status = 'paused' and s.paused_reason = 'unreconciled_48h');

  -- a. Lượt filling quá giờ giữ chỗ → hold_expired. Cùng điều kiện mà fund_free_points và màn hình đang dùng
  --    (status = 'filling' and hold_until < now()), nên quỹ form không đổi cách tính: xu của lượt đã được
  --    coi là trả về quỹ từ lúc hết giờ. Khóa dòng bài trước rồi mới đổi lượt (contracts 0.1).
  begin
    for r in
      select distinct t.survey_id from public.turns t
      where t.status = 'filling' and t.hold_until < now()
      order by t.survey_id
    loop
      begin
        perform 1 from public.surveys s where s.id = r.survey_id for update;
        update public.turns set status = 'hold_expired'
         where survey_id = r.survey_id and status = 'filling' and hold_until < now();
        get diagnostics v_n = row_count;
        v_holds := v_holds + v_n;
        -- Form đang tạm dừng vì hết suất có thể mở lại
        perform public.fn_refresh_survey_status(r.survey_id);
      exception when others then
        v_err := v_err || format('a[%s]: %s %s; ', r.survey_id, sqlstate, sqlerrm);
      end;
    end loop;
  exception when others then
    v_err := v_err || format('a: %s %s; ', sqlstate, sqlerrm);
  end;

  -- c. Tự chấp nhận sau auto_accept_hours, đúng 6 điều kiện (CLAUDE.md):
  --    (1) chưa chấp nhận hay từ chối: status = 'pending_review'; (2) mã đã khớp: matched_at;
  --    (3) không cờ tốc độ; (4) không phải lượt thứ 21 trở đi trong ngày;
  --    (5) không có tranh chấp đang mở với lượt hoặc form: không có dòng disputes status 'open' theo turn_id
  --        hoặc survey_id (Batch A4);
  --    (6) người điền không bị hạn chế (profiles.restricted).
  --    Lượt không đủ điều kiện vẫn ở pending_review để người đăng xử lý; tới ops_hours mới sang ops_review.
  --    Chạy lại không cộng trùng: fn_accept_turns bỏ qua lượt đã accepted, sổ chống trùng theo turn:<id>.
  begin
    v_accept_h := make_interval(hours => public.fn__config('auto_accept_hours'));
    for r in
      select tt.id, sv.poster_id
      from public.turns tt
      join public.surveys sv on sv.id = tt.survey_id
      join public.profiles pf on pf.id = tt.filler_id
      where tt.status = 'pending_review'
        and tt.submitted_at < now() - v_accept_h
        and sv.status in ('open', 'paused', 'closed')
        and tt.matched_at is not null
        and not tt.flag_speed
        and not tt.flag_over_daily
        and not exists (select 1 from public.disputes dp
                        where dp.status = 'open' and (dp.turn_id = tt.id or dp.survey_id = tt.survey_id))
        and not pf.restricted
      order by tt.submitted_at
      limit 500
    loop
      begin
        perform public.fn__act_as(r.poster_id);
        v_r := public.fn_accept_turns(array[r.id]);
        if jsonb_array_length(v_r -> 'accepted') > 0 then
          update public.turns set decided_by = 'auto_72h', decided_by_user = null where id = r.id;
          v_accepted := v_accepted + 1;
        end if;
      exception when others then
        v_err := v_err || format('c[%s]: %s %s; ', r.id, sqlstate, sqlerrm);
      end;
    end loop;
  exception when others then
    v_err := v_err || format('c: %s %s; ', sqlstate, sqlerrm);
  end;
  perform set_config('request.jwt.claim.sub', coalesce(v_old_sub, ''), true);
  perform set_config('request.jwt.claims', coalesce(v_old_all, ''), true);

  -- d. Lượt pending_review quá ops_hours → ops_review cho nhóm vận hành. KHÔNG chấp nhận, không đổi xu
  --    (xu của lượt vẫn khóa trong quỹ form). Ghi lý do vào ops_reasons và audit_log.
  --    Lượt không có lý do nào (đáng lẽ đã được tự chấp nhận ở khối c nhưng khối c lỗi) thì để lần chạy sau.
  begin
    v_ops_h := make_interval(hours => public.fn__config('ops_hours'));
    for r in
      select tt.id, tt.survey_id, tt.matched_at, tt.flag_speed, tt.flag_over_daily, pf.restricted,
             exists (select 1 from public.disputes dp
                     where dp.status = 'open' and (dp.turn_id = tt.id or dp.survey_id = tt.survey_id)) as dispute_open
      from public.turns tt
      join public.profiles pf on pf.id = tt.filler_id
      where tt.status = 'pending_review' and tt.submitted_at < now() - v_ops_h
      order by tt.survey_id, tt.id
    loop
      begin
        v_reasons := array_remove(array[
          case when r.matched_at is null then 'unmatched' end,
          case when r.flag_speed then 'flagged' end,
          case when r.flag_over_daily then 'over_daily' end,
          case when r.restricted then 'restricted' end,
          case when r.dispute_open then 'dispute_open' end], null);
        continue when cardinality(v_reasons) = 0;

        perform 1 from public.surveys s where s.id = r.survey_id for update;
        update public.turns set status = 'ops_review', ops_reasons = v_reasons
         where id = r.id and status = 'pending_review';
        if found then
          insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
          values (null, 'move_to_ops', 'turns', r.id, 'Quá mốc chuyển vận hành mà chưa có quyết định',
                  jsonb_build_object('survey_id', r.survey_id, 'ops_reasons', to_jsonb(v_reasons),
                                     'ops_hours', public.fn__config('ops_hours')));
          v_ops := v_ops + 1;
        end if;
      exception when others then
        v_err := v_err || format('d[%s]: %s %s; ', r.id, sqlstate, sqlerrm);
      end;
    end loop;
  exception when others then
    v_err := v_err || format('d: %s %s; ', sqlstate, sqlerrm);
  end;

  -- e. Form open hoặc paused đã qua hạn chót: đóng với close_reason 'deadline'.
  --    fn_close_survey gọi release_from_fund: hoàn phần xu trống về đúng lô gốc của người đã góp
  --    (lô gốc đã hết hạn thì tạo lô refund_extension 30 ngày). Xu của lượt đang chờ duyệt vẫn khóa trong quỹ.
  begin
    for r in
      select s.id from public.surveys s
      where s.status in ('open', 'paused') and s.deadline is not null and s.deadline <= now()
      order by s.id
    loop
      begin
        v_r := public.fn_close_survey(r.id, 'deadline');
        if not coalesce((v_r ->> 'already_closed')::boolean, false) then
          v_closed := v_closed + 1;
        end if;
      exception when others then
        v_err := v_err || format('e[%s]: %s %s; ', r.id, sqlstate, sqlerrm);
      end;
    end loop;
  exception when others then
    v_err := v_err || format('e: %s %s; ', sqlstate, sqlerrm);
  end;

  -- b. Tạm dừng form có lượt chờ quá pause_hours mà người đăng chưa dán mã kể từ T0 của lượt,
  --    và mở lại form đã đủ điều kiện. Dùng lại đúng fn_refresh_survey_status (cùng luật khi người đăng dán mã).
  --    Form vừa tạm dừng vì chưa đối soát: trigger surveys_notify báo người đăng (Batch A7).
  begin
    for r in
      select s.id from public.surveys s where s.status in ('open', 'paused') order by s.id
    loop
      begin
        perform public.fn_refresh_survey_status(r.id);
      exception when others then
        v_err := v_err || format('b[%s]: %s %s; ', r.id, sqlstate, sqlerrm);
      end;
    end loop;
    select count(*) into v_paused from public.surveys s
    where s.status = 'paused' and s.paused_reason = 'unreconciled_48h' and not (s.id = any (v_paused0));
  exception when others then
    v_err := v_err || format('b: %s %s; ', sqlstate, sqlerrm);
  end;

  -- f. Form đã đóng còn xu trống thì hoàn về ví người đã góp (Batch A4). Xu của lượt bị từ chối khóa trong quỹ
  --    tới hết hạn khiếu nại; form đã đóng thì không ai làm mới form nữa, nên tác vụ định kỳ hoàn khi hết hạn.
  --    fn_refresh_survey_status với form closed chỉ gọi release_from_fund (chống trùng theo release_seq).
  begin
    for r in
      select s.id from public.surveys s
      where s.status = 'closed'
        and exists (select 1 from public.fund_allocations f where f.survey_id = s.id and f.points_remaining > 0)
      order by s.id
    loop
      begin
        if public.fund_free_points(r.id) > 0 then
          perform public.fn_refresh_survey_status(r.id);
          v_released := v_released + 1;
        end if;
      exception when others then
        v_err := v_err || format('f[%s]: %s %s; ', r.id, sqlstate, sqlerrm);
      end;
    end loop;
  exception when others then
    v_err := v_err || format('f: %s %s; ', sqlstate, sqlerrm);
  end;

  -- g. Thông báo cho người đăng (Batch A7). Chỉ tạo thông báo, không đổi xu hay trạng thái.
  --    g1. Có lượt chờ đối soát: lượt pending_review đã qua T0 + 6 giờ. Gom theo form, mỗi form tối đa
  --        1 thông báo mỗi 6 giờ, và chỉ báo khi có lượt mới qua mốc 6 giờ kể từ lần báo trước
  --        (không nhắc lại mãi cùng một nhóm lượt; mốc 48 giờ có nhắc riêng ở g2).
  --    g2. Mốc 48 giờ (pause_hours): nhắc người đăng khi có lượt mới qua mốc kể từ lần nhắc trước, tối đa
  --        1 lần mỗi 6 giờ mỗi form. Form vừa bị tạm dừng vì chưa đối soát thì không nhắc thêm:
  --        thông báo "Form tạm dừng" (trigger) đã nói việc cần làm.
  --    Khóa dòng form trước khi kiểm tra, nên 2 lần chạy chồng nhau không tạo 2 thông báo.
  --    dedupe_key gắn với lúc báo gửi của lượt mới nhất đã qua mốc: cùng nhóm lượt thì cùng khóa,
  --    chạy lại bao nhiêu lần cũng chỉ có 1 thông báo.
  begin
    v_pause_h := make_interval(hours => public.fn__config('pause_hours'));
    for r in
      select tt.survey_id,
             count(*)::integer as n_pending,
             max(tt.submitted_at) filter (where tt.submitted_at <= now() - interval '6 hours') as last_6h,
             max(tt.submitted_at) filter (where tt.submitted_at <= now() - v_pause_h) as last_48h,
             count(*) filter (where tt.submitted_at <= now() - v_pause_h)::integer as n_48h
      from public.turns tt
      where tt.status = 'pending_review'
      group by tt.survey_id
      having max(tt.submitted_at) filter (where tt.submitted_at <= now() - interval '6 hours') is not null
      order by tt.survey_id
    loop
      begin
        select s.poster_id, coalesce(nullif(btrim(s.title), ''), 'Form không có tiêu đề')
          into v_poster, v_title
          from public.surveys s where s.id = r.survey_id for update;

        -- g1. Lượt chờ đối soát
        select max(n.created_at) into v_last from public.notifications n
        where n.kind = 'turns_pending' and n.dedupe_key like 'pending:' || r.survey_id || ':%';
        if (v_last is null or v_last <= now() - interval '6 hours')
           and r.last_6h + interval '6 hours' > coalesce(v_last, '-infinity'::timestamptz) then
          if public.fn__notify(
               v_poster,
               'turns_pending',
               format('Có %s lượt chờ đối soát', r.n_pending),
               format('Form "%s" có %s lượt đang chờ bạn đối soát. Dán mã từ bảng phản hồi để chấp nhận lượt đúng.',
                      v_title, r.n_pending),
               '/poster/surveys/' || r.survey_id || '/reconcile',
               'pending:' || r.survey_id || ':' || floor(extract(epoch from r.last_6h) * 1000)::bigint::text) then
            v_notified := v_notified + 1;
          end if;
        end if;

        -- g2. Nhắc ở mốc 48 giờ
        if r.last_48h is not null
           and not exists (select 1 from public.surveys s
                           where s.id = r.survey_id and s.status = 'paused' and s.paused_reason = 'unreconciled_48h') then
          select max(n.created_at) into v_last from public.notifications n
          where n.kind = 'reconcile_reminder' and n.dedupe_key like 'remind48:' || r.survey_id || ':%';
          if (v_last is null or v_last <= now() - interval '6 hours')
             and r.last_48h + v_pause_h > coalesce(v_last, '-infinity'::timestamptz) then
            if public.fn__notify(
                 v_poster,
                 'reconcile_reminder',
                 format('Nhắc đối soát: %s lượt đã chờ quá %s giờ', r.n_48h, public.fn__config('pause_hours')),
                 format('Form "%s" có lượt chờ quá %s giờ. Dán mã từ bảng phản hồi để quyết định lượt; '
                        || 'nếu chưa dán mã lần nào kể từ lúc lượt báo gửi, form sẽ tạm dừng.',
                        v_title, public.fn__config('pause_hours')),
                 '/poster/surveys/' || r.survey_id || '/reconcile',
                 'remind48:' || r.survey_id || ':' || floor(extract(epoch from r.last_48h) * 1000)::bigint::text) then
              v_notified := v_notified + 1;
            end if;
          end if;
        end if;
      exception when others then
        v_err := v_err || format('g[%s]: %s %s; ', r.survey_id, sqlstate, sqlerrm);
      end;
    end loop;
  exception when others then
    v_err := v_err || format('g: %s %s; ', sqlstate, sqlerrm);
  end;

  update public.job_runs
     set finished_at = clock_timestamp(), holds_expired = v_holds, forms_paused = v_paused,
         auto_accepted = v_accepted, moved_to_ops = v_ops, forms_closed = v_closed,
         funds_released = v_released, notifications_sent = v_notified, error = nullif(left(v_err, 4000), '')
   where id = v_run;

  return jsonb_build_object('run_id', v_run, 'holds_expired', v_holds, 'forms_paused', v_paused,
                            'auto_accepted', v_accepted, 'moved_to_ops', v_ops, 'forms_closed', v_closed,
                            'funds_released', v_released, 'notifications_sent', v_notified,
                            'error', nullif(left(v_err, 4000), ''));
end;
$$;

-- ============================================================================
-- Phần 6. Quyền
-- ============================================================================
revoke all on function public.fn__notify(uuid, text, text, text, text, text) from public, anon, authenticated;
revoke all on function public.fn__vn_time(timestamptz) from public, anon, authenticated;
revoke all on function public.fn__reject_label(text) from public, anon, authenticated;
revoke all on function public.tg_notify_survey() from public, anon, authenticated;
revoke all on function public.tg_notify_turn() from public, anon, authenticated;
revoke all on function public.tg_notify_dispute() from public, anon, authenticated;
revoke all on function public.fn_my_notifications(integer) from public, anon, authenticated;
revoke all on function public.fn_notifications_unread() from public, anon, authenticated;
revoke all on function public.fn_mark_notifications_read(bigint[]) from public, anon, authenticated;
grant execute on function public.fn_my_notifications(integer) to authenticated;
grant execute on function public.fn_notifications_unread() to authenticated;
grant execute on function public.fn_mark_notifications_read(bigint[]) to authenticated;
-- fn_run_deadlines: create or replace giữ nguyên quyền (anon, authenticated) đã cấp ở a3_deadlines.
