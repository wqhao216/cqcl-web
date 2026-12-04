-- Batch A1 · khớp Product Document 1.0
-- Phần 1. Mốc hạn chót muộn nhất: app_settings.max_deadline (pilot: 23:59:59 ngày 15/12/2026 giờ VN).
--         Sau pilot đổi bằng: update public.app_settings set value = '<mốc mới>' where name = 'max_deadline';
--         và sửa MAX_DEADLINE trong lib/cqcl.ts.
-- Phần 2. Trigger chặn hạn chót quá mốc khi tạo hoặc sửa form (lưu nháp, client ghi thẳng, mọi hàm sửa form).
-- Phần 3. Mỗi tài khoản chỉ 1 form chờ duyệt, đang mở hoặc tạm dừng. Gói Tăng tốc KHÔNG tăng giới hạn.
-- Phần 4. fn_submit_survey: giới hạn luôn là 1, kiểm tra hạn chót.
-- Phần 5. fn_review_survey: kiểm tra hạn chót và giới hạn 1 form khi duyệt; chốt thời lượng 3 đến 15 phút
--         (bản cũ chỉ cho 3 đến 8, không duyệt được form Dài); lý do trả về ghi "xu" thay "điểm".
-- Chạy lại nhiều lần không lỗi.

-- Phần 1. Mốc hạn chót
insert into public.app_settings (name, value)
values ('max_deadline', '2026-12-15 23:59:59+07')
on conflict (name) do nothing;

create or replace function public.fn__max_deadline()
returns timestamptz language plpgsql stable security definer set search_path = '' as $$
declare
  v_max timestamptz;
begin
  select a.value::timestamptz into v_max from public.app_settings a where a.name = 'max_deadline';
  if v_max is null then
    raise exception 'CONFIG_MISSING: chưa đặt app_settings.max_deadline';
  end if;
  return v_max;
end;
$$;

create or replace function public.fn__check_deadline(p_deadline timestamptz)
returns void language plpgsql stable security definer set search_path = '' as $$
declare
  v_max timestamptz := public.fn__max_deadline();
begin
  if p_deadline is not null and p_deadline > v_max then
    raise exception 'DEADLINE_TOO_LATE: Hạn chót không được muộn hơn % (giờ Việt Nam).',
      to_char(v_max at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI "ngày" DD/MM/YYYY')
      using errcode = 'PT021';
  end if;
end;
$$;


-- Phần 2. Trigger: chỉ chạy khi câu lệnh có ghi cột deadline, nên các lần đổi trạng thái không bị ảnh hưởng
create or replace function public.tg_surveys_deadline_cap()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform public.fn__check_deadline(new.deadline);
  return new;
end;
$$;

drop trigger if exists surveys_deadline_cap on public.surveys;
create trigger surveys_deadline_cap
  before insert or update of deadline on public.surveys
  for each row execute function public.tg_surveys_deadline_cap();


-- Phần 3. Đếm form đang chiếm chỗ của một tài khoản. Có thêm trạng thái chờ tài trợ thì thêm vào danh sách này.
create or replace function public.fn__active_survey_count(p_user_id uuid, p_except uuid default null)
returns integer language sql stable security definer set search_path = '' as $$
  select count(*)::integer
  from public.surveys x
  where x.poster_id = p_user_id
    and x.id is distinct from p_except
    and x.status in ('pending_review', 'open', 'paused');
$$;


-- Phần 4. fn_submit_survey (bản growth_features, chỉ đổi giới hạn và thêm kiểm tra hạn chót)
create or replace function public.fn_submit_survey(p_survey_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid       uuid := auth.uid();
  s           public.surveys%rowtype;
  v_q         jsonb;
  v_n_q       integer;
  v_bad       text;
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
  if s.form_url is null
     or s.title is null or length(trim(s.title)) = 0
     or s.declared_minutes is null or s.turns_needed is null or s.deadline is null then
    raise exception 'MISSING_FIELDS: thiếu link form, tiêu đề, thời lượng, số lượt hoặc hạn chót'
      using errcode = 'PT004';
  end if;
  -- Điền trên Fillback cần mã form. Mở form ngoài (Google Form không điền trong app được, MS Forms, Tally…):
  -- có link điền sẵn thì mã tự điền, không có thì người điền dán mã vào câu "Mã Fillback".
  if s.fill_mode = 'relay' and s.relay_form_id is null then
    raise exception 'MISSING_FIELDS: chưa đọc được Google Form để điền trên Fillback' using errcode = 'PT004';
  end if;

  if s.deadline <= now() then
    raise exception 'MISSING_FIELDS: hạn chót phải sau thời điểm hiện tại' using errcode = 'PT004';
  end if;
  -- Form lưu trước khi có mốc này vẫn có thể mang hạn chót quá mốc
  perform public.fn__check_deadline(s.deadline);

  if not s.ack_72h_rule then
    raise exception 'MISSING_FIELDS: cần xác nhận đã hiểu quy tắc 72 giờ' using errcode = 'PT004';
  end if;

  -- Câu sàng lọc không bắt buộc, tối đa 2 câu; mỗi câu có id, nội dung và pass_answer kiểu true/false
  v_n_q := jsonb_array_length(coalesce(s.screening_questions, '[]'::jsonb));
  if v_n_q > 2 then
    raise exception 'MISSING_FIELDS: tối đa 2 câu sàng lọc' using errcode = 'PT004';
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

  -- Mỗi tài khoản 1 form chờ duyệt, đang mở hoặc tạm dừng; có Gói Tăng tốc cũng vậy
  v_active := public.fn__active_survey_count(v_uid);
  if v_active >= 1 then
    raise exception 'OPEN_LIMIT_REACHED: Mỗi tài khoản chỉ có 1 form chờ duyệt, đang mở hoặc tạm dừng. Đóng form đó hoặc chờ form kết thúc rồi gửi form mới.'
      using errcode = 'PT005';
  end if;

  -- Số xu cần giữ trước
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


-- Phần 5. fn_review_survey (bản poster_core, thêm kiểm tra hạn chót và giới hạn 1 form khi duyệt)
create or replace function public.fn_review_survey(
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
  if p_approved_minutes is null or p_approved_minutes not between 3 and 15 then
    raise exception 'MISSING_FIELDS: thời lượng chốt phải từ 3 đến 15 phút' using errcode = 'PT004';
  end if;

  -- Hạn chót quá mốc (form gửi trước khi có mốc): trả về cho người đăng sửa
  perform public.fn__check_deadline(s.deadline);

  -- Dữ liệu cũ có thể còn form khác đang chiếm chỗ: không mở thêm form thứ hai
  if public.fn__active_survey_count(s.poster_id, s.id) >= 1 then
    raise exception 'OPEN_LIMIT_REACHED: chủ form đang có form khác chờ duyệt, đang mở hoặc tạm dừng; trả về form này'
      using errcode = 'PT005';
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
    v_note := format('Không đủ xu để giữ trước: cần %s xu, đang có %s xu, thiếu %s xu. Điền thêm form để có xu rồi gửi duyệt lại.',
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
    v_note := 'Quỹ form chưa đủ cho 1 lượt. Báo nhóm kỹ thuật kiểm tra quỹ rồi gửi duyệt lại.';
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


-- Phần 6. Quyền: hàm phụ chỉ dùng nội bộ; fn_submit_survey vẫn là RPC; fn_review_survey chưa grant cho ai
revoke all on function public.fn__max_deadline() from public, anon, authenticated;
revoke all on function public.fn__check_deadline(timestamptz) from public, anon, authenticated;
revoke all on function public.tg_surveys_deadline_cap() from public, anon, authenticated;
revoke all on function public.fn__active_survey_count(uuid, uuid) from public, anon, authenticated;
revoke all on function public.fn_submit_survey(uuid) from public, anon, authenticated;
grant execute on function public.fn_submit_survey(uuid) to authenticated;
revoke all on function public.fn_review_survey(uuid, text, integer, text) from public, anon, authenticated;
