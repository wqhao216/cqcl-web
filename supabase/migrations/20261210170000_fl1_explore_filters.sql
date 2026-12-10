-- Batch FL1 · Bộ lọc trang Khám phá (10/12/2026).
-- Trang Khám phá lọc ngay trên trình duyệt (chủ đề, chip lọc nhanh, sắp xếp, tìm theo tên). Database chỉ cần:
--   1. Cột surveys.topic: chủ đề do quản trị gán. null = giao diện tự đoán theo từ khóa (lib/explore-filters.ts).
--   2. fn_list_surveys_for_me trả thêm topic, turns_needed, filled, accepted (để tính "còn thiếu N lượt" và nhãn Gấp).
--      KHÔNG đổi điều kiện ai thấy form nào, KHÔNG đổi thứ tự "Gợi ý".
--   3. fn_admin_list_surveys trả thêm topic (ô chọn chủ đề ở khối "Tất cả form" trang /admin).
--   4. Hàm mới fn_admin_set_survey_topic: quản trị sửa chủ đề khi app đoán sai. Ghi audit_log.
--   5. fn_track nhận thêm sự kiện 'explore_filter' (đo việc dùng bộ lọc). Không lưu chữ người dùng gõ vào ô tìm.
-- Không đụng xu, lượt, quỹ, trạng thái form, thông báo. Mọi câu chạy lại nhiều lần không lỗi.

-- ============================================================================
-- Phần 1. Cột chủ đề
-- ============================================================================
alter table public.surveys add column if not exists topic text;
alter table public.surveys drop constraint if exists surveys_topic_check;
alter table public.surveys add constraint surveys_topic_check
  check (topic is null or topic in ('mua_sam', 'giai_tri', 'cong_nghe', 'hoc_tap', 'kinh_doanh', 'tai_chinh', 'suc_khoe', 'khac'));
comment on column public.surveys.topic is
  'Batch FL1: chủ đề do quản trị gán. null = giao diện tự đoán theo từ khóa (lib/explore-filters.ts).';
-- Quyền: bảng surveys chỉ cấp quyền ghi theo từng cột (20261127095632_rls_grants.sql) và cột topic KHÔNG nằm trong
-- danh sách đó, nên người đăng không ghi thẳng được cột này. Chỉ fn_admin_set_survey_topic (security definer) ghi.


-- ============================================================================
-- Phần 2. fn_list_surveys_for_me
-- ============================================================================
-- Chép NGUYÊN VĂN từ 20261209130000_fd1_duplicate_form_guard.sql (Phần 6, bản mới nhất). Chỉ thêm 4 cột vào select
-- trong cùng (topic, turns_needed, filled, accepted). where, order by, jsonb_agg giữ nguyên từng chữ.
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
    -- Xen kẽ 1 form có gói, 1 form Free (tài liệu sản phẩm). Trong mỗi nhóm: người đăng hay điền giúp người khác lên trước.
    select coalesce(jsonb_agg(to_jsonb(y) - 'rank_score' - 'slot' order by y.slot, y.boosted desc), '[]'::jsonb)
    from (
    select x.*, row_number() over (partition by x.boosted order by x.rank_score desc, x.deadline nulls last) as slot
    from (
      select s.id, s.share_slug, s.title, s.objective, s.approved_minutes as minutes,
             s.points_per_turn as points, s.target_criteria, s.deadline,
             s.has_attention_check, s.allowed_reject_reasons,
             public.fn__boost_left(s.id) > 0 as boosted,
             s.fill_mode,
             -- Batch FL1: dữ liệu cho bộ lọc Khám phá (chỉ thêm cột, không đổi điều kiện hay thứ tự).
             --   topic: chủ đề quản trị gán (null = giao diện tự đoán).
             --   filled: lượt đang chiếm chỗ của mục tiêu = đã chấp nhận, chờ đối soát, đang xử lý, đang khiếu nại,
             --           hoặc đang điền còn giờ giữ chỗ. Giao diện tính "còn thiếu" = max(turns_needed - filled, 0).
             --   accepted: lượt đã được chấp nhận.
             s.topic,
             s.turns_needed,
             (select count(*) from public.turns t3
               where t3.survey_id = s.id
                 and (t3.status in ('accepted', 'pending_review', 'ops_review', 'disputed')
                      or (t3.status = 'filling' and t3.hold_until > now()))) as filled,
             (select count(*) from public.turns t4 where t4.survey_id = s.id and t4.status = 'accepted') as accepted,
             (select count(*) from public.turns t2
               where t2.filler_id = s.poster_id and t2.status = 'accepted'
                 and t2.decided_at > now() - interval '30 days') as rank_score
      from public.surveys s
      where s.status = 'open'
        and (s.deadline is null or s.deadline > now())
        and s.poster_id <> v_uid
        and (public.fund_free_points(s.id) >= s.points_per_turn or public.fn__boost_left(s.id) > 0)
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
        -- FD1: đã điền form gốc ở một đợt trước của cùng người đăng
        and not public.fn__filled_before(v_uid, s.id)
    ) x
    ) y
  );
end;
$$;


-- ============================================================================
-- Phần 3. fn_admin_list_surveys
-- ============================================================================
-- Chép NGUYÊN VĂN từ 20261209130000_fd1_duplicate_form_guard.sql (Phần 7, bản mới nhất). Chỉ thêm cột s.topic.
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
               s.discarded_at,
               -- Batch FL1: chủ đề quản trị gán (null = giao diện tự đoán)
               s.topic,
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
                      then 'expired' end,
                 -- FD1
                 case when public.fn__filled_before(v_admin, s.id)
                      then 'filled_before' end], null)) as mismatch,
               -- FD1: form khác cùng mã form, trừ form đã bỏ. Form đã bỏ thì không gắn nhãn trùng.
               (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'title', o.title, 'status', o.status,
                                                             'poster_email', op.email)
                                          order by o.created_at), '[]'::jsonb)
                  from public.surveys o
                  join public.profiles op on op.id = o.poster_id
                 where s.discarded_at is null and s.form_key is not null
                   and o.form_key = s.form_key and o.id <> s.id and o.discarded_at is null) as duplicates,
               case when s.discarded_at is not null then 8
                    else case s.status when 'pending_review' then 1 when 'open' then 2 when 'paused' then 3
                                       when 'returned' then 4 when 'rejected' then 5 when 'closed' then 6 else 7 end
               end as sort_group,
               coalesce(s.discarded_at,
                        case when s.status in ('open', 'paused', 'closed') then s.opened_at end,
                        s.submitted_at, s.updated_at) as sort_at
        from public.surveys s
        join public.profiles pp on pp.id = s.poster_id
        where s.status <> 'draft' or s.discarded_at is not null
      ) x
      order by x.sort_group, x.sort_at desc nulls last, x.id
      limit 300
    ) y
  );
end;
$$;


-- ============================================================================
-- Phần 4. Quản trị sửa chủ đề của form
-- ============================================================================
-- Đã đọc từng trigger trên public.surveys trước khi viết hàm này. Câu update CHỈ ghi cột topic nên:
--   * surveys_updated_at (before update, mọi cột): đặt updated_at = now(). Tác dụng phụ duy nhất, vô hại: updated_at
--     chỉ dùng làm mốc dự phòng để xếp form chưa gửi duyệt ở fn_admin_list_surveys và fn_admin_queue_surveys.
--   * surveys_guard_open (update of status), surveys_notify (update of status, paused_reason),
--     surveys_notify_admin (insert or update of status), surveys_reciprocity (update of status): KHÔNG chạy
--     vì câu lệnh không ghi status hay paused_reason. Không thông báo nào được tạo, trạng thái form không đổi.
--   * surveys_reset_approved_minutes (update of form_url, prefill_url, declared_minutes): KHÔNG chạy,
--     approved_minutes không đổi.
--   * surveys_deadline_cap (insert or update of deadline): KHÔNG chạy, hạn chót không đổi.
--   * surveys_test_title (insert or update of title): KHÔNG chạy, nhãn form test không đổi.
-- Không đụng xu, lượt, quỹ. Gán lại đúng chủ đề đang có: không ghi gì (chạy lại nhiều lần chỉ tác động một lần).
create or replace function public.fn_admin_set_survey_topic(p_survey_id uuid, p_topic text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
  v_topic text := nullif(trim(coalesce(p_topic, '')), '');
  v_old   text;
begin
  if v_topic is not null
     and v_topic not in ('mua_sam', 'giai_tri', 'cong_nghe', 'hoc_tap', 'kinh_doanh', 'tai_chinh', 'suc_khoe', 'khac') then
    raise exception 'MISSING_FIELDS: chủ đề không hợp lệ' using errcode = 'FB004';
  end if;

  select s.topic into v_old from public.surveys s where s.id = p_survey_id for update;
  if not found then
    raise exception 'NOT_OWNER: không tìm thấy form' using errcode = 'FB003';
  end if;

  if v_old is distinct from v_topic then
    update public.surveys set topic = v_topic where id = p_survey_id;
    insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
    values (v_admin, 'survey_topic_set', 'survey', p_survey_id, 'Quản trị sửa chủ đề form',
            jsonb_build_object('from', v_old, 'to', v_topic));
  end if;

  return jsonb_build_object('id', p_survey_id, 'topic', v_topic, 'changed', v_old is distinct from v_topic);
end;
$$;


-- ============================================================================
-- Phần 5. Sự kiện explore_filter
-- ============================================================================
-- 5a. Bảng events: cho phép tên 'explore_filter' (danh sách FM1 cộng thêm 1 tên; drop rồi tạo lại, chạy lại không lỗi)
alter table public.events drop constraint if exists events_name_check;
alter table public.events add constraint events_name_check
  check (name in ('offer_view', 'offer_interest', 'offer_blocked', 'visit', 'fill_mode_choice', 'explore_filter'));
-- Đếm nhanh số explore_filter của một người trong 1 giờ (giới hạn 60 sự kiện mỗi giờ ở fn_track)
create index if not exists events_explore_filter_recent on public.events (user_id, created_at) where name = 'explore_filter';

-- 5b. fn_track: chép NGUYÊN VĂN từ 20261210100000_fm1_fill_mode_track.sql (bản mới nhất), chỉ thêm:
--   * 'explore_filter' vào danh sách tên hợp lệ;
--   * nhánh kiểm tra explore_filter: không gắn form (FB004); props.sort là goi_y, gap, xu hoặc nhanh; props chỉ được
--     có các khóa topic, chips, sort, q_len, shown, total (không có chữ tìm kiếm, kể cả khóa q) (FB004);
--   * nhánh ghi explore_filter: mỗi người tối đa 60 sự kiện mỗi giờ, quá thì bỏ qua không báo lỗi (recorded = false).
create or replace function public.fn_track(p_name text, p_survey_id uuid, p_props jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid    uuid := auth.uid();
  v_props  jsonb := coalesce(p_props, '{}'::jsonb);
  v_moment text;
  v_n      integer := 0;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;
  if p_name is null or p_name not in ('offer_view', 'offer_interest', 'offer_blocked', 'visit', 'fill_mode_choice', 'explore_filter') then
    raise exception 'MISSING_FIELDS: tên sự kiện không hợp lệ' using errcode = 'FB004';
  end if;
  if jsonb_typeof(v_props) <> 'object' or char_length(v_props::text) > 2000 then
    raise exception 'MISSING_FIELDS: props phải là object, tối đa 2000 ký tự' using errcode = 'FB004';
  end if;

  if p_name like 'offer\_%' then
    v_moment := v_props ->> 'moment';
    if v_moment is null or v_moment not in ('a', 'b', 'c') then
      raise exception 'MISSING_FIELDS: thiếu thời điểm chào (a, b hoặc c)' using errcode = 'FB004';
    end if;
    if p_survey_id is null or not exists (select 1 from public.surveys s where s.id = p_survey_id and s.poster_id = v_uid) then
      raise exception 'NOT_OWNER: không tìm thấy form' using errcode = 'FB003';
    end if;
  elsif p_name = 'fill_mode_choice' then
    -- Batch FM1: cách điền người đăng chọn khi gửi duyệt. Form của chính người gọi, props.chosen là 'relay' hoặc 'link'.
    if p_survey_id is null or not exists (select 1 from public.surveys s where s.id = p_survey_id and s.poster_id = v_uid) then
      raise exception 'NOT_OWNER: không tìm thấy form' using errcode = 'FB003';
    end if;
    if coalesce(v_props ->> 'chosen', '') not in ('relay', 'link') then
      raise exception 'MISSING_FIELDS: thiếu cách điền đã chọn (relay hoặc link)' using errcode = 'FB004';
    end if;
  elsif p_name = 'explore_filter' then
    -- Batch FL1: người điền dùng bộ lọc Khám phá. Không gắn form; props chỉ có lựa chọn lọc, không có chữ tìm kiếm.
    if p_survey_id is not null then
      raise exception 'MISSING_FIELDS: sự kiện explore_filter không gắn form' using errcode = 'FB004';
    end if;
    if coalesce(v_props ->> 'sort', '') not in ('goi_y', 'gap', 'xu', 'nhanh')
       or (v_props ? 'q')
       or exists (select 1 from pg_catalog.jsonb_object_keys(v_props) k
                  where k not in ('topic', 'chips', 'sort', 'q_len', 'shown', 'total')) then
      raise exception 'MISSING_FIELDS: props của explore_filter không hợp lệ' using errcode = 'FB004';
    end if;
  elsif p_survey_id is not null and not exists (select 1 from public.surveys s where s.id = p_survey_id) then
    raise exception 'NOT_OWNER: không tìm thấy form' using errcode = 'FB003';
  end if;

  if p_name = 'offer_view' then
    -- Xếp hàng các lần gọi cùng người, cùng form, cùng thời điểm để không ghi trùng khi gọi đồng thời
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext('offer_view:' || v_uid::text || ':' || p_survey_id::text || ':' || v_moment));
    if not exists (select 1 from public.events e
                   where e.name = 'offer_view' and e.user_id = v_uid and e.survey_id = p_survey_id
                     and e.props ->> 'moment' = v_moment and e.created_at > now() - interval '1 hour') then
      insert into public.events (name, user_id, survey_id, props) values (p_name, v_uid, p_survey_id, v_props);
      v_n := 1;
    end if;
  elsif p_name = 'offer_interest' then
    insert into public.events (name, user_id, survey_id, props) values (p_name, v_uid, p_survey_id, v_props)
    on conflict (user_id, survey_id) where name = 'offer_interest' do nothing;
    get diagnostics v_n = row_count;
  elsif p_name = 'explore_filter' then
    -- Batch FL1: tối đa 60 sự kiện mỗi người mỗi giờ; quá thì bỏ qua, không báo lỗi.
    -- Xếp hàng các lần gọi cùng người để hai lần gọi đồng thời không cùng lọt qua mốc 60.
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext('explore_filter:' || v_uid::text));
    if (select count(*) from public.events e
         where e.name = 'explore_filter' and e.user_id = v_uid and e.created_at > now() - interval '1 hour') < 60 then
      insert into public.events (name, user_id, survey_id, props) values (p_name, v_uid, null, v_props);
      v_n := 1;
    end if;
  else
    insert into public.events (name, user_id, survey_id, props) values (p_name, v_uid, p_survey_id, v_props);
    v_n := 1;
  end if;

  return jsonb_build_object(
    'recorded', v_n > 0,
    'interested', p_survey_id is not null and exists (
      select 1 from public.events e where e.name = 'offer_interest' and e.user_id = v_uid and e.survey_id = p_survey_id));
end;
$$;


-- ============================================================================
-- Phần 6. Quyền
-- ============================================================================
-- fn_list_surveys_for_me: giữ nguyên quyền đang có (create or replace không đổi quyền).
-- Hàm chép lại: ghi lại quyền y như bản cũ cho rõ.
revoke all on function public.fn_admin_list_surveys() from public, anon, authenticated;
grant execute on function public.fn_admin_list_surveys() to authenticated;
revoke all on function public.fn_track(text, uuid, jsonb) from public, anon, authenticated;
grant execute on function public.fn_track(text, uuid, jsonb) to authenticated;
-- Hàm mới: authenticated gọi được, bên trong fn__require_admin chặn người không phải quản trị
-- (NOT_ADMIN, mã FB015: Batch B2 đã đổi PT015 thành FB015)
revoke all on function public.fn_admin_set_survey_topic(uuid, text) from public, anon, authenticated;
grant execute on function public.fn_admin_set_survey_topic(uuid, text) to authenticated;
