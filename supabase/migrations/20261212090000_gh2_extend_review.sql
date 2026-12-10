-- Batch GH2 · 11/12/2026 · Gia hạn kèm sửa nội dung, cần duyệt lại.
-- Chạy SAU 20261211090000_gh1_extend_survey.sql.
--
-- Ý chính:
--   Yêu cầu gia hạn kèm sửa là MỘT DÒNG RIÊNG trong survey_extensions (kind = 'review', status = 'pending').
--   Form cũ giữ nguyên Đã đóng trong lúc chờ duyệt, không đổi cột nào. Quản trị duyệt thì mới áp thay đổi lên chính
--   form cũ rồi mở lại bằng cùng đường với GH1 (fn__reopen_closed_survey). Không đưa form về Nháp / Chờ duyệt vì:
--     - fn_review_survey sẽ giữ xu cho TOÀN BỘ mục tiêu lần nữa với mã 'survey:<id>:open' đã dùng → trùng mã, quỹ sai;
--     - form có lịch sử lượt mà về Nháp / Trả về thì nút "Bỏ form" có thể giấu mất form đó.
--   Không đổi được: link form, link điền sẵn, cách điền, câu bẫy. Sửa được (cần duyệt): tiêu đề, thời lượng khai báo,
--   tiêu chí đối tượng, câu sàng lọc, có câu kiểm tra chú ý, lý do được từ chối. Không cần duyệt: số lượt thêm,
--   hạn chót, mô tả (như GH1).
--   Hạo chốt 11/12: còn lượt CHƯA QUYẾT (đang điền còn giờ giữ chỗ, chờ đối soát, chờ vận hành) thì không sửa tiêu chí,
--   câu sàng lọc, câu kiểm tra chú ý, lý do từ chối (FB031), vì lượt cũ sẽ bị xét theo bộ mới khi bị từ chối.
--   Yêu cầu đang chờ duyệt tính vào luật 1 form.
--
-- Mã lỗi mới: FB031 (còn lượt chưa quyết nên chưa sửa được nhóm người điền / kiểm soát chất lượng).
-- Thứ tự khóa (contracts 0.1): mọi form của người đăng theo id → dòng yêu cầu → ví (trong hold_to_fund).
-- Không đổi fn_review_survey, fn_submit_survey.


-- ============================================================================
-- Phần 1. survey_extensions: thêm kiểu 'review', trạng thái và cột của yêu cầu cần duyệt
-- ============================================================================
alter table public.survey_extensions drop constraint if exists survey_extensions_kind_check;
alter table public.survey_extensions add constraint survey_extensions_kind_check check (kind in ('quick', 'review'));
alter table public.survey_extensions drop constraint if exists survey_extensions_status_check;
alter table public.survey_extensions add constraint survey_extensions_status_check
  check (status in ('applied', 'pending', 'approved', 'returned', 'rejected', 'cancelled'));

alter table public.survey_extensions
  add column if not exists changes          jsonb not null default '{}'::jsonb,   -- trường được sửa, dạng fn_save_survey_draft
  add column if not exists before           jsonb not null default '{}'::jsonb,   -- giá trị cũ của các trường đó lúc gửi
  add column if not exists declared_minutes integer,                            -- thời lượng khai báo sau khi sửa
  add column if not exists new_objective    text,                               -- mô tả mới (dùng khi objective_changed)
  add column if not exists review_note      text,
  add column if not exists reviewed_by      uuid references public.profiles (id),
  add column if not exists reviewed_at      timestamptz,
  add column if not exists approved_minutes integer;

-- Mỗi form tối đa 1 yêu cầu đang chờ duyệt
create unique index if not exists survey_extensions_one_pending
  on public.survey_extensions (survey_id) where status = 'pending';

-- Loại thông báo mới admin_extension_pending. Danh sách mới nhất ở 20261211090000_gh1_extend_survey.sql.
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
  'admin_survey_extended', 'admin_extension_pending'));


-- ============================================================================
-- Phần 2. Hàm phụ
-- ============================================================================
-- Xu mỗi lượt theo thời lượng: Ngắn ≤ 5 phút = 1, Vừa ≤ 10 phút = 2, Dài = 3. Cùng công thức cột sinh points_per_turn.
create or replace function public.fn__points_for(p_minutes integer)
returns integer language sql immutable security definer set search_path = '' as $$
  select case when p_minutes is null then null
              when p_minutes <= 5 then 1
              when p_minutes <= 10 then 2
              else 3 end;
$$;

-- Lượt chưa quyết của form: đang điền còn giờ giữ chỗ, chờ đối soát, chờ vận hành. Những lượt này còn có thể bị
-- từ chối theo lý do từ chối HIỆN TẠI của form, nên chưa cho sửa nhóm người điền / kiểm soát chất lượng (FB031).
create or replace function public.fn__undecided_turns(p_survey_id uuid)
returns integer language sql stable security definer set search_path = '' as $$
  select count(*)::integer from public.turns t
  where t.survey_id = p_survey_id
    and (   (t.status = 'filling' and t.hold_until >= now())
         or t.status in ('pending_review', 'ops_review'));
$$;

-- Tiêu chí đối tượng dạng chuẩn để so sánh: mỗi khóa là mảng không trùng, đã sắp xếp; bỏ khóa rỗng.
create or replace function public.fn__norm_criteria(p_criteria jsonb)
returns jsonb language sql immutable security definer set search_path = '' as $$
  select coalesce(jsonb_object_agg(x.k, x.v) filter (where x.v is not null), '{}'::jsonb)
  from (
    select k,
           (select jsonb_agg(distinct e order by e)
            from jsonb_array_elements(
                   case when jsonb_typeof(coalesce(p_criteria, '{}'::jsonb) -> k) = 'array'
                        then p_criteria -> k else '[]'::jsonb end) e) as v
    from unnest(array['schools', 'years', 'major_groups']) as k
  ) x;
$$;

-- Câu sàng lọc dạng chuẩn: chỉ id, nội dung (đã cắt khoảng trắng), đáp án đạt; giữ thứ tự.
create or replace function public.fn__norm_screening(p_questions jsonb)
returns jsonb language sql immutable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', btrim(q ->> 'id'), 'text', btrim(q ->> 'text'),
                                               'pass_answer', q -> 'pass_answer') order by o), '[]'::jsonb)
  from jsonb_array_elements(case when jsonb_typeof(p_questions) = 'array' then p_questions else '[]'::jsonb end)
       with ordinality as a(q, o);
$$;

-- Đếm form đang chiếm suất 1 form: chờ duyệt, đang mở, tạm dừng, hoặc có yêu cầu gia hạn đang chờ duyệt (GH2).
-- Chép từ 20261204090000_a1_survey_rules.sql, thêm điều kiện yêu cầu gia hạn.
create or replace function public.fn__active_survey_count(p_user_id uuid, p_except uuid default null)
returns integer language sql stable security definer set search_path = '' as $$
  select count(*)::integer
  from public.surveys x
  where x.poster_id = p_user_id
    and x.id is distinct from p_except
    and (   x.status in ('pending_review', 'open', 'paused')
         or exists (select 1 from public.survey_extensions e where e.survey_id = x.id and e.status = 'pending'));
$$;

-- Kiểm tra và chuẩn hóa phần sửa nội dung của yêu cầu gia hạn. Cùng luật với fn_submit_survey (bản FD1):
-- tiêu đề không trống; thời lượng 3–15 phút; tiêu chí chỉ 3 khóa dạng mảng, mã có trong danh mục, năm 1–5;
-- tối đa 2 câu sàng lọc có id, nội dung, đáp án đạt kiểu true/false, id không trùng.
-- Thêm: chỉ nhận 6 trường sửa được; form có câu bẫy thì không đổi câu kiểm tra chú ý, không bỏ lý do trượt câu kiểm tra.
-- fn_submit_survey không đổi (superprompt GH2 "Không đổi fn_submit_survey"), nên luật được viết lại ở đây.
-- Trả về {changes: chỉ các trường KHÁC giá trị hiện tại (đã chuẩn hóa), before: giá trị hiện tại của các trường đó}.
create or replace function public.fn__extension_changes(p_survey_id uuid, p_changes jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  s          public.surveys%rowtype;
  c          jsonb := coalesce(p_changes, '{}'::jsonb);
  v_out      jsonb := '{}'::jsonb;
  v_before   jsonb := '{}'::jsonb;
  v_bad      text;
  v_title    text;
  v_min      integer;
  v_crit     jsonb;
  v_qs       jsonb;
  v_q        jsonb;
  v_n        integer;
  v_att      boolean;
  v_reasons  text[];
  v_cur      text[];
  v_traps    boolean;
begin
  if jsonb_typeof(c) <> 'object' then
    raise exception 'MISSING_FIELDS: Phần sửa nội dung không đúng dạng' using errcode = 'FB004';
  end if;
  select * into s from public.surveys x where x.id = p_survey_id;
  if not found then
    raise exception 'INVALID_STATE: không tìm thấy form' using errcode = 'FB002';
  end if;

  select string_agg(k, ', ' order by k) into v_bad
  from jsonb_object_keys(c) k
  where k not in ('title', 'declared_minutes', 'target_criteria', 'screening_questions',
                  'has_attention_check', 'allowed_reject_reasons');
  if v_bad is not null then
    raise exception 'MISSING_FIELDS: Không sửa được khi gia hạn: %. Link form, cách điền và câu bẫy giữ nguyên.', v_bad
      using errcode = 'FB004';
  end if;

  v_traps := exists (select 1 from public.survey_traps t
                     where t.survey_id = s.id and jsonb_array_length(t.traps) > 0);

  -- Tiêu đề
  if c ? 'title' then
    v_title := nullif(btrim(coalesce(c ->> 'title', '')), '');
    if v_title is null then
      raise exception 'MISSING_FIELDS: Tiêu đề không được để trống' using errcode = 'FB004';
    end if;
    if char_length(v_title) > 120 then
      raise exception 'MISSING_FIELDS: Tiêu đề tối đa 120 ký tự' using errcode = 'FB004';
    end if;
    if v_title is distinct from s.title then
      v_out := v_out || jsonb_build_object('title', v_title);
      v_before := v_before || jsonb_build_object('title', s.title);
    end if;
  end if;

  -- Thời lượng khai báo
  if c ? 'declared_minutes' then
    if coalesce(c ->> 'declared_minutes', '') !~ '^[0-9]{1,2}$' then
      raise exception 'MISSING_FIELDS: Thời lượng phải là số phút từ 3 đến 15' using errcode = 'FB004';
    end if;
    v_min := (c ->> 'declared_minutes')::integer;
    if v_min not between 3 and 15 then
      raise exception 'MISSING_FIELDS: Thời lượng phải từ 3 đến 15 phút' using errcode = 'FB004';
    end if;
    if v_min is distinct from s.declared_minutes then
      v_out := v_out || jsonb_build_object('declared_minutes', v_min);
      v_before := v_before || jsonb_build_object('declared_minutes', s.declared_minutes);
    end if;
  end if;

  -- Tiêu chí đối tượng
  if c ? 'target_criteria' then
    v_crit := c -> 'target_criteria';
    if jsonb_typeof(v_crit) <> 'object'
       or exists (select 1 from jsonb_each(v_crit) e
                  where e.key not in ('schools', 'years', 'major_groups') or jsonb_typeof(e.value) <> 'array') then
      raise exception 'MISSING_FIELDS: tiêu chí đối tượng chỉ gồm schools, years, major_groups dạng mảng'
        using errcode = 'FB004';
    end if;
    select string_agg(v, ', ') into v_bad
    from jsonb_array_elements_text(coalesce(v_crit -> 'schools', '[]'::jsonb)) v
    where not exists (select 1 from public.schools x where x.code = v and x.is_active);
    if v_bad is not null then
      raise exception 'MISSING_FIELDS: mã trường không có trong danh mục: %', v_bad using errcode = 'FB004';
    end if;
    select string_agg(v, ', ') into v_bad
    from jsonb_array_elements_text(coalesce(v_crit -> 'major_groups', '[]'::jsonb)) v
    where not exists (select 1 from public.major_groups x where x.code = v and x.is_active);
    if v_bad is not null then
      raise exception 'MISSING_FIELDS: mã nhóm ngành không có trong danh mục: %', v_bad using errcode = 'FB004';
    end if;
    select string_agg(y::text, ', ') into v_bad
    from jsonb_array_elements(coalesce(v_crit -> 'years', '[]'::jsonb)) y
    where y::text !~ '^[1-5]$';
    if v_bad is not null then
      raise exception 'MISSING_FIELDS: năm học phải từ 1 đến 5: %', v_bad using errcode = 'FB004';
    end if;
    if public.fn__norm_criteria(v_crit) is distinct from public.fn__norm_criteria(s.target_criteria) then
      v_out := v_out || jsonb_build_object('target_criteria', v_crit);
      v_before := v_before || jsonb_build_object('target_criteria', s.target_criteria);
    end if;
  end if;

  -- Câu sàng lọc
  if c ? 'screening_questions' then
    v_qs := c -> 'screening_questions';
    if jsonb_typeof(v_qs) <> 'array' then
      raise exception 'MISSING_FIELDS: câu sàng lọc phải là danh sách' using errcode = 'FB004';
    end if;
    v_n := jsonb_array_length(v_qs);
    if v_n > 2 then
      raise exception 'MISSING_FIELDS: tối đa 2 câu sàng lọc' using errcode = 'FB004';
    end if;
    for v_q in select q from jsonb_array_elements(v_qs) q loop
      if jsonb_typeof(v_q) <> 'object'
         or coalesce(length(trim(v_q ->> 'id')), 0) = 0
         or coalesce(length(trim(v_q ->> 'text')), 0) = 0
         or jsonb_typeof(v_q -> 'pass_answer') is distinct from 'boolean' then
        raise exception 'MISSING_FIELDS: câu sàng lọc phải có id, nội dung và đáp án đạt' using errcode = 'FB004';
      end if;
    end loop;
    if (select count(distinct q ->> 'id') from jsonb_array_elements(v_qs) q) <> v_n then
      raise exception 'MISSING_FIELDS: id câu sàng lọc bị trùng' using errcode = 'FB004';
    end if;
    v_qs := public.fn__norm_screening(v_qs);
    if v_qs is distinct from public.fn__norm_screening(s.screening_questions) then
      v_out := v_out || jsonb_build_object('screening_questions', v_qs);
      v_before := v_before || jsonb_build_object('screening_questions', s.screening_questions);
    end if;
  end if;

  -- Câu kiểm tra chú ý
  v_att := s.has_attention_check;
  if c ? 'has_attention_check' then
    if jsonb_typeof(c -> 'has_attention_check') is distinct from 'boolean' then
      raise exception 'MISSING_FIELDS: câu kiểm tra chú ý phải là có hoặc không' using errcode = 'FB004';
    end if;
    v_att := (c ->> 'has_attention_check')::boolean;
    if v_att is distinct from s.has_attention_check then
      if v_traps then
        raise exception 'MISSING_FIELDS: Form có câu bẫy nên câu kiểm tra chú ý giữ nguyên khi gia hạn' using errcode = 'FB004';
      end if;
      v_out := v_out || jsonb_build_object('has_attention_check', v_att);
      v_before := v_before || jsonb_build_object('has_attention_check', s.has_attention_check);
    end if;
  end if;

  -- Lý do được từ chối: luôn có code_not_found (như fn_save_survey_draft); không có câu kiểm tra chú ý thì bỏ lý do 3.
  -- Chỉ xét khi người đăng gửi trường này hoặc vừa đổi câu kiểm tra chú ý (dữ liệu cũ lệch không tự sinh thay đổi).
  v_cur := array(select r::text from unnest(s.allowed_reject_reasons) r order by 1);
  if c ? 'allowed_reject_reasons' or v_att is distinct from s.has_attention_check then
    if c ? 'allowed_reject_reasons' then
      if jsonb_typeof(c -> 'allowed_reject_reasons') <> 'array'
         or exists (select 1 from jsonb_array_elements(c -> 'allowed_reject_reasons') r
                    where jsonb_typeof(r) <> 'string'
                       or r #>> '{}' not in ('code_not_found', 'criteria_mismatch', 'attention_check_failed')) then
        raise exception 'MISSING_FIELDS: lý do từ chối chỉ gồm code_not_found, criteria_mismatch, attention_check_failed'
          using errcode = 'FB004';
      end if;
      v_reasons := array(select jsonb_array_elements_text(c -> 'allowed_reject_reasons'));
    else
      v_reasons := v_cur;
    end if;
    v_reasons := array(
      select distinct r from unnest(array['code_not_found'] || v_reasons) r
      where r <> 'attention_check_failed' or v_att
      order by 1);
    if v_traps and not ('attention_check_failed' = any (v_reasons)) then
      raise exception 'MISSING_FIELDS: Form có câu bẫy nên lý do trượt câu kiểm tra chú ý giữ nguyên' using errcode = 'FB004';
    end if;
    if v_reasons is distinct from v_cur then
      v_out := v_out || jsonb_build_object('allowed_reject_reasons', to_jsonb(v_reasons));
      v_before := v_before || jsonb_build_object('allowed_reject_reasons', to_jsonb(v_cur));
    end if;
  end if;

  return jsonb_build_object('changes', v_out, 'before', v_before);
end;
$$;


-- ============================================================================
-- Phần 3. fn__reopen_closed_survey: mở lại form ĐÃ ĐÓNG (bước 8 của fn_extend_survey GH1, tách ra dùng chung)
-- ============================================================================
-- Người gọi đã khóa mọi form của người đăng và đã kiểm tra luật 1 form, trùng link, lượt chờ quá hạn, hạn chót, ví.
-- Mục tiêu mới = lượt accepted + lượt inflight + p_add_turns. Giữ thêm p_add_turns × points_per_turn HIỆN TẠI của form
-- (GH2 đặt approved_minutes mới trước khi gọi). Đi closed → paused → giữ xu → fn_refresh_survey_status mở lại
-- (lý do xem chú thích fn_extend_survey ở GH1). Ví đổi giữa chừng (FB001): raise để hủy toàn bộ giao dịch.
create or replace function public.fn__reopen_closed_survey(
  p_survey_id uuid, p_add_turns integer, p_deadline timestamptz, p_reference text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  s          public.surveys%rowtype;
  v_accepted integer;
  v_inflight integer;
  v_new      integer;
  v_points   integer;
  v_needed   integer;
  v_hold     jsonb;
  v_orders   integer := 0;
begin
  select * into s from public.surveys x where x.id = p_survey_id for update;
  if not found or s.status <> 'closed' then
    raise exception 'INVALID_STATE: Form không còn ở trạng thái Đã đóng' using errcode = 'FB002';
  end if;
  if p_add_turns is null or p_add_turns < 1 then
    raise exception 'MISSING_FIELDS: Số lượt thêm phải từ 1 trở lên' using errcode = 'FB004';
  end if;
  v_points := s.points_per_turn;
  if v_points is null then
    raise exception 'INVALID_STATE: Form chưa có thời lượng chốt' using errcode = 'FB002';
  end if;
  if p_deadline is null or p_deadline <= now() then
    raise exception 'MISSING_FIELDS: Chọn hạn chót mới sau thời điểm hiện tại' using errcode = 'FB004';
  end if;

  select count(*) filter (where t.status = 'accepted'),
         count(*) filter (where (t.status = 'filling' and t.hold_until >= now())
                             or t.status in ('pending_review', 'ops_review', 'disputed')
                             or (t.status = 'rejected' and t.dispute_until > now()))
    into v_accepted, v_inflight
  from public.turns t where t.survey_id = s.id;
  v_new := v_accepted + v_inflight + p_add_turns;
  if v_new > 500 then
    raise exception 'MISSING_FIELDS: Mục tiêu mới tối đa 500 lượt (đang tính ra % lượt). Bạn giảm số lượt thêm.', v_new
      using errcode = 'FB004';
  end if;

  -- Đơn Gói Tăng tốc của đợt trước còn delivering: kết thúc giao lượt, gói cũ không sống lại
  update public.boost_orders set status = 'awaiting_settlement', delivery_closed_at = now()
   where survey_id = s.id and status = 'delivering';
  get diagnostics v_orders = row_count;

  -- Quỹ còn phần trống chưa hoàn: hoàn trước để sau khi giữ thêm, quỹ trống đúng bằng số lượt thêm × xu mỗi lượt
  if public.fund_free_points(s.id) > 0 then
    perform public.release_from_fund(s.id);
  end if;

  update public.surveys
     set status = 'paused', paused_reason = 'insufficient_fund', close_reason = null, closed_at = null,
         turns_needed = v_new, deadline = p_deadline
   where id = s.id;

  v_needed := p_add_turns * v_points;
  begin
    v_hold := public.hold_to_fund(s.id, v_needed, p_reference);
  exception when sqlstate 'FB001' then
    raise exception 'INSUFFICIENT_POINTS: Số xu trong ví vừa thay đổi, chưa đủ % xu để gia hạn. Tải lại trang rồi thử lại.', v_needed
      using errcode = 'FB001';
  end;

  perform public.fn_refresh_survey_status(s.id);

  return jsonb_build_object(
    'turns_needed', v_new, 'accepted', v_accepted, 'inflight', v_inflight, 'points_per_turn', v_points,
    'needed', v_needed, 'held', coalesce((v_hold ->> 'held')::integer, 0), 'hold', v_hold,
    'boost_orders_closed', v_orders);
end;
$$;


-- ============================================================================
-- Phần 4. fn_extend_survey (GH1): dùng fn__reopen_closed_survey, chặn khi có yêu cầu gia hạn chờ duyệt
-- ============================================================================
-- Chép từ 20261211090000_gh1_extend_survey.sql. Đổi:
--   (a) form có yêu cầu gia hạn chờ duyệt (GH2) thì không gia hạn ngay được (FB002);
--   (b) câu báo FB005 tìm cả form Đã đóng có yêu cầu chờ duyệt (luật 1 form mới);
--   (c) bước mở lại form đã đóng gọi fn__reopen_closed_survey (hành vi không đổi).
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
  v_reopen     jsonb;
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
    if e.poster_id <> v_uid or e.survey_id is distinct from p_survey_id or e.kind <> 'quick' then
      raise exception 'MISSING_FIELDS: Mã yêu cầu gia hạn đã dùng cho thao tác khác. Tải lại trang rồi thử lại.' using errcode = 'FB004';
    end if;
    return e.result || jsonb_build_object('duplicate', true);
  end if;

  -- 2. Hồ sơ
  if not exists (select 1 from public.profiles p where p.id = v_uid and p.onboarded_at is not null) then
    raise exception 'PROFILE_INCOMPLETE: cần hoàn tất hồ sơ trước' using errcode = 'FB006';
  end if;

  -- 3. Khóa mọi form của người đăng theo id, rồi đọc lại
  perform 1 from public.surveys x where x.poster_id = v_uid order by x.id for update;

  select * into e from public.survey_extensions x where x.id = p_request_id;
  if found then
    if e.poster_id <> v_uid or e.survey_id is distinct from p_survey_id or e.kind <> 'quick' then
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
  -- GH2: yêu cầu gia hạn kèm sửa đang chờ duyệt
  if exists (select 1 from public.survey_extensions x where x.survey_id = s.id and x.status = 'pending') then
    raise exception 'INVALID_STATE: Form đang có yêu cầu gia hạn chờ duyệt. Rút yêu cầu đó trước khi gia hạn ngay.'
      using errcode = 'FB002';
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
      where x.poster_id = v_uid and x.id <> s.id
        and (   x.status in ('pending_review', 'open', 'paused')
             or exists (select 1 from public.survey_extensions y where y.survey_id = x.id and y.status = 'pending'))
      order by x.created_at
      limit 1;
      raise exception 'OPEN_LIMIT_REACHED: Bạn đang có form “%” chờ duyệt, đang mở hoặc tạm dừng. Mỗi tài khoản 1 form một lúc.',
        coalesce(nullif(trim(a.title), ''), 'Chưa đặt tên')
        using errcode = 'FB005', detail = a.id::text;
    end if;

    perform public.fn__check_form_duplicate(s.id, v_uid, s.form_key, false, true);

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
    -- 8. Mô tả mới, rồi mở lại theo đường chung (GH2: fn__reopen_closed_survey)
    if v_obj_change then
      update public.surveys set objective = v_objective where id = s.id;
    end if;
    v_reopen := public.fn__reopen_closed_survey(s.id, p_add_turns, v_deadline, v_ref);
    v_hold := v_reopen -> 'hold';
    v_held := coalesce((v_reopen ->> 'held')::integer, 0);
    v_orders := coalesce((v_reopen ->> 'boost_orders_closed')::integer, 0);
  else
    -- 9. Đang mở / Tạm dừng
    update public.surveys
       set turns_needed = v_new_turns, deadline = v_deadline, objective = v_objective
     where id = s.id;
    begin
      v_hold := public.hold_to_fund(s.id, v_needed, v_ref);
    exception when sqlstate 'FB001' then
      raise exception 'INSUFFICIENT_POINTS: Số xu trong ví vừa thay đổi, chưa đủ % xu để gia hạn. Tải lại trang rồi thử lại.', v_needed
        using errcode = 'FB001';
    end;
    v_held := coalesce((v_hold ->> 'held')::integer, 0);
    perform public.fn_refresh_survey_status(s.id);
  end if;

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
    s.deadline, a.turns_needed, v_deadline, v_points, v_held, v_est, v_obj_change, v_result);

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
    if v_est is not null and public.fn__points_for(v_est) > v_points then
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

  return v_result;
end;
$$;


-- ============================================================================
-- Phần 5. fn_request_extension: người đăng gửi yêu cầu gia hạn kèm sửa nội dung (form Đã đóng)
-- ============================================================================
-- Không đổi form, không giữ xu. Kiểm tra trước những gì quản trị sẽ kiểm tra lại lúc duyệt.
-- Thiếu xu theo thời lượng khai báo (mới nếu có sửa, không thì xu mỗi lượt đã chốt): trả insufficient_points như GH1,
-- không tạo dòng. Gọi lại cùng p_request_id: trả kết quả cũ.
create or replace function public.fn_request_extension(
  p_request_id uuid,
  p_survey_id uuid,
  p_add_turns integer,
  p_deadline timestamptz,
  p_objective text default null,
  p_changes jsonb default '{}'::jsonb,
  p_confirm_accepting boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid        uuid := auth.uid();
  s            public.surveys%rowtype;
  a            public.surveys%rowtype;
  e            public.survey_extensions%rowtype;
  v_chk        jsonb;
  v_changes    jsonb;
  v_objective  text;
  v_obj_change boolean;
  v_accepted   integer;
  v_inflight   integer;
  v_new_turns  integer;
  v_stale      integer;
  v_minutes    integer;
  v_points     integer;
  v_needed     integer;
  v_available  integer;
  v_result     jsonb;
  v_title      text;
  v_email      text;
  v_body       text;
  r            record;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;
  if p_request_id is null then
    raise exception 'MISSING_FIELDS: thiếu mã yêu cầu gia hạn' using errcode = 'FB004';
  end if;

  -- Chống trùng
  select * into e from public.survey_extensions x where x.id = p_request_id;
  if found then
    if e.poster_id <> v_uid or e.survey_id is distinct from p_survey_id or e.kind <> 'review' then
      raise exception 'MISSING_FIELDS: Mã yêu cầu gia hạn đã dùng cho thao tác khác. Tải lại trang rồi thử lại.' using errcode = 'FB004';
    end if;
    return e.result || jsonb_build_object('duplicate', true);
  end if;

  if not exists (select 1 from public.profiles p where p.id = v_uid and p.onboarded_at is not null) then
    raise exception 'PROFILE_INCOMPLETE: cần hoàn tất hồ sơ trước' using errcode = 'FB006';
  end if;

  perform 1 from public.surveys x where x.poster_id = v_uid order by x.id for update;

  select * into e from public.survey_extensions x where x.id = p_request_id;
  if found then
    if e.poster_id <> v_uid or e.survey_id is distinct from p_survey_id or e.kind <> 'review' then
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
  if s.status <> 'closed' then
    raise exception '%', case
      when s.status in ('open', 'paused') then
        'INVALID_STATE: Form đang chạy nên chưa sửa nội dung được. Muốn đổi thời lượng hoặc người điền, đóng form trước rồi bấm Gia hạn form.'
      else 'INVALID_STATE: Chỉ form Đã đóng mới gửi được yêu cầu gia hạn kèm sửa nội dung.'
    end using errcode = 'FB002';
  end if;
  if exists (select 1 from public.survey_extensions x where x.survey_id = s.id and x.status = 'pending') then
    raise exception 'INVALID_STATE: Form đã có yêu cầu gia hạn chờ duyệt. Rút yêu cầu đó nếu muốn gửi yêu cầu mới.'
      using errcode = 'FB002';
  end if;
  if not coalesce(p_confirm_accepting, false) then
    raise exception 'MISSING_FIELDS: Xác nhận form đang nhận câu trả lời' using errcode = 'FB004';
  end if;
  if p_add_turns is null or p_add_turns < 1 then
    raise exception 'MISSING_FIELDS: Số lượt thêm phải từ 1 trở lên' using errcode = 'FB004';
  end if;
  if p_deadline is null or p_deadline <= now() then
    raise exception 'MISSING_FIELDS: Chọn hạn chót mới sau thời điểm hiện tại' using errcode = 'FB004';
  end if;
  perform public.fn__check_deadline(p_deadline);

  if p_objective is null then
    v_objective := s.objective;
  else
    v_objective := nullif(btrim(p_objective), '');
    if char_length(coalesce(v_objective, '')) > 300 then
      raise exception 'MISSING_FIELDS: Mô tả tối đa 300 ký tự' using errcode = 'FB004';
    end if;
  end if;
  v_obj_change := v_objective is distinct from s.objective;

  -- Phần sửa nội dung: phải có ít nhất 1 trường khác bản cũ
  v_chk := public.fn__extension_changes(s.id, p_changes);
  v_changes := v_chk -> 'changes';
  if v_changes = '{}'::jsonb then
    raise exception 'MISSING_FIELDS: Không có gì cần duyệt. Dùng Gia hạn ngay để thêm lượt, lùi hạn chót hay sửa mô tả.'
      using errcode = 'FB004';
  end if;
  -- Hạo chốt 11/12: còn lượt chưa quyết thì không sửa nhóm người điền / kiểm soát chất lượng
  if v_changes ?| array['target_criteria', 'screening_questions', 'has_attention_check', 'allowed_reject_reasons']
     and public.fn__undecided_turns(s.id) > 0 then
    raise exception 'DECIDE_TURNS_FIRST: Form còn % lượt đang điền hoặc chờ đối soát. Xử lý xong các lượt đó rồi mới sửa người điền, câu sàng lọc, câu kiểm tra chú ý hay lý do từ chối.',
      public.fn__undecided_turns(s.id) using errcode = 'FB031';
  end if;

  -- Luật 1 form (yêu cầu này cũng sẽ tính vào luật 1 form)
  if public.fn__active_survey_count(v_uid, s.id) >= 1 then
    select * into a from public.surveys x
    where x.poster_id = v_uid and x.id <> s.id
      and (   x.status in ('pending_review', 'open', 'paused')
           or exists (select 1 from public.survey_extensions y where y.survey_id = x.id and y.status = 'pending'))
    order by x.created_at
    limit 1;
    raise exception 'OPEN_LIMIT_REACHED: Bạn đang có form “%” chờ duyệt, đang mở hoặc tạm dừng. Mỗi tài khoản 1 form một lúc.',
      coalesce(nullif(trim(a.title), ''), 'Chưa đặt tên')
      using errcode = 'FB005', detail = a.id::text;
  end if;

  perform public.fn__check_form_duplicate(s.id, v_uid, s.form_key, false, true);

  select count(*) into v_stale from public.turns t
  where t.survey_id = s.id and t.status = 'pending_review'
    and t.submitted_at < now() - make_interval(hours => public.fn__config('pause_hours'))
    and (s.last_paste_at is null or s.last_paste_at < t.submitted_at);
  if v_stale > 0 then
    raise exception 'RECONCILE_FIRST: Form còn % lượt chờ quá % giờ chưa đối soát. Đối soát trước rồi gia hạn, nếu không form sẽ tạm dừng ngay khi mở lại.',
      v_stale, public.fn__config('pause_hours') using errcode = 'FB030';
  end if;

  select count(*) filter (where t.status = 'accepted'),
         count(*) filter (where (t.status = 'filling' and t.hold_until >= now())
                             or t.status in ('pending_review', 'ops_review', 'disputed')
                             or (t.status = 'rejected' and t.dispute_until > now()))
    into v_accepted, v_inflight
  from public.turns t where t.survey_id = s.id;
  v_new_turns := v_accepted + v_inflight + p_add_turns;
  if v_new_turns > 500 then
    raise exception 'MISSING_FIELDS: Mục tiêu mới tối đa 500 lượt (đang tính ra % lượt). Bạn giảm số lượt thêm.', v_new_turns
      using errcode = 'FB004';
  end if;

  -- Xu theo thời lượng khai báo (sửa thì theo bản mới). Quản trị chốt lại lúc duyệt.
  v_minutes := coalesce((v_changes ->> 'declared_minutes')::integer, s.declared_minutes);
  v_points := case when v_changes ? 'declared_minutes' then public.fn__points_for(v_minutes)
                   else coalesce(s.points_per_turn, s.expected_points) end;
  v_needed := p_add_turns * v_points;
  v_available := public.wallet_available(v_uid);
  if v_available < v_needed then
    return jsonb_build_object('result', 'insufficient_points', 'needed', v_needed, 'available', v_available,
                              'shortfall', v_needed - v_available, 'max_add', floor(v_available::numeric / v_points)::integer);
  end if;

  v_result := jsonb_build_object('result', 'pending', 'extension_id', p_request_id, 'survey_id', s.id,
                                 'needed', v_needed, 'points_per_turn', v_points);

  insert into public.survey_extensions (
    id, survey_id, poster_id, kind, status, add_turns, before_status, before_close_reason, before_turns_needed,
    before_deadline, new_turns_needed, new_deadline, points_per_turn, held, objective_changed, new_objective,
    changes, before, declared_minutes, result, created_at)
  values (
    p_request_id, s.id, v_uid, 'review', 'pending', p_add_turns, s.status, s.close_reason, s.turns_needed,
    s.deadline, v_new_turns, p_deadline, v_points, 0, v_obj_change, v_objective,
    v_changes, v_chk -> 'before', v_minutes, v_result, clock_timestamp());

  insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
  values (v_uid, 'survey_extension_request', 'survey', s.id, 'Người đăng gửi yêu cầu gia hạn kèm sửa nội dung',
          jsonb_build_object('extension_id', p_request_id, 'add_turns', p_add_turns, 'deadline', p_deadline,
                             'changes', v_changes, 'before', v_chk -> 'before', 'objective_changed', v_obj_change,
                             'needed', v_needed, 'available', v_available));

  -- Báo quản trị (không chặn việc chính)
  begin
    v_title := coalesce(nullif(btrim(s.title), ''), 'Form không có tiêu đề');
    select p.email into v_email from public.profiles p where p.id = v_uid;
    v_body := format('%s“%s” của %s xin gia hạn thêm %s lượt và sửa nội dung. Cam kết duyệt trong 12 giờ (08:00–22:00).',
                     case when s.is_test then '[Form test] ' when s.is_seed then '[Seed] ' else '' end,
                     v_title, coalesce(v_email, 'người đăng'), p_add_turns);
    for r in
      select p.id from public.profiles p
      where p.is_admin and p.id <> v_uid
      order by p.id
    loop
      perform public.fn__notify(r.id, 'admin_extension_pending', 'Yêu cầu gia hạn chờ duyệt', v_body, '/admin',
        'admin:extension:' || p_request_id::text || ':' || r.id::text);
    end loop;
  exception when others then
    raise warning 'fn_request_extension notify %: % %', s.id, sqlstate, sqlerrm;
  end;

  return v_result;
end;
$$;


-- ============================================================================
-- Phần 6. fn_cancel_extension: người đăng rút yêu cầu đang chờ duyệt
-- ============================================================================
create or replace function public.fn_cancel_extension(p_extension_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  e     public.survey_extensions%rowtype;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;
  select * into e from public.survey_extensions x where x.id = p_extension_id for update;
  if not found or e.poster_id <> v_uid or e.kind <> 'review' then
    raise exception 'NOT_OWNER: không tìm thấy yêu cầu gia hạn' using errcode = 'FB003';
  end if;
  if e.status <> 'pending' then
    raise exception 'INVALID_STATE: Yêu cầu không còn chờ duyệt (đã được xử lý hoặc đã rút).' using errcode = 'FB002';
  end if;
  update public.survey_extensions set status = 'cancelled' where id = e.id;
  insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
  values (v_uid, 'survey_extension_cancel', 'survey', e.survey_id, 'Người đăng rút yêu cầu gia hạn',
          jsonb_build_object('extension_id', e.id));
  return jsonb_build_object('result', 'cancelled', 'extension_id', e.id, 'survey_id', e.survey_id);
end;
$$;


-- ============================================================================
-- Phần 7. fn_admin_queue_extensions: yêu cầu gia hạn chờ duyệt (chờ lâu nhất lên đầu)
-- ============================================================================
create or replace function public.fn_admin_queue_extensions()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
begin
  return (
    select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at, x.id), '[]'::jsonb)
    from (
      select e.id, e.survey_id, e.created_at, e.add_turns, e.new_deadline, e.new_turns_needed,
             e.changes, e.before, e.declared_minutes, e.objective_changed, e.new_objective, e.points_per_turn as request_points,
             floor(extract(epoch from now() - e.created_at) / 60)::integer as waited_minutes,
             s.title, s.objective, s.form_url, s.fill_mode, s.google_form_id is not null as robot_connected,
             s.declared_minutes as current_declared_minutes, s.approved_minutes, s.points_per_turn,
             s.turns_needed, s.target_criteria, s.screening_questions, s.has_attention_check, s.allowed_reject_reasons,
             coalesce(tr.traps, '[]'::jsonb) as traps,
             s.deadline, s.closed_at, s.is_test, s.is_seed,
             (select count(*) from public.turns t where t.survey_id = s.id and t.status = 'accepted') as accepted,
             public.fn__undecided_turns(s.id) as undecided_turns,
             p.email as poster_email,
             public.wallet_available(e.poster_id) as poster_available,
             (e.poster_id = v_admin) as is_self
      from public.survey_extensions e
      join public.surveys s on s.id = e.survey_id
      join public.profiles p on p.id = e.poster_id
      left join public.survey_traps tr on tr.survey_id = s.id
      where e.status = 'pending'
    ) x
  );
end;
$$;


-- ============================================================================
-- Phần 8. fn_admin_review_extension: duyệt, trả về, từ chối yêu cầu gia hạn
-- ============================================================================
-- Checklist 6 ô như fn_admin_review_survey. Trả về / từ chối: lý do ≥ 5 ký tự, form không đổi gì.
-- Duyệt (một giao dịch): kiểm tra lại → kiểm tra ví (TRƯỚC khi áp) → áp thay đổi kèm approved_minutes mới → xóa kết
-- quả sàng lọc cũ của người chưa có lượt (nếu câu sàng lọc đổi) → fn__reopen_closed_survey với mã
-- 'survey:<id>:extend:<extension_id>'.
-- approved_minutes: trigger surveys_reset_approved_minutes xóa approved_minutes khi thời lượng khai báo đổi, nhưng form
-- Đã đóng bắt buộc có approved_minutes (ràng buộc surveys_live_fields), nên đặt approved_minutes "sau" bằng lệnh thứ hai
-- không được (lệnh đầu đã hỏng). Dùng cờ cục bộ fillback.robot_connect mà trigger đã có sẵn (như fn_connect_google_form)
-- để áp thời lượng khai báo và thời lượng chốt trong cùng một lệnh, rồi tắt cờ ngay.
-- Gọi duyệt lần 2: yêu cầu không còn pending → FB002, không trừ xu thêm.
create or replace function public.fn_admin_review_extension(
  p_extension_id uuid, p_decision text, p_approved_minutes integer, p_reason text, p_checklist boolean[])
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_admin     uuid := public.fn__require_admin();
  v_decision  text := lower(trim(coalesce(p_decision, '')));
  v_reason    text := trim(coalesce(p_reason, ''));
  v_labels    constant text[] := array[
    'link mở được không cần đăng nhập',
    'có câu Mã Fillback bắt buộc, hoặc nút Kiểm tra đọc được form',
    'tin nhắn xác nhận có link quay lại Fillback',
    'đã chạy thử, chốt thời lượng 3 đến 15 phút',
    'chủ đề rủi ro thấp, không hỏi thông tin nhạy cảm',
    'tiêu chí, câu sàng lọc, lý do từ chối và câu bẫy rõ ràng'];
  v_failed    text;
  v_note      text;
  v_poster    uuid;
  v_survey    uuid;
  e           public.survey_extensions%rowtype;
  s           public.surveys%rowtype;
  a           public.surveys%rowtype;
  c           jsonb;
  v_stale     integer;
  v_points    integer;
  v_needed    integer;
  v_available integer;
  v_cleared   integer := 0;
  v_ref       text;
  v_reopen    jsonb;
  v_result    jsonb;
  v_title     text;
  v_status    text;
begin
  if p_checklist is null or cardinality(p_checklist) <> 6 or array_position(p_checklist, null) is not null then
    raise exception 'MISSING_FIELDS: checklist phải có đủ 6 ô' using errcode = 'FB004';
  end if;
  if v_decision not in ('approve', 'return', 'reject') then
    raise exception 'MISSING_FIELDS: chọn duyệt, trả về hoặc từ chối' using errcode = 'FB004';
  end if;

  select x.poster_id, x.survey_id into v_poster, v_survey from public.survey_extensions x where x.id = p_extension_id;
  if not found then
    raise exception 'INVALID_STATE: không tìm thấy yêu cầu gia hạn' using errcode = 'FB002';
  end if;
  if v_poster = v_admin then
    raise exception 'SELF_REVIEW: không duyệt yêu cầu của chính mình' using errcode = 'FB016';
  end if;

  -- Khóa theo thứ tự: mọi form của người đăng → dòng yêu cầu
  perform 1 from public.surveys x where x.poster_id = v_poster order by x.id for update;
  select * into e from public.survey_extensions x where x.id = p_extension_id for update;
  if e.status <> 'pending' then
    raise exception 'INVALID_STATE: Yêu cầu gia hạn đang ở trạng thái %', e.status using errcode = 'FB002';
  end if;
  select * into s from public.surveys x where x.id = e.survey_id;
  v_title := coalesce(nullif(btrim(s.title), ''), 'Form không có tiêu đề');

  select string_agg(format('(%s) %s', i, v_labels[i]), '; ' order by i) into v_failed
  from generate_subscripts(p_checklist, 1) i where not p_checklist[i];

  -- Trả về / từ chối: form không đổi gì
  if v_decision in ('return', 'reject') then
    if char_length(v_reason) < 5 then
      raise exception 'MISSING_FIELDS: trả về hoặc từ chối phải ghi lý do (ít nhất 5 ký tự)' using errcode = 'FB004';
    end if;
    v_note := v_reason || coalesce(' · Checklist chưa đạt: ' || v_failed, ' · Checklist: đạt đủ 6/6 bước');
    v_status := case when v_decision = 'return' then 'returned' else 'rejected' end;
    update public.survey_extensions
       set status = v_status, review_note = v_note, reviewed_by = v_admin, reviewed_at = clock_timestamp()
     where id = e.id;
    insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
    values (v_admin, 'survey_extension_' || v_decision, 'survey', s.id, v_note,
            jsonb_build_object('extension_id', e.id, 'checklist', to_jsonb(p_checklist)));
    begin
      perform public.fn__notify(e.poster_id,
        case when v_decision = 'return' then 'survey_returned' else 'survey_rejected' end,
        case when v_decision = 'return' then 'Yêu cầu gia hạn bị trả về' else 'Yêu cầu gia hạn không được duyệt' end,
        format('“%s”: %s Form cũ giữ nguyên trạng thái Đã đóng, không bị ảnh hưởng.', v_title, v_reason),
        '/poster/surveys/' || s.id::text,
        'survey:' || s.id::text || ':extension:' || e.id::text || ':' || v_status);
    exception when others then
      raise warning 'fn_admin_review_extension notify %: % %', s.id, sqlstate, sqlerrm;
    end;
    return jsonb_build_object('result', v_status, 'extension_id', e.id);
  end if;

  -- Duyệt
  if v_failed is not null then
    raise exception 'MISSING_FIELDS: chưa đạt đủ 6 bước checklist' using errcode = 'FB004';
  end if;
  if p_approved_minutes is null or p_approved_minutes not between 3 and 15 then
    raise exception 'MISSING_FIELDS: thời lượng chốt phải từ 3 đến 15 phút' using errcode = 'FB004';
  end if;
  if s.status <> 'closed' or s.discarded_at is not null then
    raise exception 'INVALID_STATE: Form không còn ở trạng thái Đã đóng. Trả về yêu cầu này.' using errcode = 'FB002';
  end if;
  if public.fn__active_survey_count(e.poster_id, s.id) >= 1 then
    raise exception 'OPEN_LIMIT_REACHED: chủ form đang có form khác chờ duyệt, đang mở hoặc tạm dừng; trả về yêu cầu này'
      using errcode = 'FB005';
  end if;
  perform public.fn__check_form_duplicate(s.id, e.poster_id, s.form_key, true, true);
  if e.new_deadline is null or e.new_deadline <= now() then
    raise exception 'MISSING_FIELDS: Hạn chót trong yêu cầu đã qua. Trả về để người đăng chọn hạn mới.' using errcode = 'FB004';
  end if;
  perform public.fn__check_deadline(e.new_deadline);
  select count(*) into v_stale from public.turns t
  where t.survey_id = s.id and t.status = 'pending_review'
    and t.submitted_at < now() - make_interval(hours => public.fn__config('pause_hours'))
    and (s.last_paste_at is null or s.last_paste_at < t.submitted_at);
  if v_stale > 0 then
    raise exception 'RECONCILE_FIRST: Form còn % lượt chờ quá % giờ chưa đối soát. Trả về yêu cầu và nhắc người đăng đối soát trước.',
      v_stale, public.fn__config('pause_hours') using errcode = 'FB030';
  end if;
  -- Kiểm tra lại phần sửa (danh mục có thể đã đổi) và luật lượt chưa quyết
  perform public.fn__extension_changes(s.id, e.changes);
  c := e.changes;
  if c ?| array['target_criteria', 'screening_questions', 'has_attention_check', 'allowed_reject_reasons']
     and public.fn__undecided_turns(s.id) > 0 then
    raise exception 'DECIDE_TURNS_FIRST: Form còn % lượt đang điền hoặc chờ đối soát. Trả về yêu cầu và nhắc người đăng xử lý xong các lượt đó.',
      public.fn__undecided_turns(s.id) using errcode = 'FB031';
  end if;

  -- Ví: kiểm tra TRƯỚC khi áp thay đổi. Thiếu thì trả về yêu cầu, form không đổi gì.
  v_points := public.fn__points_for(p_approved_minutes);
  v_needed := e.add_turns * v_points;
  v_available := public.wallet_available(e.poster_id);
  if v_available < v_needed then
    v_note := format('Không đủ xu để giữ trước: cần %s xu, đang có %s xu.', v_needed, v_available);
    update public.survey_extensions
       set status = 'returned', review_note = v_note, reviewed_by = v_admin, reviewed_at = clock_timestamp()
     where id = e.id;
    insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
    values (v_admin, 'survey_extension_return_insufficient', 'survey', s.id, v_note,
            jsonb_build_object('extension_id', e.id, 'needed', v_needed, 'available', v_available,
                               'approved_minutes', p_approved_minutes, 'checklist', to_jsonb(p_checklist)));
    begin
      perform public.fn__notify(e.poster_id, 'survey_returned', 'Yêu cầu gia hạn bị trả về',
        format('“%s”: %s Form cũ giữ nguyên trạng thái Đã đóng, không bị ảnh hưởng.', v_title, v_note),
        '/poster/surveys/' || s.id::text,
        'survey:' || s.id::text || ':extension:' || e.id::text || ':returned');
    exception when others then
      raise warning 'fn_admin_review_extension notify %: % %', s.id, sqlstate, sqlerrm;
    end;
    return jsonb_build_object('result', 'returned', 'reason', 'insufficient_points', 'extension_id', e.id,
                              'needed', v_needed, 'available', v_available, 'shortfall', v_needed - v_available);
  end if;

  -- Áp thay đổi lên chính form cũ (form vẫn Đã đóng ở bước này), kèm thời lượng chốt mới
  perform set_config('fillback.robot_connect', 'on', true);
  update public.surveys set
    approved_minutes       = p_approved_minutes,
    title                  = case when c ? 'title' then c ->> 'title' else title end,
    declared_minutes       = case when c ? 'declared_minutes' then (c ->> 'declared_minutes')::smallint else declared_minutes end,
    target_criteria        = case when c ? 'target_criteria' then c -> 'target_criteria' else target_criteria end,
    screening_questions    = case when c ? 'screening_questions' then c -> 'screening_questions' else screening_questions end,
    has_attention_check    = case when c ? 'has_attention_check' then (c ->> 'has_attention_check')::boolean
                                  else has_attention_check end,
    allowed_reject_reasons = case when c ? 'allowed_reject_reasons'
                                  then array(select jsonb_array_elements_text(c -> 'allowed_reject_reasons'))::public.reject_reason[]
                                  else allowed_reject_reasons end,
    objective              = case when e.objective_changed then e.new_objective else objective end
  where id = s.id;
  perform set_config('fillback.robot_connect', '', true);
  -- points_per_turn là cột sinh, tự tính lại theo approved_minutes mới

  -- Câu sàng lọc đổi: kết quả cũ trả lời câu hỏi cũ. Xóa của người CHƯA có lượt ở form để họ được hỏi câu mới.
  if c ? 'screening_questions' then
    delete from public.screening_results r
     where r.survey_id = s.id
       and not exists (select 1 from public.turns t where t.survey_id = s.id and t.filler_id = r.user_id);
    get diagnostics v_cleared = row_count;
  end if;

  v_ref := 'survey:' || s.id::text || ':extend:' || e.id::text;
  v_reopen := public.fn__reopen_closed_survey(s.id, e.add_turns, e.new_deadline, v_ref);

  select * into a from public.surveys x where x.id = s.id;
  v_result := jsonb_build_object(
    'result', a.status, 'survey_id', a.id, 'extension_id', e.id, 'turns_needed', a.turns_needed,
    'deadline', a.deadline, 'held', coalesce((v_reopen ->> 'held')::integer, 0), 'share_slug', a.share_slug,
    'points_per_turn', a.points_per_turn, 'paused_reason', a.paused_reason);

  update public.survey_extensions
     set status = 'approved', approved_minutes = p_approved_minutes, reviewed_by = v_admin, reviewed_at = clock_timestamp(),
         review_note = nullif(v_reason, ''), held = coalesce((v_reopen ->> 'held')::integer, 0),
         new_turns_needed = a.turns_needed, points_per_turn = a.points_per_turn, result = v_result
   where id = e.id;

  insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
  values (v_admin, 'survey_extension_approve', 'survey', s.id, nullif(v_reason, ''),
          jsonb_build_object('extension_id', e.id, 'reference', v_ref, 'changes', c, 'before', e.before,
                             'objective_changed', e.objective_changed, 'approved_minutes', p_approved_minutes,
                             'points_per_turn', a.points_per_turn, 'needed', v_needed, 'reopen', v_reopen,
                             'screening_results_cleared', v_cleared, 'checklist', to_jsonb(p_checklist),
                             'after', jsonb_build_object('status', a.status, 'paused_reason', a.paused_reason,
                                                         'turns_needed', a.turns_needed, 'deadline', a.deadline)));

  begin
    perform public.fn__notify(e.poster_id, 'survey_approved', 'Gia hạn được duyệt',
      format('“%s” đã mở lại với %s lượt mới.', coalesce(nullif(btrim(a.title), ''), 'Form không có tiêu đề'), e.add_turns),
      '/poster/surveys/' || s.id::text,
      'survey:' || s.id::text || ':extension:' || e.id::text || ':approved');
  exception when others then
    raise warning 'fn_admin_review_extension notify %: % %', s.id, sqlstate, sqlerrm;
  end;

  return v_result;
end;
$$;


-- ============================================================================
-- Phần 9. fn_admin_pending_count: cộng yêu cầu gia hạn chờ duyệt
-- ============================================================================
-- Chép từ 20261209090000_ad1_admin_notify_all_forms.sql. Không tính việc của chính người gọi.
create or replace function public.fn_admin_pending_count()
returns integer language plpgsql stable security definer set search_path = '' as $$
declare
  v_admin uuid := public.fn__require_admin();
begin
  return (select count(*)::integer from public.surveys s
          where s.status = 'pending_review' and s.poster_id <> v_admin)
       + (select count(*)::integer from public.survey_extensions e
          where e.status = 'pending' and e.poster_id <> v_admin);
end;
$$;


-- ============================================================================
-- Phần 10. fn_my_surveys: yêu cầu gia hạn đang chờ và yêu cầu gần nhất
-- ============================================================================
-- Chép từ 20261211090000_gh1_extend_survey.sql. Thêm:
--   undecided_turns    lượt đang điền còn giờ, chờ đối soát, chờ vận hành (khóa nhóm người điền khi gia hạn kèm sửa)
--   extension_pending  yêu cầu gia hạn đang chờ duyệt (id, lúc gửi, số lượt thêm, hạn mới, phần sửa)
--   extension_last     yêu cầu gia hạn kèm sửa gần nhất đã xử lý hoặc đã rút (trạng thái, lý do, dữ liệu để gửi lại).
--                      Lúc gửi và lúc xử lý ghi bằng clock_timestamp() nên thứ tự đúng cả trong cùng một giao dịch.
--   extensions         đếm cả yêu cầu đã duyệt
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
             where se.survey_id = s.id and se.status in ('applied', 'approved')) as extensions,
           (select count(*) from public.turns t
             where t.survey_id = s.id and t.status = 'pending_review'
               and t.submitted_at < now() - make_interval(hours => public.fn__config('pause_hours'))
               and (s.last_paste_at is null or s.last_paste_at < t.submitted_at)) as stale_pending,
           -- Batch GH2
           public.fn__undecided_turns(s.id) as undecided_turns,
           (select jsonb_build_object('id', e.id, 'created_at', e.created_at, 'add_turns', e.add_turns,
                                      'new_deadline', e.new_deadline, 'changes', e.changes)
              from public.survey_extensions e
             where e.survey_id = s.id and e.status = 'pending'
             limit 1) as extension_pending,
           (select jsonb_build_object('id', e.id, 'status', e.status, 'review_note', e.review_note,
                                      'reviewed_at', e.reviewed_at, 'created_at', e.created_at,
                                      'add_turns', e.add_turns, 'new_deadline', e.new_deadline, 'changes', e.changes,
                                      'objective_changed', e.objective_changed, 'new_objective', e.new_objective)
              from public.survey_extensions e
             where e.survey_id = s.id and e.kind = 'review' and e.status <> 'pending'
             order by coalesce(e.reviewed_at, e.created_at) desc
             limit 1) as extension_last
    from public.surveys s
    where s.poster_id = auth.uid()
      and s.discarded_at is null
  ) x;
$$;


-- ============================================================================
-- Phần 11. Quyền
-- ============================================================================
-- Hàm nội bộ: không cấp cho client
revoke all on function public.fn__points_for(integer) from public, anon, authenticated;
revoke all on function public.fn__undecided_turns(uuid) from public, anon, authenticated;
revoke all on function public.fn__norm_criteria(jsonb) from public, anon, authenticated;
revoke all on function public.fn__norm_screening(jsonb) from public, anon, authenticated;
revoke all on function public.fn__active_survey_count(uuid, uuid) from public, anon, authenticated;
revoke all on function public.fn__extension_changes(uuid, jsonb) from public, anon, authenticated;
revoke all on function public.fn__reopen_closed_survey(uuid, integer, timestamptz, text) from public, anon, authenticated;
-- Hàm chép lại: ghi lại quyền y như bản cũ cho rõ
revoke all on function public.fn_extend_survey(uuid, uuid, integer, timestamptz, text, boolean, integer)
  from public, anon, authenticated;
grant execute on function public.fn_extend_survey(uuid, uuid, integer, timestamptz, text, boolean, integer) to authenticated;
revoke all on function public.fn_my_surveys() from public, anon, authenticated;
grant execute on function public.fn_my_surveys() to authenticated;
revoke all on function public.fn_admin_pending_count() from public, anon, authenticated;
grant execute on function public.fn_admin_pending_count() to authenticated;
-- Hàm mới
revoke all on function public.fn_request_extension(uuid, uuid, integer, timestamptz, text, jsonb, boolean)
  from public, anon, authenticated;
grant execute on function public.fn_request_extension(uuid, uuid, integer, timestamptz, text, jsonb, boolean) to authenticated;
revoke all on function public.fn_cancel_extension(uuid) from public, anon, authenticated;
grant execute on function public.fn_cancel_extension(uuid) to authenticated;
revoke all on function public.fn_admin_queue_extensions() from public, anon, authenticated;
grant execute on function public.fn_admin_queue_extensions() to authenticated;
revoke all on function public.fn_admin_review_extension(uuid, text, integer, text, boolean[]) from public, anon, authenticated;
grant execute on function public.fn_admin_review_extension(uuid, text, integer, text, boolean[]) to authenticated;
