-- Batch A3 · Fillback · 05/12/2026 · Các mốc thời gian chạy định kỳ
-- 1. app_config: mốc giờ giữ chỗ, tạm dừng, tự chấp nhận, chuyển vận hành. Mọi hàm đọc mốc từ bảng này
--    (đổi số trong bảng là đổi luật, không phải sửa hàm; test đặt mốc ngắn để kiểm được).
-- 2. job_runs: mỗi lần chạy định kỳ ghi 1 dòng (đếm từng việc, lỗi nếu có).
-- 3. fn_run_deadlines(p_secret): 5 việc, mỗi việc trong khối riêng, khối lỗi thì ghi vào error, khối khác vẫn chạy.
--    fn_auto_accept_due giữ lại làm vỏ gọi sang hàm mới để route cũ không gãy.
-- 4. Thay các mốc đang ghi cứng: fn_start_turn (60 phút), fn_refresh_survey_status (48 giờ),
--    fn_survey_pending_turns (hạn 72 giờ hiện cho người đăng).
-- Chạy lại nhiều lần không lỗi.

-- ============================================================================
-- Phần 1. app_config và job_runs (không cấp quyền cho client, chỉ xem bằng SQL Editor)
-- ============================================================================
create table if not exists public.app_config (
  key   text primary key,
  value integer not null check (value > 0),
  note  text
);
alter table public.app_config enable row level security;
revoke all on public.app_config from public, anon, authenticated;

insert into public.app_config (key, value, note) values
  ('hold_minutes', 60, 'Giữ chỗ cho lượt đang điền (phút). Quá mốc thì lượt hết giờ, xu trả lại quỹ form.'),
  ('pause_hours', 48, 'Lượt chờ duyệt quá mốc (giờ) mà người đăng chưa dán mã kể từ T0 thì tạm dừng form.'),
  ('auto_accept_hours', 72, 'Tự chấp nhận lượt đủ 6 điều kiện sau mốc (giờ) kể từ T0.'),
  ('ops_hours', 120, 'Lượt chưa có quyết định sau mốc (giờ) kể từ T0 thì chuyển nhóm vận hành (ops_review).')
on conflict (key) do nothing;

create table if not exists public.job_runs (
  id            bigint generated always as identity primary key,
  started_at    timestamptz not null default clock_timestamp(),
  finished_at   timestamptz,
  holds_expired integer not null default 0,
  forms_paused  integer not null default 0,
  auto_accepted integer not null default 0,
  moved_to_ops  integer not null default 0,
  forms_closed  integer not null default 0,
  error         text
);
alter table public.job_runs enable row level security;
revoke all on public.job_runs from public, anon, authenticated;

-- Đọc 1 mốc. Thiếu dòng thì báo lỗi rõ ràng thay vì chạy với mốc rỗng.
create or replace function public.fn__config(p_key text)
returns integer language plpgsql stable security definer set search_path = '' as $$
declare
  v integer;
begin
  select c.value into v from public.app_config c where c.key = p_key;
  if v is null then
    raise exception 'CONFIG_MISSING: chưa đặt app_config.%', p_key;
  end if;
  return v;
end;
$$;

-- ============================================================================
-- Phần 2. Thay mốc ghi cứng trong các hàm đang có (thân hàm giữ nguyên, chỉ đổi chỗ đọc mốc)
-- ============================================================================
-- fn_start_turn: bản của participant_core_rpc, giữ chỗ đọc app_config.hold_minutes thay cho 60 phút.
create or replace function public.fn_start_turn(p_survey_id uuid, p_answers jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid      uuid := auth.uid();
  v_p        public.profiles%rowtype;
  v_s        public.surveys%rowtype;
  v_t        public.turns%rowtype;
  v_points   integer;
  v_crit     jsonb;
  v_passed   boolean := true;
  v_prior    boolean;
  v_q        jsonb;
  v_ans      jsonb;
  v_code     text;
  v_tries    integer := 0;
  v_url      text;
  v_hold     interval := make_interval(mins => public.fn__config('hold_minutes'));
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'PT003';
  end if;

  select * into v_p from public.profiles where id = v_uid;
  if not found or v_p.onboarded_at is null then
    raise exception 'PROFILE_INCOMPLETE: cần hoàn tất hồ sơ trước' using errcode = 'PT006';
  end if;

  -- Khóa 1: dòng bài
  select * into v_s from public.surveys where id = p_survey_id for update;
  if not found then
    raise exception 'NOT_OWNER: không tìm thấy bài' using errcode = 'PT003';
  end if;
  if v_s.status <> 'open' or (v_s.deadline is not null and v_s.deadline <= now()) then
    raise exception 'SURVEY_NOT_OPEN: bài đang tạm dừng hoặc đã đóng' using errcode = 'PT007';
  end if;
  if v_s.poster_id = v_uid then
    raise exception 'OWN_SURVEY: không điền bài của chính mình' using errcode = 'PT008';
  end if;
  if exists (select 1 from unnest(v_s.excluded_emails) e where lower(trim(e)) = lower(v_p.email)) then
    raise exception 'EXCLUDED_MEMBER: thành viên nhóm không điền bài của nhóm' using errcode = 'PT009';
  end if;

  v_points := v_s.points_per_turn;
  v_url := coalesce(v_s.prefill_url, v_s.form_url);

  -- Lượt đã có của người này ở bài này
  select * into v_t from public.turns
  where survey_id = p_survey_id and filler_id = v_uid
  for update;
  if found then
    -- Đang điền, còn giờ giữ chỗ: trả lại đúng lượt đó (mở lại trang không bị chặn)
    if v_t.status = 'filling' and v_t.hold_until >= now() then
      return jsonb_build_object('result', 'resumed', 'turn_id', v_t.id, 'code', v_t.code,
        'form_url', replace(v_url, 'CQCLCODE', v_t.code), 'hold_until', v_t.hold_until, 'points', v_t.points);
    end if;
    -- Hết giờ giữ chỗ: mở lại đúng dòng, đúng mã nếu quỹ còn trống đủ
    if v_t.status = 'hold_expired' or (v_t.status = 'filling' and v_t.hold_until < now()) then
      if public.fund_free_points(p_survey_id) < v_t.points then
        raise exception 'FUND_EXHAUSTED: bài vừa hết lượt' using errcode = 'PT012';
      end if;
      update public.turns
         set status = 'filling', hold_until = now() + v_hold
       where id = v_t.id
      returning * into v_t;
      perform public.fn_refresh_survey_status(p_survey_id);
      return jsonb_build_object('result', 'resumed', 'turn_id', v_t.id, 'code', v_t.code,
        'form_url', replace(v_url, 'CQCLCODE', v_t.code), 'hold_until', v_t.hold_until, 'points', v_t.points);
    end if;
    raise exception 'ALREADY_TAKEN: đã tham gia bài này' using errcode = 'PT010';
  end if;

  -- Hồ sơ phải khớp tiêu chí đối tượng (khóa thiếu hoặc mảng rỗng = không giới hạn)
  v_crit := v_s.target_criteria;
  if (jsonb_array_length(coalesce(v_crit -> 'schools', '[]'::jsonb)) > 0
        and not (v_crit -> 'schools') ? v_p.school)
     or (jsonb_array_length(coalesce(v_crit -> 'years', '[]'::jsonb)) > 0
        and not (v_crit -> 'years') @> to_jsonb(v_p.year_of_study::integer))
     or (jsonb_array_length(coalesce(v_crit -> 'major_groups', '[]'::jsonb)) > 0
        and not (v_crit -> 'major_groups') ? v_p.major_group) then
    raise exception 'CRITERIA_MISMATCH: hồ sơ chưa khớp tiêu chí của bài' using errcode = 'PT018';
  end if;

  -- Câu sàng lọc: đã trả lời trước đó thì dùng lại kết quả, không hỏi lại
  select r.passed into v_prior from public.screening_results r
  where r.survey_id = p_survey_id and r.user_id = v_uid;
  if found then
    if not v_prior then
      raise exception 'SCREENED_OUT: chưa phù hợp với tiêu chí của bài' using errcode = 'PT011';
    end if;
  elsif jsonb_array_length(v_s.screening_questions) > 0 then
    for v_q in select value from jsonb_array_elements(v_s.screening_questions) loop
      v_ans := coalesce(p_answers, '{}'::jsonb) -> (v_q ->> 'id');
      if v_ans is null or jsonb_typeof(v_ans) <> 'boolean' then
        raise exception 'MISSING_FIELDS: thiếu câu trả lời cho câu sàng lọc %', v_q ->> 'id'
          using errcode = 'PT004';
      end if;
      if v_ans is distinct from (v_q -> 'pass_answer') then
        v_passed := false;
      end if;
    end loop;

    insert into public.screening_results (survey_id, user_id, passed, answers)
    values (p_survey_id, v_uid, v_passed, coalesce(p_answers, '{}'::jsonb));

    if not v_passed then
      return jsonb_build_object('result', 'screened_out');
    end if;
  end if;

  -- Quỹ còn trống phải đủ cho 1 lượt (đang khóa dòng bài)
  if public.fund_free_points(p_survey_id) < v_points then
    raise exception 'FUND_EXHAUSTED: bài vừa hết lượt' using errcode = 'PT012';
  end if;

  -- Mã ngẫu nhiên, không trùng trong bài (đang khóa dòng bài nên không ai chèn song song)
  loop
    v_code := public.fn_gen_turn_code();
    exit when not exists (select 1 from public.turns t where t.survey_id = p_survey_id and t.code = v_code);
    v_tries := v_tries + 1;
    if v_tries >= 20 then
      raise exception 'INVALID_STATE: không sinh được mã lượt' using errcode = 'PT002';
    end if;
  end loop;

  insert into public.turns (survey_id, filler_id, code, status, points, hold_until)
  values (p_survey_id, v_uid, v_code, 'filling', v_points, now() + v_hold)
  returning * into v_t;

  perform public.fn_refresh_survey_status(p_survey_id);

  return jsonb_build_object('result', 'started', 'turn_id', v_t.id, 'code', v_t.code,
    'form_url', replace(v_url, 'CQCLCODE', v_t.code), 'hold_until', v_t.hold_until, 'points', v_t.points);
end;
$$;

-- fn_refresh_survey_status: bản của poster_core, mốc tạm dừng đọc app_config.pause_hours thay cho 48 giờ.
create or replace function public.fn_refresh_survey_status(p_survey_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  s       public.surveys%rowtype;
  v_acc   integer;
  v_free  integer;
  v_stale boolean;
begin
  select * into s from public.surveys where id = p_survey_id for update;
  if not found then return; end if;

  -- 1. Bài đã đóng còn điểm trống thì hoàn
  if s.status = 'closed' then
    if public.fund_free_points(s.id) > 0 then
      perform public.release_from_fund(s.id);
    end if;
    return;
  end if;
  if s.status not in ('open', 'paused') then return; end if;

  -- 2. Đủ lượt hoặc quá hạn thì đóng
  select count(*) into v_acc from public.turns where survey_id = s.id and status = 'accepted';
  if v_acc >= s.turns_needed then
    perform public.fn_close_survey(s.id, 'quota_met');
    return;
  end if;
  if s.deadline is not null and s.deadline <= now() then
    perform public.fn_close_survey(s.id, 'deadline');
    return;
  end if;

  -- 3, 4, 5. Tạm dừng hoặc mở lại. Lượt chờ duyệt quá pause_hours mà người đăng chưa dán mã kể từ T0 của lượt.
  v_free := public.fund_free_points(s.id);
  select exists (
    select 1 from public.turns t
    where t.survey_id = s.id and t.status = 'pending_review'
      and t.submitted_at < now() - make_interval(hours => public.fn__config('pause_hours'))
      and (s.last_paste_at is null or s.last_paste_at < t.submitted_at)
  ) into v_stale;

  if v_free < s.points_per_turn then
    if s.status = 'open' or s.paused_reason is distinct from 'insufficient_fund' then
      update public.surveys set status = 'paused', paused_reason = 'insufficient_fund' where id = s.id;
    end if;
  elsif v_stale then
    if s.status = 'open' or s.paused_reason is distinct from 'unreconciled_48h' then
      update public.surveys set status = 'paused', paused_reason = 'unreconciled_48h' where id = s.id;
    end if;
  elsif s.status = 'paused' then
    update public.surveys set status = 'open', paused_reason = null where id = s.id;
  end if;
end;
$$;

-- fn_survey_pending_turns: hạn tự chấp nhận hiện cho người đăng đọc app_config.auto_accept_hours.
create or replace function public.fn_survey_pending_turns(p_survey_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_due interval := make_interval(hours => public.fn__config('auto_accept_hours'));
begin
  if not exists (select 1 from public.surveys s where s.id = p_survey_id and s.poster_id = auth.uid()) then
    raise exception 'NOT_OWNER: không tìm thấy bài' using errcode = 'PT003';
  end if;
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
             'turn_id', t.id, 'code', t.code, 'points', t.points, 'submitted_at', t.submitted_at,
             'elapsed_seconds', t.elapsed_seconds,
             'flags', (case when t.flag_speed then '["speed"]'::jsonb else '[]'::jsonb end)
                      || (case when t.flag_over_daily then '["over_daily"]'::jsonb else '[]'::jsonb end),
             'due_at', t.submitted_at + v_due)
           order by t.submitted_at), '[]'::jsonb)
    from public.turns t
    where t.survey_id = p_survey_id and t.status = 'pending_review'
  );
end;
$$;

-- ============================================================================
-- Phần 3. fn_run_deadlines: tác vụ định kỳ (GitHub Actions gọi route sync mỗi 5 phút)
-- Thứ tự khối: a giữ chỗ → c tự chấp nhận → d chuyển vận hành → e đóng form quá hạn → b tạm dừng/mở lại.
-- Chấp nhận và chuyển vận hành chạy trước, để quyết định tạm dừng dựa trên trạng thái lượt mới nhất.
-- Mỗi khối và mỗi mục trong khối bọc exception riêng: lỗi thì ghi vào job_runs.error, phần còn lại vẫn chạy.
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
  --    (5) không có tranh chấp đang mở với form: form không có lượt 'disputed' (A4 sẽ nối bảng disputes);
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
        and not exists (select 1 from public.turns d where d.survey_id = tt.survey_id and d.status = 'disputed')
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
             exists (select 1 from public.turns d where d.survey_id = tt.survey_id and d.status = 'disputed') as dispute_open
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

  update public.job_runs
     set finished_at = clock_timestamp(), holds_expired = v_holds, forms_paused = v_paused,
         auto_accepted = v_accepted, moved_to_ops = v_ops, forms_closed = v_closed,
         error = nullif(left(v_err, 4000), '')
   where id = v_run;

  return jsonb_build_object('run_id', v_run, 'holds_expired', v_holds, 'forms_paused', v_paused,
                            'auto_accepted', v_accepted, 'moved_to_ops', v_ops, 'forms_closed', v_closed,
                            'error', nullif(left(v_err, 4000), ''));
end;
$$;

-- Vỏ cho route cũ: giữ khóa 'accepted' như bản trước, kèm toàn bộ kết quả của fn_run_deadlines.
create or replace function public.fn_auto_accept_due(p_secret text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v jsonb;
begin
  v := public.fn_run_deadlines(p_secret);
  return v || jsonb_build_object('accepted', coalesce((v ->> 'auto_accepted')::integer, 0));
end;
$$;

-- ============================================================================
-- Phần 4. Quyền. fn_run_deadlines và fn_auto_accept_due tự kiểm mã bí mật (giống fn_auto_accept_due cũ),
-- route sync gọi không kèm phiên đăng nhập nên cần anon.
-- ============================================================================
revoke all on function public.fn__config(text) from public, anon, authenticated;
revoke all on function public.fn_run_deadlines(text) from public, anon, authenticated;
revoke all on function public.fn_auto_accept_due(text) from public, anon, authenticated;
revoke all on function public.fn_start_turn(uuid, jsonb) from public, anon, authenticated;
revoke all on function public.fn_refresh_survey_status(uuid) from public, anon, authenticated;
revoke all on function public.fn_survey_pending_turns(uuid) from public, anon, authenticated;

grant execute on function public.fn_run_deadlines(text) to anon, authenticated;
grant execute on function public.fn_auto_accept_due(text) to anon, authenticated;
grant execute on function public.fn_start_turn(uuid, jsonb) to authenticated;
grant execute on function public.fn_survey_pending_turns(uuid) to authenticated;
