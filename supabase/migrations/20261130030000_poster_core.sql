-- Migration · Uyên · phần người đăng cho Final Demo
-- M3-02 fn_submit_survey, M3-03 fn_review_survey, trigger surveys_reset_approved_minutes,
-- M3-01 fn_save_survey_draft, M7-02 fn_my_surveys, M4-01 fn_list_surveys_for_me, M4-02 fn_get_survey_by_slug,
-- M7-01 fn_close_survey và fn_refresh_survey_status (thay bản rỗng).
-- Theo docs/contracts.md bản 1.5.

-- Phần 1. Trigger: đổi link form, link điền sẵn hoặc thời lượng thì phải duyệt lại
create function public.tg_surveys_reset_approved_minutes()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.form_url is distinct from old.form_url
     or new.prefill_url is distinct from old.prefill_url
     or new.declared_minutes is distinct from old.declared_minutes then
    new.approved_minutes := null;
  end if;
  return new;
end;
$$;

create trigger surveys_reset_approved_minutes
  before update of form_url, prefill_url, declared_minutes on public.surveys
  for each row execute function public.tg_surveys_reset_approved_minutes();


-- Phần 2. fn_submit_survey: người đăng gửi duyệt bài Nháp hoặc Trả về
create function public.fn_submit_survey(p_survey_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid       uuid := auth.uid();
  s           public.surveys%rowtype;
  v_q         jsonb;
  v_n_q       integer;
  v_bad       text;
  v_limit     integer;
  v_active    integer;
  v_points    integer;
  v_needed    integer;
  v_available integer;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'PT003';
  end if;

  if not exists (select 1 from public.profiles p where p.id = v_uid and p.onboarded_at is not null) then
    raise exception 'PROFILE_INCOMPLETE: cần hoàn tất hồ sơ trước khi gửi duyệt' using errcode = 'PT006';
  end if;

  -- Khóa mọi bài của người gọi theo id (mục 0.1) để 2 lần gửi song song không vượt giới hạn số bài
  perform 1 from public.surveys x where x.poster_id = v_uid order by x.id for update;

  select * into s from public.surveys x where x.id = p_survey_id;
  if not found or s.poster_id <> v_uid then
    raise exception 'NOT_OWNER: không tìm thấy bài' using errcode = 'PT003';
  end if;

  if s.status not in ('draft', 'returned') then
    raise exception 'INVALID_STATE: bài đang ở trạng thái %', s.status using errcode = 'PT002';
  end if;

  -- Trường bắt buộc
  if s.form_url is null or s.prefill_url is null
     or s.title is null or length(trim(s.title)) = 0
     or s.declared_minutes is null or s.turns_needed is null or s.deadline is null then
    raise exception 'MISSING_FIELDS: thiếu link form, link điền sẵn, tiêu đề, thời lượng, số lượt hoặc hạn chót'
      using errcode = 'PT004';
  end if;

  if s.deadline <= now() then
    raise exception 'MISSING_FIELDS: hạn chót phải sau thời điểm hiện tại' using errcode = 'PT004';
  end if;

  if not s.ack_72h_rule then
    raise exception 'MISSING_FIELDS: cần xác nhận đã hiểu quy tắc 72 giờ' using errcode = 'PT004';
  end if;

  -- 1 đến 2 câu sàng lọc; mỗi câu có id, nội dung và pass_answer kiểu true/false
  v_n_q := jsonb_array_length(s.screening_questions);
  if v_n_q < 1 or v_n_q > 2 then
    raise exception 'MISSING_FIELDS: cần 1 đến 2 câu sàng lọc' using errcode = 'PT004';
  end if;
  for v_q in select q from jsonb_array_elements(s.screening_questions) q loop
    if jsonb_typeof(v_q) <> 'object'
       or coalesce(length(trim(v_q ->> 'id')), 0) = 0
       or coalesce(length(trim(v_q ->> 'text')), 0) = 0
       or jsonb_typeof(v_q -> 'pass_answer') is distinct from 'boolean' then
      raise exception 'MISSING_FIELDS: câu sàng lọc phải có id, nội dung và đáp án đạt' using errcode = 'PT004';
    end if;
  end loop;
  if (select count(distinct q ->> 'id') from jsonb_array_elements(s.screening_questions) q) <> v_n_q then
    raise exception 'MISSING_FIELDS: id câu sàng lọc bị trùng' using errcode = 'PT004';
  end if;

  -- Tiêu chí đối tượng: chỉ 3 khóa, dạng mảng, mã phải có trong danh mục
  if exists (select 1 from jsonb_each(s.target_criteria) e
             where e.key not in ('schools', 'years', 'major_groups')
                or jsonb_typeof(e.value) <> 'array') then
    raise exception 'MISSING_FIELDS: tiêu chí đối tượng chỉ gồm schools, years, major_groups dạng mảng'
      using errcode = 'PT004';
  end if;

  select string_agg(v, ', ') into v_bad
  from jsonb_array_elements_text(coalesce(s.target_criteria -> 'schools', '[]'::jsonb)) v
  where not exists (select 1 from public.schools c where c.code = v and c.is_active);
  if v_bad is not null then
    raise exception 'MISSING_FIELDS: mã trường không có trong danh mục: %', v_bad using errcode = 'PT004';
  end if;

  select string_agg(v, ', ') into v_bad
  from jsonb_array_elements_text(coalesce(s.target_criteria -> 'major_groups', '[]'::jsonb)) v
  where not exists (select 1 from public.major_groups c where c.code = v and c.is_active);
  if v_bad is not null then
    raise exception 'MISSING_FIELDS: mã nhóm ngành không có trong danh mục: %', v_bad using errcode = 'PT004';
  end if;

  select string_agg(y::text, ', ') into v_bad
  from jsonb_array_elements(coalesce(s.target_criteria -> 'years', '[]'::jsonb)) y
  where y::text !~ '^[1-5]$';
  if v_bad is not null then
    raise exception 'MISSING_FIELDS: năm học phải từ 1 đến 5: %', v_bad using errcode = 'PT004';
  end if;

  -- Giới hạn số bài đang chờ duyệt, đang mở hoặc tạm dừng: 1, có Gói Tăng tốc thì 3
  v_limit := case when public.has_active_boost(v_uid) then 3 else 1 end;
  select count(*) into v_active
  from public.surveys x
  where x.poster_id = v_uid and x.status in ('pending_review', 'open', 'paused');
  if v_active >= v_limit then
    raise exception 'OPEN_LIMIT_REACHED: đang có % bài chờ duyệt, đang mở hoặc tạm dừng', v_active
      using errcode = 'PT005';
  end if;

  -- Số điểm cần giữ trước
  v_points := coalesce(s.points_per_turn, s.expected_points);
  v_needed := s.turns_needed * v_points;
  v_available := public.wallet_available(v_uid);

  if v_available < v_needed then
    if s.status = 'returned' then
      update public.surveys set status = 'draft' where id = s.id;
    end if;
    return jsonb_build_object('result', 'insufficient_points', 'needed', v_needed,
                              'available', v_available, 'shortfall', v_needed - v_available);
  end if;

  update public.surveys set status = 'pending_review', submitted_at = now() where id = s.id;
  return jsonb_build_object('result', 'pending_review', 'needed', v_needed, 'available', v_available);
end;
$$;


-- Phần 3. fn_review_survey: duyệt, trả về hoặc từ chối bài Chờ duyệt
-- Trước 02/12 chỉ chạy trong SQL Editor (auth.uid() rỗng, ghi tên người làm trong p_reason).
-- Chưa grant cho authenticated; M12 sẽ grant khi có hàng chờ quản trị.
create function public.fn_review_survey(
  p_survey_id uuid, p_decision text, p_approved_minutes integer, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_actor     uuid := auth.uid();
  v_decision  text := lower(trim(coalesce(p_decision, '')));
  s           public.surveys%rowtype;
  v_points    integer;
  v_needed    integer;
  v_available integer;
  v_hold      jsonb;
  v_short     boolean := false;
  v_note      text;
  v_slug      text;
  v_chars     constant text := 'abcdefghjkmnpqrstuvwxyz23456789';
  i           integer;
begin
  if v_actor is not null and not exists (
       select 1 from public.profiles p where p.id = v_actor and p.is_admin) then
    raise exception 'NOT_ADMIN: chỉ nhóm vận hành được duyệt bài' using errcode = 'PT015';
  end if;

  -- (0) Khóa dòng bài, kiểm tra trạng thái
  select * into s from public.surveys x where x.id = p_survey_id for update;
  if not found then
    raise exception 'INVALID_STATE: không tìm thấy bài' using errcode = 'PT002';
  end if;
  if v_actor is not null and s.poster_id = v_actor then
    raise exception 'SELF_REVIEW: không duyệt bài của chính mình' using errcode = 'PT016';
  end if;
  if s.status <> 'pending_review' then
    raise exception 'INVALID_STATE: bài đang ở trạng thái %', s.status using errcode = 'PT002';
  end if;

  -- Trả về hoặc từ chối: bắt buộc có lý do
  if v_decision in ('return', 'reject') then
    if p_reason is null or length(trim(p_reason)) = 0 then
      raise exception 'MISSING_FIELDS: trả về hoặc từ chối phải ghi lý do' using errcode = 'PT004';
    end if;
    update public.surveys
       set status = case when v_decision = 'return' then 'returned'::public.survey_status
                         else 'rejected'::public.survey_status end,
           review_note = trim(p_reason), reviewed_by = v_actor, reviewed_at = now()
     where id = s.id;
    insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
    values (v_actor, 'survey_' || v_decision, 'survey', s.id, trim(p_reason), '{}'::jsonb);
    return jsonb_build_object('result', case when v_decision = 'return' then 'returned' else 'rejected' end);
  end if;

  if v_decision <> 'approve' then
    raise exception 'MISSING_FIELDS: p_decision chỉ nhận approve, return, reject' using errcode = 'PT004';
  end if;
  if p_approved_minutes is null or p_approved_minutes not between 3 and 8 then
    raise exception 'MISSING_FIELDS: thời lượng chốt phải từ 3 đến 8 phút' using errcode = 'PT004';
  end if;

  -- (1) Ghi thời lượng chốt; points_per_turn là cột sinh nên tự tính lại
  update public.surveys set approved_minutes = p_approved_minutes
   where id = s.id
  returning points_per_turn into v_points;
  v_needed := s.turns_needed * v_points;

  -- (2) Kiểm tra ví trước
  v_available := public.wallet_available(s.poster_id);
  if v_available < v_needed then
    v_short := true;
  else
    -- (3) Giữ trước vào quỹ; ví có thể đổi giữa lúc kiểm tra và lúc giữ nên vẫn bắt PT001
    begin
      v_hold := public.hold_to_fund(s.id, v_needed, 'survey:' || s.id::text || ':open');
    exception when sqlstate 'PT001' then
      v_short := true;
      v_available := public.wallet_available(s.poster_id);
    end;
  end if;

  if v_short then
    v_note := format('Không đủ điểm để giữ trước: cần %s, đang có %s, thiếu %s. Bổ sung điểm rồi gửi duyệt lại.',
                     v_needed, v_available, v_needed - v_available);
    update public.surveys
       set status = 'returned', review_note = v_note, reviewed_by = v_actor, reviewed_at = now()
     where id = s.id;
    insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
    values (v_actor, 'survey_return_insufficient', 'survey', s.id, coalesce(nullif(trim(p_reason), ''), v_note),
            jsonb_build_object('needed', v_needed, 'available', v_available));
    return jsonb_build_object('result', 'returned', 'reason', 'insufficient_points',
                              'needed', v_needed, 'available', v_available,
                              'shortfall', v_needed - v_available);
  end if;

  -- (4) Tạo share_slug 8 ký tự nếu chưa có, rồi mở bài
  v_slug := s.share_slug;
  while v_slug is null loop
    v_slug := '';
    for i in 1..8 loop
      v_slug := v_slug || substr(v_chars, 1 + floor(random() * length(v_chars))::integer, 1);
    end loop;
    if exists (select 1 from public.surveys x where x.share_slug = v_slug) then
      v_slug := null;
    end if;
  end loop;

  begin
    update public.surveys
       set status = 'open', share_slug = v_slug, opened_at = coalesce(opened_at, now()),
           reviewed_by = v_actor, reviewed_at = now(), review_note = nullif(trim(p_reason), '')
     where id = s.id;
  exception when sqlstate 'PT019' then
    -- Giữ trước trùng mã nhưng quỹ đã bị hoàn hết: trigger surveys_guard_open chặn mở bài
    v_note := 'Quỹ bài chưa đủ cho 1 lượt. Báo nhóm kỹ thuật kiểm tra quỹ rồi gửi duyệt lại.';
    update public.surveys
       set status = 'returned', review_note = v_note, reviewed_by = v_actor, reviewed_at = now()
     where id = s.id;
    insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
    values (v_actor, 'survey_return_fund', 'survey', s.id, v_note, coalesce(v_hold, '{}'::jsonb));
    return jsonb_build_object('result', 'returned', 'reason', 'fund_not_enough');
  end;

  -- (5) Nhật ký quản trị
  insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
  values (v_actor, 'survey_approve', 'survey', s.id, nullif(trim(p_reason), ''),
          jsonb_build_object('approved_minutes', p_approved_minutes, 'points_per_turn', v_points,
                             'needed', v_needed, 'hold', v_hold, 'share_slug', v_slug));

  return jsonb_build_object('result', 'open', 'share_slug', v_slug, 'points_per_turn', v_points,
                            'held', coalesce((v_hold ->> 'held')::integer, 0),
                            'duplicate', coalesce((v_hold ->> 'duplicate')::boolean, false));
end;
$$;


-- Phần 4. Quyền (mục 0): chỉ fn_submit_survey là RPC cho authenticated
revoke all on function public.tg_surveys_reset_approved_minutes() from public, anon, authenticated;
revoke all on function public.fn_submit_survey(uuid) from public, anon, authenticated;
grant execute on function public.fn_submit_survey(uuid) to authenticated;
revoke all on function public.fn_review_survey(uuid, text, integer, text) from public, anon, authenticated;


-- Phần 5. fn_save_survey_draft: tạo mới hoặc sửa bài Nháp / Trả về (không đổi status).
-- Bổ sung contracts 1.5: client không insert/update thẳng surveys, đi qua hàm này cho chắc quyền cột.
create or replace function public.fn_save_survey_draft(p_survey_id uuid, p_fields jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_id  uuid;
  s     public.surveys%rowtype;
  f     jsonb := coalesce(p_fields, '{}'::jsonb);
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'PT003';
  end if;

  if p_survey_id is null then
    insert into public.surveys (poster_id) values (v_uid) returning id into v_id;
  else
    select * into s from public.surveys x where x.id = p_survey_id for update;
    if not found or s.poster_id <> v_uid then
      raise exception 'NOT_OWNER: không tìm thấy bài' using errcode = 'PT003';
    end if;
    if s.status not in ('draft', 'returned') then
      raise exception 'INVALID_STATE: chỉ sửa được bài Nháp hoặc Trả về' using errcode = 'PT002';
    end if;
    v_id := p_survey_id;
  end if;

  update public.surveys set
    title                  = nullif(trim(f ->> 'title'), ''),
    objective              = nullif(trim(f ->> 'objective'), ''),
    form_url               = nullif(trim(f ->> 'form_url'), ''),
    prefill_url            = nullif(trim(f ->> 'prefill_url'), ''),
    declared_minutes       = nullif(f ->> 'declared_minutes', '')::smallint,
    turns_needed           = nullif(f ->> 'turns_needed', '')::integer,
    deadline               = nullif(f ->> 'deadline', '')::timestamptz,
    target_criteria        = coalesce(f -> 'target_criteria', '{}'::jsonb),
    screening_questions    = coalesce(f -> 'screening_questions', '[]'::jsonb),
    has_attention_check    = coalesce((f ->> 'has_attention_check')::boolean, false),
    allowed_reject_reasons = array(
      select distinct r from unnest(array['code_not_found'] || array(
        select jsonb_array_elements_text(coalesce(f -> 'allowed_reject_reasons', '[]'::jsonb)))) r
    )::public.reject_reason[],
    ack_72h_rule           = coalesce((f ->> 'ack_72h_rule')::boolean, false)
  where id = v_id;

  return v_id;
end;
$$;

-- Phần 6. fn_my_surveys: bài của người đăng kèm số liệu (M7-02, trang Đối soát)
create or replace function public.fn_my_surveys()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc), '[]'::jsonb)
  from (
    select s.id, s.status, s.title, s.objective, s.form_url, s.prefill_url,
           s.declared_minutes, s.approved_minutes,
           coalesce(s.points_per_turn, s.expected_points) as points,
           s.turns_needed, s.deadline, s.target_criteria, s.screening_questions,
           s.has_attention_check, s.allowed_reject_reasons, s.ack_72h_rule,
           s.share_slug, s.review_note, s.paused_reason, s.close_reason, s.created_at,
           (select count(*) from public.turns t where t.survey_id = s.id and t.status = 'accepted') as accepted,
           (select count(*) from public.turns t where t.survey_id = s.id and t.status = 'pending_review') as pending,
           (select coalesce(sum(fa.points_remaining), 0) from public.fund_allocations fa
             where fa.survey_id = s.id) as fund
    from public.surveys s
    where s.poster_id = auth.uid()
  ) x;
$$;

-- Phần 7. fn_list_surveys_for_me: bài phù hợp cho người điền (M4-01)
create or replace function public.fn_list_surveys_for_me()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  p     public.profiles%rowtype;
begin
  select * into p from public.profiles where id = v_uid;
  if v_uid is null or not found or p.onboarded_at is null then
    return '[]'::jsonb;
  end if;

  return (
    select coalesce(jsonb_agg(to_jsonb(x) - 'rank_score' order by x.rank_score desc, x.deadline), '[]'::jsonb)
    from (
      select s.id, s.share_slug, s.title, s.objective, s.approved_minutes as minutes,
             s.points_per_turn as points, s.target_criteria, s.deadline,
             s.has_attention_check, s.allowed_reject_reasons,
             (select count(*) from public.turns t2
               where t2.filler_id = s.poster_id and t2.status = 'accepted'
                 and t2.decided_at > now() - interval '30 days') as rank_score
      from public.surveys s
      where s.status = 'open'
        and (s.deadline is null or s.deadline > now())
        and s.poster_id <> v_uid
        and public.fund_free_points(s.id) >= s.points_per_turn
        and not exists (select 1 from public.turns t where t.survey_id = s.id and t.filler_id = v_uid)
        and not exists (select 1 from public.screening_results r
                         where r.survey_id = s.id and r.user_id = v_uid and not r.passed)
        and not exists (select 1 from unnest(s.excluded_emails) e where lower(trim(e)) = lower(p.email))
        and (jsonb_array_length(coalesce(s.target_criteria -> 'schools', '[]'::jsonb)) = 0
             or (s.target_criteria -> 'schools') ? coalesce(p.school, ''))
        and (jsonb_array_length(coalesce(s.target_criteria -> 'years', '[]'::jsonb)) = 0
             or (s.target_criteria -> 'years') @> to_jsonb(coalesce(p.year_of_study, 0)::integer))
        and (jsonb_array_length(coalesce(s.target_criteria -> 'major_groups', '[]'::jsonb)) = 0
             or (s.target_criteria -> 'major_groups') ? coalesce(p.major_group, ''))
    ) x
  );
end;
$$;

-- Phần 8. fn_get_survey_by_slug: trang chia sẻ /s/[slug], xem được khi chưa đăng nhập (M4-02)
create or replace function public.fn_get_survey_by_slug(p_slug text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  s public.surveys%rowtype;
begin
  select * into s from public.surveys where share_slug = p_slug;
  if not found or s.status not in ('open', 'paused')
     or (s.deadline is not null and s.deadline <= now()) then
    return null;
  end if;

  return jsonb_build_object(
    'id', s.id, 'share_slug', s.share_slug, 'status', s.status,
    'title', s.title, 'objective', s.objective,
    'minutes', s.approved_minutes, 'points', s.points_per_turn,
    'target_criteria', s.target_criteria, 'deadline', s.deadline,
    'has_attention_check', s.has_attention_check,
    'allowed_reject_reasons', to_jsonb(s.allowed_reject_reasons),
    'screening_questions', (select coalesce(jsonb_agg(jsonb_build_object('id', q ->> 'id', 'text', q ->> 'text')), '[]'::jsonb)
                            from jsonb_array_elements(s.screening_questions) q),
    'is_owner', coalesce(auth.uid() = s.poster_id, false),
    'has_slot', s.status = 'open' and public.fund_free_points(s.id) >= s.points_per_turn);
end;
$$;

-- Phần 9. fn_close_survey: đóng bài, hoàn điểm trống về lô gốc (M7-01)
create or replace function public.fn_close_survey(p_survey_id uuid, p_reason public.close_reason)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  s     public.surveys%rowtype;
  v_acc integer;
  v_r   jsonb;
begin
  select * into s from public.surveys where id = p_survey_id for update;
  if not found then
    raise exception 'NOT_OWNER: không tìm thấy bài' using errcode = 'PT003';
  end if;
  if s.status = 'closed' then
    return jsonb_build_object('released', 0, 'already_closed', true);
  end if;
  if s.status not in ('open', 'paused') then
    raise exception 'INVALID_STATE: bài chưa mở' using errcode = 'PT002';
  end if;

  -- Lý do phải đúng sự thật, nên gọi nội bộ từ fn_refresh_survey_status hay từ RPC đều an toàn
  if p_reason = 'owner_closed' then
    if v_uid is null or v_uid <> s.poster_id then
      raise exception 'NOT_OWNER: chỉ chủ bài đóng sớm được' using errcode = 'PT003';
    end if;
  elsif p_reason = 'quota_met' then
    select count(*) into v_acc from public.turns where survey_id = s.id and status = 'accepted';
    if v_acc < s.turns_needed then
      raise exception 'INVALID_STATE: chưa đủ lượt được chấp nhận' using errcode = 'PT002';
    end if;
  elsif p_reason = 'deadline' then
    if s.deadline is null or s.deadline > now() then
      raise exception 'INVALID_STATE: chưa tới hạn chót' using errcode = 'PT002';
    end if;
  elsif v_uid is not null then
    raise exception 'INVALID_STATE: refund_7day chưa mở cho người dùng' using errcode = 'PT002';
  end if;

  update public.surveys
     set status = 'closed', close_reason = p_reason, closed_at = now(), paused_reason = null
   where id = s.id;

  v_r := public.release_from_fund(s.id);
  return jsonb_build_object('released', coalesce((v_r ->> 'released')::integer, 0));
end;
$$;

-- Phần 10. fn_refresh_survey_status: thay bản rỗng, đúng 5 bước ở contracts mục 5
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

  -- 3, 4, 5. Tạm dừng hoặc mở lại
  v_free := public.fund_free_points(s.id);
  select exists (
    select 1 from public.turns t
    where t.survey_id = s.id and t.status = 'pending_review'
      and t.submitted_at < now() - interval '48 hours'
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

-- Phần 11. Quyền cho các hàm mới
revoke all on function public.fn_save_survey_draft(uuid, jsonb) from public, anon, authenticated;
revoke all on function public.fn_my_surveys() from public, anon, authenticated;
revoke all on function public.fn_list_surveys_for_me() from public, anon, authenticated;
revoke all on function public.fn_get_survey_by_slug(text) from public, anon, authenticated;
revoke all on function public.fn_close_survey(uuid, public.close_reason) from public, anon, authenticated;
revoke all on function public.fn_refresh_survey_status(uuid) from public, anon, authenticated;
grant execute on function public.fn_save_survey_draft(uuid, jsonb) to authenticated;
grant execute on function public.fn_my_surveys() to authenticated;
grant execute on function public.fn_list_surveys_for_me() to authenticated;
grant execute on function public.fn_get_survey_by_slug(text) to anon, authenticated;
grant execute on function public.fn_close_survey(uuid, public.close_reason) to authenticated;
