-- Migration 6 · Có Qua Có Lại · 29/11/2026
-- RPC vòng lõi phía người điền và đối soát: fn_start_turn, fn_report_submitted, fn_reconcile, fn_accept_turns.
-- Theo docs/contracts.md mục 0.1 (thứ tự khóa), 0.2 (chống trùng), 0.3 (khóa điểm của lượt), 6 (RPC vòng lõi).
-- Chưa có tác vụ mỗi giờ (M9): lượt filling đã quá hold_until được coi là hết giờ ngay lúc đọc.

-- Phần 1. Sinh mã CQCL 6 ký tự, bỏ I, L, O, 0, 1 cho dễ đọc. Nội bộ.
create function public.fn_gen_turn_code()
returns text language plpgsql volatile set search_path = '' as $$
declare
  v_chars constant text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  v_code  text := '';
begin
  for i in 1..6 loop
    v_code := v_code || substr(v_chars, 1 + floor(random() * length(v_chars))::integer, 1);
  end loop;
  return v_code;
end;
$$;

-- Phần 2. fn_start_turn: trả lời câu sàng lọc, bắt đầu lượt, giữ chỗ 60 phút
create function public.fn_start_turn(p_survey_id uuid, p_answers jsonb)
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
         set status = 'filling', hold_until = now() + interval '60 minutes'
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
  values (p_survey_id, v_uid, v_code, 'filling', v_points, now() + interval '60 minutes')
  returning * into v_t;

  perform public.fn_refresh_survey_status(p_survey_id);

  return jsonb_build_object('result', 'started', 'turn_id', v_t.id, 'code', v_t.code,
    'form_url', replace(v_url, 'CQCLCODE', v_t.code), 'hold_until', v_t.hold_until, 'points', v_t.points);
end;
$$;

-- Phần 3. fn_report_submitted: người điền báo "Tôi đã gửi form"
create function public.fn_report_submitted(p_turn_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid       uuid := auth.uid();
  v_survey_id uuid;
  v_s         public.surveys%rowtype;
  v_t         public.turns%rowtype;
  v_minutes   integer;
  v_elapsed   integer;
  v_speed     boolean;
  v_over      boolean;
  v_flags     jsonb := '[]'::jsonb;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'PT003';
  end if;

  -- Đọc id bài không khóa, rồi khóa lại theo thứ tự: surveys → turns
  select t.survey_id into v_survey_id from public.turns t
  where t.id = p_turn_id and t.filler_id = v_uid;
  if not found then
    raise exception 'NOT_OWNER: không tìm thấy lượt' using errcode = 'PT003';
  end if;

  select * into v_s from public.surveys where id = v_survey_id for update;
  select * into v_t from public.turns where id = p_turn_id for update;

  -- Gọi lần hai: trả lại trạng thái hiện tại
  if v_t.status not in ('filling', 'hold_expired') then
    if v_t.flag_speed then v_flags := v_flags || '["speed"]'::jsonb; end if;
    if v_t.flag_over_daily then v_flags := v_flags || '["over_daily"]'::jsonb; end if;
    return jsonb_build_object('result', v_t.status, 'flags', v_flags);
  end if;

  -- Báo muộn (quá giờ giữ chỗ): chỉ ghi nhận khi quỹ còn trống đủ
  if v_t.status = 'hold_expired' or v_t.hold_until < now() then
    if public.fund_free_points(v_survey_id) < v_t.points then
      if v_t.status = 'filling' then
        update public.turns set status = 'hold_expired' where id = p_turn_id;
      end if;
      perform public.fn_refresh_survey_status(v_survey_id);
      return jsonb_build_object('result', 'late_unrecorded');
    end if;
  end if;

  v_minutes := coalesce(v_s.approved_minutes, v_s.declared_minutes);
  v_elapsed := greatest(0, floor(extract(epoch from (now() - v_t.started_at))))::integer;
  v_speed := v_minutes is not null and v_elapsed * 3 < v_minutes * 60;

  -- Lượt báo gửi thứ 21 trở đi trong ngày (giờ Việt Nam) của người này: gắn cờ, không chặn
  select count(*) >= 20 into v_over
  from public.turns t
  where t.filler_id = v_uid
    and t.id <> p_turn_id
    and t.submitted_at is not null
    and (t.submitted_at at time zone 'Asia/Ho_Chi_Minh')::date
        = (now() at time zone 'Asia/Ho_Chi_Minh')::date;

  update public.turns
     set status = 'pending_review',
         submitted_at = now(),
         submit_source = 'filler',
         elapsed_seconds = v_elapsed,
         flag_speed = v_speed,
         flag_over_daily = v_over
   where id = p_turn_id;

  if v_speed then v_flags := v_flags || '["speed"]'::jsonb; end if;
  if v_over then v_flags := v_flags || '["over_daily"]'::jsonb; end if;

  perform public.fn_refresh_survey_status(v_survey_id);

  return jsonb_build_object('result', 'pending_review', 'flags', v_flags);
end;
$$;

-- Phần 4. fn_reconcile: người đăng dán cột Mã CQCL để đối soát
create function public.fn_reconcile(p_survey_id uuid, p_codes text[])
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid             uuid := auth.uid();
  v_s               public.surveys%rowtype;
  v_t               public.turns%rowtype;
  v_codes           text[];
  v_code            text;
  v_ignored         integer := 0;
  v_matched         jsonb := '[]'::jsonb;
  v_matched_flagged jsonb := '[]'::jsonb;
  v_late_recorded   jsonb := '[]'::jsonb;
  v_late_unrecorded jsonb := '[]'::jsonb;
  v_not_found       jsonb := '[]'::jsonb;
  v_duplicates      jsonb := '[]'::jsonb;
  v_decided         jsonb := '[]'::jsonb;
  v_flags           jsonb;
  r                 record;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'PT003';
  end if;

  -- Khóa 1: dòng bài
  select * into v_s from public.surveys where id = p_survey_id for update;
  if not found or v_s.poster_id <> v_uid then
    raise exception 'NOT_OWNER: không phải bài của bạn' using errcode = 'PT003';
  end if;
  if v_s.status not in ('open', 'paused', 'closed') then
    raise exception 'INVALID_STATE: bài chưa mở nên chưa có lượt để đối soát' using errcode = 'PT002';
  end if;

  -- Khóa 2: các lượt của bài, theo id
  perform 1 from public.turns t where t.survey_id = p_survey_id order by t.id for update;

  -- Chuẩn hóa: bỏ mọi khoảng trắng, viết hoa
  select coalesce(array_agg(upper(regexp_replace(coalesce(c, ''), '\s', '', 'g'))), '{}')
    into v_codes
  from unnest(coalesce(p_codes, '{}'::text[])) as c;

  -- Ô trống
  select count(*) into v_ignored from unnest(v_codes) c where c = '';

  -- Mã lặp nhiều dòng: chỉ để nhắc người đăng xóa dòng thừa
  select coalesce(jsonb_agg(jsonb_build_object('code', d.c, 'rows', d.n) order by d.c), '[]'::jsonb)
    into v_duplicates
  from (select c, count(*) as n from unnest(v_codes) c where c <> '' group by c having count(*) > 1) d;

  for v_code in select distinct c from unnest(v_codes) c where c <> '' order by 1 loop
    select * into v_t from public.turns t where t.survey_id = p_survey_id and t.code = v_code;
    if not found then
      -- Mã không thuộc bài: cộng số dòng vào ignored
      v_ignored := v_ignored + (select count(*) from unnest(v_codes) c where c = v_code);
      continue;
    end if;

    if v_t.status = 'pending_review' then
      update public.turns set matched_at = coalesce(matched_at, now()) where id = v_t.id;
      if v_t.flag_speed or v_t.flag_over_daily then
        v_flags := '[]'::jsonb;
        if v_t.flag_speed then v_flags := v_flags || '["speed"]'::jsonb; end if;
        if v_t.flag_over_daily then v_flags := v_flags || '["over_daily"]'::jsonb; end if;
        v_matched_flagged := v_matched_flagged || jsonb_build_array(jsonb_build_object(
          'turn_id', v_t.id, 'code', v_t.code, 'points', v_t.points,
          'submitted_at', v_t.submitted_at, 'flags', v_flags));
      else
        v_matched := v_matched || jsonb_build_array(jsonb_build_object(
          'turn_id', v_t.id, 'code', v_t.code, 'points', v_t.points, 'submitted_at', v_t.submitted_at));
      end if;

    elsif v_t.status in ('filling', 'hold_expired') then
      -- Người điền quên báo đã gửi: ghi nhận bổ sung, T0 là lúc dán, không xét cờ tốc độ.
      -- Lượt còn giờ giữ chỗ thì điểm đã khóa sẵn; lượt hết giờ thì cần quỹ còn trống đủ.
      if (v_t.status = 'filling' and v_t.hold_until >= now())
         or public.fund_free_points(p_survey_id) >= v_t.points then
        update public.turns
           set status = 'pending_review', submitted_at = now(), submit_source = 'reconcile',
               matched_at = now(), flag_speed = false, flag_over_daily = false
         where id = v_t.id;
        v_late_recorded := v_late_recorded || jsonb_build_array(jsonb_build_object(
          'turn_id', v_t.id, 'code', v_t.code, 'points', v_t.points));
      else
        if v_t.status = 'filling' then
          update public.turns set status = 'hold_expired' where id = v_t.id;
        end if;
        v_late_unrecorded := v_late_unrecorded || jsonb_build_array(jsonb_build_object('code', v_t.code));
      end if;

    else
      -- Lượt đã xử lý (accepted, rejected, ops_review, disputed): báo lại trạng thái, không đổi gì
      v_decided := v_decided || jsonb_build_array(jsonb_build_object(
        'turn_id', v_t.id, 'code', v_t.code, 'status', v_t.status));
    end if;
  end loop;

  -- Lượt chờ đối soát mà người đăng không dán mã
  for r in
    select t.id, t.code, t.submitted_at from public.turns t
    where t.survey_id = p_survey_id and t.status = 'pending_review'
      and not (t.code = any (v_codes))
    order by t.submitted_at
  loop
    v_not_found := v_not_found || jsonb_build_array(jsonb_build_object(
      'turn_id', r.id, 'code', r.code, 'submitted_at', r.submitted_at));
  end loop;

  update public.surveys set last_paste_at = now() where id = p_survey_id;

  perform public.fn_refresh_survey_status(p_survey_id);

  return jsonb_build_object(
    'matched', v_matched, 'matched_flagged', v_matched_flagged,
    'late_recorded', v_late_recorded, 'late_unrecorded', v_late_unrecorded,
    'not_found', v_not_found, 'duplicates', v_duplicates,
    'already_decided', v_decided, 'ignored', v_ignored);
end;
$$;

-- Phần 5. fn_accept_turns: chấp nhận lượt, chuyển điểm từ quỹ bài sang ví người điền
create function public.fn_accept_turns(p_turn_ids uuid[])
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid       uuid := auth.uid();
  v_is_admin  boolean;
  v_ids       uuid[];
  v_accepted  jsonb := '[]'::jsonb;
  v_skipped   jsonb := '[]'::jsonb;
  v_left      integer;
  v_take      integer;
  v_batch     uuid;
  v_starter   record;
  v_ops       boolean;
  t           record;
  f           record;
  s           record;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'PT003';
  end if;
  if p_turn_ids is null or cardinality(p_turn_ids) = 0 then
    raise exception 'MISSING_FIELDS: chưa chọn lượt nào' using errcode = 'PT004';
  end if;

  select coalesce(p.is_admin, false) into v_is_admin from public.profiles p where p.id = v_uid;
  v_is_admin := coalesce(v_is_admin, false);

  select array_agg(distinct x) into v_ids from unnest(p_turn_ids) x where x is not null;

  -- Mã lượt không tồn tại
  select v_skipped || coalesce(jsonb_agg(jsonb_build_object('turn_id', x, 'reason', 'NOT_FOUND')), '[]'::jsonb)
    into v_skipped
  from unnest(v_ids) x
  where not exists (select 1 from public.turns tt where tt.id = x);

  -- Khóa theo thứ tự 0.1: surveys (theo id) → turns (theo id) → wallets người điền (theo user_id)
  perform 1 from public.surveys sv
  where sv.id in (select tt.survey_id from public.turns tt where tt.id = any (v_ids))
  order by sv.id for update;
  perform 1 from public.turns tt where tt.id = any (v_ids) order by tt.id for update;

  -- Người điền chưa có ví thì tạo trước khi khóa (ví thường đã có từ fn_complete_onboarding)
  insert into public.wallets (user_id)
  select distinct tt.filler_id from public.turns tt where tt.id = any (v_ids)
  on conflict (user_id) do nothing;
  perform 1 from public.wallets w
  where w.user_id in (select tt.filler_id from public.turns tt where tt.id = any (v_ids))
  order by w.user_id for update;

  for t in
    select tt.*, sv.poster_id
    from public.turns tt join public.surveys sv on sv.id = tt.survey_id
    where tt.id = any (v_ids)
    order by tt.id
  loop
    if t.status = 'accepted' then
      v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('turn_id', t.id, 'reason', 'ALREADY_DECIDED'));
      continue;
    end if;

    if t.poster_id = v_uid then
      v_ops := false;
      if t.status not in ('pending_review', 'ops_review') then
        v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('turn_id', t.id, 'reason', 'INVALID_STATE'));
        continue;
      end if;
    elsif v_is_admin then
      v_ops := true;
      if t.filler_id = v_uid then
        v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('turn_id', t.id, 'reason', 'SELF_REVIEW'));
        continue;
      end if;
      if t.status not in ('ops_review', 'disputed') then
        v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('turn_id', t.id, 'reason', 'INVALID_STATE'));
        continue;
      end if;
    else
      v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('turn_id', t.id, 'reason', 'NOT_OWNER'));
      continue;
    end if;

    -- Trừ quỹ bài: lấy phần có lô gốc hết hạn sớm nhất trước
    v_left := t.points;
    for f in
      select fa.id, fa.points_remaining
      from public.fund_allocations fa
      join public.point_batches b on b.id = fa.batch_id
      where fa.survey_id = t.survey_id and fa.points_remaining > 0
      order by b.expires_at nulls last, fa.id
    loop
      exit when v_left = 0;
      v_take := least(f.points_remaining, v_left);
      update public.fund_allocations set points_remaining = points_remaining - v_take where id = f.id;
      v_left := v_left - v_take;
    end loop;
    if v_left > 0 then
      raise exception 'INVALID_STATE: quỹ bài không đủ cho lượt %', t.id using errcode = 'PT002';
    end if;

    -- Cộng điểm cho người điền: 1 lô kiếm được, hạn 24 tháng. Chống trùng theo turn:<id>.
    if not exists (select 1 from public.point_transactions pt
                   where pt.reference_code = 'turn:' || t.id::text and pt.type = 'earn'
                     and pt.user_id = t.filler_id) then
      insert into public.point_batches
        (user_id, source, amount_original, remaining, is_locked, expires_at, source_ref)
      values (t.filler_id, 'earned', t.points, t.points, false, now() + interval '24 months',
              'turn:' || t.id::text)
      returning id into v_batch;

      perform public.ledger_post(t.filler_id, 'earn', t.points, 'turn:' || t.id::text,
              jsonb_build_array(jsonb_build_object('batch', v_batch, 'points', t.points)),
              t.survey_id, t.id, null);
    end if;

    -- Lượt đầu tiên được chấp nhận: mở khóa 10 điểm khởi đầu, hạn 30 ngày từ lúc mở
    select b.id, b.remaining into v_starter
    from public.point_batches b
    where b.user_id = t.filler_id and b.source = 'starter' and b.is_locked;
    if found and not exists (select 1 from public.point_transactions pt
                             where pt.reference_code = 'starter:' || t.filler_id::text
                               and pt.type = 'starter_unlock' and pt.user_id = t.filler_id) then
      update public.point_batches
         set is_locked = false, expires_at = now() + interval '30 days'
       where id = v_starter.id;
      perform public.ledger_post(t.filler_id, 'starter_unlock', 0, 'starter:' || t.filler_id::text,
              jsonb_build_array(jsonb_build_object('batch', v_starter.id, 'points', v_starter.remaining)),
              null, t.id, null);
    end if;

    update public.turns
       set status = 'accepted',
           decided_by = case when v_ops then 'ops'::public.decision_source else 'poster'::public.decision_source end,
           decided_by_user = v_uid,
           decided_at = now()
     where id = t.id;

    if v_ops then
      insert into public.audit_log (actor_id, action, entity, entity_id, details)
      values (v_uid, 'accept_turn', 'turns', t.id,
              jsonb_build_object('survey_id', t.survey_id, 'from_status', t.status));
    end if;

    v_accepted := v_accepted || to_jsonb(t.id);
  end loop;

  for s in
    select distinct tt.survey_id from public.turns tt where tt.id = any (v_ids)
  loop
    perform public.fn_refresh_survey_status(s.survey_id);
  end loop;

  return jsonb_build_object('accepted', v_accepted, 'skipped', v_skipped);
end;
$$;

-- Phần 6. Quyền: sinh mã là nội bộ; 4 RPC chỉ cho authenticated
revoke all on function public.fn_gen_turn_code() from public, anon, authenticated;
revoke all on function public.fn_start_turn(uuid, jsonb) from public, anon, authenticated;
revoke all on function public.fn_report_submitted(uuid) from public, anon, authenticated;
revoke all on function public.fn_reconcile(uuid, text[]) from public, anon, authenticated;
revoke all on function public.fn_accept_turns(uuid[]) from public, anon, authenticated;
grant execute on function public.fn_start_turn(uuid, jsonb) to authenticated;
grant execute on function public.fn_report_submitted(uuid) to authenticated;
grant execute on function public.fn_reconcile(uuid, text[]) to authenticated;
grant execute on function public.fn_accept_turns(uuid[]) to authenticated;
