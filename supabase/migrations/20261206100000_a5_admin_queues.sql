-- Batch A5 · 06/12/2026 · Hàng chờ của người trực và duyệt form trên web.
-- 5 hàm đọc hàng chờ (quản trị mới gọi được, chờ lâu nhất lên đầu), fn_admin_review_survey bọc fn_review_survey,
-- fn_ops_decide_turn cho lượt ops_review (mốc 120 giờ). Khiếu nại quyết định bằng fn_ops_resolve_appeal (A4).
-- Mọi hàm: dòng đầu gọi fn__require_admin (FB015). Mã lỗi lớp FB (Batch B2).
-- Thứ tự khóa: surveys → turns → wallets (contracts 0.1).

-- ============================================================================
-- Phần 1. Hàng chờ
-- ============================================================================

-- a. Form chờ duyệt: đủ thông tin để chạy checklist 6 bước
create or replace function public.fn_admin_queue_surveys()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
begin
  return (
    select coalesce(jsonb_agg(to_jsonb(x) order by x.submitted_at nulls last, x.id), '[]'::jsonb)
    from (
      select s.id, s.title, s.objective, s.form_url, s.fill_mode,
             s.google_form_id is not null as robot_connected,
             s.declared_minutes, s.expected_points, s.turns_needed, s.target_criteria,
             s.screening_questions, s.has_attention_check, s.allowed_reject_reasons,
             coalesce(tr.traps, '[]'::jsonb) as traps,
             s.deadline, s.submitted_at, s.is_test, s.is_seed,
             floor(extract(epoch from now() - coalesce(s.submitted_at, s.updated_at)) / 60)::integer as waited_minutes,
             p.email as poster_email,
             public.wallet_available(s.poster_id) as poster_available,
             (s.poster_id = v_admin) as is_self
      from public.surveys s
      join public.profiles p on p.id = s.poster_id
      left join public.survey_traps tr on tr.survey_id = s.id
      where s.status = 'pending_review'
    ) x
  );
end;
$$;

-- Thông tin chung của một lượt cho các hàng chờ b, c, d
create or replace function public.fn__admin_turn_row(p_turn_id uuid, p_admin uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'turn_id', t.id, 'code', t.code, 'points', t.points, 'status', t.status,
    'submitted_at', t.submitted_at, 'matched_at', t.matched_at,
    'waited_hours', floor(extract(epoch from now() - t.submitted_at) / 3600)::integer,
    'elapsed_seconds', t.elapsed_seconds, 'approved_minutes', s.approved_minutes,
    'flags', (case when t.flag_speed then '["speed"]'::jsonb else '[]'::jsonb end)
             || (case when t.flag_over_daily then '["over_daily"]'::jsonb else '[]'::jsonb end),
    'ops_reasons', to_jsonb(t.ops_reasons),
    'survey_id', s.id, 'survey_title', s.title, 'survey_status', s.status,
    'poster_email', pp.email, 'filler_email', pf.email, 'filler_restricted', pf.restricted,
    -- Người đăng đã dán mã kể từ T0 của lượt chưa (quy tắc vận hành mốc 120 giờ)
    'poster_pasted_since', (s.last_paste_at is not null and s.last_paste_at >= t.submitted_at),
    'dispute_open', exists (select 1 from public.disputes d
                            where d.status = 'open' and (d.turn_id = t.id or d.survey_id = t.survey_id)),
    'is_self', (t.filler_id = p_admin or s.poster_id = p_admin))
  from public.turns t
  join public.surveys s on s.id = t.survey_id
  join public.profiles pp on pp.id = s.poster_id
  join public.profiles pf on pf.id = t.filler_id
  where t.id = p_turn_id;
$$;

-- b. Lượt có cờ (tốc độ hoặc lượt thứ 21 trở đi trong ngày) chờ quá auto_accept_hours, chưa sang ops_review
create or replace function public.fn_admin_queue_flagged()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
begin
  return (
    select coalesce(jsonb_agg(public.fn__admin_turn_row(t.id, v_admin) order by t.submitted_at, t.id), '[]'::jsonb)
    from public.turns t
    where t.status = 'pending_review' and (t.flag_speed or t.flag_over_daily)
      and t.submitted_at < now() - make_interval(hours => public.fn__config('auto_accept_hours'))
  );
end;
$$;

-- c. Lượt chưa khớp mã, không cờ, chờ quá auto_accept_hours (lượt vừa có cờ vừa chưa khớp nằm ở hàng b)
create or replace function public.fn_admin_queue_unmatched()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
begin
  return (
    select coalesce(jsonb_agg(public.fn__admin_turn_row(t.id, v_admin) order by t.submitted_at, t.id), '[]'::jsonb)
    from public.turns t
    where t.status = 'pending_review' and t.matched_at is null and not t.flag_speed and not t.flag_over_daily
      and t.submitted_at < now() - make_interval(hours => public.fn__config('auto_accept_hours'))
  );
end;
$$;

-- d. Lượt ops_review (mốc 120 giờ), kèm gợi ý theo quy tắc vận hành. Gợi ý chỉ để tham khảo, người trực quyết định.
create or replace function public.fn_admin_queue_ops()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
begin
  return (
    select coalesce(jsonb_agg(y.row || jsonb_build_object('suggest',
             case when (y.row -> 'flags') <> '[]'::jsonb then 'by_log'
                  when (y.row ->> 'filler_restricted')::boolean or (y.row ->> 'dispute_open')::boolean then 'by_log'
                  when y.row ->> 'matched_at' is not null then 'accept'
                  when (y.row ->> 'poster_pasted_since')::boolean then 'reject'
                  else 'accept' end)
           order by y.submitted_at, y.id), '[]'::jsonb)
    from (select t.id, t.submitted_at, public.fn__admin_turn_row(t.id, v_admin) as row
          from public.turns t where t.status = 'ops_review') y
  );
end;
$$;

-- e. Khiếu nại đang mở, gửi sớm nhất lên đầu
create or replace function public.fn_admin_queue_disputes()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
begin
  return (
    select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at, x.id), '[]'::jsonb)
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
      where d.status = 'open'
    ) x
  );
end;
$$;

-- ============================================================================
-- Phần 2. fn_admin_review_survey: duyệt form trên web, bọc fn_review_survey
-- p_checklist: 6 ô tick theo checklist duyệt (CLAUDE.md). Duyệt phải đủ 6 ô; trả về hoặc từ chối phải có lý do.
-- Kết quả checklist ghi vào review_note (người đăng thấy khi bị trả về) và đầy đủ vào audit_log.
-- Giữ trước xu, mở form, ghi audit_log survey_approve vẫn do fn_review_survey làm như cũ.
-- ============================================================================
create or replace function public.fn_admin_review_survey(
  p_survey_id uuid, p_decision text, p_approved_minutes integer, p_reason text, p_checklist boolean[])
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_admin    uuid := public.fn__require_admin();
  v_decision text := lower(trim(coalesce(p_decision, '')));
  v_reason   text := trim(coalesce(p_reason, ''));
  v_labels   constant text[] := array[
    'link mở được không cần đăng nhập',
    'có câu Mã Fillback bắt buộc, hoặc nút Kiểm tra đọc được form',
    'tin nhắn xác nhận có link quay lại Fillback',
    'đã chạy thử, chốt thời lượng 3 đến 15 phút',
    'chủ đề rủi ro thấp, không hỏi thông tin nhạy cảm',
    'tiêu chí, câu sàng lọc, lý do từ chối và câu bẫy rõ ràng'];
  v_failed   text;
  v_note     text;
  v_poster   uuid;
  v_r        jsonb;
begin
  if p_checklist is null or cardinality(p_checklist) <> 6 or array_position(p_checklist, null) is not null then
    raise exception 'MISSING_FIELDS: checklist phải có đủ 6 ô' using errcode = 'FB004';
  end if;
  if v_decision not in ('approve', 'return', 'reject') then
    raise exception 'MISSING_FIELDS: chọn duyệt, trả về hoặc từ chối' using errcode = 'FB004';
  end if;

  select s.poster_id into v_poster from public.surveys s where s.id = p_survey_id;
  if not found then
    raise exception 'INVALID_STATE: không tìm thấy form' using errcode = 'FB002';
  end if;
  if v_poster = v_admin then
    raise exception 'SELF_REVIEW: không duyệt form của chính mình' using errcode = 'FB016';
  end if;

  select string_agg(format('(%s) %s', i, v_labels[i]), '; ' order by i) into v_failed
  from generate_subscripts(p_checklist, 1) i where not p_checklist[i];

  if v_decision = 'approve' then
    if v_failed is not null then
      raise exception 'MISSING_FIELDS: chưa đạt đủ 6 bước checklist' using errcode = 'FB004';
    end if;
    v_note := 'Checklist duyệt: đạt đủ 6/6 bước.' || coalesce(' Ghi chú: ' || nullif(v_reason, ''), '');
  else
    if char_length(v_reason) < 5 then
      raise exception 'MISSING_FIELDS: trả về hoặc từ chối phải ghi lý do (ít nhất 5 ký tự)' using errcode = 'FB004';
    end if;
    v_note := v_reason || coalesce(' · Checklist chưa đạt: ' || v_failed, ' · Checklist: đạt đủ 6/6 bước');
  end if;

  v_r := public.fn_review_survey(p_survey_id, v_decision, p_approved_minutes, v_note);

  insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
  values (v_admin, 'admin_review_survey', 'survey', p_survey_id, v_note,
          jsonb_build_object('decision', v_decision, 'approved_minutes', p_approved_minutes,
                             'checklist', to_jsonb(p_checklist), 'result', v_r));
  return v_r;
end;
$$;

-- ============================================================================
-- Phần 3. fn_ops_decide_turn: quyết định lượt ops_review (mốc 120 giờ)
-- Chấp nhận: dùng lại fn_accept_turns (decided_by 'ops', chống trùng turn:<id>, không vượt mục tiêu).
-- Từ chối: chỉ lý do 1 (code_not_found), decided_by 'ops'; trigger turns_dispute_until (A4) mở 48 giờ khiếu nại
-- và giữ khóa xu của lượt trong quỹ tới hết hạn. Lượt đã có quyết định: trả already_decided, không làm gì.
-- ============================================================================
create or replace function public.fn_ops_decide_turn(p_turn_id uuid, p_accept boolean, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_admin  uuid := public.fn__require_admin();
  v_reason text := trim(coalesce(p_reason, ''));
  v_survey uuid;
  s        public.surveys%rowtype;
  t        public.turns%rowtype;
  v_acc    integer;
  v_r      jsonb;
begin
  if p_accept is null then
    raise exception 'MISSING_FIELDS: chọn chấp nhận hoặc từ chối' using errcode = 'FB004';
  end if;
  if char_length(v_reason) < 5 or char_length(v_reason) > 300 then
    raise exception 'MISSING_FIELDS: ghi lý do quyết định từ 5 đến 300 ký tự' using errcode = 'FB004';
  end if;

  select x.survey_id into v_survey from public.turns x where x.id = p_turn_id;
  if not found then
    raise exception 'INVALID_STATE: không tìm thấy lượt' using errcode = 'FB002';
  end if;
  select * into s from public.surveys x where x.id = v_survey for update;
  select * into t from public.turns x where x.id = p_turn_id for update;
  if t.filler_id = v_admin or s.poster_id = v_admin then
    raise exception 'SELF_REVIEW: không xử lý lượt liên quan đến chính mình' using errcode = 'FB016';
  end if;

  if t.status in ('accepted', 'rejected') then
    return jsonb_build_object('result', 'already_decided', 'turn_id', t.id, 'status', t.status);
  end if;
  if t.status <> 'ops_review' then
    raise exception 'INVALID_STATE: lượt không ở hàng chờ vận hành (%)', t.status using errcode = 'FB002';
  end if;

  if p_accept then
    select count(*) into v_acc from public.turns x where x.survey_id = s.id and x.status = 'accepted';
    if v_acc >= s.turns_needed then
      raise exception 'INVALID_STATE: form đã đủ số lượt mục tiêu' using errcode = 'FB002';
    end if;
    v_r := public.fn_accept_turns(array[t.id]);
    if not coalesce((v_r -> 'accepted') @> to_jsonb(t.id), false) then
      raise exception 'INVALID_STATE: không chấp nhận được lượt: %', v_r -> 'skipped' using errcode = 'FB002';
    end if;
  else
    update public.turns
       set status = 'rejected', reject_reason = 'code_not_found', reject_note = v_reason,
           rejected_at = now(), decided_by = 'ops', decided_by_user = v_admin, decided_at = now()
     where id = t.id;
    perform public.fn_refresh_survey_status(s.id);
  end if;

  insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
  values (v_admin, case when p_accept then 'ops_accept_turn' else 'ops_reject_turn' end, 'turns', t.id, v_reason,
          jsonb_build_object('survey_id', s.id, 'ops_reasons', to_jsonb(t.ops_reasons), 'points', t.points));

  return jsonb_build_object('result', case when p_accept then 'accepted' else 'rejected' end, 'turn_id', t.id);
end;
$$;

-- ============================================================================
-- Phần 4. Quyền
-- ============================================================================
revoke all on function public.fn_admin_queue_surveys() from public, anon, authenticated;
revoke all on function public.fn__admin_turn_row(uuid, uuid) from public, anon, authenticated;
revoke all on function public.fn_admin_queue_flagged() from public, anon, authenticated;
revoke all on function public.fn_admin_queue_unmatched() from public, anon, authenticated;
revoke all on function public.fn_admin_queue_ops() from public, anon, authenticated;
revoke all on function public.fn_admin_queue_disputes() from public, anon, authenticated;
revoke all on function public.fn_admin_review_survey(uuid, text, integer, text, boolean[]) from public, anon, authenticated;
revoke all on function public.fn_ops_decide_turn(uuid, boolean, text) from public, anon, authenticated;
grant execute on function public.fn_admin_queue_surveys() to authenticated;
grant execute on function public.fn_admin_queue_flagged() to authenticated;
grant execute on function public.fn_admin_queue_unmatched() to authenticated;
grant execute on function public.fn_admin_queue_ops() to authenticated;
grant execute on function public.fn_admin_queue_disputes() to authenticated;
grant execute on function public.fn_admin_review_survey(uuid, text, integer, text, boolean[]) to authenticated;
grant execute on function public.fn_ops_decide_turn(uuid, boolean, text) to authenticated;
