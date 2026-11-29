-- Migration 5 · Có Qua Có Lại · 28/11/2026
-- Hàm điểm lõi: ledger_post, hold_to_fund, release_from_fund, credit_purchase.
-- Theo docs/contracts.md mục 0.1 (thứ tự khóa), 0.2 (chống trùng), 3 (hàm điểm).

-- Phần 1. ledger_post: ghi 1 dòng sổ điểm. Không tự chống trùng: hàm gọi kiểm tra trước
-- trong lúc đang khóa ví. Unique của sổ là lớp chặn cuối.
create function public.ledger_post(
  p_user_id   uuid,
  p_type      public.ledger_type,
  p_amount    integer,
  p_reference text,
  p_breakdown jsonb default '[]'::jsonb,
  p_survey_id uuid default null,
  p_turn_id   uuid default null,
  p_reason    text default null
) returns bigint
language plpgsql security definer set search_path = '' as $$
declare
  v_id bigint;
begin
  if p_reference is null or length(trim(p_reference)) = 0 then
    raise exception 'MISSING_FIELDS: thiếu mã tham chiếu' using errcode = 'PT004';
  end if;

  insert into public.point_transactions
    (user_id, type, amount, reference_code, batch_breakdown, survey_id, turn_id, reason, actor_id)
  values
    (p_user_id, p_type, p_amount, p_reference, coalesce(p_breakdown, '[]'::jsonb),
     p_survey_id, p_turn_id, p_reason, auth.uid())
  returning id into v_id;

  return v_id;
end;
$$;

-- Phần 2. hold_to_fund: giữ trước điểm của người đăng vào quỹ bài
create function public.hold_to_fund(p_survey_id uuid, p_amount integer, p_reference text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_poster    uuid;
  v_status    public.survey_status;
  v_available integer;
  v_left      integer;
  v_take      integer;
  v_fund      integer;
  v_breakdown jsonb := '[]'::jsonb;
  r           record;
begin
  if p_amount is null or p_amount <= 0 then
    raise exception 'MISSING_FIELDS: số điểm giữ trước phải lớn hơn 0' using errcode = 'PT004';
  end if;
  if p_reference is null or length(trim(p_reference)) = 0 then
    raise exception 'MISSING_FIELDS: thiếu mã tham chiếu' using errcode = 'PT004';
  end if;

  -- Khóa 1: dòng bài
  select s.poster_id, s.status into v_poster, v_status
  from public.surveys s
  where s.id = p_survey_id
  for update;
  if not found then
    raise exception 'INVALID_STATE: không tìm thấy bài' using errcode = 'PT002';
  end if;
  if v_status not in ('pending_review', 'open', 'paused') then
    raise exception 'INVALID_STATE: bài đang ở trạng thái %', v_status using errcode = 'PT002';
  end if;

  -- Khóa 2: ví người đăng
  perform 1 from public.wallets w where w.user_id = v_poster for update;
  if not found then
    raise exception 'INSUFFICIENT_POINTS: cần %, đang có 0, thiếu %', p_amount, p_amount
      using errcode = 'PT001';
  end if;

  -- Chống trùng: cùng mã tham chiếu thì không trừ thêm
  if exists (select 1 from public.point_transactions t
             where t.reference_code = p_reference and t.type = 'hold' and t.user_id = v_poster) then
    select coalesce(sum(f.points_remaining), 0)::integer into v_fund
    from public.fund_allocations f where f.survey_id = p_survey_id;
    return jsonb_build_object('duplicate', true, 'held', 0, 'fund_remaining', v_fund);
  end if;

  -- Khóa 3: các lô dùng được, theo id
  perform 1 from public.point_batches b
  where b.user_id = v_poster and b.remaining > 0 and not b.is_locked and b.expires_at > now()
  order by b.id
  for update;

  select coalesce(sum(b.remaining), 0)::integer into v_available
  from public.point_batches b
  where b.user_id = v_poster and b.remaining > 0 and not b.is_locked and b.expires_at > now();

  if v_available < p_amount then
    raise exception 'INSUFFICIENT_POINTS: cần %, đang có %, thiếu %',
      p_amount, v_available, p_amount - v_available
      using errcode = 'PT001';
  end if;

  -- Trừ lô hết hạn sớm nhất trước
  v_left := p_amount;
  for r in
    select b.id, b.remaining
    from public.point_batches b
    where b.user_id = v_poster and b.remaining > 0 and not b.is_locked and b.expires_at > now()
    order by b.expires_at, b.created_at, b.id
  loop
    exit when v_left = 0;
    v_take := least(r.remaining, v_left);

    update public.point_batches set remaining = remaining - v_take where id = r.id;

    insert into public.fund_allocations
      (survey_id, contributor_id, batch_id, points_allocated, points_remaining, hold_reference)
    values (p_survey_id, v_poster, r.id, v_take, v_take, p_reference);

    v_breakdown := v_breakdown || jsonb_build_array(jsonb_build_object('batch', r.id, 'points', -v_take));
    v_left := v_left - v_take;
  end loop;

  perform public.ledger_post(v_poster, 'hold', -p_amount, p_reference, v_breakdown, p_survey_id, null, null);

  select coalesce(sum(f.points_remaining), 0)::integer into v_fund
  from public.fund_allocations f where f.survey_id = p_survey_id;

  return jsonb_build_object('duplicate', false, 'held', p_amount, 'fund_remaining', v_fund);
end;
$$;

-- Phần 3. release_from_fund: hoàn phần còn trống trong quỹ về ví người đã góp
create function public.release_from_fund(p_survey_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_free      integer;
  v_left      integer;
  v_take      integer;
  v_seq       integer;
  v_ref       text;
  v_new_batch uuid;
  v_totals    jsonb := '{}'::jsonb;
  v_parts     jsonb := '{}'::jsonb;
  r           record;
  u           record;
begin
  -- Khóa 1: dòng bài. Mọi hàm đổi fund_allocations đều khóa dòng bài trước,
  -- nên giữ khóa này thì các phần quỹ của bài không bị đổi song song.
  perform 1 from public.surveys s where s.id = p_survey_id for update;
  if not found then
    raise exception 'INVALID_STATE: không tìm thấy bài' using errcode = 'PT002';
  end if;

  v_free := public.fund_free_points(p_survey_id);
  if v_free <= 0 then
    return jsonb_build_object('released', 0);
  end if;

  update public.surveys set release_seq = release_seq + 1
  where id = p_survey_id
  returning release_seq into v_seq;
  v_ref := 'survey:' || p_survey_id::text || ':release:' || v_seq::text;

  -- Khóa 2: ví của những người góp, theo user_id. Lô của mỗi người chỉ đổi khi đang giữ ví người đó.
  perform 1 from public.wallets w
  where w.user_id in (select f.contributor_id from public.fund_allocations f
                      where f.survey_id = p_survey_id and f.points_remaining > 0)
  order by w.user_id
  for update;

  -- Hoàn phần có lô gốc hết hạn muộn nhất trước; phần ở lại quỹ (đang khóa cho lượt)
  -- là phần lô gốc hết hạn sớm, sẽ bị trừ trước khi chấp nhận lượt.
  v_left := v_free;
  for r in
    select f.id as alloc_id, f.contributor_id, f.batch_id, f.points_remaining, b.expires_at
    from public.fund_allocations f
    join public.point_batches b on b.id = f.batch_id
    where f.survey_id = p_survey_id and f.points_remaining > 0
    order by b.expires_at desc nulls last, f.id
  loop
    exit when v_left = 0;
    v_take := least(r.points_remaining, v_left);

    update public.fund_allocations set points_remaining = points_remaining - v_take where id = r.alloc_id;

    if r.expires_at > now() then
      update public.point_batches set remaining = remaining + v_take where id = r.batch_id;
      v_new_batch := r.batch_id;
    else
      insert into public.point_batches
        (user_id, source, amount_original, remaining, is_locked, expires_at, source_ref)
      values (r.contributor_id, 'refund_extension', v_take, v_take, false, now() + interval '30 days', v_ref)
      returning id into v_new_batch;
    end if;

    v_totals := jsonb_set(v_totals, array[r.contributor_id::text],
                  to_jsonb(coalesce((v_totals ->> r.contributor_id::text)::integer, 0) + v_take));
    v_parts := jsonb_set(v_parts, array[r.contributor_id::text],
                  coalesce(v_parts -> r.contributor_id::text, '[]'::jsonb)
                  || jsonb_build_array(jsonb_build_object('batch', v_new_batch, 'points', v_take,
                                                         'from_batch', r.batch_id)));
    v_left := v_left - v_take;
  end loop;

  for u in select e.key as user_key, e.value as total from jsonb_each(v_totals) e loop
    perform public.ledger_post(u.user_key::uuid, 'release', (u.total #>> '{}')::integer, v_ref,
                               v_parts -> u.user_key, p_survey_id, null, null);
  end loop;

  return jsonb_build_object('released', v_free - v_left, 'release_seq', v_seq);
end;
$$;

-- Phần 4. credit_purchase: cộng 100 điểm mua, hạn 12 tháng
create function public.credit_purchase(p_user_id uuid, p_payment_ref text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_ref   text;
  v_batch uuid;
begin
  if p_payment_ref is null or length(trim(p_payment_ref)) = 0 then
    raise exception 'MISSING_FIELDS: thiếu mã chuyển khoản' using errcode = 'PT004';
  end if;
  v_ref := 'payment:' || trim(p_payment_ref);

  perform 1 from public.wallets w where w.user_id = p_user_id for update;
  if not found then
    raise exception 'INVALID_STATE: người dùng chưa có ví' using errcode = 'PT002';
  end if;

  if exists (select 1 from public.point_transactions t
             where t.reference_code = v_ref and t.type = 'purchase' and t.user_id = p_user_id) then
    select b.id into v_batch
    from public.point_batches b
    where b.user_id = p_user_id and b.source = 'purchased' and b.source_ref = v_ref
    order by b.created_at
    limit 1;
    return jsonb_build_object('duplicate', true, 'batch_id', v_batch, 'points', 100);
  end if;

  insert into public.point_batches
    (user_id, source, amount_original, remaining, is_locked, expires_at, source_ref)
  values (p_user_id, 'purchased', 100, 100, false, now() + interval '12 months', v_ref)
  returning id into v_batch;

  perform public.ledger_post(p_user_id, 'purchase', 100, v_ref,
          jsonb_build_array(jsonb_build_object('batch', v_batch, 'points', 100)), null, null, null);

  return jsonb_build_object('duplicate', false, 'batch_id', v_batch, 'points', 100);
end;
$$;

-- Phần 5. Quyền: cả 4 hàm là nội bộ, không cấp cho client
revoke all on function public.ledger_post(uuid, public.ledger_type, integer, text, jsonb, uuid, uuid, text)
  from public, anon, authenticated;
revoke all on function public.hold_to_fund(uuid, integer, text) from public, anon, authenticated;
revoke all on function public.release_from_fund(uuid) from public, anon, authenticated;
revoke all on function public.credit_purchase(uuid, text) from public, anon, authenticated;
