-- Kiểm thử M3: fn_submit_survey, fn_review_survey, trigger surveys_reset_approved_minutes.
-- Tự bọc begin/rollback nên không để lại dữ liệu.
-- Đạt: "Success. No rows returned". Không đạt: SQL Editor báo lỗi kèm mã T1 đến T10.
begin;

do $$
declare
  v_u  uuid := gen_random_uuid();
  v_s  uuid;
  v_s2 uuid;
  v_r  jsonb;
begin
  -- Chuẩn bị: 1 tài khoản đã hoàn tất hồ sơ, ví có 30 điểm kiếm được
  insert into auth.users (id, email, aud, role)
  values (v_u, 'm3-' || v_u::text || '@cqcl.local', 'authenticated', 'authenticated');

  update public.profiles
     set school = 'UEH', year_of_study = 3, major_group = 'CNTT',
         confirmed_18_at = now(), agreed_terms_at = now(), agreed_data_at = now(), onboarded_at = now()
   where id = v_u;

  insert into public.wallets (user_id) values (v_u);
  insert into public.point_batches (user_id, source, amount_original, remaining, is_locked, expires_at, source_ref)
  values (v_u, 'earned', 30, 30, false, now() + interval '30 days', 'test:m3');
  insert into public.point_transactions (user_id, type, amount, reference_code)
  values (v_u, 'earn', 30, 'test:m3');

  -- Bài Nháp: 6 phút (2 điểm/lượt) × 40 lượt = cần 80 điểm, chưa tick quy tắc 72 giờ
  insert into public.surveys (poster_id, title, form_url, prefill_url, declared_minutes, turns_needed,
                              deadline, screening_questions, target_criteria)
  values (v_u, 'Test M3', 'https://forms.gle/abc123',
          'https://docs.google.com/forms/d/e/xyz/viewform?entry.1=CQCLCODE',
          6, 40, least(now() + interval '7 days', public.fn__max_deadline()),
          '[{"id": "q1", "text": "Bạn đang học năm 3 hoặc năm 4?", "pass_answer": true}]',
          '{"schools": ["UEH", "UFM"], "years": [3, 4], "major_groups": ["CNTT"]}')
  returning id into v_s;

  -- Giả lập người đăng đang đăng nhập
  perform set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);

  -- T1. Chưa tick quy tắc 72 giờ thì báo PT004
  begin
    perform public.fn_submit_survey(v_s);
    raise exception 'T1: phải báo PT004 khi chưa tick quy tắc 72 giờ';
  exception when sqlstate 'PT004' then null;
  end;

  -- T2. Mã trường không có trong danh mục thì báo PT004
  update public.surveys set ack_72h_rule = true, target_criteria = '{"schools": ["ABC"]}' where id = v_s;
  begin
    perform public.fn_submit_survey(v_s);
    raise exception 'T2: phải báo PT004 khi mã trường sai';
  exception when sqlstate 'PT004' then null;
  end;
  update public.surveys
     set target_criteria = '{"schools": ["UEH", "UFM"], "years": [3, 4], "major_groups": ["CNTT"]}'
   where id = v_s;

  -- T3. Cần 80 điểm, có 30: trả insufficient_points, bài giữ Nháp
  v_r := public.fn_submit_survey(v_s);
  assert v_r ->> 'result' = 'insufficient_points', 'T3: phải trả insufficient_points';
  assert (v_r ->> 'shortfall')::integer = 50, 'T3: phải thiếu 50 điểm';
  assert (select status from public.surveys where id = v_s) = 'draft', 'T3: bài phải giữ Nháp';

  -- T4. Giảm còn 10 lượt (20 điểm): chuyển Chờ duyệt
  update public.surveys set turns_needed = 10 where id = v_s;
  v_r := public.fn_submit_survey(v_s);
  assert v_r ->> 'result' = 'pending_review', 'T4: phải trả pending_review';
  assert (select status from public.surveys where id = v_s) = 'pending_review', 'T4: bài phải Chờ duyệt';
  assert (select submitted_at from public.surveys where id = v_s) is not null, 'T4: phải ghi submitted_at';

  -- T5. Đã có 1 bài Chờ duyệt, gửi thêm bài thứ 2 thì báo PT005
  insert into public.surveys (poster_id, title, form_url, prefill_url, declared_minutes, turns_needed,
                              deadline, screening_questions, ack_72h_rule)
  values (v_u, 'Test M3 bài 2', 'https://forms.gle/def456',
          'https://docs.google.com/forms/d/e/uvw/viewform?entry.1=CQCLCODE',
          6, 10, least(now() + interval '7 days', public.fn__max_deadline()),
          '[{"id": "q1", "text": "Bạn có đi làm thêm?", "pass_answer": true}]', true)
  returning id into v_s2;
  begin
    perform public.fn_submit_survey(v_s2);
    raise exception 'T5: phải báo PT005 khi vượt giới hạn 1 bài';
  exception when sqlstate 'PT005' then null;
  end;

  -- T6. Duyệt trong SQL Editor (không có người dùng): bài mở, quỹ 20, ví còn 10
  perform set_config('request.jwt.claims', '{}', true);
  v_r := public.fn_review_survey(v_s, 'approve', 6, 'Uyên duyệt thử');
  assert v_r ->> 'result' = 'open', 'T6: phải mở bài';
  assert length(v_r ->> 'share_slug') = 8, 'T6: share_slug phải 8 ký tự';
  assert (select status from public.surveys where id = v_s) = 'open', 'T6: status phải là open';
  assert public.fund_free_points(v_s) = 20, 'T6: quỹ bài phải có 20 điểm';
  assert public.wallet_available(v_u) = 10, 'T6: ví phải còn 10 điểm';
  assert exists (select 1 from public.audit_log a where a.entity_id = v_s and a.action = 'survey_approve'),
    'T6: phải có dòng audit_log survey_approve';

  -- T7. Duyệt lại bài đang mở thì báo PT002
  begin
    perform public.fn_review_survey(v_s, 'approve', 6, null);
    raise exception 'T7: phải báo PT002 khi bài không ở Chờ duyệt';
  exception when sqlstate 'PT002' then null;
  end;

  -- T8. Duyệt bài 2 khi ví chỉ còn 10 mà cần 20: trả về, ghi lý do thiếu điểm
  -- Đóng bài 1 (không hoàn quỹ) để bài 2 không vướng giới hạn 1 form
  update public.surveys set status = 'closed', close_reason = 'owner_closed', closed_at = now() where id = v_s;
  update public.surveys set status = 'pending_review' where id = v_s2;
  v_r := public.fn_review_survey(v_s2, 'approve', 6, null);
  assert v_r ->> 'result' = 'returned', 'T8: phải trả về';
  assert v_r ->> 'reason' = 'insufficient_points', 'T8: lý do phải là insufficient_points';
  assert (select status from public.surveys where id = v_s2) = 'returned', 'T8: status phải là returned';
  assert (select review_note from public.surveys where id = v_s2) is not null, 'T8: phải có review_note';

  -- T9. Trả về mà không ghi lý do thì báo PT004; có lý do thì trả về được
  update public.surveys set status = 'pending_review' where id = v_s2;
  begin
    perform public.fn_review_survey(v_s2, 'return', null, null);
    raise exception 'T9: phải báo PT004 khi trả về không có lý do';
  exception when sqlstate 'PT004' then null;
  end;
  v_r := public.fn_review_survey(v_s2, 'return', null, 'Link form chưa mở quyền xem');
  assert v_r ->> 'result' = 'returned', 'T9: phải trả về khi có lý do';

  -- T10. Trigger: đổi thời lượng thì approved_minutes về null
  assert (select approved_minutes from public.surveys where id = v_s2) = 6, 'T10: chuẩn bị, approved_minutes phải là 6';
  update public.surveys set declared_minutes = 5 where id = v_s2;
  assert (select approved_minutes from public.surveys where id = v_s2) is null,
    'T10: đổi thời lượng phải xóa approved_minutes';
end;
$$;

rollback;
