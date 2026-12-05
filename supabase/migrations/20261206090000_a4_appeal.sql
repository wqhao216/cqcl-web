-- Batch A4 · 06/12/2026 · Khiếu nại lượt bị từ chối (pilot).
-- Người điền khiếu nại trong 48 giờ kể từ lúc bị từ chối, mỗi lượt 1 lần; nhóm vận hành quyết định trong 48 giờ.
-- Chưa làm: tự chuyển tranh chấp khi tỷ lệ từ chối trên 30% (sau pilot).
--
-- Xu của lượt bị từ chối (CLAUDE.md, Khiếu nại): giữ khóa trong quỹ form tới khi hết 48 giờ khiếu nại hoặc có
-- quyết định, rồi trả về quỹ; form đã đóng thì về ví người đăng.
-- Trước A4: fund_free_points đã khóa lượt 'rejected' khi dispute_until > now(), nhưng fn_reject_turns và
-- fn_relay_trap_failed không đặt dispute_until (để null), nên xu trả về quỹ dùng được NGAY lúc từ chối.
-- A4 sửa bằng 1 trigger trên turns (Phần 2), không sửa hàm lõi nào về xu.
--
-- Mã lỗi dùng lớp FB (Batch B2). Thứ tự khóa: surveys → turns → wallets → disputes (contracts 0.1).

-- ============================================================================
-- Phần 1. Bảng disputes, mốc appeal_hours, cột đếm của job_runs
-- ============================================================================
create table if not exists public.disputes (
  id            bigint generated always as identity primary key,
  turn_id       uuid not null unique references public.turns (id),
  survey_id     uuid not null references public.surveys (id),
  filler_id     uuid not null references public.profiles (id),
  message       text not null check (char_length(trim(message)) between 1 and 1000),
  status        text not null default 'open' check (status in ('open', 'accepted', 'rejected')),
  created_at    timestamptz not null default now(),
  decided_by    uuid references public.profiles (id),
  decided_at    timestamptz,
  decision_note text check (char_length(decision_note) <= 1000),
  constraint disputes_decided check (
    (status = 'open' and decided_at is null) or (status <> 'open' and decided_at is not null and decided_by is not null))
);
create index if not exists disputes_open_survey on public.disputes (survey_id) where status = 'open';
alter table public.disputes enable row level security;
revoke all on table public.disputes from public, anon, authenticated;

insert into public.app_config (key, value, note)
values ('appeal_hours', 48, 'Hạn khiếu nại tính từ lúc lượt bị từ chối; xu của lượt khóa trong quỹ tới hạn này')
on conflict (key) do nothing;

alter table public.job_runs add column if not exists funds_released integer not null default 0;

-- ============================================================================
-- Phần 2. Khóa xu của lượt bị từ chối trong thời hạn khiếu nại
-- Lượt chuyển sang 'rejected' (từ bất kỳ trạng thái nào trừ 'disputed') thì đặt
-- dispute_until = rejected_at + appeal_hours. Áp cho mọi đường từ chối: người đăng (fn_reject_turns),
-- tự loại khi sai câu kiểm tra (fn_relay_trap_failed) và các đường sau này.
-- Giữ từ chối sau khiếu nại (disputed → rejected) không đi qua đây: fn_ops_resolve_appeal tự đặt dispute_until = now().
-- ============================================================================
create or replace function public.tg_turns_dispute_until()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'rejected' and old.status not in ('rejected', 'disputed') then
    new.dispute_until := coalesce(new.rejected_at, now()) + make_interval(hours => public.fn__config('appeal_hours'));
  end if;
  return new;
end;
$$;
drop trigger if exists turns_dispute_until on public.turns;
create trigger turns_dispute_until before update of status on public.turns
  for each row execute function public.tg_turns_dispute_until();

-- Lượt bị từ chối trước A4 còn trong 48 giờ: khóa lại xu nếu quỹ form còn đủ phần trống (không làm quỹ âm),
-- để người điền vẫn khiếu nại được. Form đã đóng thì xu trống đã hoàn về ví, không khóa lại.
-- Chạy lại: lượt đã có dispute_until thì bỏ qua.
do $$
declare
  r record;
begin
  for r in
    select t.id, t.survey_id, t.points, t.rejected_at
    from public.turns t join public.surveys s on s.id = t.survey_id
    where t.status = 'rejected' and t.dispute_until is null and s.status <> 'closed'
      and t.rejected_at > now() - make_interval(hours => public.fn__config('appeal_hours'))
    order by t.survey_id, t.rejected_at, t.id
  loop
    perform 1 from public.surveys s where s.id = r.survey_id for update;
    if public.fund_free_points(r.survey_id) >= r.points then
      update public.turns
         set dispute_until = r.rejected_at + make_interval(hours => public.fn__config('appeal_hours'))
       where id = r.id and dispute_until is null;
      perform public.fn_refresh_survey_status(r.survey_id);
    end if;
  end loop;
end;
$$;

-- ============================================================================
-- Phần 3. fn_submit_appeal: người điền khiếu nại lượt bị từ chối
-- ============================================================================
create or replace function public.fn_submit_appeal(p_turn_id uuid, p_message text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid     uuid := auth.uid();
  v_msg     text := trim(coalesce(p_message, ''));
  v_survey  uuid;
  v_filler  uuid;
  v_window  interval := make_interval(hours => public.fn__config('appeal_hours'));
  t         public.turns%rowtype;
  v_id      bigint;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;
  if char_length(v_msg) = 0 or char_length(v_msg) > 1000 then
    raise exception 'MISSING_FIELDS: lý do khiếu nại từ 1 đến 1000 ký tự' using errcode = 'FB004';
  end if;

  -- Đọc không khóa để biết form, rồi khóa surveys → turns và kiểm tra lại
  select x.survey_id, x.filler_id into v_survey, v_filler from public.turns x where x.id = p_turn_id;
  if not found or v_filler <> v_uid then
    raise exception 'NOT_OWNER: không tìm thấy lượt' using errcode = 'FB003';
  end if;
  perform 1 from public.surveys s where s.id = v_survey for update;
  select * into t from public.turns x where x.id = p_turn_id for update;

  if exists (select 1 from public.disputes d where d.turn_id = t.id) then
    raise exception 'ALREADY_APPEALED: lượt này đã khiếu nại, mỗi lượt chỉ 1 lần' using errcode = 'FB022';
  end if;
  if t.status <> 'rejected' then
    raise exception 'INVALID_STATE: chỉ khiếu nại lượt đang bị từ chối' using errcode = 'FB002';
  end if;
  -- Hết 48 giờ kể từ lúc từ chối, hoặc xu của lượt không còn khóa (lượt từ chối trước A4 mà quỹ đã dùng phần đó)
  if t.rejected_at is null or t.rejected_at <= now() - v_window
     or t.dispute_until is null or t.dispute_until <= now() then
    raise exception 'DISPUTE_WINDOW_CLOSED: đã quá hạn khiếu nại' using errcode = 'FB017';
  end if;

  insert into public.disputes (turn_id, survey_id, filler_id, message)
  values (t.id, t.survey_id, v_uid, v_msg)
  returning id into v_id;

  -- 'disputed' vẫn khóa xu của lượt trong quỹ (fund_free_points), quỹ không đổi
  update public.turns set status = 'disputed' where id = t.id;

  -- Để nhóm thấy trong mục Góp ý. Người điền đã đánh giá lượt này (1 dòng 'turn' mỗi lượt) thì ghi dòng 'general'.
  insert into public.feedback (user_id, kind, message, turn_id, page)
  values (v_uid,
          case when exists (select 1 from public.feedback f
                            where f.user_id = v_uid and f.turn_id = t.id and f.kind = 'turn')
               then 'general' else 'turn' end,
          left(format('Khiếu nại lượt %s: %s', t.code, v_msg), 2000), t.id, 'appeal');

  return jsonb_build_object('result', 'opened', 'dispute_id', v_id, 'turn_id', t.id,
                            'decide_by', now() + v_window);
end;
$$;

-- ============================================================================
-- Phần 4. fn_ops_resolve_appeal: nhóm vận hành quyết định khiếu nại
-- Chấp nhận: dùng lại fn_accept_turns (chuyển xu từ quỹ form sang ví người điền, chống trùng theo turn:<id>,
-- decided_by 'ops', ghi audit_log accept_turn). Giữ từ chối: lượt về 'rejected' với dispute_until = now(),
-- xu của lượt hết khóa, trở về quỹ; form đã đóng thì fn_refresh_survey_status hoàn về ví người đăng.
-- Gọi lại với khiếu nại đã có quyết định: trả already_decided, không làm gì thêm.
-- ============================================================================
create or replace function public.fn_ops_resolve_appeal(p_dispute_id bigint, p_accept boolean, p_note text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_admin   uuid := public.fn__require_admin();
  v_note    text := trim(coalesce(p_note, ''));
  d         public.disputes%rowtype;
  s         public.surveys%rowtype;
  t         public.turns%rowtype;
  v_acc     integer;
  v_r       jsonb;
begin
  if p_accept is null then
    raise exception 'MISSING_FIELDS: chọn chấp nhận hoặc giữ từ chối' using errcode = 'FB004';
  end if;
  if char_length(v_note) < 5 or char_length(v_note) > 1000 then
    raise exception 'MISSING_FIELDS: ghi lý do quyết định từ 5 đến 1000 ký tự' using errcode = 'FB004';
  end if;

  -- Đọc không khóa, kiểm tra người quyết định không liên quan, rồi khóa surveys → turns
  select * into d from public.disputes x where x.id = p_dispute_id;
  if not found then
    raise exception 'INVALID_STATE: không tìm thấy khiếu nại' using errcode = 'FB002';
  end if;
  select * into s from public.surveys x where x.id = d.survey_id for update;
  if d.filler_id = v_admin or s.poster_id = v_admin then
    raise exception 'SELF_REVIEW: không xử lý khiếu nại liên quan đến chính mình' using errcode = 'FB016';
  end if;
  select * into t from public.turns x where x.id = d.turn_id for update;
  select * into d from public.disputes x where x.id = p_dispute_id;

  if d.status <> 'open' then
    return jsonb_build_object('result', 'already_decided', 'dispute_id', d.id, 'status', d.status);
  end if;
  if t.status <> 'disputed' then
    raise exception 'INVALID_STATE: lượt không ở trạng thái tranh chấp (%)', t.status using errcode = 'FB002';
  end if;

  if p_accept then
    -- Không vượt mục tiêu của form (xu của lượt vẫn khóa trong quỹ nên bình thường không xảy ra)
    select count(*) into v_acc from public.turns x where x.survey_id = s.id and x.status = 'accepted';
    if v_acc >= s.turns_needed then
      raise exception 'INVALID_STATE: form đã đủ số lượt mục tiêu' using errcode = 'FB002';
    end if;
    v_r := public.fn_accept_turns(array[t.id]);
    if not coalesce((v_r -> 'accepted') @> to_jsonb(t.id), false) then
      raise exception 'INVALID_STATE: không chấp nhận được lượt: %', v_r -> 'skipped' using errcode = 'FB002';
    end if;
  else
    update public.turns set status = 'rejected', dispute_until = now() where id = t.id;
    perform public.fn_refresh_survey_status(s.id);
  end if;

  update public.disputes
     set status = case when p_accept then 'accepted' else 'rejected' end,
         decided_by = v_admin, decided_at = now(), decision_note = v_note
   where id = d.id;

  insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
  values (v_admin, case when p_accept then 'appeal_accept' else 'appeal_uphold' end, 'disputes', t.id, v_note,
          jsonb_build_object('dispute_id', d.id, 'survey_id', s.id, 'survey_status', s.status, 'points', t.points));

  return jsonb_build_object('result', case when p_accept then 'accepted' else 'rejected' end,
                            'dispute_id', d.id, 'turn_id', t.id);
end;
$$;

-- ============================================================================
-- Phần 5. Đọc: danh sách khiếu nại cho quản trị, trang Lượt đã điền có thông tin khiếu nại
-- ============================================================================
create or replace function public.fn_admin_list_disputes(p_limit integer default 100)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
begin
  return (
    select coalesce(jsonb_agg(to_jsonb(x) order by (x.status = 'open') desc, x.created_at desc), '[]'::jsonb)
    from (
      select d.id, d.status, d.message, d.created_at,
             d.created_at + make_interval(hours => public.fn__config('appeal_hours')) as due_at,
             d.decided_at, d.decision_note, t.code, t.points, t.reject_reason, t.reject_note, t.rejected_at,
             s.title as survey_title, s.status as survey_status,
             pf.email as filler_email, pp.email as poster_email,
             (d.filler_id = v_admin or s.poster_id = v_admin) as is_self
      from public.disputes d
      join public.turns t on t.id = d.turn_id
      join public.surveys s on s.id = d.survey_id
      join public.profiles pf on pf.id = d.filler_id
      join public.profiles pp on pp.id = s.poster_id
      order by (d.status = 'open') desc, d.created_at desc
      limit least(coalesce(p_limit, 100), 500)
    ) x
  );
end;
$$;

create or replace function public.fn_my_turns()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(to_jsonb(x) order by x.started_at desc), '[]'::jsonb)
  from (
    select t.id, t.code, t.points, t.started_at, t.hold_until, t.submitted_at,
           t.reject_reason, t.reject_note, t.rejected_at,
           -- Lượt filling đã quá giờ giữ chỗ coi như hết giờ ngay lúc đọc (chưa có M9)
           case when t.status = 'filling' and t.hold_until < now() then 'hold_expired'
                else t.status::text end as status,
           s.id as survey_id, s.title, s.share_slug, s.approved_minutes as minutes,
           -- Link điền sẵn có mã chỉ trả cho lượt đang điền còn giờ, để mở lại form
           case when t.status = 'filling' and t.hold_until >= now()
                then replace(coalesce(s.prefill_url, s.form_url), 'CQCLCODE', t.code) end as form_url,
           -- Batch A4: còn khiếu nại được tới lúc nào (null là không khiếu nại được), và kết quả khiếu nại
           case when t.status = 'rejected' and d.id is null and t.dispute_until > now()
                     and t.rejected_at > now() - make_interval(hours => public.fn__config('appeal_hours'))
                then t.dispute_until end as appeal_until,
           d.status as dispute_status, d.created_at as disputed_at,
           case when d.status <> 'open' then d.decision_note end as dispute_note
    from public.turns t
    join public.surveys s on s.id = t.survey_id
    left join public.disputes d on d.turn_id = t.id
    where t.filler_id = auth.uid()
  ) x;
$$;

-- ============================================================================
-- Phần 6. Tác vụ định kỳ: điều kiện (5) đọc bảng disputes theo lượt và form; thêm khối f hoàn xu form đã đóng
-- Chép từ a3_deadlines, chỉ đổi 2 chỗ "tranh chấp đang mở" và thêm khối f, funds_released.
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
  v_paused0   uuid[];
  v_reasons   text[];
  v_r         jsonb;
  v_accept_h  interval;
  v_ops_h     interval;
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

  update public.job_runs
     set finished_at = clock_timestamp(), holds_expired = v_holds, forms_paused = v_paused,
         auto_accepted = v_accepted, moved_to_ops = v_ops, forms_closed = v_closed,
         funds_released = v_released, error = nullif(left(v_err, 4000), '')
   where id = v_run;

  return jsonb_build_object('run_id', v_run, 'holds_expired', v_holds, 'forms_paused', v_paused,
                            'auto_accepted', v_accepted, 'moved_to_ops', v_ops, 'forms_closed', v_closed,
                            'funds_released', v_released, 'error', nullif(left(v_err, 4000), ''));
end;
$$;

-- ============================================================================
-- Phần 7. Quyền
-- ============================================================================
revoke all on function public.tg_turns_dispute_until() from public, anon, authenticated;
revoke all on function public.fn_submit_appeal(uuid, text) from public, anon, authenticated;
revoke all on function public.fn_ops_resolve_appeal(bigint, boolean, text) from public, anon, authenticated;
revoke all on function public.fn_admin_list_disputes(integer) from public, anon, authenticated;
revoke all on function public.fn_my_turns() from public, anon, authenticated;
grant execute on function public.fn_submit_appeal(uuid, text) to authenticated;
grant execute on function public.fn_ops_resolve_appeal(bigint, boolean, text) to authenticated;
grant execute on function public.fn_admin_list_disputes(integer) to authenticated;
grant execute on function public.fn_my_turns() to authenticated;
-- fn_run_deadlines: create or replace giữ nguyên quyền (anon, authenticated) đã cấp ở a3_deadlines.
