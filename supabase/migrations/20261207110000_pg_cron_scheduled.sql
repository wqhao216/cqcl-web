-- Batch CRON: chạy tác vụ định kỳ bằng pg_cron trong Supabase thay cho lịch GitHub Actions.
-- GitHub Actions bỏ lịch */5 (05/12 19:40 đến 06/12 13:00 chỉ chạy 3 lần), nên các mốc 48h, 72h, 120h,
-- nhắc 6h, đóng form quá hạn và quyết toán đơn Gói Tăng tốc bị trễ nhiều giờ.
--
-- Cách làm (không đổi logic mốc thời gian):
--   1. Tách thân fn_run_deadlines và fn_run_boost_orders thành 2 hàm nội bộ không nhận mã bí mật:
--      fn__run_deadlines_core() và fn__run_boost_orders_core(). Thân hàm chép nguyên văn từ
--      20261206120000_a7_notifications.sql (Phần 5) và 20261207090000_b1a_paid_turns.sql (Phần 8),
--      chỉ bỏ dòng kiểm mã bí mật. Không cấp quyền cho client.
--   2. fn_run_deadlines(p_secret) và fn_run_boost_orders(p_secret) (route sync gọi khi chạy tay):
--      kiểm mã bí mật, lấy khóa chung, rồi gọi hàm nội bộ. Kết quả giữ nguyên dạng cũ;
--      nếu đang có lần khác chạy thì trả {"skipped": true} và không làm gì.
--   3. fn__run_scheduled() cho pg_cron: lấy khóa chung, chạy deadlines rồi boost (đúng thứ tự cũ của route).
--      Không nhận mã bí mật: pg_cron chạy bằng vai trò postgres (chủ hàm) ngay trong DB, nên không cần
--      lưu PLUGIN_SECRET vào cron.job. Không cấp cho anon, authenticated.
--   4. Lên lịch 'fillback-deadlines' mỗi 5 phút (chạy lại migration không tạo job thứ hai).
--
-- Khóa chung: pg_try_advisory_xact_lock(20261206, 1), tự nhả khi giao dịch kết thúc. Lần chạy nào không lấy
-- được khóa (lần khác đang chạy) thì bỏ qua ngay, không chờ. Chạy lại nhiều lần chỉ có tác động một lần
-- như trước: các khối bên trong vẫn chống trùng theo trạng thái và reference_code.
--
-- Trước khi db push: bật extension pg_cron trên Supabase Dashboard (Database → Extensions).
-- Dòng create extension dưới đây chỉ để chạy lại không lỗi khi đã bật.

create extension if not exists pg_cron with schema pg_catalog;

-- ============================================================================
-- Phần 1. Khóa chung cho mọi lần chạy tác vụ định kỳ
-- ============================================================================
create or replace function public.fn__try_scheduled_lock()
returns boolean language sql volatile security definer set search_path = '' as $$
  select pg_catalog.pg_try_advisory_xact_lock(20261206, 1);
$$;

-- ============================================================================
-- Phần 2. Hàm nội bộ: thân fn_run_deadlines (chép từ a7_notifications, bỏ dòng kiểm mã bí mật)
-- ============================================================================
create or replace function public.fn__run_deadlines_core()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_old_sub   text := current_setting('request.jwt.claim.sub', true);
  v_old_all   text := current_setting('request.jwt.claims', true);
  v_run       bigint;
  v_err       text := '';
  v_n         integer;
  v_holds     integer := 0;
  v_paused    integer := 0;
  v_accepted  integer := 0;
  v_ops       integer := 0;
  v_closed    integer := 0;
  v_released  integer := 0;
  v_notified  integer := 0;
  v_paused0   uuid[];
  v_reasons   text[];
  v_r         jsonb;
  v_accept_h  interval;
  v_ops_h     interval;
  v_pause_h   interval;
  v_last      timestamptz;
  v_title     text;
  v_poster    uuid;
  r           record;
begin
  insert into public.job_runs default values returning id into v_run;

  -- Form đang tạm dừng vì chưa dán mã lúc bắt đầu chạy (để đếm form mới bị tạm dừng trong lần chạy này)
  v_paused0 := array(select s.id from public.surveys s
                     where s.status = 'paused' and s.paused_reason = 'unreconciled_48h');

  -- a. Lượt filling quá giờ giữ chỗ → hold_expired. Cùng điều kiện mà fund_free_points và màn hình đang dùng
  --    (status = 'filling' and hold_until < now()), nên quỹ form không đổi cách tính: xu của lượt đã được
  --    coi là trả về quỹ từ lúc hết giờ. Khóa dòng bài trước rồi mới đổi lượt (contracts 0.1).
  begin
    for r in
      select distinct t.survey_id from public.turns t
      where t.status = 'filling' and t.hold_until < now()
      order by t.survey_id
    loop
      begin
        perform 1 from public.surveys s where s.id = r.survey_id for update;
        update public.turns set status = 'hold_expired'
         where survey_id = r.survey_id and status = 'filling' and hold_until < now();
        get diagnostics v_n = row_count;
        v_holds := v_holds + v_n;
        -- Form đang tạm dừng vì hết suất có thể mở lại
        perform public.fn_refresh_survey_status(r.survey_id);
      exception when others then
        v_err := v_err || format('a[%s]: %s %s; ', r.survey_id, sqlstate, sqlerrm);
      end;
    end loop;
  exception when others then
    v_err := v_err || format('a: %s %s; ', sqlstate, sqlerrm);
  end;

  -- c. Tự chấp nhận sau auto_accept_hours, đúng 6 điều kiện (CLAUDE.md):
  --    (1) chưa chấp nhận hay từ chối: status = 'pending_review'; (2) mã đã khớp: matched_at;
  --    (3) không cờ tốc độ; (4) không phải lượt thứ 21 trở đi trong ngày;
  --    (5) không có tranh chấp đang mở với lượt hoặc form: không có dòng disputes status 'open' theo turn_id
  --        hoặc survey_id (Batch A4);
  --    (6) người điền không bị hạn chế (profiles.restricted).
  --    Lượt không đủ điều kiện vẫn ở pending_review để người đăng xử lý; tới ops_hours mới sang ops_review.
  --    Chạy lại không cộng trùng: fn_accept_turns bỏ qua lượt đã accepted, sổ chống trùng theo turn:<id>.
  begin
    v_accept_h := make_interval(hours => public.fn__config('auto_accept_hours'));
    for r in
      select tt.id, sv.poster_id
      from public.turns tt
      join public.surveys sv on sv.id = tt.survey_id
      join public.profiles pf on pf.id = tt.filler_id
      where tt.status = 'pending_review'
        and tt.submitted_at < now() - v_accept_h
        and sv.status in ('open', 'paused', 'closed')
        and tt.matched_at is not null
        and not tt.flag_speed
        and not tt.flag_over_daily
        and not exists (select 1 from public.disputes dp
                        where dp.status = 'open' and (dp.turn_id = tt.id or dp.survey_id = tt.survey_id))
        and not pf.restricted
      order by tt.submitted_at
      limit 500
    loop
      begin
        perform public.fn__act_as(r.poster_id);
        v_r := public.fn_accept_turns(array[r.id]);
        if jsonb_array_length(v_r -> 'accepted') > 0 then
          update public.turns set decided_by = 'auto_72h', decided_by_user = null where id = r.id;
          v_accepted := v_accepted + 1;
        end if;
      exception when others then
        v_err := v_err || format('c[%s]: %s %s; ', r.id, sqlstate, sqlerrm);
      end;
    end loop;
  exception when others then
    v_err := v_err || format('c: %s %s; ', sqlstate, sqlerrm);
  end;
  perform set_config('request.jwt.claim.sub', coalesce(v_old_sub, ''), true);
  perform set_config('request.jwt.claims', coalesce(v_old_all, ''), true);

  -- d. Lượt pending_review quá ops_hours → ops_review cho nhóm vận hành. KHÔNG chấp nhận, không đổi xu
  --    (xu của lượt vẫn khóa trong quỹ form). Ghi lý do vào ops_reasons và audit_log.
  --    Lượt không có lý do nào (đáng lẽ đã được tự chấp nhận ở khối c nhưng khối c lỗi) thì để lần chạy sau.
  begin
    v_ops_h := make_interval(hours => public.fn__config('ops_hours'));
    for r in
      select tt.id, tt.survey_id, tt.matched_at, tt.flag_speed, tt.flag_over_daily, pf.restricted,
             exists (select 1 from public.disputes dp
                     where dp.status = 'open' and (dp.turn_id = tt.id or dp.survey_id = tt.survey_id)) as dispute_open
      from public.turns tt
      join public.profiles pf on pf.id = tt.filler_id
      where tt.status = 'pending_review' and tt.submitted_at < now() - v_ops_h
      order by tt.survey_id, tt.id
    loop
      begin
        v_reasons := array_remove(array[
          case when r.matched_at is null then 'unmatched' end,
          case when r.flag_speed then 'flagged' end,
          case when r.flag_over_daily then 'over_daily' end,
          case when r.restricted then 'restricted' end,
          case when r.dispute_open then 'dispute_open' end], null);
        continue when cardinality(v_reasons) = 0;

        perform 1 from public.surveys s where s.id = r.survey_id for update;
        update public.turns set status = 'ops_review', ops_reasons = v_reasons
         where id = r.id and status = 'pending_review';
        if found then
          insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
          values (null, 'move_to_ops', 'turns', r.id, 'Quá mốc chuyển vận hành mà chưa có quyết định',
                  jsonb_build_object('survey_id', r.survey_id, 'ops_reasons', to_jsonb(v_reasons),
                                     'ops_hours', public.fn__config('ops_hours')));
          v_ops := v_ops + 1;
        end if;
      exception when others then
        v_err := v_err || format('d[%s]: %s %s; ', r.id, sqlstate, sqlerrm);
      end;
    end loop;
  exception when others then
    v_err := v_err || format('d: %s %s; ', sqlstate, sqlerrm);
  end;

  -- e. Form open hoặc paused đã qua hạn chót: đóng với close_reason 'deadline'.
  --    fn_close_survey gọi release_from_fund: hoàn phần xu trống về đúng lô gốc của người đã góp
  --    (lô gốc đã hết hạn thì tạo lô refund_extension 30 ngày). Xu của lượt đang chờ duyệt vẫn khóa trong quỹ.
  begin
    for r in
      select s.id from public.surveys s
      where s.status in ('open', 'paused') and s.deadline is not null and s.deadline <= now()
      order by s.id
    loop
      begin
        v_r := public.fn_close_survey(r.id, 'deadline');
        if not coalesce((v_r ->> 'already_closed')::boolean, false) then
          v_closed := v_closed + 1;
        end if;
      exception when others then
        v_err := v_err || format('e[%s]: %s %s; ', r.id, sqlstate, sqlerrm);
      end;
    end loop;
  exception when others then
    v_err := v_err || format('e: %s %s; ', sqlstate, sqlerrm);
  end;

  -- b. Tạm dừng form có lượt chờ quá pause_hours mà người đăng chưa dán mã kể từ T0 của lượt,
  --    và mở lại form đã đủ điều kiện. Dùng lại đúng fn_refresh_survey_status (cùng luật khi người đăng dán mã).
  --    Form vừa tạm dừng vì chưa đối soát: trigger surveys_notify báo người đăng (Batch A7).
  begin
    for r in
      select s.id from public.surveys s where s.status in ('open', 'paused') order by s.id
    loop
      begin
        perform public.fn_refresh_survey_status(r.id);
      exception when others then
        v_err := v_err || format('b[%s]: %s %s; ', r.id, sqlstate, sqlerrm);
      end;
    end loop;
    select count(*) into v_paused from public.surveys s
    where s.status = 'paused' and s.paused_reason = 'unreconciled_48h' and not (s.id = any (v_paused0));
  exception when others then
    v_err := v_err || format('b: %s %s; ', sqlstate, sqlerrm);
  end;

  -- f. Form đã đóng còn xu trống thì hoàn về ví người đã góp (Batch A4). Xu của lượt bị từ chối khóa trong quỹ
  --    tới hết hạn khiếu nại; form đã đóng thì không ai làm mới form nữa, nên tác vụ định kỳ hoàn khi hết hạn.
  --    fn_refresh_survey_status với form closed chỉ gọi release_from_fund (chống trùng theo release_seq).
  begin
    for r in
      select s.id from public.surveys s
      where s.status = 'closed'
        and exists (select 1 from public.fund_allocations f where f.survey_id = s.id and f.points_remaining > 0)
      order by s.id
    loop
      begin
        if public.fund_free_points(r.id) > 0 then
          perform public.fn_refresh_survey_status(r.id);
          v_released := v_released + 1;
        end if;
      exception when others then
        v_err := v_err || format('f[%s]: %s %s; ', r.id, sqlstate, sqlerrm);
      end;
    end loop;
  exception when others then
    v_err := v_err || format('f: %s %s; ', sqlstate, sqlerrm);
  end;

  -- g. Thông báo cho người đăng (Batch A7). Chỉ tạo thông báo, không đổi xu hay trạng thái.
  --    g1. Có lượt chờ đối soát: lượt pending_review đã qua T0 + 6 giờ. Gom theo form, mỗi form tối đa
  --        1 thông báo mỗi 6 giờ, và chỉ báo khi có lượt mới qua mốc 6 giờ kể từ lần báo trước
  --        (không nhắc lại mãi cùng một nhóm lượt; mốc 48 giờ có nhắc riêng ở g2).
  --    g2. Mốc 48 giờ (pause_hours): nhắc người đăng khi có lượt mới qua mốc kể từ lần nhắc trước, tối đa
  --        1 lần mỗi 6 giờ mỗi form. Form vừa bị tạm dừng vì chưa đối soát thì không nhắc thêm:
  --        thông báo "Form tạm dừng" (trigger) đã nói việc cần làm.
  --    Khóa dòng form trước khi kiểm tra, nên 2 lần chạy chồng nhau không tạo 2 thông báo.
  --    dedupe_key gắn với lúc báo gửi của lượt mới nhất đã qua mốc: cùng nhóm lượt thì cùng khóa,
  --    chạy lại bao nhiêu lần cũng chỉ có 1 thông báo.
  begin
    v_pause_h := make_interval(hours => public.fn__config('pause_hours'));
    for r in
      select tt.survey_id,
             count(*)::integer as n_pending,
             max(tt.submitted_at) filter (where tt.submitted_at <= now() - interval '6 hours') as last_6h,
             max(tt.submitted_at) filter (where tt.submitted_at <= now() - v_pause_h) as last_48h,
             count(*) filter (where tt.submitted_at <= now() - v_pause_h)::integer as n_48h
      from public.turns tt
      where tt.status = 'pending_review'
      group by tt.survey_id
      having max(tt.submitted_at) filter (where tt.submitted_at <= now() - interval '6 hours') is not null
      order by tt.survey_id
    loop
      begin
        select s.poster_id, coalesce(nullif(btrim(s.title), ''), 'Form không có tiêu đề')
          into v_poster, v_title
          from public.surveys s where s.id = r.survey_id for update;

        -- g1. Lượt chờ đối soát
        select max(n.created_at) into v_last from public.notifications n
        where n.kind = 'turns_pending' and n.dedupe_key like 'pending:' || r.survey_id || ':%';
        if (v_last is null or v_last <= now() - interval '6 hours')
           and r.last_6h + interval '6 hours' > coalesce(v_last, '-infinity'::timestamptz) then
          if public.fn__notify(
               v_poster,
               'turns_pending',
               format('Có %s lượt chờ đối soát', r.n_pending),
               format('Form "%s" có %s lượt đang chờ bạn đối soát. Dán mã từ bảng phản hồi để chấp nhận lượt đúng.',
                      v_title, r.n_pending),
               '/poster/surveys/' || r.survey_id || '/reconcile',
               'pending:' || r.survey_id || ':' || floor(extract(epoch from r.last_6h) * 1000)::bigint::text) then
            v_notified := v_notified + 1;
          end if;
        end if;

        -- g2. Nhắc ở mốc 48 giờ
        if r.last_48h is not null
           and not exists (select 1 from public.surveys s
                           where s.id = r.survey_id and s.status = 'paused' and s.paused_reason = 'unreconciled_48h') then
          select max(n.created_at) into v_last from public.notifications n
          where n.kind = 'reconcile_reminder' and n.dedupe_key like 'remind48:' || r.survey_id || ':%';
          if (v_last is null or v_last <= now() - interval '6 hours')
             and r.last_48h + v_pause_h > coalesce(v_last, '-infinity'::timestamptz) then
            if public.fn__notify(
                 v_poster,
                 'reconcile_reminder',
                 format('Nhắc đối soát: %s lượt đã chờ quá %s giờ', r.n_48h, public.fn__config('pause_hours')),
                 format('Form "%s" có lượt chờ quá %s giờ. Dán mã từ bảng phản hồi để quyết định lượt; '
                        || 'nếu chưa dán mã lần nào kể từ lúc lượt báo gửi, form sẽ tạm dừng.',
                        v_title, public.fn__config('pause_hours')),
                 '/poster/surveys/' || r.survey_id || '/reconcile',
                 'remind48:' || r.survey_id || ':' || floor(extract(epoch from r.last_48h) * 1000)::bigint::text) then
              v_notified := v_notified + 1;
            end if;
          end if;
        end if;
      exception when others then
        v_err := v_err || format('g[%s]: %s %s; ', r.survey_id, sqlstate, sqlerrm);
      end;
    end loop;
  exception when others then
    v_err := v_err || format('g: %s %s; ', sqlstate, sqlerrm);
  end;

  update public.job_runs
     set finished_at = clock_timestamp(), holds_expired = v_holds, forms_paused = v_paused,
         auto_accepted = v_accepted, moved_to_ops = v_ops, forms_closed = v_closed,
         funds_released = v_released, notifications_sent = v_notified, error = nullif(left(v_err, 4000), '')
   where id = v_run;

  return jsonb_build_object('run_id', v_run, 'holds_expired', v_holds, 'forms_paused', v_paused,
                            'auto_accepted', v_accepted, 'moved_to_ops', v_ops, 'forms_closed', v_closed,
                            'funds_released', v_released, 'notifications_sent', v_notified,
                            'error', nullif(left(v_err, 4000), ''));
end;
$$;

-- ============================================================================
-- Phần 3. Hàm nội bộ: thân fn_run_boost_orders (chép từ b1a_paid_turns, bỏ dòng kiểm mã bí mật)
-- ============================================================================
create or replace function public.fn__run_boost_orders_core()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_err      text := '';
  v_expired  integer := 0;
  v_closed   integer := 0;
  v_settled  integer := 0;
  v_n        integer;
  v_done     integer;
  r          record;
begin

  begin
    update public.boost_orders set status = 'payment_expired'
     where status = 'awaiting_payment' and qr_expires_at <= now();
    get diagnostics v_expired = row_count;
  exception when others then
    v_err := v_err || format('a: %s %s; ', sqlstate, sqlerrm);
  end;

  begin
    for r in
      select o.id, o.survey_id from public.boost_orders o join public.surveys s on s.id = o.survey_id
      where o.status = 'delivering'
        and (o.delivery_ends_at <= now() or s.status = 'closed' or (s.deadline is not null and s.deadline <= now())
             or (select count(*) from public.turns t where t.order_id = o.id and t.status = 'accepted') >= o.turns)
      order by o.survey_id, o.id
    loop
      begin
        perform 1 from public.surveys where id = r.survey_id for update;
        update public.boost_orders set status = 'awaiting_settlement', delivery_closed_at = now()
         where id = r.id and status = 'delivering';
        get diagnostics v_n = row_count;
        v_closed := v_closed + v_n;
        -- Form chỉ còn sống nhờ suất Paid: tạm dừng nếu quỹ Free không đủ
        perform public.fn_refresh_survey_status(r.survey_id);
      exception when others then
        v_err := v_err || format('b[%s]: %s %s; ', r.id, sqlstate, sqlerrm);
      end;
    end loop;
  exception when others then
    v_err := v_err || format('b: %s %s; ', sqlstate, sqlerrm);
  end;

  begin
    for r in
      select o.id, o.survey_id, o.turns, o.unit_price_vnd from public.boost_orders o
      where o.status = 'awaiting_settlement'
        and not exists (select 1 from public.turns t
                        where t.order_id = o.id
                          and (   (t.status = 'filling' and t.hold_until >= now())
                               or t.status in ('pending_review', 'ops_review', 'disputed')
                               or (t.status = 'rejected' and t.dispute_until > now())))
      order by o.survey_id, o.id
    loop
      begin
        perform 1 from public.surveys where id = r.survey_id for update;
        perform 1 from public.boost_orders where id = r.id for update;
        select count(*) into v_done from public.turns t where t.order_id = r.id and t.status = 'accepted';
        update public.boost_orders
           set status = case when (r.turns - least(v_done, r.turns)) > 0 then 'refund_due' else 'completed' end,
               settled_at = now(), delivered_turns = least(v_done, r.turns),
               refund_vnd = (r.turns - least(v_done, r.turns)) * r.unit_price_vnd
         where id = r.id and status = 'awaiting_settlement';
        get diagnostics v_n = row_count;
        if v_n > 0 then
          insert into public.audit_log (actor_id, action, entity, entity_id, reason, details)
          values (null, 'boost_settle', 'boost_orders', r.id, 'Quyết toán đơn gói',
                  jsonb_build_object('turns', r.turns, 'delivered', least(v_done, r.turns),
                                     'refund_vnd', (r.turns - least(v_done, r.turns)) * r.unit_price_vnd));
        end if;
        v_settled := v_settled + v_n;
      exception when others then
        v_err := v_err || format('c[%s]: %s %s; ', r.id, sqlstate, sqlerrm);
      end;
    end loop;
  exception when others then
    v_err := v_err || format('c: %s %s; ', sqlstate, sqlerrm);
  end;

  return jsonb_build_object('payments_expired', v_expired, 'deliveries_closed', v_closed,
                            'orders_settled', v_settled, 'error', nullif(left(v_err, 4000), ''));
end;
$$;

-- ============================================================================
-- Phần 4. Hai hàm có mã bí mật (route sync, chạy tay từ GitHub Actions): kiểm mã, lấy khóa chung, gọi hàm nội bộ.
-- Tên, tham số và dạng kết quả giữ nguyên; thêm trường hợp {"skipped": true} khi lần khác đang chạy.
-- ============================================================================
create or replace function public.fn_run_deadlines(p_secret text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform public.fn__check_plugin_secret(p_secret);
  if not public.fn__try_scheduled_lock() then
    return jsonb_build_object('skipped', true, 'run_id', null, 'error', null);
  end if;
  return public.fn__run_deadlines_core();
end;
$$;

create or replace function public.fn_run_boost_orders(p_secret text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform public.fn__check_plugin_secret(p_secret);
  if not public.fn__try_scheduled_lock() then
    return jsonb_build_object('skipped', true, 'error', null);
  end if;
  return public.fn__run_boost_orders_core();
end;
$$;

-- ============================================================================
-- Phần 5. Hàm pg_cron gọi mỗi 5 phút. Không nhận mã bí mật, không cấp cho client.
-- Lỗi từng khối của phần đơn gói không có bảng riêng, nên ghi nối vào job_runs.error của lần chạy này
-- (trước đây route ghi vào log Vercel). Phần deadlines ghi job_runs như cũ.
-- ============================================================================
create or replace function public.fn__run_scheduled()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_dl jsonb;
  v_bo jsonb;
begin
  if not public.fn__try_scheduled_lock() then
    return jsonb_build_object('skipped', true);
  end if;
  v_dl := public.fn__run_deadlines_core();
  v_bo := public.fn__run_boost_orders_core();
  if v_bo ->> 'error' is not null then
    update public.job_runs
       set error = left(concat_ws('; ', error, 'boost: ' || (v_bo ->> 'error')), 4000)
     where id = (v_dl ->> 'run_id')::bigint;
  end if;
  return jsonb_build_object('skipped', false, 'deadlines', v_dl, 'boost', v_bo);
end;
$$;

-- ============================================================================
-- Phần 6. Quyền. Hàm nội bộ và fn__run_scheduled: không ai ngoài chủ hàm (postgres, cũng là người chạy pg_cron).
-- fn_run_deadlines, fn_run_boost_orders: create or replace giữ nguyên quyền anon, authenticated đã cấp.
-- ============================================================================
revoke all on function public.fn__try_scheduled_lock() from public, anon, authenticated;
revoke all on function public.fn__run_deadlines_core() from public, anon, authenticated;
revoke all on function public.fn__run_boost_orders_core() from public, anon, authenticated;
revoke all on function public.fn__run_scheduled() from public, anon, authenticated;

-- ============================================================================
-- Phần 7. Lịch pg_cron. Job đã có thì gỡ rồi tạo lại, nên chạy lại migration vẫn chỉ có 1 job.
-- ============================================================================
do $$
begin
  if exists (select 1 from cron.job where jobname = 'fillback-deadlines') then
    perform cron.unschedule('fillback-deadlines');
  end if;
  perform cron.schedule('fillback-deadlines', '*/5 * * * *', 'select public.fn__run_scheduled()');
end;
$$;
