-- Batch AD1 · 09/12/2026 · Quản trị: thông báo form chờ duyệt, xem toàn bộ form.
-- 1. Thêm loại thông báo 'admin_survey_pending' vào ràng buộc check của notifications.kind (ràng buộc tạo inline
--    ở A7 nên tên tự sinh: tìm qua pg_constraint rồi drop, tạo lại với tên cố định notifications_kind_check).
-- 2. Trigger mới surveys_notify_admin: form chuyển sang pending_review thì báo mọi người quản trị, trừ chính
--    người đăng. KHÔNG sửa tg_notify_survey (A7). Lỗi khi tạo thông báo chỉ ghi warning, không làm hỏng việc gửi duyệt.
-- 3. fn_admin_list_surveys: mọi form trừ nháp, kèm lý do form không hiện trong Khám phá của chính người quản trị
--    (mismatch), tính đúng như điều kiện của fn_list_surveys_for_me bản mới nhất (20261207090000_b1a_paid_turns.sql).
-- 4. fn_admin_pending_count: số form chờ duyệt mà người gọi không phải người đăng.
-- Không đổi xu, không đổi trạng thái lượt hay form, không sửa fn_list_surveys_for_me hay fn_start_turn.
-- Chạy lại nhiều lần không lỗi.

-- ============================================================================
-- Phần 1. Loại thông báo mới
-- ============================================================================
do $$
declare
  r record;
begin
  for r in
    select c.conname
    from pg_catalog.pg_constraint c
    where c.conrelid = 'public.notifications'::regclass
      and c.contype = 'c'
      and pg_catalog.pg_get_constraintdef(c.oid) ~ '\mkind\M'
  loop
    execute format('alter table public.notifications drop constraint %I', r.conname);
  end loop;
end;
$$;

alter table public.notifications add constraint notifications_kind_check check (kind in (
  'survey_approved', 'survey_returned', 'survey_rejected', 'survey_paused',
  'turns_pending', 'reconcile_reminder',
  'turn_accepted', 'turn_rejected', 'appeal_result',
  'admin_survey_pending'));

-- ============================================================================
-- Phần 2. Báo người quản trị khi có form chờ duyệt
-- dedupe_key unique toàn bảng nên có id người nhận. Gắn với submitted_at: gửi lại sau khi bị trả về
-- (fn_submit_survey đặt submitted_at = now()) thì có thông báo mới; chạy lại cùng sự kiện thì không trùng.
-- ============================================================================
create or replace function public.tg_notify_admin_survey_pending()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_title  text;
  v_email  text;
  v_prefix text;
  v_stamp  text;
  v_body   text;
  r        record;
begin
  -- Chỉ khi form vừa vào trạng thái chờ duyệt. Nhánh UPDATE tách riêng: khi INSERT không có dòng cũ để đọc old.status.
  if new.status is distinct from 'pending_review' then
    return null;
  end if;
  if tg_op = 'UPDATE' then
    if old.status is not distinct from 'pending_review' then
      return null;
    end if;
  end if;

  begin
    v_title := coalesce(nullif(btrim(new.title), ''), 'Form không có tiêu đề');
    select p.email into v_email from public.profiles p where p.id = new.poster_id;
    v_prefix := case when new.is_test then '[Form test] ' when new.is_seed then '[Seed] ' else '' end;
    v_stamp := floor(extract(epoch from coalesce(new.submitted_at, now())))::bigint::text;
    v_body := format('%s"%s" của %s gửi duyệt lúc %s. Cam kết duyệt trong 12 giờ (08:00–22:00).',
                     v_prefix, v_title, coalesce(v_email, 'người đăng'),
                     public.fn__vn_time(coalesce(new.submitted_at, now())));
    -- Mọi người quản trị trừ chính người đăng (người duyệt không duyệt form của mình)
    for r in
      select p.id from public.profiles p
      where p.is_admin and p.id <> new.poster_id
      order by p.id
    loop
      perform public.fn__notify(r.id, 'admin_survey_pending',
        'Form mới chờ duyệt',
        v_body,
        '/admin',
        'admin:survey:' || new.id || ':pending:' || r.id || ':' || v_stamp);
    end loop;
  exception when others then
    raise warning 'tg_notify_admin_survey_pending %: % %', new.id, sqlstate, sqlerrm;
  end;
  return null;
end;
$$;

drop trigger if exists surveys_notify_admin on public.surveys;
create trigger surveys_notify_admin
  after insert or update of status on public.surveys
  for each row execute function public.tg_notify_admin_survey_pending();

-- ============================================================================
-- Phần 3. Danh sách mọi form cho người quản trị (chỉ đọc)
-- mismatch: lý do form không hiện trong Khám phá của người gọi. Mỗi lý do ứng với một điều kiện của
-- fn_list_surveys_for_me (bản 20261207090000_b1a_paid_turns.sql):
--   school, year, major  ← 3 điều kiện target_criteria theo hồ sơ
--   taken                ← not exists turns của người gọi
--   screened_out         ← not exists screening_results không đạt
--   excluded             ← email nằm trong excluded_emails
--   no_slot              ← fund_free_points >= points_per_turn hoặc fn__boost_left > 0
--   expired              ← deadline is null or deadline > now()
-- Điều kiện status = 'open' và poster_id <> người gọi trả riêng ở status và is_self.
-- ============================================================================
create or replace function public.fn_admin_list_surveys()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
  p       public.profiles%rowtype;
begin
  select * into p from public.profiles where id = v_admin;

  return (
    select coalesce(jsonb_agg(to_jsonb(y) - 'sort_group' - 'sort_at' order by y.sort_group, y.sort_at desc nulls last, y.id), '[]'::jsonb)
    from (
      select x.*
      from (
        select s.id, s.share_slug, s.title, s.status, s.paused_reason, s.close_reason, s.fill_mode,
               s.approved_minutes, s.declared_minutes, s.points_per_turn, s.turns_needed, s.deadline,
               s.submitted_at, s.opened_at, s.target_criteria, s.is_test, s.is_seed,
               pp.email as poster_email,
               (s.poster_id = v_admin) as is_self,
               (select count(*) from public.turns t where t.survey_id = s.id and t.status = 'accepted')::integer as accepted,
               (select count(*) from public.turns t where t.survey_id = s.id and t.status = 'pending_review')::integer as pending,
               public.fund_free_points(s.id) as fund_free,
               public.fn__boost_left(s.id) as boost_left,
               to_jsonb(array_remove(array[
                 case when not (jsonb_array_length(coalesce(s.target_criteria -> 'schools', '[]'::jsonb)) = 0
                                or (s.target_criteria -> 'schools') ? coalesce(p.school, ''))
                      then 'school' end,
                 case when not (jsonb_array_length(coalesce(s.target_criteria -> 'years', '[]'::jsonb)) = 0
                                or (s.target_criteria -> 'years') @> to_jsonb(coalesce(p.year_of_study, 0)::integer))
                      then 'year' end,
                 case when not (jsonb_array_length(coalesce(s.target_criteria -> 'major_groups', '[]'::jsonb)) = 0
                                or (s.target_criteria -> 'major_groups') ? coalesce(p.major_group, ''))
                      then 'major' end,
                 case when exists (select 1 from public.turns t where t.survey_id = s.id and t.filler_id = v_admin)
                      then 'taken' end,
                 case when exists (select 1 from public.screening_results r
                                   where r.survey_id = s.id and r.user_id = v_admin and not r.passed)
                      then 'screened_out' end,
                 case when exists (select 1 from unnest(s.excluded_emails) e where lower(trim(e)) = lower(p.email))
                      then 'excluded' end,
                 case when not (public.fund_free_points(s.id) >= s.points_per_turn or public.fn__boost_left(s.id) > 0)
                      then 'no_slot' end,
                 case when s.deadline is not null and s.deadline <= now()
                      then 'expired' end], null)) as mismatch,
               case s.status when 'pending_review' then 1 when 'open' then 2 when 'paused' then 3
                             when 'returned' then 4 when 'rejected' then 5 when 'closed' then 6 else 7 end as sort_group,
               coalesce(case when s.status in ('open', 'paused', 'closed') then s.opened_at end,
                        s.submitted_at, s.updated_at) as sort_at
        from public.surveys s
        join public.profiles pp on pp.id = s.poster_id
        where s.status <> 'draft'
      ) x
      order by x.sort_group, x.sort_at desc nulls last, x.id
      limit 300
    ) y
  );
end;
$$;

-- ============================================================================
-- Phần 4. Số form chờ duyệt (không tính form của chính người gọi)
-- ============================================================================
create or replace function public.fn_admin_pending_count()
returns integer language plpgsql stable security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
begin
  return (select count(*)::integer from public.surveys s
          where s.status = 'pending_review' and s.poster_id <> v_admin);
end;
$$;

-- ============================================================================
-- Phần 5. Quyền
-- ============================================================================
revoke all on function public.tg_notify_admin_survey_pending() from public, anon, authenticated;
revoke all on function public.fn_admin_list_surveys() from public, anon, authenticated;
revoke all on function public.fn_admin_pending_count() from public, anon, authenticated;
grant execute on function public.fn_admin_list_surveys() to authenticated;
grant execute on function public.fn_admin_pending_count() to authenticated;
