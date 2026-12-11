-- Batch D1 (tăng trưởng, mục d): kéo người điền. Hạo chốt 11/12.
--
-- 1. "Người từng giúp bạn sắp đủ lượt": mở rộng thông báo reciprocity_open (CQ1). Báo thêm cho P khi form đang mở
--    của người từng điền cho P (helper) chỉ còn thiếu tối đa recip_near_full_missing (3) lượt
--    (mục tiêu - lượt được chấp nhận). Cùng loại reciprocity_open nên DÙNG CHUNG giới hạn hiện có của loại này
--    (tối đa 3 thông báo mỗi người trong 24 giờ, cùng khóa tư vấn với CQ1), không thêm giới hạn riêng.
--    Chống trùng theo cặp P và form bằng khóa riêng 'recipnear:<P>:<form>' (khác khóa 'recip:' của CQ1), nên P đã
--    nhận tin "form mới mở" vẫn nhận thêm được 1 tin "sắp đủ" cho cùng form. Không báo tài khoản nhóm, tài khoản test;
--    bỏ form seed, form test; P phải điền được form lúc báo (fn__eligible_for). Không tạo tin trong giờ yên lặng
--    invite_quiet_hours_vn ('22-7').
-- 2. Tin mời người điền (loại MỚI 'filler_invite'), CHỈ trong app: KHÔNG thêm vào push_kinds.
--    Nhóm B: đã đăng form (đã gửi duyệt ít nhất 1 form), chưa từng điền (chưa nộp lượt nào), không có form đang tạm dừng.
--    Nhóm C: đã hoàn tất hồ sơ, chưa từng điền, chưa đăng form nào (form Nháp không tính là đã đăng).
--    Mỗi người chỉ thuộc 1 nhóm (B và C loại trừ nhau theo định nghĩa). N = số form đang mở người đó điền được ngay
--    (fn__eligible_for, bỏ form seed, form test, form hết hạn trước lúc gửi), M = trung bình số phút của các form đó.
--    N = 0 thì không gửi. Tối đa filler_invite_max (2) lần trong pilot; lần 2 chỉ khi đã qua filler_invite_retry_hours
--    (48) giờ từ lần 1 và trong 48 giờ đó người này không bắt đầu lượt nào. Tối đa 1 tin mời mỗi người mỗi ngày
--    (giờ VN). Gửi ở giờ filler_invite_hour_vn (19) mỗi ngày.
-- Loại khỏi mọi phần: tài khoản nhóm, tài khoản test, tài khoản bị hạn chế, form seed, form test.
--
-- AN TOÀN KHI TRIỂN KHAI: 2 công tắc mặc định TẮT: recip_near_full (phần 1) và filler_invites (phần 2).
-- Chạy thử trước (chỉ đọc, không tạo thông báo, không trả email hay mã người dùng):
--   select public.fn__filler_invites_preview();
-- Bật: update public.app_settings set value = 'on' where name in ('recip_near_full', 'filler_invites');
-- Tắt: đổi 'on' thành 'off'.
-- Lịch pg_cron 'fillback-invites' mỗi 15 phút gọi fn__run_filler_invites(); công tắc tắt thì hàm không làm gì.
-- Mỗi lần chạy có tạo tin thì ghi 1 dòng audit_log (action 'filler_invites_run').
--
-- Không đụng xu, tiền hay trạng thái lượt, form. Không đổi định nghĩa KPI. Chạy lại nhiều lần không lỗi.
-- Đã kiểm tra trước khi chép danh sách loại thông báo: bản mới nhất ở 20261212120000_ad2_admin_push.sql.


-- ============================================================================
-- Phần 1. Cấu hình (không ghi đè giá trị Hạo đã đổi)
-- ============================================================================
insert into public.app_settings (name, value) values
  ('recip_near_full', 'off'),            -- 'on': báo "người từng giúp bạn sắp đủ lượt"
  ('recip_near_full_missing', '3'),      -- form còn thiếu từ 1 tới số lượt này thì báo
  ('filler_invites', 'off'),             -- 'on': gửi tin mời nhóm B, C
  ('filler_invite_hour_vn', '19'),       -- giờ VN gửi tin mời mỗi ngày
  ('filler_invite_retry_hours', '48'),   -- lần 2 sau lần 1 ít nhất số giờ này, khi lần 1 không có lượt nào
  ('filler_invite_max', '2'),            -- số tin mời tối đa mỗi người trong pilot
  ('invite_quiet_hours_vn', '22-7')      -- không tạo tin "sắp đủ" trong khoảng giờ VN này
on conflict (name) do nothing;


-- ============================================================================
-- Phần 2. Loại thông báo mới 'filler_invite' (danh sách AD2 cộng thêm 1 loại)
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
  'reciprocity_open', 'reciprocity_back',
  'admin_survey_extended', 'admin_extension_pending',
  'digest', 'survey_full',
  'admin_order', 'admin_dispute', 'admin_ops_review', 'admin_feedback', 'admin_system', 'admin_digest',
  'filler_invite'));


-- ============================================================================
-- Phần 3. Nhật ký tin mời (để biết lần 1, lần 2 và nhóm của từng người; đo lường)
-- ============================================================================
create table if not exists public.filler_invite_log (
  id              bigint generated always as identity primary key,
  user_id         uuid not null references public.profiles (id),
  attempt         smallint not null check (attempt between 1 and 5),
  grp             text not null check (grp in ('B', 'C')),
  n_forms         integer not null check (n_forms >= 1),
  minutes         integer,
  notification_id bigint references public.notifications (id) on delete set null,
  created_at      timestamptz not null default now(),
  unique (user_id, attempt)
);
alter table public.filler_invite_log enable row level security;
revoke all on public.filler_invite_log from public, anon, authenticated;


-- ============================================================================
-- Phần 4. Phần 1: "người từng giúp bạn sắp đủ lượt"
-- ============================================================================
-- Giờ VN p_now có nằm trong khoảng 'a-b' không (a > b là qua đêm). Sai định dạng thì coi như không yên lặng.
create or replace function public.fn__in_quiet_hours(p_now timestamptz, p_cfg text)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare
  v_h integer := extract(hour from (p_now at time zone 'Asia/Ho_Chi_Minh'))::integer;
  v_a integer;
  v_b integer;
begin
  if p_cfg is null or btrim(p_cfg) !~ '^\d{1,2}-\d{1,2}$' then
    return false;
  end if;
  v_a := split_part(btrim(p_cfg), '-', 1)::integer;
  v_b := split_part(btrim(p_cfg), '-', 2)::integer;
  if v_a = v_b then return false; end if;
  return case when v_a < v_b then v_h >= v_a and v_h < v_b else v_h >= v_a or v_h < v_b end;
end;
$$;

-- Các cặp (P, form của helper) đang ở mốc "sắp đủ": form đang mở, không phải seed hay test, còn thiếu 1 tới
-- recip_near_full_missing lượt; P là người helper từng điền cho (fn__helped_posters, lượt được tính như CQ1),
-- tối đa 50 người mỗi form, ưu tiên người helper điền gần nhất (như trigger mở form của CQ1).
create or replace function public.fn__recip_near_pairs()
returns table (poster_id uuid, survey_id uuid, my_survey_id uuid, missing integer)
language sql stable security definer set search_path = '' as $$
  select hp.poster_id, f.id, hp.last_my_survey_id, f.missing
  from (
    select s.id, s.poster_id,
           coalesce(s.turns_needed, 0)
             - (select count(*) from public.turns t where t.survey_id = s.id and t.status = 'accepted')::integer as missing
    from public.surveys s
    where s.status = 'open' and not s.is_seed and not s.is_test
      and s.deadline is not null and s.deadline > now()
  ) f
  cross join lateral (
    select h.poster_id, h.last_my_survey_id
    from public.fn__helped_posters(f.poster_id) h
    order by h.last_helped_at desc nulls last
    limit 50
  ) hp
  where f.missing between 1 and public.fn__setting_int('recip_near_full_missing', 3);
$$;

-- Có báo được không (chỉ đọc): P là người dùng thật, điền được form, chưa nhận tin "sắp đủ" cho form này,
-- chưa nhận 3 thông báo reciprocity_open trong 24 giờ (giới hạn chung của loại này).
create or replace function public.fn__recip_near_ok(p_poster uuid, p_survey_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles p
                 where p.id = p_poster and not p.is_team_member and not p.is_test and not p.restricted)
     and public.fn__eligible_for(p_poster, p_survey_id)
     and not exists (select 1 from public.notifications n
                     where n.dedupe_key = 'recipnear:' || p_poster::text || ':' || p_survey_id::text)
     and (select count(*) from public.notifications n
          where n.user_id = p_poster and n.kind = 'reciprocity_open' and n.created_at > now() - interval '24 hours') < 3;
$$;

-- Chữ của tin. Không nêu tên hay email của helper, chỉ tên form (như CQ1).
create or replace function public.fn__recip_near_text(p_survey_id uuid, p_my_survey_id uuid, p_missing integer)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'title', 'Form của người từng giúp bạn sắp đủ lượt',
    'body', format('Một người đã điền form "%s" của bạn chỉ còn thiếu %s lượt cho form "%s" (%s phút, +%s xu). Điền giúp họ về đích nhé.',
                   coalesce((select nullif(btrim(m.title), '') from public.surveys m where m.id = p_my_survey_id), 'Form không có tiêu đề'),
                   p_missing,
                   coalesce(nullif(btrim(s.title), ''), 'Form không có tiêu đề'),
                   coalesce(s.approved_minutes, s.declared_minutes), s.points_per_turn))
  from public.surveys s where s.id = p_survey_id;
$$;

-- Gửi 1 tin "sắp đủ". Khóa theo người nhận bằng CÙNG khóa với CQ1 để 2 nguồn cùng lúc không vượt giới hạn 3.
create or replace function public.fn__notify_recip_near(p_poster uuid, p_survey_id uuid, p_my_survey_id uuid, p_missing integer)
returns boolean language plpgsql volatile security definer set search_path = '' as $$
declare
  v_txt jsonb;
begin
  perform pg_advisory_xact_lock(hashtext('cq1:recip_open:' || p_poster::text));
  if not public.fn__recip_near_ok(p_poster, p_survey_id) then
    return false;
  end if;
  v_txt := public.fn__recip_near_text(p_survey_id, p_my_survey_id, p_missing);
  return public.fn__notify(p_poster, 'reciprocity_open', v_txt ->> 'title', v_txt ->> 'body', '/co-qua-co-lai',
                           'recipnear:' || p_poster::text || ':' || p_survey_id::text);
end;
$$;


-- ============================================================================
-- Phần 5. Phần 2: tin mời nhóm B, C
-- ============================================================================
-- Xét một người ở thời điểm p_now. Luôn trả jsonb:
--   send false, reason: 'not_target' (không thuộc nhóm nào hoặc bị loại) | 'max' | 'wait' (chưa đủ 48 giờ từ lần 1)
--                       | 'had_turn' (lần 1 đã có lượt trong 48 giờ) | 'today' (đã có tin mời hôm nay) | 'no_forms' (N = 0)
--   send true: grp, attempt, n_forms, minutes, title, body, link
-- Không trả email. fn__eligible_for xét theo trạng thái hiện tại; p_now chỉ dùng cho mốc thời gian (chạy thử trước giờ gửi).
create or replace function public.fn__invite_candidate(p_uid uuid, p_now timestamptz default now())
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  p        public.profiles%rowtype;
  v_grp    text;
  v_att    integer;
  v_first  timestamptz;
  v_retry  integer := public.fn__setting_int('filler_invite_retry_hours', 48);
  v_max    integer := public.fn__setting_int('filler_invite_max', 2);
  v_n      integer;
  v_m      integer;
  v_title  text;
  v_body   text;
begin
  select * into p from public.profiles where id = p_uid;
  if not found or p.onboarded_at is null or p.is_team_member or p.is_test or p.restricted then
    return jsonb_build_object('send', false, 'reason', 'not_target');
  end if;
  -- Đã từng điền (đã nộp ít nhất 1 lượt): không thuộc nhóm nào
  if exists (select 1 from public.turns t where t.filler_id = p_uid and t.submitted_at is not null) then
    return jsonb_build_object('send', false, 'reason', 'not_target');
  end if;
  if exists (select 1 from public.surveys s where s.poster_id = p_uid and s.submitted_at is not null
             and not s.is_seed and not s.is_test) then
    if exists (select 1 from public.surveys s where s.poster_id = p_uid and s.status = 'paused') then
      return jsonb_build_object('send', false, 'reason', 'not_target', 'grp', 'B');
    end if;
    v_grp := 'B';
  else
    v_grp := 'C';
  end if;

  -- Lần thứ mấy
  select count(*), min(l.created_at) into v_att, v_first from public.filler_invite_log l where l.user_id = p_uid;
  if v_att >= v_max then
    return jsonb_build_object('send', false, 'reason', 'max', 'grp', v_grp);
  end if;
  if v_att > 0 then
    select max(l.created_at) into v_first from public.filler_invite_log l where l.user_id = p_uid;
    if v_first > p_now - make_interval(hours => v_retry) then
      return jsonb_build_object('send', false, 'reason', 'wait', 'grp', v_grp);
    end if;
    if exists (select 1 from public.turns t where t.filler_id = p_uid
               and t.started_at >= v_first and t.started_at < v_first + make_interval(hours => v_retry)) then
      return jsonb_build_object('send', false, 'reason', 'had_turn', 'grp', v_grp);
    end if;
  end if;
  v_att := v_att + 1;

  -- Tối đa 1 tin mời mỗi người mỗi ngày (giờ VN)
  if exists (select 1 from public.notifications n where n.user_id = p_uid and n.kind = 'filler_invite'
             and (n.created_at at time zone 'Asia/Ho_Chi_Minh')::date = (p_now at time zone 'Asia/Ho_Chi_Minh')::date) then
    return jsonb_build_object('send', false, 'reason', 'today', 'grp', v_grp);
  end if;

  select count(*), round(avg(coalesce(s.approved_minutes, s.declared_minutes)))::integer into v_n, v_m
  from public.surveys s
  where s.status = 'open' and not s.is_seed and not s.is_test
    and s.deadline > p_now
    and public.fn__eligible_for(p_uid, s.id);
  if v_n = 0 then
    return jsonb_build_object('send', false, 'reason', 'no_forms', 'grp', v_grp);
  end if;

  if v_grp = 'B' then
    v_title := format('Có %s form bạn điền được ngay', v_n);
    v_body := format('Điền form khác để có xu cho lần đăng tiếp theo. Có %s form hợp với bạn, mỗi lượt khoảng %s phút.', v_n, v_m);
  else
    v_title := format('Có %s form hợp với bạn', v_n);
    v_body := format('Có %s form hợp với bạn, mỗi lượt khoảng %s phút, nhận xu để đăng form của riêng bạn.', v_n, v_m);
  end if;
  return jsonb_build_object('send', true, 'grp', v_grp, 'attempt', v_att, 'n_forms', v_n, 'minutes', v_m,
                            'title', v_title, 'body', v_body, 'link', '/surveys');
end;
$$;


-- ============================================================================
-- Phần 6. Chạy theo lịch và chạy thử
-- ============================================================================
create or replace function public.fn__run_filler_invites(p_now timestamptz default now())
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_h      integer := extract(hour from (p_now at time zone 'Asia/Ho_Chi_Minh'))::integer;
  v_near   integer := 0;
  v_b      integer := 0;
  v_c      integer := 0;
  v_ran    jsonb := '[]'::jsonb;
  v_c1     jsonb;
  v_nid    bigint;
  v_key    text;
  r        record;
  u        record;
begin
  -- Phần 1: sắp đủ lượt
  if coalesce((select lower(btrim(a.value)) from public.app_settings a where a.name = 'recip_near_full'), 'off') = 'on'
     and not public.fn__in_quiet_hours(p_now, (select a.value from public.app_settings a where a.name = 'invite_quiet_hours_vn'))
     and pg_catalog.pg_try_advisory_xact_lock(pg_catalog.hashtext('fillback-recip-near')) then
    v_ran := v_ran || '"near"'::jsonb;
    for r in select * from public.fn__recip_near_pairs() loop
      if public.fn__notify_recip_near(r.poster_id, r.survey_id, r.my_survey_id, r.missing) then
        v_near := v_near + 1;
      end if;
    end loop;
  end if;

  -- Phần 2: tin mời nhóm B, C, chỉ trong giờ gửi
  if coalesce((select lower(btrim(a.value)) from public.app_settings a where a.name = 'filler_invites'), 'off') = 'on'
     and v_h = public.fn__setting_int('filler_invite_hour_vn', 19)
     and pg_catalog.pg_try_advisory_xact_lock(pg_catalog.hashtext('fillback-invites')) then
    v_ran := v_ran || '"invites"'::jsonb;
    for u in
      select p.id from public.profiles p
      where p.onboarded_at is not null and not p.is_team_member and not p.is_test and not p.restricted
      order by p.id
    loop
      v_c1 := public.fn__invite_candidate(u.id, p_now);
      continue when not (v_c1 ->> 'send')::boolean;
      v_key := format('invite:%s:%s', u.id, v_c1 ->> 'attempt');
      if public.fn__notify(u.id, 'filler_invite', v_c1 ->> 'title', v_c1 ->> 'body', v_c1 ->> 'link', v_key) then
        select n.id into v_nid from public.notifications n where n.dedupe_key = v_key;
        insert into public.filler_invite_log (user_id, attempt, grp, n_forms, minutes, notification_id, created_at)
        values (u.id, (v_c1 ->> 'attempt')::smallint, v_c1 ->> 'grp', (v_c1 ->> 'n_forms')::integer,
                (v_c1 ->> 'minutes')::integer, v_nid, p_now)
        on conflict (user_id, attempt) do nothing;
        if v_c1 ->> 'grp' = 'B' then v_b := v_b + 1; else v_c := v_c + 1; end if;
      end if;
    end loop;
  end if;

  if v_near + v_b + v_c > 0 then
    insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
    values (null, 'filler_invites_run', 'system', null, 'Mục (d): tin "sắp đủ lượt" và tin mời người điền',
            jsonb_build_object('near_full', v_near, 'invite_b', v_b, 'invite_c', v_c, 'at', p_now));
  end if;
  return jsonb_build_object('ran', v_ran, 'near_full', v_near, 'invite_b', v_b, 'invite_c', v_c, 'hour_vn', v_h);
end;
$$;

-- Chạy thử (chỉ đọc): không tạo thông báo, không ghi nhật ký, không trả email hay mã người dùng.
-- p_at: thời điểm giả định cho tin mời (mặc định giờ gửi filler_invite_hour_vn kế tiếp). Phần "sắp đủ" tính ở hiện tại.
-- Trả: công tắc, số người mỗi nhóm sẽ nhận (lần 1, lần 2), số người bị bỏ theo lý do, 3 nội dung mẫu mỗi phần.
create or replace function public.fn__filler_invites_preview(p_at timestamptz default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_hour  integer := public.fn__setting_int('filler_invite_hour_vn', 19);
  v_local timestamp := now() at time zone 'Asia/Ho_Chi_Minh';
  v_at    timestamptz;
  v_rows  jsonb;
  v_near  jsonb;
begin
  v_at := coalesce(p_at,
    case when extract(hour from v_local) < v_hour
         then (date_trunc('day', v_local) + make_interval(hours => v_hour, mins => 5)) at time zone 'Asia/Ho_Chi_Minh'
         else (date_trunc('day', v_local) + interval '1 day' + make_interval(hours => v_hour, mins => 5)) at time zone 'Asia/Ho_Chi_Minh'
    end);

  select coalesce(jsonb_agg(public.fn__invite_candidate(p.id, v_at)), '[]'::jsonb) into v_rows
  from public.profiles p
  where p.onboarded_at is not null and not p.is_team_member and not p.is_test and not p.restricted;

  select coalesce(jsonb_agg(public.fn__recip_near_text(x.survey_id, x.my_survey_id, x.missing) order by x.missing, x.survey_id), '[]'::jsonb)
    into v_near
  from public.fn__recip_near_pairs() x
  where public.fn__recip_near_ok(x.poster_id, x.survey_id);

  return jsonb_build_object(
    'switches', jsonb_build_object(
      'recip_near_full', (select a.value from public.app_settings a where a.name = 'recip_near_full'),
      'filler_invites', (select a.value from public.app_settings a where a.name = 'filler_invites')),
    'invite_at_vn', to_char(v_at at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM'),
    'invites', jsonb_build_object(
      'B_lan_1', (select count(*) from jsonb_array_elements(v_rows) x where (x ->> 'send')::boolean and x ->> 'grp' = 'B' and x ->> 'attempt' = '1'),
      'B_lan_2', (select count(*) from jsonb_array_elements(v_rows) x where (x ->> 'send')::boolean and x ->> 'grp' = 'B' and x ->> 'attempt' = '2'),
      'C_lan_1', (select count(*) from jsonb_array_elements(v_rows) x where (x ->> 'send')::boolean and x ->> 'grp' = 'C' and x ->> 'attempt' = '1'),
      'C_lan_2', (select count(*) from jsonb_array_elements(v_rows) x where (x ->> 'send')::boolean and x ->> 'grp' = 'C' and x ->> 'attempt' = '2'),
      'bo_qua_vi_khong_co_form', (select count(*) from jsonb_array_elements(v_rows) x where x ->> 'reason' = 'no_forms'),
      'bo_qua_vi_co_form_tam_dung', (select count(*) from jsonb_array_elements(v_rows) x where x ->> 'reason' = 'not_target' and x ->> 'grp' = 'B'),
      'bo_qua_khac', (select coalesce(jsonb_object_agg(k.reason, k.n), '{}'::jsonb) from (
                        select x ->> 'reason' as reason, count(*) as n from jsonb_array_elements(v_rows) x
                        where x ->> 'reason' in ('max', 'wait', 'had_turn', 'today') group by 1) k)),
    'invite_samples', coalesce((
      select jsonb_agg(jsonb_build_object('nhom', w.y ->> 'grp', 'lan', w.y -> 'attempt', 'title', w.y ->> 'title', 'body', w.y ->> 'body'))
      from (
        -- 3 mẫu từ cả 2 nhóm: tối đa 2 mẫu nhóm C rồi tới nhóm B
        select z.y from (
          select x as y, row_number() over (partition by x ->> 'grp' order by (x ->> 'n_forms')::int desc) as rn
          from jsonb_array_elements(v_rows) x where (x ->> 'send')::boolean
        ) z
        where z.rn <= 2
        order by z.y ->> 'grp' desc, z.rn
        limit 3
      ) w), '[]'::jsonb),
    'near_full', jsonb_build_object(
      'so_tin', jsonb_array_length(v_near),
      'samples', coalesce((select jsonb_agg(e) from (select e from jsonb_array_elements(v_near) e limit 3) q), '[]'::jsonb)));
end;
$$;

-- Lịch pg_cron: mỗi 15 phút. Công tắc tắt thì hàm trả ngay. Job đã có thì gỡ rồi tạo lại.
do $$
begin
  if exists (select 1 from cron.job where jobname = 'fillback-invites') then
    perform cron.unschedule('fillback-invites');
  end if;
  perform cron.schedule('fillback-invites', '*/15 * * * *', 'select public.fn__run_filler_invites()');
end;
$$;


-- ============================================================================
-- Phần 7. Quyền: mọi hàm là hàm nội bộ, không ai ngoài chủ hàm (postgres, cũng là người chạy pg_cron)
-- ============================================================================
revoke all on function public.fn__in_quiet_hours(timestamptz, text) from public, anon, authenticated;
revoke all on function public.fn__recip_near_pairs() from public, anon, authenticated;
revoke all on function public.fn__recip_near_ok(uuid, uuid) from public, anon, authenticated;
revoke all on function public.fn__recip_near_text(uuid, uuid, integer) from public, anon, authenticated;
revoke all on function public.fn__notify_recip_near(uuid, uuid, uuid, integer) from public, anon, authenticated;
revoke all on function public.fn__invite_candidate(uuid, timestamptz) from public, anon, authenticated;
revoke all on function public.fn__run_filler_invites(timestamptz) from public, anon, authenticated;
revoke all on function public.fn__filler_invites_preview(timestamptz) from public, anon, authenticated;
