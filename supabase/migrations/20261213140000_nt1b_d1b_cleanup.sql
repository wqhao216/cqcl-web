-- Batch NT1b + D1b (dọn dẹp cuối pilot, Hạo duyệt 12/12). Không thêm tính năng, không đụng xu, tiền hay trạng thái lượt.
--
-- NT1b. fn__push_check_secret (NT1) còn đoạn "exception when sqlstate 'PT003'" để đổi mã PT003 sang FB003. Từ Batch B2,
--   fn__check_plugin_secret đã báo FB003 'NOT_OWNER: sai mã bí mật', nên đoạn đó không bao giờ chạy (code chết) và làm
--   test b2_error_codes_test.sql (E1: không hàm nào còn mã PT0xx) báo lỗi. Hành vi KHÔNG đổi: mã sai hoặc rỗng vẫn
--   báo FB003 với đúng câu cũ, route gửi push (fn_push_claim, fn_push_report) vẫn bị chặn như trước.
--
-- D1b. Chữ tin "người từng giúp bạn sắp đủ lượt": tách 2 câu, tên form trong thân tin rút còn khoảng 40 ký tự
--   (cắt ở ranh giới từ, thêm "…"). Chỉ ảnh hưởng tin tạo từ sau migration này; tin đã tạo giữ nguyên.
--   Tiêu đề tin, khóa chống trùng, giới hạn và điều kiện gửi không đổi.
--
-- Chạy lại nhiều lần không lỗi.


-- ============================================================================
-- Phần 1. NT1b: fn__push_check_secret không còn mã PT0xx
-- ============================================================================
create or replace function public.fn__push_check_secret(p_secret text)
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  -- Sai mã hoặc mã rỗng: fn__check_plugin_secret báo FB003 'NOT_OWNER: sai mã bí mật' (từ Batch B2)
  perform public.fn__check_plugin_secret(p_secret);
end;
$$;


-- ============================================================================
-- Phần 2. D1b: rút tên form và chữ mới của tin "sắp đủ lượt"
-- ============================================================================
-- Rút chuỗi còn tối đa p_max ký tự (gộp khoảng trắng). Dài hơn thì cắt ở ranh giới từ gần nhất rồi thêm "…".
-- Một từ duy nhất dài hơn nửa p_max (không có chỗ ngắt hợp lý) thì cắt cứng. Rỗng hoặc null trả null.
create or replace function public.fn__short_text(p_text text, p_max integer default 40)
returns text language plpgsql immutable security definer set search_path = '' as $$
declare
  v text := btrim(regexp_replace(coalesce(p_text, ''), '\s+', ' ', 'g'));
  c text;
  w text;
begin
  if v = '' then
    return null;
  end if;
  if char_length(v) <= p_max then
    return v;
  end if;
  c := left(v, p_max);
  if substr(v, p_max + 1, 1) = ' ' then
    w := c;                                   -- cắt đúng chỗ khoảng trắng: giữ trọn các từ
  else
    w := regexp_replace(c, '\s+\S*$', '');    -- bỏ phần từ bị cắt dở
    if char_length(w) < p_max / 2 then
      w := c;                                 -- không có chỗ ngắt hợp lý: cắt cứng
    end if;
  end if;
  return rtrim(w, ' ,.;:-') || '…';
end;
$$;

-- Chép từ 20261213130000_d1_filler_invites.sql (Phần 4), chỉ đổi phần body: tách 2 câu, rút tên form.
create or replace function public.fn__recip_near_text(p_survey_id uuid, p_my_survey_id uuid, p_missing integer)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'title', 'Form của người từng giúp bạn sắp đủ lượt',
    'body', format('Một người đã điền form "%s" của bạn. Form "%s" của họ chỉ còn thiếu %s lượt là đủ (%s phút, +%s xu). Điền giúp họ về đích nhé.',
                   coalesce(public.fn__short_text((select m.title from public.surveys m where m.id = p_my_survey_id), 40),
                            'Form không có tiêu đề'),
                   coalesce(public.fn__short_text(s.title, 40), 'Form không có tiêu đề'),
                   p_missing,
                   coalesce(s.approved_minutes, s.declared_minutes), s.points_per_turn))
  from public.surveys s where s.id = p_survey_id;
$$;


-- ============================================================================
-- Phần 3. Quyền (hàm nội bộ, không ai ngoài chủ hàm)
-- ============================================================================
revoke all on function public.fn__push_check_secret(text) from public, anon, authenticated;
revoke all on function public.fn__short_text(text, integer) from public, anon, authenticated;
revoke all on function public.fn__recip_near_text(uuid, uuid, integer) from public, anon, authenticated;
