-- Batch TT3 (tăng trưởng, phần 1): chào Gói Tăng tốc đúng lúc bằng thẻ trong app. Hạo chốt 11/12, nhóm đang xác nhận.
--
-- Ba mốc mới (mỗi form tối đa 1 thẻ, ưu tiên E rồi D rồi thẻ cũ (b), (c) của BoostNudge):
--   D  "sắp hết suất": form Đang mở, không còn suất Tăng tốc, chưa đủ mục tiêu, số suất trống
--      floor(fund_free_points / xu mỗi lượt) <= boost_offer_low_slots (2), còn >= boost_offer_min_hours (24) giờ tới hạn chót.
--   E1 "hết suất thật": form Tạm dừng vì không còn suất trống mà KHÔNG còn lượt nào giữ suất (khác thẻ SlotHold của TT1),
--      chưa đủ mục tiêu, còn >= 24 giờ tới hạn chót.
--   E2 "vừa đủ lượt": form Đã đóng vì đủ lượt trong boost_offer_after_close_hours (48) giờ, chưa qua hạn chót muộn nhất
--      của pilot, không có yêu cầu gia hạn chờ duyệt. Chỉ chào gia hạn bằng xu, KHÔNG chào gói (Hạo chọn A).
-- Nội dung thẻ D, E1: (a) mua 1 gói đúng mức của form, chỉ khi kiểm tra cung đạt (fn__boost_supply, chỉ đọc);
-- không đạt thì thay bằng nút "Báo tôi khi đủ người điền" (chỉ ghi sự kiện offer_supply_wait, không tự báo lại);
-- (b) tự kiếm xu: K = lượt của 1 gói, X = max(0, K × xu mỗi lượt - ví), N = làm tròn lên X / e.
--
-- AN TOÀN KHI TRIỂN KHAI: mọi thứ của TT3 nằm sau công tắc app_settings.boost_offer_cards, mặc định 'off'.
--   'off'  : fn_my_boost_offers trả [], fn__create_boost_order chạy ĐÚNG như bản B1a (không có 2 luật mới).
--   'team' : chỉ tài khoản nhóm (is_team_member) và tài khoản test (is_test) thấy thẻ và chịu 2 luật mới,
--            để nhóm kiểm tra trên bản thật trước khi mở cho mọi người.
--   'on'   : mọi người dùng thật thấy thẻ và chịu 2 luật mới; tài khoản nhóm, tài khoản test không thấy thẻ.
--   Bật:  update public.app_settings set value = 'on' where name = 'boost_offer_cards';
--   Tắt:  update public.app_settings set value = 'off' where name = 'boost_offer_cards';
-- Công tắc boost_offer_notify (thông báo, phần 2) được tạo sẵn ở 'off'; migration này chưa dùng tới.
--
-- Hai luật mua mới (chỉ khi công tắc áp cho người mua):
--   * Mỗi form 1 đơn đang hoạt động: đơn ở supply_check, awaiting_payment còn hạn QR, awaiting_confirm thì trả lại
--     đơn đó như cũ; THÊM: đơn đang giao (delivering) thì chặn tạo đơn mới (FB033).
--   * Chờ sau đơn không đạt cung: form có đơn supply_failed trong boost_retry_cooldown_hours (3) giờ thì chặn tạo đơn
--     mới (FB034), câu báo lỗi ghi giờ thử lại HH:MM (giờ VN).
--
-- Sự kiện mới (không đổi nghĩa sự kiện cũ, không đổi công thức KPI):
--   * offer_view nhận thêm moment 'd', 'e1', CHỈ ghi khi thẻ hiện nút mua gói (cung đạt). Nhờ vậy H8 (người mua /
--     người thấy lời chào trừ người bị chặn) vẫn chỉ đếm người thật sự mua được.
--   * offer_card_view (MỚI): mỗi lần thẻ TT3 hiện, moment 'd', 'e1', 'e2', props.pack là trạng thái phần mua gói.
--     Dùng để đếm số người thấy thẻ theo từng mốc (kể cả E2 và thẻ không có nút mua). Chống trùng 1 giờ như offer_view.
--   * offer_supply_wait (MỚI): bấm "Báo tôi khi đủ người điền", moment 'd' hoặc 'e1'. Mỗi người, mỗi form, mỗi mốc
--     ghi 1 lần.
--   offer_interest và offer_blocked giữ nguyên (chỉ a, b, c).
--
-- Không đụng xu, tiền hay trạng thái lượt: không gọi ledger_post, không ghi point_transactions, không đổi trạng thái
-- form hay lượt. Kiểm tra cung chỉ đọc (fn__boost_supply là hàm stable, không tạo đơn). Chạy lại nhiều lần không lỗi.
--
-- Đã kiểm tra trước khi chép: không migration nào sau 20261213090000_tt1_offer_view_pricing.sql định nghĩa lại fn_track;
-- không migration nào sau 20261207090000_b1a_paid_turns.sql định nghĩa lại fn__create_boost_order.


-- ============================================================================
-- Phần 1. Cấu hình (app_settings)
-- ============================================================================
insert into public.app_settings (name, value) values
  ('boost_offer_cards', 'off'),              -- 'off' | 'team' | 'on': thẻ chào TT3 trong app và 2 luật mua mới
  ('boost_offer_notify', 'off'),             -- thông báo chào gói (phần 2, chưa dùng)
  ('boost_offer_low_slots', '2'),            -- mốc D: còn từ 0 tới số suất trống này
  ('boost_offer_min_hours', '24'),           -- mốc D, E1: còn ít hơn số giờ này tới hạn chót thì không chào
  ('boost_offer_after_close_hours', '48'),   -- mốc E2: form đóng vì đủ lượt trong số giờ này
  ('boost_retry_cooldown_hours', '3')        -- sau đơn không đạt cung: chặn đơn mới của form trong số giờ này
on conflict (name) do nothing;

-- Công tắc có áp cho người dùng này không ('team': chỉ tài khoản nhóm và tài khoản test; 'on': chỉ người dùng thật)
create or replace function public.fn__boost_offer_applies(p_uid uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select case coalesce((select lower(btrim(a.value)) from public.app_settings a where a.name = 'boost_offer_cards'), 'off')
           when 'on'   then exists (select 1 from public.profiles p where p.id = p_uid and not p.is_team_member and not p.is_test)
           when 'team' then exists (select 1 from public.profiles p where p.id = p_uid and (p.is_team_member or p.is_test))
           else false
         end;
$$;


-- ============================================================================
-- Phần 2. Sự kiện offer_card_view, offer_supply_wait và fn_track
-- ============================================================================
-- Danh sách FL1 cộng thêm 2 tên (drop rồi tạo lại, chạy lại không lỗi)
alter table public.events drop constraint if exists events_name_check;
alter table public.events add constraint events_name_check
  check (name in ('offer_view', 'offer_interest', 'offer_blocked', 'visit', 'fill_mode_choice', 'explore_filter',
                  'offer_card_view', 'offer_supply_wait'));
create index if not exists events_offer_tt3 on public.events (user_id, survey_id, created_at)
  where name in ('offer_card_view', 'offer_supply_wait');

-- Chép NGUYÊN VĂN từ 20261213090000_tt1_offer_view_pricing.sql (bản mới nhất). Chỉ đổi các chỗ có ghi "TT3":
--   (1) danh sách tên hợp lệ thêm offer_card_view, offer_supply_wait;
--   (2) moment hợp lệ theo từng tên: offer_view a, b, c, d, e1 (và 'pricing' như TT1); offer_card_view d, e1, e2;
--       offer_supply_wait d, e1; offer_interest, offer_blocked vẫn a, b, c. Các tên này đều bắt buộc form của người gọi;
--   (3) chống ghi trùng 1 giờ dùng chung cho offer_view và offer_card_view (khóa tư vấn của offer_view không đổi chuỗi);
--   (4) offer_supply_wait: mỗi người, mỗi form, mỗi mốc chỉ ghi 1 lần.
create or replace function public.fn_track(p_name text, p_survey_id uuid, p_props jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid     uuid := auth.uid();
  v_props   jsonb := coalesce(p_props, '{}'::jsonb);
  v_moment  text;
  v_allowed text[];
  v_n       integer := 0;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;
  -- TT3 (1)
  if p_name is null or p_name not in ('offer_view', 'offer_interest', 'offer_blocked', 'visit', 'fill_mode_choice', 'explore_filter',
                                      'offer_card_view', 'offer_supply_wait') then
    raise exception 'MISSING_FIELDS: tên sự kiện không hợp lệ' using errcode = 'FB004';
  end if;
  if jsonb_typeof(v_props) <> 'object' or char_length(v_props::text) > 2000 then
    raise exception 'MISSING_FIELDS: props phải là object, tối đa 2000 ký tự' using errcode = 'FB004';
  end if;

  if p_name like 'offer\_%' then
    v_moment := v_props ->> 'moment';
    if p_name = 'offer_view' and v_moment = 'pricing' then
      -- TT1 (1): trang /pricing bản trả phí. Không bắt buộc gắn form; có gắn thì phải là form của người gọi.
      if p_survey_id is not null
         and not exists (select 1 from public.surveys s where s.id = p_survey_id and s.poster_id = v_uid) then
        raise exception 'NOT_OWNER: không tìm thấy form' using errcode = 'FB003';
      end if;
    else
      -- TT3 (2): moment hợp lệ theo từng tên sự kiện
      v_allowed := case p_name
                     when 'offer_view'        then array['a', 'b', 'c', 'd', 'e1']
                     when 'offer_card_view'   then array['d', 'e1', 'e2']
                     when 'offer_supply_wait' then array['d', 'e1']
                     else array['a', 'b', 'c']
                   end;
      if v_moment is null or not (v_moment = any (v_allowed)) then
        raise exception 'MISSING_FIELDS: thiếu thời điểm chào hợp lệ (%)', array_to_string(v_allowed, ', ') using errcode = 'FB004';
      end if;
      if p_survey_id is null or not exists (select 1 from public.surveys s where s.id = p_survey_id and s.poster_id = v_uid) then
        raise exception 'NOT_OWNER: không tìm thấy form' using errcode = 'FB003';
      end if;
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

  if p_name in ('offer_view', 'offer_card_view') then
    -- Xếp hàng các lần gọi cùng người, cùng form, cùng thời điểm để không ghi trùng khi gọi đồng thời
    -- TT1 (2): không có form (moment 'pricing') thì khóa theo '-' và so form bằng "is not distinct from".
    -- TT3 (3): offer_card_view dùng cùng cách; chuỗi khóa của offer_view không đổi ('offer_view:...').
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext(
      p_name || ':' || v_uid::text || ':' || coalesce(p_survey_id::text, '-') || ':' || v_moment));
    if not exists (select 1 from public.events e
                   where e.name = p_name and e.user_id = v_uid and e.survey_id is not distinct from p_survey_id
                     and e.props ->> 'moment' = v_moment and e.created_at > now() - interval '1 hour') then
      insert into public.events (name, user_id, survey_id, props) values (p_name, v_uid, p_survey_id, v_props);
      v_n := 1;
    end if;
  elsif p_name = 'offer_supply_wait' then
    -- TT3 (4): mỗi người, mỗi form, mỗi mốc ghi 1 lần (bấm lại không ghi thêm)
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext(
      'offer_supply_wait:' || v_uid::text || ':' || p_survey_id::text || ':' || v_moment));
    if not exists (select 1 from public.events e
                   where e.name = 'offer_supply_wait' and e.user_id = v_uid and e.survey_id = p_survey_id
                     and e.props ->> 'moment' = v_moment) then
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
-- Phần 3. Thẻ chào của một form: fn__boost_offer_for và fn_my_boost_offers
-- ============================================================================
-- Trả null khi form không ở mốc D, E1, E2 nào. Không kiểm công tắc (fn_my_boost_offers kiểm). Chỉ đọc.
-- Kết quả:
--   moment        'd' | 'e1' | 'e2'
--   pack          (null ở E2) status:
--                   'ok'           cung đạt: hiện nút mua 1 gói (turns, price_vnd)
--                   'supply'       cung chưa đạt: nút "Báo tôi khi đủ người điền" (waiting = đã bấm)
--                   'cooldown'     có đơn không đạt cung trong 3 giờ: "thử lại sau HH:MM" (retry_at) và nút như 'supply'
--                   'active_order' form đang có đơn hoạt động (order_status): không chào thêm
--                   'cap'          hệ thống đang giao đủ số gói cho phép
--                   'too_many'     thêm 1 gói thì mục tiêu vượt 500 lượt
--                   'paid_off'     chưa mở thu tiền
--   self          wallet (xu dùng được), k (lượt của 1 gói), need (k × xu mỗi lượt), x = max(0, need - wallet),
--                 e (xu trung bình mỗi lượt điền), e_source 'mine' (>= 3 lượt được chấp nhận của chính người này)
--                 | 'open' (trung bình xu mỗi lượt của form đang mở người này điền được) | null, n (số lượt cần điền, null khi không ước được)
--   extend        ok, reason null | 'one_form' (other_id, other_title) | 'stale_pending' (stale) — chỉ E2 có thể bị chặn
create or replace function public.fn__boost_offer_for(p_uid uuid, p_survey_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  s          public.surveys%rowtype;
  a          public.surveys%rowtype;
  v_ppt      integer;
  v_accepted integer;
  v_hold     integer;
  v_free     integer;
  v_moment   text;
  v_min_h    integer := public.fn__setting_int('boost_offer_min_hours', 24);
  v_low      integer := public.fn__setting_int('boost_offer_low_slots', 2);
  v_after    integer := public.fn__setting_int('boost_offer_after_close_hours', 48);
  v_cool     integer := public.fn__setting_int('boost_retry_cooldown_hours', 3);
  v_k        integer;
  v_need     integer;
  v_wallet   integer;
  v_x        integer;
  v_e        numeric;
  v_e_src    text;
  v_cnt      integer;
  v_n        integer;
  v_order    text;
  v_retry    timestamptz;
  v_supply   jsonb;
  v_pack     jsonb;
  v_ext      jsonb;
  v_stale    integer;
  v_waiting  boolean;
begin
  select * into s from public.surveys where id = p_survey_id;
  if not found or s.poster_id is distinct from p_uid or s.discarded_at is not null or s.is_seed
     or s.points_per_turn is null or s.points_per_turn < 1 then
    return null;
  end if;
  v_ppt := s.points_per_turn;
  select count(*) into v_accepted from public.turns t where t.survey_id = s.id and t.status = 'accepted';
  if v_accepted >= coalesce(s.turns_needed, 0) and s.status <> 'closed' then
    return null;
  end if;

  if s.status = 'open' then
    if s.deadline is null or s.deadline < now() + make_interval(hours => v_min_h) then return null; end if;
    if public.fn__boost_left(s.id) > 0 then return null; end if;
    v_free := greatest(0, public.fund_free_points(s.id)) / v_ppt;
    if v_free > v_low then return null; end if;
    v_moment := 'd';
  elsif s.status = 'paused' and s.paused_reason = 'insufficient_fund' then
    if s.deadline is null or s.deadline < now() + make_interval(hours => v_min_h) then return null; end if;
    -- Cùng điều kiện "đang giữ suất" với inflight của fn_my_surveys: còn lượt giữ suất thì là thẻ SlotHold (TT1)
    select count(*) into v_hold from public.turns t
    where t.survey_id = s.id
      and (   (t.status = 'filling' and t.hold_until >= now())
           or t.status in ('pending_review', 'ops_review', 'disputed')
           or (t.status = 'rejected' and t.dispute_until > now()));
    if v_hold > 0 then return null; end if;
    v_free := 0;
    v_moment := 'e1';
  elsif s.status = 'closed' and s.close_reason = 'quota_met' then
    if s.closed_at is null or s.closed_at < now() - make_interval(hours => v_after) then return null; end if;
    if now() >= public.fn__max_deadline() then return null; end if;
    if exists (select 1 from public.survey_extensions x where x.survey_id = s.id and x.status = 'pending') then return null; end if;
    v_moment := 'e2';
  else
    return null;
  end if;

  -- (b) Tự kiếm xu
  v_k := public.fn__pack_turns(v_ppt);
  v_need := v_k * v_ppt;
  v_wallet := greatest(0, coalesce(public.wallet_available(p_uid), 0));
  v_x := greatest(0, v_need - v_wallet);
  select count(*), avg(t.points) into v_cnt, v_e from public.turns t where t.filler_id = p_uid and t.status = 'accepted';
  if v_cnt >= 3 and v_e > 0 then
    v_e_src := 'mine';
  else
    select avg(x.points_per_turn) into v_e from public.surveys x
    where x.status = 'open' and not x.is_test and not x.is_seed and x.points_per_turn > 0
      and public.fn__eligible_for(p_uid, x.id);
    v_e_src := case when v_e > 0 then 'open' end;
  end if;
  v_n := case when v_x = 0 then 0 when v_e > 0 then ceil(v_x / v_e)::integer end;

  -- (a) Mua 1 gói đúng mức (chỉ D, E1)
  if v_moment in ('d', 'e1') then
    v_waiting := exists (select 1 from public.events e where e.name = 'offer_supply_wait' and e.user_id = p_uid
                         and e.survey_id = s.id and e.props ->> 'moment' = v_moment);
    select o.status into v_order from public.boost_orders o
    where o.survey_id = s.id
      and (o.status in ('supply_check', 'awaiting_confirm', 'delivering')
           or (o.status = 'awaiting_payment' and o.qr_expires_at > now()))
    order by o.created_at desc limit 1;
    select max(coalesce(o.supply_checked_at, o.created_at)) + make_interval(hours => v_cool) into v_retry
    from public.boost_orders o where o.survey_id = s.id and o.status = 'supply_failed';

    if coalesce((select a2.value from public.app_settings a2 where a2.name = 'paid_enabled'), 'false') <> 'true' then
      v_pack := jsonb_build_object('status', 'paid_off');
    elsif v_order is not null then
      v_pack := jsonb_build_object('status', 'active_order', 'order_status', v_order);
    elsif v_retry > now() then
      v_pack := jsonb_build_object('status', 'cooldown', 'retry_at', v_retry, 'waiting', v_waiting);
    elsif coalesce(s.turns_needed, 0) + v_k > 500 then
      v_pack := jsonb_build_object('status', 'too_many');
    elsif public.fn__boost_cap_used() + 1 > public.fn__config('boost_system_cap') then
      v_pack := jsonb_build_object('status', 'cap');
    else
      v_supply := public.fn__boost_supply(s.id, v_k);
      if (v_supply ->> 'eligible')::integer < (v_supply ->> 'required')::integer then
        v_pack := jsonb_build_object('status', 'supply', 'waiting', v_waiting);
      else
        v_pack := jsonb_build_object('status', 'ok', 'turns', v_k, 'price_vnd', public.fn__pack_price(),
                                     'upper_bound', (v_supply ->> 'upper_bound')::boolean);
      end if;
    end if;
  end if;

  -- Gia hạn: form đang chạy chỉ cần xu; form đã đóng chịu luật 1 form và lượt chờ quá 48 giờ (cùng thứ tự fn_extend_survey)
  v_ext := jsonb_build_object('ok', true, 'reason', null);
  if v_moment = 'e2' then
    if public.fn__active_survey_count(p_uid, s.id) >= 1 then
      select * into a from public.surveys x
      where x.poster_id = p_uid and x.id <> s.id
        and (   x.status in ('pending_review', 'open', 'paused')
             or exists (select 1 from public.survey_extensions y where y.survey_id = x.id and y.status = 'pending'))
      order by x.created_at
      limit 1;
      v_ext := jsonb_build_object('ok', false, 'reason', 'one_form', 'other_id', a.id,
                                  'other_title', coalesce(nullif(trim(a.title), ''), 'Chưa đặt tên'), 'other_status', a.status);
    else
      select count(*) into v_stale from public.turns t
      where t.survey_id = s.id and t.status = 'pending_review'
        and t.submitted_at < now() - make_interval(hours => public.fn__config('pause_hours'))
        and (s.last_paste_at is null or s.last_paste_at < t.submitted_at);
      if v_stale > 0 then
        v_ext := jsonb_build_object('ok', false, 'reason', 'stale_pending', 'stale', v_stale,
                                    'pause_hours', public.fn__config('pause_hours'));
      end if;
    end if;
  end if;

  return jsonb_build_object(
    'survey_id', s.id, 'moment', v_moment, 'title', s.title, 'points_per_turn', v_ppt,
    'accepted', v_accepted, 'turns_needed', s.turns_needed, 'free_slots', v_free,
    'deadline', s.deadline, 'closed_at', s.closed_at,
    'pack', v_pack,
    'self', jsonb_build_object('wallet', v_wallet, 'k', v_k, 'need', v_need, 'x', v_x,
                               'e', round(v_e, 2), 'e_source', v_e_src, 'n', v_n),
    'extend', v_ext);
end;
$$;

-- Thẻ chào của người gọi, mỗi form tối đa 1 thẻ. Công tắc không áp cho người này thì trả [].
-- Không gồm form seed; form test chỉ khi công tắc ở 'team' (để nhóm thử trên form test).
create or replace function public.fn_my_boost_offers()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid  uuid := auth.uid();
  v_team boolean;
begin
  if v_uid is null or not public.fn__boost_offer_applies(v_uid) then
    return '[]'::jsonb;
  end if;
  v_team := coalesce((select lower(btrim(a.value)) from public.app_settings a where a.name = 'boost_offer_cards'), 'off') = 'team';
  return coalesce((
    select jsonb_agg(q.o order by q.created_at desc)
    from (
      select public.fn__boost_offer_for(v_uid, s.id) as o, s.created_at
      from public.surveys s
      where s.poster_id = v_uid and s.status in ('open', 'paused', 'closed') and not s.is_seed
        and (v_team or not s.is_test)
    ) q
    where q.o is not null), '[]'::jsonb);
end;
$$;


-- ============================================================================
-- Phần 4. fn__create_boost_order: thêm 2 luật mua sau công tắc
-- ============================================================================
-- Chép NGUYÊN VĂN từ 20261207090000_b1a_paid_turns.sql. Chỉ thêm khối "TT3" ngay sau bước trả lại đơn đang chờ:
-- công tắc áp cho người mua thì (1) form có đơn đang giao: FB033; (2) form có đơn không đạt cung trong
-- boost_retry_cooldown_hours giờ: FB034 kèm giờ thử lại. Công tắc tắt: hàm chạy y như bản B1a.
create or replace function public.fn__create_boost_order(p_buyer uuid, p_survey_id uuid, p_packs integer)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  s        public.surveys%rowtype;
  v_ppt    integer;
  v_turns  integer;
  v_supply jsonb;
  v_id     uuid;
  v_status text;
  v_retry  timestamptz;
begin
  if p_buyer is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'FB003';
  end if;
  if p_packs is null or p_packs < 1 or p_packs > 5 then
    raise exception 'MISSING_FIELDS: mỗi đơn từ 1 đến 5 gói' using errcode = 'FB004';
  end if;
  select * into s from public.surveys where id = p_survey_id for update;
  if not found or s.poster_id <> p_buyer then
    raise exception 'NOT_OWNER: không phải form của bạn' using errcode = 'FB003';
  end if;
  if s.status not in ('open', 'paused') or s.deadline is null or s.deadline <= now() then
    raise exception 'INVALID_STATE: chỉ mua gói cho form đã duyệt, đang mở hoặc tạm dừng, còn hạn chót' using errcode = 'FB002';
  end if;

  -- Bấm lại: còn đơn chưa xong ở bước kiểm tra cung hoặc thanh toán thì trả lại đơn đó
  select o.id into v_id from public.boost_orders o
  where o.buyer_id = p_buyer and o.survey_id = p_survey_id
    and (o.status in ('supply_check', 'awaiting_confirm') or (o.status = 'awaiting_payment' and o.qr_expires_at > now()))
  order by o.created_at desc limit 1;
  if found then
    return public.fn__order_json(v_id) || jsonb_build_object('existing', true);
  end if;

  -- TT3: mỗi form 1 đơn đang hoạt động (thêm "đang giao") và chờ sau đơn không đạt cung. Chỉ khi công tắc áp cho người mua.
  if public.fn__boost_offer_applies(p_buyer) then
    if exists (select 1 from public.boost_orders o where o.survey_id = s.id and o.status = 'delivering') then
      raise exception 'BOOST_ORDER_ACTIVE: Form đang nhận lượt từ một đơn Gói Tăng tốc. Mỗi form 1 đơn một lúc: đợi đơn đó giao xong rồi mua thêm.'
        using errcode = 'FB033';
    end if;
    select max(coalesce(o.supply_checked_at, o.created_at))
           + make_interval(hours => public.fn__setting_int('boost_retry_cooldown_hours', 3))
      into v_retry
    from public.boost_orders o where o.survey_id = s.id and o.status = 'supply_failed';
    if v_retry > now() then
      raise exception 'BOOST_RETRY_LATER: Chưa đủ người điền phù hợp cho form này. Thử lại sau % (giờ Việt Nam).',
        to_char(v_retry at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM')
        using errcode = 'FB034', detail = v_retry::text;
    end if;
  end if;

  v_ppt := s.points_per_turn;
  v_turns := p_packs * public.fn__pack_turns(v_ppt);
  if coalesce(s.turns_needed, 0) + v_turns > 500 then
    raise exception 'MISSING_FIELDS: mục tiêu form tối đa 500 lượt' using errcode = 'FB004';
  end if;
  -- Trần hệ thống: chặn trước khi tính cung và trước khi hiện QR
  perform pg_advisory_xact_lock(hashtext('fillback:boost_cap'));
  if public.fn__boost_cap_used() + p_packs > public.fn__config('boost_system_cap') then
    raise exception 'BOOST_CAP_REACHED: Hệ thống đang giao đủ % gói, chưa nhận thêm đơn. Thử lại sau.',
      public.fn__config('boost_system_cap') using errcode = 'FB023';
  end if;

  v_supply := public.fn__boost_supply(s.id, v_turns);
  -- Thiếu cung: Không đạt cung, không cấp QR. Đủ cung: form có câu sàng lọc thì chờ quản trị xác nhận
  -- (số tính ra chỉ là cận trên); không có câu sàng lọc thì cấp QR ngay bên dưới.
  v_status := case when (v_supply ->> 'eligible')::int < (v_supply ->> 'required')::int
                   then 'supply_failed' else 'supply_check' end;
  insert into public.boost_orders (survey_id, buyer_id, packs, points_per_turn, turns, unit_price_vnd, amount_vnd,
                                   status, supply_snapshot, supply_checked_at)
  values (s.id, p_buyer, p_packs, v_ppt, v_turns, public.fn__turn_price(v_ppt),
          v_turns * public.fn__turn_price(v_ppt), v_status, v_supply,
          case when v_status = 'supply_failed' or not (v_supply ->> 'upper_bound')::boolean then now() end)
  returning id into v_id;

  if v_status = 'supply_failed' then
    insert into public.events (name, user_id, survey_id, props)
    values ('offer_blocked', p_buyer, s.id, jsonb_build_object('reason', 'supply', 'order_id', v_id,
            'eligible', v_supply -> 'eligible', 'required', v_supply -> 'required'));
  elsif not (v_supply ->> 'upper_bound')::boolean then
    perform public.fn__issue_qr(v_id);
  end if;
  return public.fn__order_json(v_id) || jsonb_build_object('existing', false);
end;
$$;


-- ============================================================================
-- Phần 5. Quyền
-- ============================================================================
revoke all on function public.fn__boost_offer_applies(uuid) from public, anon, authenticated;
revoke all on function public.fn__boost_offer_for(uuid, uuid) from public, anon, authenticated;
revoke all on function public.fn_my_boost_offers() from public, anon, authenticated;
grant execute on function public.fn_my_boost_offers() to authenticated;
-- Ghi lại quyền cũ cho rõ (create or replace không đổi quyền)
revoke all on function public.fn_track(text, uuid, jsonb) from public, anon, authenticated;
grant execute on function public.fn_track(text, uuid, jsonb) to authenticated;
revoke all on function public.fn__create_boost_order(uuid, uuid, integer) from public, anon, authenticated;
