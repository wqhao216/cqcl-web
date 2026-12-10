-- Batch GH1 · 11/12/2026 · Gia hạn form đã đăng (không cần duyệt lại) + chặn điền lại ở đợt sau.
--
-- Bối cảnh (pilot 06–15/12): người đăng đủ lượt, form đóng, muốn thêm câu trả lời. Trước batch này họ phải tạo
-- form mới cùng link, và người đã điền đợt trước vẫn thấy form mới vì "mã form" (form_key) đổi theo cách điền:
--   relay (điền trên Fillback): form_key = 'g:' || relay_form_id
--   link  (điền trên form gốc): form_key theo link, ví dụ forms.gle/abc → 's:abc' (relay_form_id bị đặt null)
-- Cùng một Google Form, đợt 1 relay, đợt 2 link → 2 mã khác nhau → fn__filled_before trả false.
--
-- Phần 1. Cột surveys.google_public_id (mã /d/e/<id> đọc được khi bấm Kiểm tra) + fn_set_survey_public_id.
-- Phần 2. fn__form_keys (mảng mã) + cột sinh surveys.form_keys + index GIN.
-- Phần 3. So mã bằng mảng: fn__filled_before (bỏ điều kiện cùng người đăng), fn__check_form_duplicate (thêm FB029,
--         tham số p_for_extend), fn_my_duplicate_form (trả thêm form Đã đóng).
-- Phần 4. Người chỉ giữ chỗ rồi hết giờ được thấy lại form: fn_list_surveys_for_me, fn__eligible_for,
--         nhãn taken của fn_admin_list_surveys.
-- Phần 5. Bảng survey_extensions (lịch sử gia hạn, chống bấm 2 lần) + loại thông báo admin_survey_extended.
-- Phần 6. fn_extend_survey.
-- Phần 7. fn_my_surveys: thêm points_per_turn, inflight, opened_at, closed_at, extensions, stale_pending.
-- Phần 8. Quyền.
--
-- Mã lỗi mới (lib/errors.ts):
--   FB029 USE_EXTEND       tạo form mới cùng link với form ĐÃ ĐÓNG của chính mình: hướng sang Gia hạn. detail = id form cũ.
--   FB030 RECONCILE_FIRST  gia hạn form đã đóng khi còn lượt chờ quá pause_hours (48 giờ) chưa đối soát.
--
-- Không đổi xu ngoài hold_to_fund (giữ thêm xu vào quỹ khi gia hạn). Không sửa dữ liệu cũ. Chạy lại nhiều lần không lỗi.
-- Đã kiểm tra trước khi chép: không migration nào sau FD1 định nghĩa lại fn__filled_before, fn__check_form_duplicate,
-- fn_my_duplicate_form, fn_my_surveys; không migration nào sau FL1 định nghĩa lại fn_list_surveys_for_me,
-- fn_admin_list_surveys; không migration nào sau CQ1 định nghĩa lại fn__eligible_for hay notifications_kind_check
-- (SG1 ghi rõ không đổi ràng buộc này).


-- ============================================================================
-- Phần 1. Mã công khai của Google Form
-- ============================================================================
-- Lưu cho CẢ HAI cách điền (relay và link). Chỉ để nhận diện "cùng một Google Form", không đổi cách điền.
-- Client không ghi thẳng được (cột không nằm trong grant update theo cột ở 20261127095632_rls_grants.sql),
-- chỉ qua fn_set_survey_public_id.
alter table public.surveys add column if not exists google_public_id text;
alter table public.surveys drop constraint if exists surveys_google_public_id_check;
alter table public.surveys add constraint surveys_google_public_id_check
  check (google_public_id is null or google_public_id ~ '^[A-Za-z0-9_-]{20,}$');
comment on column public.surveys.google_public_id is
  'Batch GH1: mã công khai /d/e/<id> của Google Form (kết quả Kiểm tra link gần nhất), lưu cho cả relay và link.';

-- Người đăng ghi mã công khai (gọi sau fn_set_survey_fill trong survey-form.tsx, hàm save()).
-- Chỉ chủ form, chỉ form Nháp/Trả về chưa bỏ. p_public_id null (hoặc rỗng) = xóa mã. Ghi lại đúng mã đang có: không update.
create or replace function public.fn_set_survey_public_id(p_survey_id uuid, p_public_id text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  s     public.surveys%rowtype;
  v_id  text := nullif(btrim(coalesce(p_public_id, '')), '');
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;
  select * into s from public.surveys x where x.id = p_survey_id for update;
  if not found or s.poster_id <> v_uid then
    raise exception 'NOT_OWNER: không tìm thấy form' using errcode = 'FB003';
  end if;
  if s.discarded_at is not null then
    raise exception 'INVALID_STATE: Form này đã bị bỏ.' using errcode = 'FB002';
  end if;
  if s.status not in ('draft', 'returned') then
    raise exception 'INVALID_STATE: chỉ sửa được form Nháp hoặc Trả về' using errcode = 'FB002';
  end if;
  if v_id is not null and v_id !~ '^[A-Za-z0-9_-]{20,}$' then
    raise exception 'MISSING_FIELDS: mã Google Form không hợp lệ' using errcode = 'FB004';
  end if;
  if s.google_public_id is distinct from v_id then
    update public.surveys set google_public_id = v_id where id = s.id;
  end if;
  return jsonb_build_object('google_public_id', v_id);
end;
$$;


-- ============================================================================
-- Phần 2. Mảng mã form
-- ============================================================================
-- Các mã khác null, không trùng, sắp xếp:
--   fn__form_key(link, null)      mã theo link ('g:', 'ge:', 's:', 'u:')
--   'g:' || relay_form_id          nếu có (form relay)
--   'g:' || google_public_id       nếu có (Batch GH1, cả relay lẫn link)
-- Mảng rỗng thì trả null (mọi so sánh trùng bỏ qua null). Hàm immutable vì dùng trong cột sinh.
create or replace function public.fn__form_keys(p_form_url text, p_relay_form_id text, p_public_id text)
returns text[] language sql immutable security definer set search_path = '' as $$
  select case when cardinality(k.a) = 0 then null else k.a end
  from (
    select array(
      select distinct x
      from unnest(array[
        public.fn__form_key(p_form_url, null),
        'g:' || nullif(btrim(coalesce(p_relay_form_id, '')), ''),
        'g:' || nullif(btrim(coalesce(p_public_id, '')), '')]) as x
      where x is not null
      order by x) as a
  ) k;
$$;

-- Cột sinh: tự tính lại khi form_url, relay_form_id hoặc google_public_id đổi. Cột form_key cũ giữ nguyên
-- (các hàm khác còn dùng). Thêm cột sinh stored thì Postgres tính lại cho mọi dòng đang có.
alter table public.surveys
  add column if not exists form_keys text[]
  generated always as (public.fn__form_keys(form_url, relay_form_id, google_public_id)) stored;
create index if not exists surveys_form_keys_gin on public.surveys using gin (form_keys);


-- ============================================================================
-- Phần 3. So mã bằng mảng (&&)
-- ============================================================================
-- fn__filled_before: chép từ 20261209130000_fd1_duplicate_form_guard.sql (bản mới nhất). Đổi:
--   * so o.form_keys && s.form_keys thay cho o.form_key = s.form_key;
--   * BỎ điều kiện cùng người đăng: một Google Form là một Sheet, ai đăng lại thì người đã điền vẫn không điền lần nữa.
-- Giữ nguyên tập trạng thái lượt và ngoại lệ lượt relay trượt câu bẫy (câu trả lời không tới Google).
create or replace function public.fn__filled_before(p_user uuid, p_survey_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_user is not null and exists (
    select 1
    from public.surveys s
    join public.surveys o on o.form_keys && s.form_keys and o.id <> s.id
    join public.turns t on t.survey_id = o.id and t.filler_id = p_user
    where s.id = p_survey_id
      and s.form_keys is not null
      and t.submitted_at is not null
      and t.status in ('pending_review', 'accepted', 'rejected', 'ops_review', 'disputed')
      and not (t.reject_reason is not distinct from 'attention_check_failed'::public.reject_reason
               and t.decided_by is not distinct from 'auto_check'::public.decision_source)
  );
$$;

-- fn__check_form_duplicate: chép từ FD1, đổi số tham số nên drop bản 4 tham số rồi tạo lại (không thành 2 hàm cùng tên).
-- fn_submit_survey và fn_review_survey (FD1) gọi 4 tham số vẫn chạy nhờ giá trị mặc định của p_for_extend
-- (plpgsql tìm hàm lúc chạy). Đã grep: không còn chỗ nào khác gọi hàm này.
-- Đổi so với FD1:
--   * đọc form_keys của chính p_survey_id và so bằng &&. p_key giữ cho tương thích, chỉ dùng khi mảng null.
--   * khóa advisory theo TỪNG mã trong mảng, theo thứ tự tăng dần của giá trị khóa (hashtext) để 2 giao dịch luôn
--     khóa cùng thứ tự, không deadlock (sắp theo giá trị khóa chứ không theo chữ: 2 mã khác nhau có thể cùng hash).
--   * nhánh mới FB029 (sau nhánh form đang chạy và nhánh Nháp/Trả về, trước nhánh tài khoản khác): form khác của chính
--     người đăng ĐÃ ĐÓNG cùng mã → hướng sang Gia hạn. Form rejected không chặn (như cũ). p_for_extend = true (người đăng
--     đang gia hạn chính một form đã đóng) thì bỏ qua nhánh này.
drop function if exists public.fn__check_form_duplicate(uuid, uuid, text, boolean);
create or replace function public.fn__check_form_duplicate(
  p_survey_id uuid, p_poster uuid, p_key text, p_review boolean default false, p_for_extend boolean default false)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare
  d       public.surveys%rowtype;
  v_keys  text[];
  v_lock  integer;
  v_title text;
  v_state text;
begin
  select x.form_keys into v_keys from public.surveys x where x.id = p_survey_id;
  if v_keys is null then
    if p_key is null then
      return;
    end if;
    v_keys := array[p_key];
  end if;
  for v_lock in
    select distinct hashtext('fd1:form_key:' || k) from unnest(v_keys) as k order by 1
  loop
    perform pg_advisory_xact_lock(v_lock);
  end loop;

  -- (1) Form khác của chính người đăng đang Chờ duyệt / Đang mở / Tạm dừng
  select * into d from public.surveys x
  where x.poster_id = p_poster and x.form_keys && v_keys and x.id <> p_survey_id
    and x.discarded_at is null and x.status in ('pending_review', 'open', 'paused')
  order by x.created_at
  limit 1;
  if found then
    v_title := coalesce(nullif(trim(d.title), ''), 'Chưa đặt tên');
    v_state := case d.status when 'pending_review' then 'chờ duyệt' when 'open' then 'mở' else 'tạm dừng' end;
    if p_review then
      raise exception 'DUPLICATE_ACTIVE: Chủ form đang có form “%” cùng link ở trạng thái đang %. Trả về form này và ghi lý do trùng link.',
        v_title, v_state using errcode = 'FB025', detail = d.id::text;
    end if;
    if d.status = 'pending_review' then
      raise exception 'DUPLICATE_ACTIVE: Form này trùng link với form “%” đang chờ duyệt. Bạn sửa form cũ thay vì gửi form này: rút form cũ về Nháp để sửa, hoặc bỏ form này.',
        v_title using errcode = 'FB025', detail = d.id::text;
    end if;
    raise exception 'DUPLICATE_ACTIVE: Form này trùng link với form “%” đang %. Bạn đóng form cũ trước rồi gửi duyệt form này.',
      v_title, v_state using errcode = 'FB025', detail = d.id::text;
  end if;

  -- (2) Form khác của chính người đăng đang Nháp / Trả về, chưa bỏ. Chỉ chặn lúc gửi duyệt (và lúc gia hạn).
  if not p_review then
    select * into d from public.surveys x
    where x.poster_id = p_poster and x.form_keys && v_keys and x.id <> p_survey_id
      and x.discarded_at is null and x.status in ('draft', 'returned')
    order by x.created_at
    limit 1;
    if found then
      raise exception 'DUPLICATE_DRAFT: Bạn đã có form “%” cùng link ở trạng thái %. Hãy sửa form đó rồi gửi duyệt lại, hoặc bỏ form đó trước.',
        coalesce(nullif(trim(d.title), ''), 'Chưa đặt tên'),
        case d.status when 'draft' then 'Nháp' else 'Trả về' end
        using errcode = 'FB026', detail = d.id::text;
    end if;
  end if;

  -- (2b) Batch GH1: form khác của chính người đăng ĐÃ ĐÓNG cùng mã → gia hạn form cũ thay vì tạo form mới.
  --      Chọn form đóng gần nhất (form nên gia hạn).
  if not p_for_extend then
    select * into d from public.surveys x
    where x.poster_id = p_poster and x.form_keys && v_keys and x.id <> p_survey_id
      and x.discarded_at is null and x.status = 'closed'
    order by x.closed_at desc nulls last, x.created_at desc
    limit 1;
    if found then
      v_title := coalesce(nullif(trim(d.title), ''), 'Chưa đặt tên');
      if p_review then
        raise exception 'USE_EXTEND: Chủ form có form “%” cùng link đã đóng. Trả về và hướng người đăng gia hạn form cũ.',
          v_title using errcode = 'FB029', detail = d.id::text;
      end if;
      raise exception 'USE_EXTEND: Bạn đã đăng form này trước đây (“%”, đã đóng). Gia hạn form cũ để người đã điền không phải điền lại.',
        v_title using errcode = 'FB029', detail = d.id::text;
    end if;
  end if;

  -- (3) Tài khoản khác đang đăng cùng mã form. Người đăng không được biết tiêu đề, email hay id form kia.
  select * into d from public.surveys x
  where x.poster_id <> p_poster and x.form_keys && v_keys
    and x.discarded_at is null and x.status in ('pending_review', 'open', 'paused')
  order by x.created_at
  limit 1;
  if found then
    if p_review then
      -- Chỉ người quản trị gọi được fn_review_survey (qua fn_admin_review_survey), nên được ghi tiêu đề form kia
      raise exception 'DUPLICATE_OTHER: Tài khoản khác đang đăng cùng link này (form “%”, trạng thái %). Trả về form này và ghi lý do trùng link.',
        coalesce(nullif(trim(d.title), ''), 'Chưa đặt tên'),
        case d.status when 'pending_review' then 'Chờ duyệt' when 'open' then 'Đang mở' else 'Tạm dừng' end
        using errcode = 'FB027';
    end if;
    raise exception 'DUPLICATE_OTHER: Link form này đang được một tài khoản khác đăng trên Fillback. Mỗi form chỉ do một người đăng tại một thời điểm. Nếu bạn cùng nhóm với người đó, hãy để một người đăng.'
      using errcode = 'FB027';
  end if;
end;
$$;

-- fn_my_duplicate_form: chép từ FD1. Đổi:
--   * mảng mã tính từ link + p_relay_form_id (mã /d/e/ đọc được khi bấm Kiểm tra, cả khi chọn điền trên form gốc),
--     so bằng && với form_keys;
--   * trả thêm form Đã đóng; ưu tiên Đang chạy (Chờ duyệt, Đang mở, Tạm dừng) > Nháp/Trả về > Đã đóng;
--   * trả thêm opened_at, closed_at (thẻ "Gia hạn form cũ" ghi ngày mở).
create or replace function public.fn_my_duplicate_form(
  p_form_url text, p_exclude uuid default null, p_relay_form_id text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid  uuid := auth.uid();
  v_keys text[];
begin
  if v_uid is null then
    return null;
  end if;
  v_keys := public.fn__form_keys(p_form_url, p_relay_form_id, null);
  if v_keys is null then
    return null;
  end if;
  return (
    select jsonb_build_object('id', x.id, 'title', x.title, 'status', x.status,
                              'opened_at', x.opened_at, 'closed_at', x.closed_at)
    from public.surveys x
    where x.poster_id = v_uid
      and x.form_keys && v_keys
      and x.id is distinct from p_exclude
      and x.discarded_at is null
      and x.status in ('draft', 'returned', 'pending_review', 'open', 'paused', 'closed')
    order by case when x.status in ('pending_review', 'open', 'paused') then 0
                  when x.status in ('draft', 'returned') then 1
                  else 2 end,
             case when x.status = 'closed' then x.closed_at end desc nulls last,
             x.created_at desc
    limit 1
  );
end;
$$;


-- ============================================================================
-- Phần 4. Người chỉ giữ chỗ rồi hết giờ được thấy lại form
-- ============================================================================
-- Hạo chốt: người từng bấm Bắt đầu nhưng hết giờ giữ chỗ, chưa gửi gì, được thấy lại form ở Khám phá.
-- fn_start_turn (FD1) đã mở lại đúng lượt cũ, đúng mã khi quỹ còn trống; chỉ danh sách đang ẩn.
-- "Lượt hết giờ giữ chỗ" = status 'hold_expired' hoặc (status 'filling' và hold_until < now()), đúng điều kiện
-- fn_start_turn dùng để mở lại lượt.

-- fn_list_surveys_for_me: chép NGUYÊN VĂN từ 20261210170000_fl1_explore_filters.sql (Phần 2, bản mới nhất).
-- Chỉ đổi điều kiện "không có lượt nào" thành "không có lượt nào trừ lượt hết giờ giữ chỗ".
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
        -- Batch GH1: lượt hết giờ giữ chỗ (chưa gửi gì) không ẩn form
        and not exists (select 1 from public.turns t where t.survey_id = s.id and t.filler_id = v_uid
                          and not (t.status = 'hold_expired' or (t.status = 'filling' and t.hold_until < now())))
        and not exists (select 1 from public.screening_results r
                         where r.survey_id = s.id and r.user_id = v_uid and not r.passed)
        and not exists (select 1 from unnest(s.excluded_emails) e where lower(trim(e)) = lower(p.email))
        and (jsonb_array_length(coalesce(s.target_criteria -> 'schools', '[]'::jsonb)) = 0
             or (s.target_criteria -> 'schools') ? coalesce(p.school, ''))
        and (jsonb_array_length(coalesce(s.target_criteria -> 'years', '[]'::jsonb)) = 0
             or (s.target_criteria -> 'years') @> to_jsonb(coalesce(p.year_of_study, 0)::integer))
        and (jsonb_array_length(coalesce(s.target_criteria -> 'major_groups', '[]'::jsonb)) = 0
             or (s.target_criteria -> 'major_groups') ? coalesce(p.major_group, ''))
        -- FD1: đã điền form gốc ở một đợt trước (Batch GH1: của bất kỳ người đăng nào, so theo mảng mã form)
        and not public.fn__filled_before(v_uid, s.id)
    ) x
    ) y
  );
end;
$$;

-- fn__eligible_for: chép NGUYÊN VĂN từ 20261210090000_cq1_reciprocity.sql (bản mới nhất). PHẢI GIỮ CÙNG ĐIỀU KIỆN
-- với fn_list_surveys_for_me (test R1 của CQ1 so 2 hàm). Chỉ đổi điều kiện lượt như trên.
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
      -- Batch GH1: lượt hết giờ giữ chỗ (chưa gửi gì) không tính
      and not exists (select 1 from public.turns t where t.survey_id = s.id and t.filler_id = p_uid
                        and not (t.status = 'hold_expired' or (t.status = 'filling' and t.hold_until < now())))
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

-- fn_admin_list_surveys: chép NGUYÊN VĂN từ 20261210170000_fl1_explore_filters.sql (Phần 3, bản mới nhất).
-- Chỉ đổi nhãn taken: lượt hết giờ giữ chỗ không tính (khớp fn_list_surveys_for_me).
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
                 -- Batch GH1: lượt hết giờ giữ chỗ không tính
                 case when exists (select 1 from public.turns t where t.survey_id = s.id and t.filler_id = v_admin
                                     and not (t.status = 'hold_expired' or (t.status = 'filling' and t.hold_until < now())))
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
-- Phần 5. Lịch sử gia hạn và loại thông báo mới
-- ============================================================================
-- id do client sinh (crypto.randomUUID khi mở hộp thoại xác nhận), dùng làm khóa chống bấm 2 lần.
-- result: đúng kết quả đã trả lần đầu, để gọi lại cùng id trả lại y nguyên (thêm duplicate = true).
-- kind, status: GH2 sẽ thêm 'review' và các trạng thái khác (drop rồi tạo lại ràng buộc theo tên).
create table if not exists public.survey_extensions (
  id                  uuid primary key,
  survey_id           uuid not null references public.surveys (id),
  poster_id           uuid not null references public.profiles (id),
  kind                text not null default 'quick',
  status              text not null default 'applied',
  add_turns           integer not null check (add_turns >= 1),
  before_status       public.survey_status not null,
  before_close_reason public.close_reason,
  before_turns_needed integer,
  before_deadline     timestamptz,
  new_turns_needed    integer not null,
  new_deadline        timestamptz,
  points_per_turn     smallint not null,
  held                integer not null check (held >= 0),
  estimated_minutes   integer,
  objective_changed   boolean not null default false,
  result              jsonb not null default '{}'::jsonb,
  created_at          timestamptz not null default now()
);
alter table public.survey_extensions drop constraint if exists survey_extensions_kind_check;
alter table public.survey_extensions add constraint survey_extensions_kind_check check (kind in ('quick'));
alter table public.survey_extensions drop constraint if exists survey_extensions_status_check;
alter table public.survey_extensions add constraint survey_extensions_status_check check (status in ('applied'));
create index if not exists survey_extensions_survey on public.survey_extensions (survey_id, created_at);

-- RLS bật, không grant gì cho client: chủ form đọc số lần gia hạn qua fn_my_surveys.
alter table public.survey_extensions enable row level security;
revoke all on public.survey_extensions from public, anon, authenticated;

-- Loại thông báo mới admin_survey_extended. Danh sách mới nhất ở 20261210090000_cq1_reciprocity.sql
-- (SG1 không đổi). Drop theo pg_constraint như AD1 rồi tạo lại với tên cố định.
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
  'admin_survey_extended'));


-- ============================================================================
-- Phần 6. fn_extend_survey: thêm lượt, lùi hạn chót, sửa mô tả (không cần duyệt lại)
-- ============================================================================
-- Lượt "đang giữ suất" (inflight): đang điền còn giờ giữ chỗ, chờ đối soát, chờ vận hành, đang khiếu nại, bị từ chối
-- còn hạn khiếu nại. Cùng tập với fund_free_points nhưng tính cả lượt Paid.
--
-- Form ĐÃ ĐÓNG: mục tiêu mới = lượt accepted + lượt inflight + p_add_turns. Lý do: khi đóng, release_from_fund đã hoàn
-- phần trống, quỹ chỉ còn phần khóa cho lượt đang chờ. Giữ thêm đúng p_add_turns × xu mỗi lượt thì quỹ trống = số lượt
-- thêm; nếu mục tiêu mới lấy turns_needed cũ + thêm, quỹ không đủ cho mục tiêu và form kẹt Tạm dừng.
--
-- Mở lại form đã đóng phải đi qua Tạm dừng, đúng thứ tự:
--   (a) hold_to_fund chỉ nhận form Chờ duyệt/Đang mở/Tạm dừng;
--   (b) ràng buộc surveys_closed_reason bắt close_reason null khi không đóng;
--   (c) trigger surveys_guard_open chặn mở khi quỹ chưa đủ → không update thẳng sang open trước khi giữ xu.
--   Đi closed → paused → open thì trigger Có qua có lại (tg_reciprocity_on_survey_open bỏ qua khi old.status = paused)
--   không bắn lại, và tg_notify_survey không gửi "Form đã được duyệt" (chỉ bắn khi old.status = pending_review).
--   Tạm dừng với paused_reason insufficient_fund cũng không tạo thông báo (tg_notify_survey chỉ báo unreconciled_48h).
-- opened_at giữ nguyên (H9 vẫn tính từ lần mở đầu), share_slug giữ nguyên (link chia sẻ cũ dùng lại được).
--
-- Thứ tự khóa (contracts 0.1): mọi form của người đăng theo id (như fn_submit_survey) → dòng form → ví (trong hold_to_fund).
-- Gọi lại cùng p_request_id: trả kết quả đã lưu, không làm gì thêm. Mã tham chiếu sổ xu
-- 'survey:<id>:extend:<request_id>' là lớp chống trùng thứ hai (hold_to_fund).
create or replace function public.fn_extend_survey(
  p_request_id uuid,
  p_survey_id uuid,
  p_add_turns integer,
  p_deadline timestamptz,
  p_objective text default null,
  p_confirm_accepting boolean default false,
  p_estimated_minutes integer default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid        uuid := auth.uid();
  s            public.surveys%rowtype;
  a            public.surveys%rowtype;
  e            public.survey_extensions%rowtype;
  v_closed     boolean;
  v_points     integer;
  v_accepted   integer;
  v_inflight   integer;
  v_new_turns  integer;
  v_deadline   timestamptz;
  v_objective  text;
  v_obj_change boolean;
  v_stale      integer;
  v_needed     integer;
  v_available  integer;
  v_ref        text;
  v_hold       jsonb;
  v_held       integer;
  v_orders     integer := 0;
  v_est        integer;
  v_title      text;
  v_email      text;
  v_body       text;
  v_result     jsonb;
  r            record;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;
  if p_request_id is null then
    raise exception 'MISSING_FIELDS: thiếu mã yêu cầu gia hạn' using errcode = 'FB004';
  end if;

  -- 1. Chống trùng (lần đọc nhanh, đọc lại sau khi khóa ở bước 3)
  select * into e from public.survey_extensions x where x.id = p_request_id;
  if found then
    if e.poster_id <> v_uid or e.survey_id is distinct from p_survey_id then
      raise exception 'MISSING_FIELDS: Mã yêu cầu gia hạn đã dùng cho thao tác khác. Tải lại trang rồi thử lại.' using errcode = 'FB004';
    end if;
    return e.result || jsonb_build_object('duplicate', true);
  end if;

  -- 2. Hồ sơ
  if not exists (select 1 from public.profiles p where p.id = v_uid and p.onboarded_at is not null) then
    raise exception 'PROFILE_INCOMPLETE: cần hoàn tất hồ sơ trước' using errcode = 'FB006';
  end if;

  -- 3. Khóa mọi form của người đăng theo id (như fn_submit_survey: 2 lần gia hạn/gửi duyệt song song không vượt
  --    luật 1 form), rồi đọc lại dòng form (đã khóa nếu là form của người gọi).
  perform 1 from public.surveys x where x.poster_id = v_uid order by x.id for update;

  select * into e from public.survey_extensions x where x.id = p_request_id;
  if found then
    if e.poster_id <> v_uid or e.survey_id is distinct from p_survey_id then
      raise exception 'MISSING_FIELDS: Mã yêu cầu gia hạn đã dùng cho thao tác khác. Tải lại trang rồi thử lại.' using errcode = 'FB004';
    end if;
    return e.result || jsonb_build_object('duplicate', true);
  end if;

  select * into s from public.surveys x where x.id = p_survey_id for update;
  if not found or s.poster_id <> v_uid then
    raise exception 'NOT_OWNER: không tìm thấy form' using errcode = 'FB003';
  end if;
  if s.discarded_at is not null then
    raise exception 'INVALID_STATE: Form này đã bị bỏ nên không gia hạn được.' using errcode = 'FB002';
  end if;
  if s.status not in ('open', 'paused', 'closed') then
    raise exception '%', case s.status
      when 'pending_review' then 'INVALID_STATE: Form đang chờ duyệt nên chưa gia hạn được. Muốn đổi số lượt hay hạn chót, bạn rút form về Nháp để sửa.'
      when 'rejected' then 'INVALID_STATE: Form bị từ chối không gia hạn được.'
      else 'INVALID_STATE: Form chưa được duyệt nên chưa gia hạn được. Bạn sửa số lượt và hạn chót ngay trong form rồi gửi duyệt.'
    end using errcode = 'FB002';
  end if;
  if not coalesce(p_confirm_accepting, false) then
    raise exception 'MISSING_FIELDS: Xác nhận form đang nhận câu trả lời' using errcode = 'FB004';
  end if;

  -- 4. Số lượt thêm và mục tiêu mới
  if p_add_turns is null or p_add_turns < 1 then
    raise exception 'MISSING_FIELDS: Số lượt thêm phải từ 1 trở lên' using errcode = 'FB004';
  end if;
  v_closed := s.status = 'closed';
  v_points := s.points_per_turn;
  select count(*) filter (where t.status = 'accepted'),
         count(*) filter (where (t.status = 'filling' and t.hold_until >= now())
                             or t.status in ('pending_review', 'ops_review', 'disputed')
                             or (t.status = 'rejected' and t.dispute_until > now()))
    into v_accepted, v_inflight
  from public.turns t where t.survey_id = s.id;
  v_new_turns := case when v_closed then v_accepted + v_inflight + p_add_turns
                      else coalesce(s.turns_needed, 0) + p_add_turns end;
  if v_new_turns > 500 then
    raise exception 'MISSING_FIELDS: Mục tiêu mới tối đa 500 lượt (đang tính ra % lượt). Bạn giảm số lượt thêm.', v_new_turns
      using errcode = 'FB004';
  end if;

  -- 5. Hạn chót
  if v_closed then
    if p_deadline is null or p_deadline <= now() then
      raise exception 'MISSING_FIELDS: Chọn hạn chót mới sau thời điểm hiện tại' using errcode = 'FB004';
    end if;
    v_deadline := p_deadline;
  else
    v_deadline := coalesce(p_deadline, s.deadline);
    if s.deadline is not null and v_deadline < s.deadline then
      raise exception 'MISSING_FIELDS: Hạn chót mới không được sớm hơn hạn cũ (% giờ Việt Nam).', public.fn__vn_time(s.deadline)
        using errcode = 'FB004';
    end if;
    if v_deadline is not null and v_deadline <= now() then
      raise exception 'MISSING_FIELDS: Chọn hạn chót mới sau thời điểm hiện tại' using errcode = 'FB004';
    end if;
  end if;
  perform public.fn__check_deadline(v_deadline);

  -- Mô tả: null = giữ nguyên; chuỗi rỗng = xóa mô tả
  if p_objective is null then
    v_objective := s.objective;
  else
    v_objective := nullif(btrim(p_objective), '');
    if char_length(coalesce(v_objective, '')) > 300 then
      raise exception 'MISSING_FIELDS: Mô tả tối đa 300 ký tự' using errcode = 'FB004';
    end if;
  end if;
  v_obj_change := v_objective is distinct from s.objective;

  -- 6. Form đã đóng: luật 1 form, trùng link, lượt chờ quá hạn đối soát
  if v_closed then
    if public.fn__active_survey_count(v_uid, s.id) >= 1 then
      select * into a from public.surveys x
      where x.poster_id = v_uid and x.id <> s.id and x.status in ('pending_review', 'open', 'paused')
      order by x.created_at
      limit 1;
      raise exception 'OPEN_LIMIT_REACHED: Bạn đang có form “%” chờ duyệt, đang mở hoặc tạm dừng. Mỗi tài khoản 1 form một lúc.',
        coalesce(nullif(trim(a.title), ''), 'Chưa đặt tên')
        using errcode = 'FB005', detail = a.id::text;
    end if;

    -- Form khác (của mình hoặc người khác) cùng link đang chạy, hoặc Nháp/Trả về của mình cùng link: chặn như FD1.
    -- p_for_extend = true: bỏ qua nhánh FB029 (có thể còn form đã đóng khác cùng link từ trước).
    perform public.fn__check_form_duplicate(s.id, v_uid, s.form_key, false, true);

    -- Cùng điều kiện v_stale của fn_refresh_survey_status: lượt chờ đối soát quá pause_hours mà người đăng chưa dán
    -- mã kể từ T0 của lượt. Mở lại lúc này thì form tạm dừng ngay.
    select count(*) into v_stale from public.turns t
    where t.survey_id = s.id and t.status = 'pending_review'
      and t.submitted_at < now() - make_interval(hours => public.fn__config('pause_hours'))
      and (s.last_paste_at is null or s.last_paste_at < t.submitted_at);
    if v_stale > 0 then
      raise exception 'RECONCILE_FIRST: Form còn % lượt chờ quá % giờ chưa đối soát. Đối soát trước rồi gia hạn, nếu không form sẽ tạm dừng ngay khi mở lại.',
        v_stale, public.fn__config('pause_hours') using errcode = 'FB030';
    end if;
  end if;

  -- 7. Xu: xu mỗi lượt theo thời lượng đã chốt (không đổi). Thiếu thì không đổi gì, không ghi survey_extensions.
  v_needed := p_add_turns * v_points;
  v_available := public.wallet_available(v_uid);
  if v_available < v_needed then
    return jsonb_build_object('result', 'insufficient_points', 'needed', v_needed, 'available', v_available,
                              'shortfall', v_needed - v_available, 'max_add', floor(v_available::numeric / v_points)::integer);
  end if;

  v_ref := 'survey:' || s.id::text || ':extend:' || p_request_id::text;

  if v_closed then
    -- 8a. Đơn Gói Tăng tốc của đợt trước còn delivering: kết thúc giao lượt (giống bước b của fn__run_boost_orders_core).
    --     Gói cũ không sống lại; tác vụ định kỳ quyết toán đơn khi hết lượt đang chờ.
    update public.boost_orders set status = 'awaiting_settlement', delivery_closed_at = now()
     where survey_id = s.id and status = 'delivering';
    get diagnostics v_orders = row_count;

    -- Quỹ còn phần trống chưa hoàn (ví dụ lượt bị từ chối vừa hết hạn khiếu nại, tác vụ định kỳ chưa chạy): hoàn trước,
    -- giống fn_refresh_survey_status làm với form đã đóng. Nhờ vậy sau khi giữ thêm, quỹ trống đúng bằng
    -- p_add_turns × xu mỗi lượt, khớp mục tiêu mới (số lượt được chấp nhận không vượt mục tiêu).
    if public.fund_free_points(s.id) > 0 then
      perform public.release_from_fund(s.id);
    end if;

    -- 8b. Đã đóng → Tạm dừng (hết quỹ), kèm mục tiêu, hạn chót, mô tả mới
    update public.surveys
       set status = 'paused', paused_reason = 'insufficient_fund', close_reason = null, closed_at = null,
           turns_needed = v_new_turns, deadline = v_deadline, objective = v_objective
     where id = s.id;
  else
    -- 9. Đang mở / Tạm dừng
    update public.surveys
       set turns_needed = v_new_turns, deadline = v_deadline, objective = v_objective
     where id = s.id;
  end if;

  -- 8c / 9. Giữ thêm xu vào quỹ. Ví đổi giữa lúc kiểm tra và lúc giữ (FB001): raise để hủy TOÀN BỘ thay đổi ở trên,
  --         không để form nửa chừng. (Batch B2 đã đổi mã thiếu xu cũ sang FB001 ở mọi hàm, nên chỉ bắt FB001.)
  begin
    v_hold := public.hold_to_fund(s.id, v_needed, v_ref);
  exception when sqlstate 'FB001' then
    raise exception 'INSUFFICIENT_POINTS: Số xu trong ví vừa thay đổi, chưa đủ % xu để gia hạn. Tải lại trang rồi thử lại.', v_needed
      using errcode = 'FB001';
  end;
  v_held := coalesce((v_hold ->> 'held')::integer, 0);

  -- 8d / 9. Mở lại theo luật chung (quỹ đủ, không có lượt chờ quá hạn → Đang mở)
  perform public.fn_refresh_survey_status(s.id);

  select * into a from public.surveys x where x.id = s.id;
  v_result := jsonb_build_object(
    'result', a.status, 'survey_id', a.id, 'turns_needed', a.turns_needed, 'deadline', a.deadline,
    'held', v_held, 'share_slug', a.share_slug, 'paused_reason', a.paused_reason);

  -- 10. Lịch sử gia hạn và nhật ký
  v_est := case when p_estimated_minutes between 1 and 240 then p_estimated_minutes end;
  insert into public.survey_extensions (
    id, survey_id, poster_id, kind, status, add_turns, before_status, before_close_reason, before_turns_needed,
    before_deadline, new_turns_needed, new_deadline, points_per_turn, held, estimated_minutes, objective_changed, result)
  values (
    p_request_id, s.id, v_uid, 'quick', 'applied', p_add_turns, s.status, s.close_reason, s.turns_needed,
    s.deadline, v_new_turns, v_deadline, v_points, v_held, v_est, v_obj_change, v_result);

  insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
  values (v_uid, 'survey_extend', 'survey', s.id, 'Người đăng gia hạn form',
          jsonb_build_object(
            'request_id', p_request_id, 'reference', v_ref,
            'before', jsonb_build_object('status', s.status, 'close_reason', s.close_reason, 'turns_needed', s.turns_needed,
                                         'deadline', s.deadline, 'accepted', v_accepted, 'inflight', v_inflight),
            'after', jsonb_build_object('status', a.status, 'paused_reason', a.paused_reason, 'turns_needed', a.turns_needed,
                                        'deadline', a.deadline),
            'add_turns', p_add_turns, 'points_per_turn', v_points, 'held', v_held, 'hold', v_hold,
            'objective_changed', v_obj_change, 'estimated_minutes', v_est, 'boost_orders_closed', v_orders));

  -- 11. Báo quản trị (không chặn việc chính). Mọi người quản trị trừ người đăng.
  begin
    v_title := coalesce(nullif(btrim(a.title), ''), 'Form không có tiêu đề');
    select p.email into v_email from public.profiles p where p.id = v_uid;
    v_body := format('“%s” của %s vừa gia hạn thêm %s lượt, hạn %s.',
                     v_title, coalesce(v_email, 'người đăng'), p_add_turns,
                     coalesce(public.fn__vn_time(v_deadline), 'không đổi'));
    -- Ước tính lúc gia hạn rơi vào bậc xu cao hơn thời lượng đã chốt (Ngắn ≤ 5, Vừa ≤ 10, Dài)
    if v_est is not null and (case when v_est <= 5 then 1 when v_est <= 10 then 2 else 3 end) > v_points then
      v_body := v_body || format(' Ước tính lúc gia hạn: %s phút, lúc duyệt: %s phút. Nên mở thử form.', v_est, a.approved_minutes);
    end if;
    for r in
      select p.id from public.profiles p
      where p.is_admin and p.id <> v_uid
      order by p.id
    loop
      perform public.fn__notify(r.id, 'admin_survey_extended', 'Form vừa gia hạn', v_body, '/admin',
        'admin:survey:' || s.id::text || ':extend:' || p_request_id::text || ':' || r.id::text);
    end loop;
  exception when others then
    raise warning 'fn_extend_survey notify %: % %', s.id, sqlstate, sqlerrm;
  end;

  -- 12. Kết quả
  return v_result;
end;
$$;


-- ============================================================================
-- Phần 7. fn_my_surveys
-- ============================================================================
-- Chép từ 20261209130000_fd1_duplicate_form_guard.sql (bản mới nhất). Thêm (không lộ gì của người điền):
--   points_per_turn  xu mỗi lượt theo thời lượng đã chốt (null khi chưa duyệt)
--   inflight         số lượt đang giữ suất (cùng tập với fn_extend_survey, gồm cả lượt Paid)
--   opened_at, closed_at
--   extensions       số lần gia hạn
--   stale_pending    số lượt chờ đối soát quá pause_hours mà chưa dán mã (trang gia hạn chặn sớm, FB030)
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
           s.google_form_id is not null as form_connected, s.form_connected_at, s.form_synced_at, s.form_sync_error,
           s.fill_mode, s.relay_form_id,
           (select count(*) from public.turns t where t.survey_id = s.id and t.status = 'accepted') as accepted,
           (select count(*) from public.turns t where t.survey_id = s.id and t.status = 'pending_review') as pending,
           (select coalesce(sum(fa.points_remaining), 0) from public.fund_allocations fa
             where fa.survey_id = s.id) as fund,
           -- Batch GH1
           s.points_per_turn,
           (select count(*) from public.turns t
             where t.survey_id = s.id
               and (   (t.status = 'filling' and t.hold_until >= now())
                    or t.status in ('pending_review', 'ops_review', 'disputed')
                    or (t.status = 'rejected' and t.dispute_until > now()))) as inflight,
           s.opened_at,
           s.closed_at,
           (select count(*) from public.survey_extensions se
             where se.survey_id = s.id and se.status = 'applied') as extensions,
           (select count(*) from public.turns t
             where t.survey_id = s.id and t.status = 'pending_review'
               and t.submitted_at < now() - make_interval(hours => public.fn__config('pause_hours'))
               and (s.last_paste_at is null or s.last_paste_at < t.submitted_at)) as stale_pending
    from public.surveys s
    where s.poster_id = auth.uid()
      and s.discarded_at is null
  ) x;
$$;


-- ============================================================================
-- Phần 8. Quyền
-- ============================================================================
-- fn__form_keys: hàm thuần, không đọc bảng. Cần execute cho authenticated vì cột sinh form_keys được tính bằng quyền
-- người ghi (người đăng vẫn ghi thẳng form_url của form Nháp/Trả về qua grant theo cột). Giống FD1 làm với fn__form_key.
revoke all on function public.fn__form_keys(text, text, text) from public, anon, authenticated;
grant execute on function public.fn__form_keys(text, text, text) to authenticated;
-- Hàm nội bộ: không cấp cho client
revoke all on function public.fn__check_form_duplicate(uuid, uuid, text, boolean, boolean) from public, anon, authenticated;
revoke all on function public.fn__filled_before(uuid, uuid) from public, anon, authenticated;
revoke all on function public.fn__eligible_for(uuid, uuid) from public, anon, authenticated;
-- Hàm chép lại: ghi lại quyền y như bản cũ cho rõ (create or replace không đổi quyền)
revoke all on function public.fn_my_duplicate_form(text, uuid, text) from public, anon, authenticated;
grant execute on function public.fn_my_duplicate_form(text, uuid, text) to authenticated;
revoke all on function public.fn_admin_list_surveys() from public, anon, authenticated;
grant execute on function public.fn_admin_list_surveys() to authenticated;
revoke all on function public.fn_my_surveys() from public, anon, authenticated;
grant execute on function public.fn_my_surveys() to authenticated;
-- fn_list_surveys_for_me: giữ nguyên quyền đang có (create or replace không đổi quyền).
-- Hàm mới cho người đăng
revoke all on function public.fn_set_survey_public_id(uuid, text) from public, anon, authenticated;
grant execute on function public.fn_set_survey_public_id(uuid, text) to authenticated;
revoke all on function public.fn_extend_survey(uuid, uuid, integer, timestamptz, text, boolean, integer)
  from public, anon, authenticated;
grant execute on function public.fn_extend_survey(uuid, uuid, integer, timestamptz, text, boolean, integer) to authenticated;
