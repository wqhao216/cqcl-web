-- Batch CQ1 · 10/12/2026 · "Có qua có lại": người đăng thấy form đang mở của người đã điền cho mình và điền lại.
-- Hạo chốt 09/12:
--   1. Riêng tư: người đăng chỉ thấy FORM của người đã điền và số lượt họ đã điền. Không trả email hay cột hồ sơ nào.
--   2. Lượt được tính "đã điền cho mình": status pending_review, ops_review, accepted và có submitted_at.
--   3. Thông báo (A) reciprocity_open cho người đăng; (B) reciprocity_back cho người được điền lại, chỉ khi lượt
--      điền lại được chấp nhận.
--   4. Không thưởng xu. Batch này không ghi point_transactions, point_batches, không gọi ledger_post.
--
-- Phần 1. Loại thông báo mới (reciprocity_open, reciprocity_back).
-- Phần 2. Index.
-- Phần 3. Hàm nội bộ: fn__eligible_for, fn__helper_turns, fn__helped_posters, fn__notify_reciprocity_open.
-- Phần 4. fn_reciprocity_for_me (RPC).
-- Phần 5. Trigger thông báo: tg_reciprocity_on_turn, tg_reciprocity_on_survey_open (không sửa tg_notify_turn).
-- Phần 6. fn_admin_reciprocity_stats (RPC quản trị).
-- Phần 7. Quyền.
-- Không đổi xu, không đổi trạng thái lượt hay form, không sửa fn_list_surveys_for_me. Chạy lại nhiều lần không lỗi.


-- ============================================================================
-- Phần 1. Loại thông báo mới. Ràng buộc notifications_kind_check tạo ở AD1 (20261209090000): chép đủ danh sách
-- cũ rồi thêm 2 loại. Drop theo pg_constraint như AD1 để chạy lại không lỗi.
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
  'admin_survey_pending',
  'reciprocity_open', 'reciprocity_back'));


-- ============================================================================
-- Phần 2. Index
-- Đã có: surveys_poster (poster_id, status) ở core_schema, nên không tạo thêm cho surveys.
-- turns chỉ có turns_one_per_person (survey_id, filler_id) và turns_filler_day (filler_id, submitted_at):
-- thêm (filler_id, survey_id) cho các truy vấn "lượt của một người trên form của người khác".
-- ============================================================================
create index if not exists turns_filler_survey on public.turns (filler_id, survey_id);


-- ============================================================================
-- Phần 3. Hàm nội bộ
-- ============================================================================
-- P điền được form p_survey_id không. PHẢI GIỮ CÙNG ĐIỀU KIỆN với public.fn_list_surveys_for_me()
-- (bản mới nhất: 20261209130000_fd1_duplicate_form_guard.sql). Sửa một hàm thì sửa cả hàm kia;
-- test R1 (supabase/manual-tests/cq1_reciprocity_test.sql) so 2 hàm cho cùng kết quả.
-- Khác duy nhất: hàm này thêm "P không bị hạn chế (profiles.restricted)" theo prompt CQ1. Người bị hạn chế vẫn thấy
-- form ở Khám phá như cũ, chỉ không được Fillback gợi ý điền lại.
create or replace function public.fn__eligible_for(p_uid uuid, p_survey_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1
    from public.profiles p
    join public.surveys s on s.id = p_survey_id
    where p.id = p_uid
      and p.onboarded_at is not null
      and not p.restricted
      and s.status = 'open'
      and (s.deadline is null or s.deadline > now())
      and s.poster_id <> p_uid
      and (public.fund_free_points(s.id) >= s.points_per_turn or public.fn__boost_left(s.id) > 0)
      and not exists (select 1 from public.turns t where t.survey_id = s.id and t.filler_id = p_uid)
      and not exists (select 1 from public.screening_results r
                       where r.survey_id = s.id and r.user_id = p_uid and not r.passed)
      and not exists (select 1 from unnest(s.excluded_emails) e where lower(trim(e)) = lower(p.email))
      and (jsonb_array_length(coalesce(s.target_criteria -> 'schools', '[]'::jsonb)) = 0
           or (s.target_criteria -> 'schools') ? coalesce(p.school, ''))
      and (jsonb_array_length(coalesce(s.target_criteria -> 'years', '[]'::jsonb)) = 0
           or (s.target_criteria -> 'years') @> to_jsonb(coalesce(p.year_of_study, 0)::integer))
      and (jsonb_array_length(coalesce(s.target_criteria -> 'major_groups', '[]'::jsonb)) = 0
           or (s.target_criteria -> 'major_groups') ? coalesce(p.major_group, ''))
      and not public.fn__filled_before(p_uid, s.id)
  );
$$;

-- Người đã điền cho p_poster (helper): lượt được tính trên mọi form của p_poster (mọi trạng thái form).
-- Loại người bị hạn chế. last_my_survey_id: form của p_poster mà helper nộp lượt gần nhất.
create or replace function public.fn__helper_turns(p_poster uuid)
returns table (helper_id uuid, helped_turns integer, last_helped_at timestamptz, last_my_survey_id uuid)
language sql stable security definer set search_path = '' as $$
  select t.filler_id,
         count(*)::integer,
         max(t.submitted_at),
         (array_agg(t.survey_id order by t.submitted_at desc))[1]
  from public.turns t
  join public.surveys s on s.id = t.survey_id
  join public.profiles f on f.id = t.filler_id
  where s.poster_id = p_poster
    and t.filler_id <> p_poster
    and t.status in ('pending_review', 'ops_review', 'accepted')
    and t.submitted_at is not null
    and not f.restricted
  group by t.filler_id;
$$;

-- Chiều ngược của fn__helper_turns: những người đăng mà p_helper từng điền cho (lượt được tính).
-- Helper bị hạn chế thì trả rỗng (không phải helper của ai).
create or replace function public.fn__helped_posters(p_helper uuid)
returns table (poster_id uuid, helped_turns integer, last_helped_at timestamptz, last_my_survey_id uuid)
language sql stable security definer set search_path = '' as $$
  select s.poster_id,
         count(*)::integer,
         max(t.submitted_at),
         (array_agg(t.survey_id order by t.submitted_at desc))[1]
  from public.turns t
  join public.surveys s on s.id = t.survey_id
  join public.profiles f on f.id = t.filler_id
  where t.filler_id = p_helper
    and s.poster_id <> p_helper
    and t.status in ('pending_review', 'ops_review', 'accepted')
    and t.submitted_at is not null
    and not f.restricted
  group by s.poster_id;
$$;

-- Gửi thông báo (A) cho người đăng p_poster về form p_survey_id của helper. p_my_survey_id: form của p_poster mà
-- helper đã điền (cho câu chữ). Trả true nếu vừa tạo thông báo mới.
-- Kiểm tra: tài khoản test chỉ báo cho test; bỏ form seed, form test (trừ khi người nhận là test); P điền được form
-- (fn__eligible_for, gồm cả "P chưa có lượt"); chưa báo cặp này (dedupe); P chưa nhận 3 thông báo loại này trong 24 giờ.
-- Khóa theo người nhận để 2 sự kiện cùng lúc không vượt giới hạn 3.
create or replace function public.fn__notify_reciprocity_open(p_poster uuid, p_survey_id uuid, p_my_survey_id uuid)
returns boolean language plpgsql volatile security definer set search_path = '' as $$
declare
  s2      public.surveys%rowtype;
  v_p     public.profiles%rowtype;
  v_f     public.profiles%rowtype;
  v_mine  text;
  v_key   text := 'recip:' || p_poster::text || ':' || p_survey_id::text;
  v_n     integer;
begin
  select * into s2 from public.surveys where id = p_survey_id;
  if not found then
    return false;
  end if;
  select * into v_p from public.profiles where id = p_poster;
  if not found then
    return false;
  end if;
  select * into v_f from public.profiles where id = s2.poster_id;
  if v_p.is_test is distinct from v_f.is_test then
    return false;
  end if;
  if s2.is_seed or (s2.is_test and not v_p.is_test) then
    return false;
  end if;
  if not public.fn__eligible_for(p_poster, s2.id) then
    return false;
  end if;

  perform pg_advisory_xact_lock(hashtext('cq1:recip_open:' || p_poster::text));
  if exists (select 1 from public.notifications n where n.dedupe_key = v_key) then
    return false;
  end if;
  select count(*) into v_n from public.notifications n
  where n.user_id = p_poster and n.kind = 'reciprocity_open' and n.created_at > now() - interval '24 hours';
  if v_n >= 3 then
    return false;
  end if;

  select coalesce(nullif(btrim(s.title), ''), 'Form không có tiêu đề') into v_mine
  from public.surveys s where s.id = p_my_survey_id;
  return public.fn__notify(p_poster, 'reciprocity_open',
    'Người từng điền form cho bạn đang cần lượt',
    format('Một người đã điền form "%s" của bạn đang tuyển người cho form "%s" (%s phút, +%s xu). Nếu bạn hợp, điền lại giúp họ nhé.',
           coalesce(v_mine, 'Form không có tiêu đề'),
           coalesce(nullif(btrim(s2.title), ''), 'Form không có tiêu đề'),
           s2.approved_minutes, s2.points_per_turn),
    '/co-qua-co-lai',
    v_key);
end;
$$;


-- ============================================================================
-- Phần 4. Trang /co-qua-co-lai
-- ============================================================================
-- Không trả helper_id, email hay cột hồ sơ nào: helper_id chỉ dùng bên trong rồi bị bỏ khỏi JSON.
-- returned: form của helper mà P đã có lượt (mọi trạng thái), mới nhất trước, tối đa 20; is_open để giao diện biết
-- có hiện link /s/[slug] không.
create or replace function public.fn_reciprocity_for_me()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid   uuid := auth.uid();
  v_empty constant jsonb := '{"helpers_total": 0, "returned_count": 0, "available": [], "returned": [], "unavailable_count": 0}'::jsonb;
begin
  if v_uid is null or not exists (select 1 from public.profiles p where p.id = v_uid and p.onboarded_at is not null) then
    return v_empty;
  end if;

  return (
    with h as (
      select * from public.fn__helper_turns(v_uid)
    ),
    av as (
      select s.id as survey_id, s.share_slug, s.title, s.approved_minutes as minutes, s.points_per_turn as points,
             s.deadline, s.target_criteria, s.fill_mode, public.fn__boost_left(s.id) > 0 as boosted,
             h.helped_turns, h.last_helped_at, h.helper_id
      from h
      join public.surveys s on s.poster_id = h.helper_id
      where public.fn__eligible_for(v_uid, s.id)
    ),
    rt as (
      select s.id as survey_id, s.share_slug, s.title, t.status as my_turn_status, t.started_at as my_turn_started_at,
             h.helped_turns, (s.status = 'open' and (s.deadline is null or s.deadline > now())) as is_open, h.helper_id
      from h
      join public.surveys s on s.poster_id = h.helper_id
      join public.turns t on t.survey_id = s.id and t.filler_id = v_uid
    )
    select jsonb_build_object(
      'helpers_total', (select count(*) from h),
      'returned_count', (select count(distinct rt.helper_id) from rt
                          where rt.my_turn_status not in ('filling', 'hold_expired')),
      'available', coalesce((select jsonb_agg(to_jsonb(av) - 'helper_id' order by av.deadline nulls last, av.survey_id)
                             from av), '[]'::jsonb),
      'returned', coalesce((select jsonb_agg(to_jsonb(x) - 'helper_id' order by x.my_turn_started_at desc)
                            from (select * from rt order by rt.my_turn_started_at desc limit 20) x), '[]'::jsonb),
      'unavailable_count', (select count(*) from h
                             where not exists (select 1 from av where av.helper_id = h.helper_id)
                               and not exists (select 1 from rt where rt.helper_id = h.helper_id))
    )
  );
end;
$$;


-- ============================================================================
-- Phần 5. Trigger thông báo. Lỗi thông báo chỉ ghi warning, không bao giờ chặn nghiệp vụ chính (như tg_notify_turn).
-- ============================================================================
-- Trên turns:
--   (A) Lượt vừa nộp (filling/hold_expired → pending_review): F = người điền, P = người đăng form. Mỗi form đang mở
--       của F mà P điền được: báo P.
--   (B) Lượt vừa được chấp nhận (không phải từ accepted/disputed) và là lượt điền lại: người điền r là P, người đăng
--       form là F; F có lượt được tính h trên form của P với h.submitted_at < r.started_at. Báo F, không ghi mã lượt.
create or replace function public.tg_reciprocity_on_turn()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_poster uuid;
  v_title  text;
  r        record;
begin
  begin
    select s.poster_id, coalesce(nullif(btrim(s.title), ''), 'Form không có tiêu đề')
      into v_poster, v_title
    from public.surveys s where s.id = new.survey_id;

    if new.status = 'pending_review' and old.status in ('filling', 'hold_expired') then
      if v_poster is not null and v_poster <> new.filler_id
         and not coalesce((select f.restricted from public.profiles f where f.id = new.filler_id), true) then
        for r in
          select s2.id from public.surveys s2
          where s2.poster_id = new.filler_id and s2.status = 'open'
          order by s2.deadline nulls last, s2.id
        loop
          perform public.fn__notify_reciprocity_open(v_poster, r.id, new.survey_id);
        end loop;
      end if;

    elsif new.status = 'accepted' and old.status not in ('accepted', 'disputed') then
      if v_poster is not null and exists (
           select 1
           from public.turns h
           join public.surveys sp on sp.id = h.survey_id
           where sp.poster_id = new.filler_id
             and h.filler_id = v_poster
             and h.status in ('pending_review', 'ops_review', 'accepted')
             and h.submitted_at is not null
             and h.submitted_at < new.started_at) then
        perform public.fn__notify(v_poster, 'reciprocity_back',
          'Có qua có lại',
          format('Một người bạn từng điền form giúp vừa điền lại form "%s" của bạn, và lượt đó đã được chấp nhận.', v_title),
          '/poster/surveys/' || new.survey_id::text,
          'recipback:' || new.id::text);
      end if;
    end if;
  exception when others then
    raise warning 'tg_reciprocity_on_turn %: % %', new.id, sqlstate, sqlerrm;
  end;
  return null;
end;
$$;

drop trigger if exists turns_reciprocity on public.turns;
create trigger turns_reciprocity
  after update of status on public.turns
  for each row execute function public.tg_reciprocity_on_turn();

-- Trên surveys: form của F mở lần đầu sau duyệt (không tính mở lại từ tạm dừng). Báo tối đa 50 người đăng mà F
-- từng điền cho, ưu tiên người F điền gần nhất. Form seed, form test bỏ qua trong fn__notify_reciprocity_open.
create or replace function public.tg_reciprocity_on_survey_open()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  r record;
begin
  begin
    if new.status = 'open' and old.status <> 'open' and old.status <> 'paused' and not new.is_seed then
      for r in
        select hp.poster_id, hp.last_my_survey_id
        from public.fn__helped_posters(new.poster_id) hp
        order by hp.last_helped_at desc nulls last
        limit 50
      loop
        perform public.fn__notify_reciprocity_open(r.poster_id, new.id, r.last_my_survey_id);
      end loop;
    end if;
  exception when others then
    raise warning 'tg_reciprocity_on_survey_open %: % %', new.id, sqlstate, sqlerrm;
  end;
  return null;
end;
$$;

drop trigger if exists surveys_reciprocity on public.surveys;
create trigger surveys_reciprocity
  after update of status on public.surveys
  for each row execute function public.tg_reciprocity_on_survey_open();


-- ============================================================================
-- Phần 6. Số liệu cho quản trị
-- ============================================================================
-- Loại khỏi mọi số: profiles.is_test, profiles.is_team_member (người đăng và người điền), surveys.is_test, is_seed.
--   submitted_turns: lượt được tính (pending_review, ops_review, accepted, có submitted_at).
--   pairs: số cặp (người đăng P, người điền F) có ít nhất 1 lượt được tính.
--   reciprocal_turns: lượt được tính r của P trên form của F, có lượt được tính h của F trên form của P và
--     h.submitted_at < r.started_at. Chỉ đếm lượt được tính để tỷ lệ so cùng mẫu với submitted_turns.
--   reciprocal_share: reciprocal_turns / submitted_turns tính theo %, 1 chữ số thập phân; null nếu chưa có lượt.
--   notify_open_sent: số thông báo reciprocity_open (người nhận và form trong dedupe_key qua bộ lọc trên).
--   notify_open_converted: số thông báo đó mà trong 7 ngày sau, người nhận có lượt trên form ghi trong dedupe_key.
--   by_day: lượt điền lại theo ngày nộp (giờ Việt Nam) 06/12 đến 15/12/2026.
create or replace function public.fn_admin_reciprocity_stats()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
begin
  return (
    with ct as (
      select t.id, t.survey_id, t.filler_id, s.poster_id, t.status, t.started_at, t.submitted_at
      from public.turns t
      join public.surveys s on s.id = t.survey_id
      join public.profiles pp on pp.id = s.poster_id
      join public.profiles pf on pf.id = t.filler_id
      where t.status in ('pending_review', 'ops_review', 'accepted')
        and t.submitted_at is not null
        and t.filler_id <> s.poster_id
        and not (pp.is_test or pp.is_team_member or pf.is_test or pf.is_team_member or s.is_test or s.is_seed)
    ),
    rec as (
      select r.* from ct r
      where exists (select 1 from ct h
                    where h.filler_id = r.poster_id and h.poster_id = r.filler_id and h.submitted_at < r.started_at)
    ),
    nt as (
      select n.user_id, n.created_at, s.id as survey_id
      from public.notifications n
      join public.profiles pu on pu.id = n.user_id
      join public.surveys s on s.id::text = split_part(n.dedupe_key, ':', 3)
      join public.profiles pf on pf.id = s.poster_id
      where n.kind = 'reciprocity_open'
        and not (pu.is_test or pu.is_team_member or pf.is_test or pf.is_team_member or s.is_test or s.is_seed)
    )
    select jsonb_build_object(
      'pairs', (select count(*) from (select distinct ct.poster_id, ct.filler_id from ct) x),
      'submitted_turns', (select count(*) from ct),
      'reciprocal_turns', (select count(*) from rec),
      'reciprocal_accepted', (select count(*) from rec where rec.status = 'accepted'),
      'reciprocal_share', (select case when count(*) = 0 then null
                                       else round(100.0 * (select count(*) from rec) / count(*), 1) end
                           from ct),
      'notify_open_sent', (select count(*) from nt),
      'notify_open_converted', (select count(*) from nt
                                where exists (select 1 from public.turns t
                                              where t.survey_id = nt.survey_id and t.filler_id = nt.user_id
                                                and t.started_at >= nt.created_at
                                                and t.started_at < nt.created_at + interval '7 days')),
      'by_day', (select jsonb_agg(jsonb_build_object('day', to_char(d.day, 'YYYY-MM-DD'),
                                                     'reciprocal_turns', (select count(*) from rec
                                                                           where (rec.submitted_at at time zone 'Asia/Ho_Chi_Minh')::date = d.day))
                                  order by d.day)
                 from (select g::date as day
                       from generate_series(date '2026-12-06', date '2026-12-15', interval '1 day') g) d)
    )
  );
end;
$$;


-- ============================================================================
-- Phần 7. Quyền
-- ============================================================================
revoke all on function public.fn__eligible_for(uuid, uuid) from public, anon, authenticated;
revoke all on function public.fn__helper_turns(uuid) from public, anon, authenticated;
revoke all on function public.fn__helped_posters(uuid) from public, anon, authenticated;
revoke all on function public.fn__notify_reciprocity_open(uuid, uuid, uuid) from public, anon, authenticated;
revoke all on function public.tg_reciprocity_on_turn() from public, anon, authenticated;
revoke all on function public.tg_reciprocity_on_survey_open() from public, anon, authenticated;
revoke all on function public.fn_reciprocity_for_me() from public, anon, authenticated;
grant execute on function public.fn_reciprocity_for_me() to authenticated;
revoke all on function public.fn_admin_reciprocity_stats() from public, anon, authenticated;
grant execute on function public.fn_admin_reciprocity_stats() to authenticated;
