-- Batch FD1 · 09/12/2026 · Chặn form trùng link (mã form), cho bỏ form Nháp/Trả về, chặn điền lại ở đợt sau.
--
-- Ca thật 09/12: form A bị trả về, người đăng tạo form B cùng link ở Nháp rồi gửi duyệt B. Luật 1 form chỉ đếm
-- form Chờ duyệt/Đang mở/Tạm dừng nên B lọt; sau đó A và B thành 2 đợt trùng nhau.
--
-- Phần 1. fn__form_key: mã form từ link (không so chuỗi link nguyên văn).
-- Phần 2. Cột surveys.form_key (cột sinh, stored) và surveys.discarded_at, kèm index.
-- Phần 3. Hàm phụ: fn__check_form_duplicate (chặn trùng, có khóa theo mã form), fn__filled_before.
-- Phần 4. fn_submit_survey, fn_review_survey: kiểm tra trùng trước luật 1 form.
-- Phần 5. fn_save_survey_draft, fn_my_surveys: form đã bỏ.
-- Phần 6. fn_list_surveys_for_me, fn_start_turn, fn_get_survey_by_slug: người đã điền đợt trước.
-- Phần 7. fn_admin_list_surveys: lý do filled_before, form trùng, form đã bỏ.
-- Phần 8. Hàm mới cho người đăng: fn_discard_survey, fn_my_duplicate_form.
-- Phần 9. Quyền.
-- Phần 10. Câu select (comment sẵn, không chạy) để nhóm xem các nhóm form trùng hiện có.
--
-- Mã lỗi mới (lib/errors.ts):
--   FB025 DUPLICATE_ACTIVE  trùng mã form với form khác của chính mình đang Chờ duyệt/Đang mở/Tạm dừng
--   FB026 DUPLICATE_DRAFT   trùng mã form với form khác của chính mình đang Nháp/Trả về (chưa bỏ)
--   FB027 DUPLICATE_OTHER   mã form đang được tài khoản khác đăng (Chờ duyệt/Đang mở/Tạm dừng)
--   FB028 FILLED_BEFORE     người điền đã có câu trả lời ở một đợt trước của cùng người đăng, cùng mã form
-- FB025 và FB026 trả id form trùng ở "detail" của lỗi (PostgREST trả về trường "details") để giao diện hiện nút
-- "Mở form cũ". FB027 không trả gì về form của người kia.
--
-- Dữ liệu cũ: migration không sửa hay bỏ form nào. Chạy lại nhiều lần không lỗi.


-- ============================================================================
-- Phần 1. Mã form
-- ============================================================================
-- Quy tắc:
--   có relay_form_id                                   → 'g:'  || relay_form_id (mã công khai /d/e/<id>)
--   docs.google.com/forms/[u/N/]d/e/<id>/…              → 'g:'  || <id>
--   docs.google.com/forms/[u/N/]d/<id>/… (link sửa)     → 'ge:' || <id>
--   forms.gle/<code>                                     → 's:'  || lower(<code>)
--   nền tảng khác                                        → 'u:'  || host viết thường, bỏ www. || path bỏ / cuối
--   link trống                                           → null (mọi so sánh trùng bỏ qua null)
-- Query (?…) và # bị bỏ trước khi so.
-- GIỚI HẠN đã biết:
--   * Link sửa /d/<id>/edit và link công khai /d/e/<id>/viewform của CÙNG một Google Form cho 2 mã khác nhau
--     ('ge:' và 'g:'): Google không cho suy ra mã này từ mã kia nếu không gọi Google.
--   * forms.gle/<code> là link rút gọn: cùng form có thể có nhiều mã rút gọn, và database không mở link ra được.
--     Form điền trong Fillback (relay) không bị giới hạn này vì dùng relay_form_id đọc được từ form thật.
--   * Nền tảng khác: so host + path, nên 2 link khác path của cùng một form (nếu nền tảng cho phép) vẫn khác mã.
-- Hàm immutable vì dùng trong cột sinh. Đổi quy tắc sau này thì phải tính lại cột (update ... set form_url = form_url).
create or replace function public.fn__form_key(p_form_url text, p_relay_form_id text)
returns text language plpgsql immutable security definer set search_path = '' as $$
declare
  v_id   text := btrim(coalesce(p_relay_form_id, ''));
  v_url  text := btrim(coalesce(p_form_url, ''));
  m      text[];
  v_host text;
  v_path text;
begin
  if v_id <> '' then
    return 'g:' || v_id;
  end if;
  if v_url = '' then
    return null;
  end if;
  -- Bỏ # rồi bỏ query
  v_url := split_part(split_part(v_url, '#', 1), '?', 1);

  m := regexp_match(v_url, '^https?://(?:www\.)?docs\.google\.com/forms/(?:u/[0-9]+/)?d/e/([A-Za-z0-9_-]+)', 'i');
  if m is not null then
    return 'g:' || m[1];
  end if;
  m := regexp_match(v_url, '^https?://(?:www\.)?docs\.google\.com/forms/(?:u/[0-9]+/)?d/([A-Za-z0-9_-]+)', 'i');
  if m is not null then
    return 'ge:' || m[1];
  end if;
  m := regexp_match(v_url, '^https?://(?:www\.)?forms\.gle/([A-Za-z0-9_-]+)', 'i');
  if m is not null then
    return 's:' || lower(m[1]);
  end if;

  m := regexp_match(v_url, '^[A-Za-z][A-Za-z0-9+.-]*://([^/]+)(/.*)?$');
  if m is null then
    return 'u:' || lower(v_url);
  end if;
  v_host := lower(regexp_replace(m[1], '^.*@', ''));   -- bỏ phần user@ nếu có
  v_host := regexp_replace(v_host, '^www\.', '');
  v_path := regexp_replace(coalesce(m[2], ''), '/+$', '');
  return 'u:' || v_host || v_path;
end;
$$;


-- ============================================================================
-- Phần 2. Cột mới
-- ============================================================================
-- form_key: cột sinh, tự tính lại mỗi khi form_url hoặc relay_form_id đổi. Chỉ chủ form đọc được qua RLS
-- (policy surveys_select_own); kiểm tra trùng với form người khác đi qua hàm security definer.
alter table public.surveys
  add column if not exists form_key text generated always as (public.fn__form_key(form_url, relay_form_id)) stored;
-- discarded_at: người đăng đã bỏ form Nháp/Trả về. Không xóa dòng.
alter table public.surveys add column if not exists discarded_at timestamptz;

create index if not exists surveys_poster_form_key on public.surveys (poster_id, form_key) where form_key is not null;
create index if not exists surveys_form_key on public.surveys (form_key) where form_key is not null;


-- ============================================================================
-- Phần 3. Hàm phụ
-- ============================================================================
-- Chặn trùng mã form. Gọi trong fn_submit_survey (p_review = false) và fn_review_survey (p_review = true).
-- Khóa pg_advisory_xact_lock theo mã form trước khi kiểm tra: 2 người gửi duyệt cùng một link cùng lúc thì
-- người sau chờ người trước xong giao dịch rồi mới kiểm tra, nên không lọt cả hai.
-- Form đã bỏ (discarded_at) không tính. Form Đã đóng hoặc Bị từ chối không chặn.
create or replace function public.fn__check_form_duplicate(
  p_survey_id uuid, p_poster uuid, p_key text, p_review boolean default false)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare
  d       public.surveys%rowtype;
  v_title text;
  v_state text;
begin
  if p_key is null then
    return;
  end if;
  perform pg_advisory_xact_lock(hashtext('fd1:form_key:' || p_key));

  -- (1) Form khác của chính người đăng đang Chờ duyệt / Đang mở / Tạm dừng
  select * into d from public.surveys x
  where x.poster_id = p_poster and x.form_key = p_key and x.id <> p_survey_id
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

  -- (2) Form khác của chính người đăng đang Nháp / Trả về, chưa bỏ. Chỉ chặn lúc gửi duyệt:
  --     lúc duyệt, form Nháp/Trả về kia không thành đợt thứ hai được vì chính nó sẽ bị chặn ở (1) khi gửi duyệt.
  if not p_review then
    select * into d from public.surveys x
    where x.poster_id = p_poster and x.form_key = p_key and x.id <> p_survey_id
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

  -- (3) Tài khoản khác đang đăng cùng mã form. Người đăng không được biết tiêu đề, email hay id form kia.
  select * into d from public.surveys x
  where x.poster_id <> p_poster and x.form_key = p_key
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

-- Người dùng đã có câu trả lời về form gốc ở một đợt trước (form khác, cùng người đăng, cùng mã form).
-- Tập trạng thái tính là "câu trả lời đã tới form gốc":
--   pending_review, accepted, rejected, ops_review, disputed và có submitted_at: người điền đã báo gửi
--   (form ngoài) hoặc Fillback đã gửi thành công tới Google (relay, fn_plugin_submit).
-- Không tính:
--   filling, hold_expired: chỉ bắt đầu rồi hết giờ giữ chỗ, chưa gửi gì.
--   lượt relay trượt câu bẫy (reject_reason = attention_check_failed, decided_by = auto_check): route
--   /api/form/relay gọi fn_relay_trap_failed và KHÔNG gửi câu trả lời về Google, nên Sheet không có người này.
-- Lượt bị từ chối vì "mã không có trong bảng phản hồi" vẫn tính: người điền đã báo gửi, database không biết
-- câu trả lời có tới form hay không, chọn hướng chặn để Sheet không trùng người.
create or replace function public.fn__filled_before(p_user uuid, p_survey_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_user is not null and exists (
    select 1
    from public.surveys s
    join public.surveys o on o.poster_id = s.poster_id and o.form_key = s.form_key and o.id <> s.id
    join public.turns t on t.survey_id = o.id and t.filler_id = p_user
    where s.id = p_survey_id
      and s.form_key is not null
      and t.submitted_at is not null
      and t.status in ('pending_review', 'accepted', 'rejected', 'ops_review', 'disputed')
      and not (t.reject_reason is not distinct from 'attention_check_failed'::public.reject_reason
               and t.decided_by is not distinct from 'auto_check'::public.decision_source)
  );
$$;


-- ============================================================================
-- Phần 4. Gửi duyệt và duyệt
-- ============================================================================
-- fn_submit_survey: chép từ 20261204090000_a1_survey_rules.sql (bản mới nhất), đổi PT0xx thành FB0xx như
-- Batch B2. Thêm: (a) từ chối form đã bỏ; (b) kiểm tra trùng mã form (fn__check_form_duplicate) trước luật 1 form.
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
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;

  if not exists (select 1 from public.profiles p where p.id = v_uid and p.onboarded_at is not null) then
    raise exception 'PROFILE_INCOMPLETE: cần hoàn tất hồ sơ trước khi gửi duyệt' using errcode = 'FB006';
  end if;

  -- Khóa mọi bài của người gọi theo id (mục 0.1) để 2 lần gửi song song không vượt giới hạn số bài
  perform 1 from public.surveys x where x.poster_id = v_uid order by x.id for update;

  select * into s from public.surveys x where x.id = p_survey_id;
  if not found or s.poster_id <> v_uid then
    raise exception 'NOT_OWNER: không tìm thấy bài' using errcode = 'FB003';
  end if;

  if s.status not in ('draft', 'returned') then
    raise exception 'INVALID_STATE: bài đang ở trạng thái %', s.status using errcode = 'FB002';
  end if;

  -- FD1: form đã bỏ không gửi duyệt được
  if s.discarded_at is not null then
    raise exception 'INVALID_STATE: Form này đã bị bỏ. Bạn tạo form mới nếu muốn đăng lại.' using errcode = 'FB002';
  end if;

  -- Trường bắt buộc
  if s.form_url is null
     or s.title is null or length(trim(s.title)) = 0
     or s.declared_minutes is null or s.turns_needed is null or s.deadline is null then
    raise exception 'MISSING_FIELDS: thiếu link form, tiêu đề, thời lượng, số lượt hoặc hạn chót'
      using errcode = 'FB004';
  end if;
  -- Điền trên Fillback cần mã form. Mở form ngoài (Google Form không điền trong app được, MS Forms, Tally…):
  -- có link điền sẵn thì mã tự điền, không có thì người điền dán mã vào câu "Mã Fillback".
  if s.fill_mode = 'relay' and s.relay_form_id is null then
    raise exception 'MISSING_FIELDS: chưa đọc được Google Form để điền trên Fillback' using errcode = 'FB004';
  end if;

  if s.deadline <= now() then
    raise exception 'MISSING_FIELDS: hạn chót phải sau thời điểm hiện tại' using errcode = 'FB004';
  end if;
  -- Form lưu trước khi có mốc này vẫn có thể mang hạn chót quá mốc
  perform public.fn__check_deadline(s.deadline);

  if not s.ack_72h_rule then
    raise exception 'MISSING_FIELDS: cần xác nhận đã hiểu quy tắc 72 giờ' using errcode = 'FB004';
  end if;

  -- Câu sàng lọc không bắt buộc, tối đa 2 câu; mỗi câu có id, nội dung và pass_answer kiểu true/false
  v_n_q := jsonb_array_length(coalesce(s.screening_questions, '[]'::jsonb));
  if v_n_q > 2 then
    raise exception 'MISSING_FIELDS: tối đa 2 câu sàng lọc' using errcode = 'FB004';
  end if;
  for v_q in select q from jsonb_array_elements(s.screening_questions) q loop
    if jsonb_typeof(v_q) <> 'object'
       or coalesce(length(trim(v_q ->> 'id')), 0) = 0
       or coalesce(length(trim(v_q ->> 'text')), 0) = 0
       or jsonb_typeof(v_q -> 'pass_answer') is distinct from 'boolean' then
      raise exception 'MISSING_FIELDS: câu sàng lọc phải có id, nội dung và đáp án đạt' using errcode = 'FB004';
    end if;
  end loop;
  if (select count(distinct q ->> 'id') from jsonb_array_elements(s.screening_questions) q) <> v_n_q then
    raise exception 'MISSING_FIELDS: id câu sàng lọc bị trùng' using errcode = 'FB004';
  end if;

  -- Tiêu chí đối tượng: chỉ 3 khóa, dạng mảng, mã phải có trong danh mục
  if exists (select 1 from jsonb_each(s.target_criteria) e
             where e.key not in ('schools', 'years', 'major_groups')
                or jsonb_typeof(e.value) <> 'array') then
    raise exception 'MISSING_FIELDS: tiêu chí đối tượng chỉ gồm schools, years, major_groups dạng mảng'
      using errcode = 'FB004';
  end if;

  select string_agg(v, ', ') into v_bad
  from jsonb_array_elements_text(coalesce(s.target_criteria -> 'schools', '[]'::jsonb)) v
  where not exists (select 1 from public.schools c where c.code = v and c.is_active);
  if v_bad is not null then
    raise exception 'MISSING_FIELDS: mã trường không có trong danh mục: %', v_bad using errcode = 'FB004';
  end if;

  select string_agg(v, ', ') into v_bad
  from jsonb_array_elements_text(coalesce(s.target_criteria -> 'major_groups', '[]'::jsonb)) v
  where not exists (select 1 from public.major_groups c where c.code = v and c.is_active);
  if v_bad is not null then
    raise exception 'MISSING_FIELDS: mã nhóm ngành không có trong danh mục: %', v_bad using errcode = 'FB004';
  end if;

  select string_agg(y::text, ', ') into v_bad
  from jsonb_array_elements(coalesce(s.target_criteria -> 'years', '[]'::jsonb)) y
  where y::text !~ '^[1-5]$';
  if v_bad is not null then
    raise exception 'MISSING_FIELDS: năm học phải từ 1 đến 5: %', v_bad using errcode = 'FB004';
  end if;

  -- FD1: trùng mã form (form của mình hoặc của người khác). Đặt trước luật 1 form để người đăng thấy đúng lý do.
  perform public.fn__check_form_duplicate(s.id, v_uid, s.form_key, false);

  -- Mỗi tài khoản 1 form chờ duyệt, đang mở hoặc tạm dừng; có Gói Tăng tốc cũng vậy
  v_active := public.fn__active_survey_count(v_uid);
  if v_active >= 1 then
    raise exception 'OPEN_LIMIT_REACHED: Mỗi tài khoản chỉ có 1 form chờ duyệt, đang mở hoặc tạm dừng. Đóng form đó hoặc chờ form kết thúc rồi gửi form mới.'
      using errcode = 'FB005';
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


-- fn_review_survey: chép từ 20261204090000_a1_survey_rules.sql (bản mới nhất), đổi PT0xx thành FB0xx như
-- Batch B2. Thêm: khi duyệt (approve), kiểm tra trùng mã form trước luật 1 form. Trả về và từ chối không kiểm tra.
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
    raise exception 'NOT_ADMIN: chỉ nhóm vận hành được duyệt bài' using errcode = 'FB015';
  end if;

  -- (0) Khóa dòng bài, kiểm tra trạng thái
  select * into s from public.surveys x where x.id = p_survey_id for update;
  if not found then
    raise exception 'INVALID_STATE: không tìm thấy bài' using errcode = 'FB002';
  end if;
  if v_actor is not null and s.poster_id = v_actor then
    raise exception 'SELF_REVIEW: không duyệt bài của chính mình' using errcode = 'FB016';
  end if;
  if s.status <> 'pending_review' then
    raise exception 'INVALID_STATE: bài đang ở trạng thái %', s.status using errcode = 'FB002';
  end if;

  -- Trả về hoặc từ chối: bắt buộc có lý do
  if v_decision in ('return', 'reject') then
    if p_reason is null or length(trim(p_reason)) = 0 then
      raise exception 'MISSING_FIELDS: trả về hoặc từ chối phải ghi lý do' using errcode = 'FB004';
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
    raise exception 'MISSING_FIELDS: p_decision chỉ nhận approve, return, reject' using errcode = 'FB004';
  end if;
  if p_approved_minutes is null or p_approved_minutes not between 3 and 15 then
    raise exception 'MISSING_FIELDS: thời lượng chốt phải từ 3 đến 15 phút' using errcode = 'FB004';
  end if;

  -- Hạn chót quá mốc (form gửi trước khi có mốc): trả về cho người đăng sửa
  perform public.fn__check_deadline(s.deadline);

  -- FD1: trùng mã form phát sinh sau lúc gửi duyệt (dữ liệu cũ, form khác vừa được mở): không mở đợt trùng
  perform public.fn__check_form_duplicate(s.id, s.poster_id, s.form_key, true);

  -- Dữ liệu cũ có thể còn form khác đang chiếm chỗ: không mở thêm form thứ hai
  if public.fn__active_survey_count(s.poster_id, s.id) >= 1 then
    raise exception 'OPEN_LIMIT_REACHED: chủ form đang có form khác chờ duyệt, đang mở hoặc tạm dừng; trả về form này'
      using errcode = 'FB005';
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
    -- (3) Giữ trước vào quỹ; ví có thể đổi giữa lúc kiểm tra và lúc giữ nên vẫn bắt FB001
    begin
      v_hold := public.hold_to_fund(s.id, v_needed, 'survey:' || s.id::text || ':open');
    exception when sqlstate 'FB001' then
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
  exception when sqlstate 'FB019' then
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


-- ============================================================================
-- Phần 5. Form đã bỏ trong các hàm của người đăng
-- ============================================================================
-- fn_save_survey_draft: chép từ 20261130030000_poster_core.sql (bản mới nhất), đổi PT0xx thành FB0xx như
-- Batch B2. Thêm: từ chối form đã bỏ.
create or replace function public.fn_save_survey_draft(p_survey_id uuid, p_fields jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_id  uuid;
  s     public.surveys%rowtype;
  f     jsonb := coalesce(p_fields, '{}'::jsonb);
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;

  if p_survey_id is null then
    insert into public.surveys (poster_id) values (v_uid) returning id into v_id;
  else
    select * into s from public.surveys x where x.id = p_survey_id for update;
    if not found or s.poster_id <> v_uid then
      raise exception 'NOT_OWNER: không tìm thấy bài' using errcode = 'FB003';
    end if;
    if s.status not in ('draft', 'returned') then
      raise exception 'INVALID_STATE: chỉ sửa được bài Nháp hoặc Trả về' using errcode = 'FB002';
    end if;
    -- FD1: form đã bỏ không sửa được
    if s.discarded_at is not null then
      raise exception 'INVALID_STATE: Form này đã bị bỏ. Bạn tạo form mới nếu muốn đăng lại.' using errcode = 'FB002';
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

-- fn_my_surveys: chép từ 20261203100000_growth_features.sql (bản mới nhất, không có mã lỗi). Thêm: bỏ form đã bỏ.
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
             where fa.survey_id = s.id) as fund
    from public.surveys s
    where s.poster_id = auth.uid()
      and s.discarded_at is null
  ) x;
$$;


-- ============================================================================
-- Phần 6. Người đã điền đợt trước
-- ============================================================================
-- fn_list_surveys_for_me: chép từ 20261207090000_b1a_paid_turns.sql (bản mới nhất, không có mã lỗi).
-- Thêm: không hiện form mà người này đã điền ở một đợt trước (fn__filled_before).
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

-- fn_start_turn: chép từ 20261207090000_b1a_paid_turns.sql (bản mới nhất, đã dùng FB0xx).
-- Thêm: chặn người đã điền ở một đợt trước (FB028). Đặt sau phần lượt đang có, để lượt đang điền dở
-- của chính đợt này vẫn mở lại được như cũ.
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
  v_order    uuid;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;

  select * into v_p from public.profiles where id = v_uid;
  if not found or v_p.onboarded_at is null then
    raise exception 'PROFILE_INCOMPLETE: cần hoàn tất hồ sơ trước' using errcode = 'FB006';
  end if;

  -- Khóa 1: dòng bài
  select * into v_s from public.surveys where id = p_survey_id for update;
  if not found then
    raise exception 'NOT_OWNER: không tìm thấy bài' using errcode = 'FB003';
  end if;
  if v_s.status <> 'open' or (v_s.deadline is not null and v_s.deadline <= now()) then
    raise exception 'SURVEY_NOT_OPEN: bài đang tạm dừng hoặc đã đóng' using errcode = 'FB007';
  end if;
  if v_s.poster_id = v_uid then
    raise exception 'OWN_SURVEY: không điền bài của chính mình' using errcode = 'FB008';
  end if;
  if exists (select 1 from unnest(v_s.excluded_emails) e where lower(trim(e)) = lower(v_p.email)) then
    raise exception 'EXCLUDED_MEMBER: thành viên nhóm không điền bài của nhóm' using errcode = 'FB009';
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
      if not public.fn__turn_slot_ok(v_t.id) then
        raise exception 'FUND_EXHAUSTED: bài vừa hết lượt' using errcode = 'FB012';
      end if;
      update public.turns
         set status = 'filling', hold_until = now() + v_hold
       where id = v_t.id
      returning * into v_t;
      perform public.fn_refresh_survey_status(p_survey_id);
      return jsonb_build_object('result', 'resumed', 'turn_id', v_t.id, 'code', v_t.code,
        'form_url', replace(v_url, 'CQCLCODE', v_t.code), 'hold_until', v_t.hold_until, 'points', v_t.points);
    end if;
    raise exception 'ALREADY_TAKEN: đã tham gia bài này' using errcode = 'FB010';
  end if;

  -- FD1: đã có câu trả lời về form gốc ở một đợt trước của cùng người đăng
  if public.fn__filled_before(v_uid, p_survey_id) then
    raise exception 'FILLED_BEFORE: Bạn đã điền form này ở một đợt trước nên không điền lại được.' using errcode = 'FB028';
  end if;

  -- Hồ sơ phải khớp tiêu chí đối tượng (khóa thiếu hoặc mảng rỗng = không giới hạn)
  v_crit := v_s.target_criteria;
  if (jsonb_array_length(coalesce(v_crit -> 'schools', '[]'::jsonb)) > 0
        and not (v_crit -> 'schools') ? v_p.school)
     or (jsonb_array_length(coalesce(v_crit -> 'years', '[]'::jsonb)) > 0
        and not (v_crit -> 'years') @> to_jsonb(v_p.year_of_study::integer))
     or (jsonb_array_length(coalesce(v_crit -> 'major_groups', '[]'::jsonb)) > 0
        and not (v_crit -> 'major_groups') ? v_p.major_group) then
    raise exception 'CRITERIA_MISMATCH: hồ sơ chưa khớp tiêu chí của bài' using errcode = 'FB018';
  end if;

  -- Câu sàng lọc: đã trả lời trước đó thì dùng lại kết quả, không hỏi lại
  select r.passed into v_prior from public.screening_results r
  where r.survey_id = p_survey_id and r.user_id = v_uid;
  if found then
    if not v_prior then
      raise exception 'SCREENED_OUT: chưa phù hợp với tiêu chí của bài' using errcode = 'FB011';
    end if;
  elsif jsonb_array_length(v_s.screening_questions) > 0 then
    for v_q in select value from jsonb_array_elements(v_s.screening_questions) loop
      v_ans := coalesce(p_answers, '{}'::jsonb) -> (v_q ->> 'id');
      if v_ans is null or jsonb_typeof(v_ans) <> 'boolean' then
        raise exception 'MISSING_FIELDS: thiếu câu trả lời cho câu sàng lọc %', v_q ->> 'id'
          using errcode = 'FB004';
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

  -- Batch B1a: dùng suất Paid trước (đơn đang giao còn suất), hết suất Paid mới dùng quỹ Free
  v_order := public.fn__pick_paid_order(p_survey_id);
  if v_order is null and public.fund_free_points(p_survey_id) < v_points then
    raise exception 'FUND_EXHAUSTED: bài vừa hết lượt' using errcode = 'FB012';
  end if;

  -- Mã ngẫu nhiên, không trùng trong bài (đang khóa dòng bài nên không ai chèn song song)
  loop
    v_code := public.fn_gen_turn_code();
    exit when not exists (select 1 from public.turns t where t.survey_id = p_survey_id and t.code = v_code);
    v_tries := v_tries + 1;
    if v_tries >= 20 then
      raise exception 'INVALID_STATE: không sinh được mã lượt' using errcode = 'FB002';
    end if;
  end loop;

  insert into public.turns (survey_id, filler_id, code, status, points, hold_until, source, order_id)
  values (p_survey_id, v_uid, v_code, 'filling', v_points, now() + v_hold,
          case when v_order is null then 'free' else 'paid' end, v_order)
  returning * into v_t;

  perform public.fn_refresh_survey_status(p_survey_id);

  return jsonb_build_object('result', 'started', 'turn_id', v_t.id, 'code', v_t.code,
    'form_url', replace(v_url, 'CQCLCODE', v_t.code), 'hold_until', v_t.hold_until, 'points', v_t.points);
end;
$$;

-- fn_get_survey_by_slug: chép từ 20261207090000_b1a_paid_turns.sql (bản mới nhất, không có mã lỗi).
-- Thêm: filled_before (chỉ nói về chính người đang xem, không lộ gì của người khác).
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
    'fill_mode', s.fill_mode,
    'allowed_reject_reasons', to_jsonb(s.allowed_reject_reasons),
    'screening_questions', (select coalesce(jsonb_agg(jsonb_build_object('id', q ->> 'id', 'text', q ->> 'text')), '[]'::jsonb)
                            from jsonb_array_elements(s.screening_questions) q),
    'is_owner', coalesce(auth.uid() = s.poster_id, false),
    'has_slot', s.status = 'open' and (public.fund_free_points(s.id) >= s.points_per_turn
                                       or public.fn__boost_left(s.id) > 0),
    'boosted', s.status = 'open' and public.fn__boost_left(s.id) > 0,
    -- FD1
    'filled_before', coalesce(public.fn__filled_before(auth.uid(), s.id), false));
end;
$$;


-- ============================================================================
-- Phần 7. Danh sách form của quản trị
-- ============================================================================
-- fn_admin_list_surveys: chép từ 20261209090000_ad1_admin_notify_all_forms.sql (bản mới nhất, không có mã lỗi).
-- Thêm:
--   * mismatch 'filled_before': người quản trị đã điền form gốc ở một đợt trước (không hiện trong Khám phá);
--   * discarded_at; form đã bỏ vẫn hiện (cả form Nháp đã bỏ), xếp sau cùng;
--   * duplicates: các form khác cùng mã form (của bất kỳ ai, trừ form đã bỏ): id, tiêu đề, email người đăng, trạng thái.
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
-- Phần 8. Hàm mới cho người đăng
-- ============================================================================
-- Bỏ form Nháp hoặc Trả về. Chỉ chủ form. Đặt discarded_at, không xóa dòng, không đụng ví hay sổ xu
-- (form Nháp/Trả về chưa giữ xu nào vào quỹ). Gọi lại trên form đã bỏ: trả kết quả cũ, không ghi thêm.
create or replace function public.fn_discard_survey(p_survey_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  s     public.surveys%rowtype;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;
  select * into s from public.surveys x where x.id = p_survey_id for update;
  if not found or s.poster_id <> v_uid then
    raise exception 'NOT_OWNER: không tìm thấy form' using errcode = 'FB003';
  end if;
  if s.discarded_at is not null then
    return jsonb_build_object('result', 'discarded', 'discarded_at', s.discarded_at);
  end if;
  if s.status not in ('draft', 'returned') then
    raise exception '%', case s.status
      when 'pending_review' then 'INVALID_STATE: Form đang chờ duyệt nên chưa bỏ được. Bạn rút form về Nháp trước rồi bỏ.'
      when 'open' then 'INVALID_STATE: Form đang mở nên không bỏ được. Bạn đóng form ở trang quản lý form.'
      when 'paused' then 'INVALID_STATE: Form đang tạm dừng nên không bỏ được. Bạn đóng form ở trang quản lý form.'
      else 'INVALID_STATE: Form đã đóng hoặc bị từ chối nên không cần bỏ. Form này không chặn form mới cùng link.'
    end using errcode = 'FB002';
  end if;

  update public.surveys set discarded_at = now() where id = s.id;
  insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
  values (v_uid, 'survey_discard', 'survey', s.id, 'Người đăng bỏ form',
          jsonb_build_object('status', s.status, 'form_key', s.form_key));
  return jsonb_build_object('result', 'discarded', 'discarded_at', now());
end;
$$;

-- Cảnh báo sớm ở trang Đăng form: form đầu tiên CỦA CHÍNH MÌNH cùng mã form ở Nháp, Trả về, Chờ duyệt,
-- Đang mở hoặc Tạm dừng (chưa bỏ), trừ p_exclude. Trả {id, title, status} hoặc null. Chỉ để cảnh báo;
-- chặn thật nằm ở fn_submit_survey. p_relay_form_id: mã /d/e/ đọc được khi bấm Kiểm tra (form forms.gle điền
-- trong Fillback có mã form theo mã này).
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
  -- So cả mã theo link lẫn mã theo relay_form_id: form cũ có thể lưu theo một trong hai cách
  v_keys := array_remove(array[public.fn__form_key(p_form_url, null),
                               public.fn__form_key(p_form_url, p_relay_form_id)], null);
  if coalesce(array_length(v_keys, 1), 0) = 0 then
    return null;
  end if;
  return (
    select jsonb_build_object('id', x.id, 'title', x.title, 'status', x.status)
    from public.surveys x
    where x.poster_id = v_uid
      and x.form_key = any (v_keys)
      and x.id is distinct from p_exclude
      and x.discarded_at is null
      and x.status in ('draft', 'returned', 'pending_review', 'open', 'paused')
    order by (x.status in ('pending_review', 'open', 'paused')) desc, x.created_at desc
    limit 1
  );
end;
$$;


-- ============================================================================
-- Phần 9. Quyền
-- ============================================================================
-- fn__form_key: hàm thuần, không đọc bảng. Cần quyền execute cho authenticated vì cột sinh form_key được tính
-- bằng quyền của người ghi, và người đăng vẫn có quyền ghi thẳng cột form_url của form Nháp/Trả về
-- (grant cột từ 20261127095632_rls_grants.sql). Không có gì để lộ.
revoke all on function public.fn__form_key(text, text) from public, anon, authenticated;
grant execute on function public.fn__form_key(text, text) to authenticated;
revoke all on function public.fn__check_form_duplicate(uuid, uuid, text, boolean) from public, anon, authenticated;
revoke all on function public.fn__filled_before(uuid, uuid) from public, anon, authenticated;
-- Hàm chép lại: giữ nguyên quyền như bản cũ (create or replace không đổi quyền; ghi lại cho rõ)
revoke all on function public.fn_submit_survey(uuid) from public, anon, authenticated;
grant execute on function public.fn_submit_survey(uuid) to authenticated;
revoke all on function public.fn_review_survey(uuid, text, integer, text) from public, anon, authenticated;
revoke all on function public.fn_save_survey_draft(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.fn_save_survey_draft(uuid, jsonb) to authenticated;
revoke all on function public.fn_my_surveys() from public, anon, authenticated;
grant execute on function public.fn_my_surveys() to authenticated;
revoke all on function public.fn_admin_list_surveys() from public, anon, authenticated;
grant execute on function public.fn_admin_list_surveys() to authenticated;
-- fn_list_surveys_for_me, fn_start_turn, fn_get_survey_by_slug: giữ nguyên quyền đang có (create or replace
-- không đổi quyền), không revoke/grant lại ở đây.
-- Hàm mới
revoke all on function public.fn_discard_survey(uuid) from public, anon, authenticated;
grant execute on function public.fn_discard_survey(uuid) to authenticated;
revoke all on function public.fn_my_duplicate_form(text, uuid, text) from public, anon, authenticated;
grant execute on function public.fn_my_duplicate_form(text, uuid, text) to authenticated;


-- ============================================================================
-- Phần 10. Xem các nhóm form trùng hiện có (KHÔNG chạy trong migration; bỏ comment rồi chạy riêng khi cần)
-- ============================================================================
-- select s.form_key,
--        count(*) as so_form,
--        jsonb_agg(jsonb_build_object('id', s.id, 'title', s.title, 'status', s.status, 'poster', p.email,
--                                     'created_at', s.created_at) order by s.created_at) as cac_form
-- from public.surveys s
-- join public.profiles p on p.id = s.poster_id
-- where s.form_key is not null and s.discarded_at is null
-- group by s.form_key
-- having count(*) > 1
-- order by count(*) desc, s.form_key;
