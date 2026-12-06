-- =====================================================================================================
-- Fillback · Kiểm tra sức khỏe production trước Free GO (Batch FG)
-- =====================================================================================================
-- CHẠY Ở ĐÂU: Supabase Dashboard → dự án production → SQL Editor → New query → dán TOÀN BỘ file → Run.
-- THỜI GIAN: dưới 10 giây với dữ liệu pilot.
-- AN TOÀN: file chỉ ĐỌC. Toàn bộ nằm trong "begin; set transaction read only; ... rollback;".
--   Postgres từ chối mọi lệnh ghi trong giao dịch read only, và rollback ở cuối bỏ mọi thiết lập tạm.
--   File không đọc bảng app_secrets và không in giá trị bí mật nào.
-- KẾT QUẢ: MỘT bảng, mỗi dòng một kiểm tra: ma (FG01...), kiem_tra, dat (true/false), chi_tiet.
--   Nếu SQL Editor chỉ báo "Success. No rows returned": bôi đen từ dòng "do $$" tới hết câu select cuối
--   (trước "rollback;"), bấm Run lại. Phần bôi đen vẫn chỉ đọc.
--
-- KHI dat = false (gợi ý xử lý; KHÔNG sửa dữ liệu bằng SQL tay, ghi lại và báo Claude Code / nhóm):
--   FG01 thiếu migration     → [Terminal VS Code] supabase db push --remote (xem memory: phải có --remote),
--                               rồi chạy lại file này. Nếu migration đã chạy tay bằng SQL Editor thì bảng
--                               schema_migrations không có version: báo lại, không chạy lại migration.
--   FG02 hàm mở quyền thừa   → không đóng bằng tay; ghi tên hàm, mở batch sửa quyền (revoke) trên nhánh mới.
--                               "thiếu quyền" nghĩa là app sẽ báo lỗi ở màn liên quan: báo ngay.
--   FG03 bảng chưa bật RLS   → batch sửa: alter table ... enable row level security (migration mới).
--   FG04 lệch sổ xu          → KHÔNG GO cho tới khi tìm ra nguyên nhân. Ghi user_id và chênh lệch.
--                               Sửa sai sót xu chỉ bằng "Điều chỉnh xu" trên /admin (fn_admin_adjust, có lý do).
--   FG05 số âm               → KHÔNG GO. Báo ngay, kèm dòng chi_tiet.
--   FG06 vượt mục tiêu       → báo ngay; không tự từ chối lượt đã chấp nhận.
--   FG07 trùng reference_code→ báo ngay (ràng buộc unique lẽ ra chặn được).
--   FG08 mốc thời gian sai   → app_config phải là 60/48/72/120. Khả năng cao là test a3 chạy dở và bị commit:
--                               báo lại; sửa bằng migration hoặc lệnh do Claude Code soạn, không sửa tay.
--   FG09 thu tiền đang bật   → tắt ngay: app_settings.paid_enabled phải là 'false' (Free GO chưa thu tiền).
--   FG10 cron không chạy     → [GitHub] tab Actions → workflow fillback-sync: xem lần chạy gần nhất có đỏ không.
--                               Kiểm tra secrets FILLBACK_URL, CRON_SECRET; [Vercel] biến PLUGIN_SECRET, CRON_SECRET.
--                               Có dòng error thì đọc cột error trong job_runs (phụ lục P10).
--   FG11 thiếu dấu đồng ý    → tài khoản đã hoàn tất hồ sơ mà thiếu thời điểm đồng ý: báo lại, không sửa tay.
--   FG12 tài khoản chưa nhãn → vào /admin → khung "Gắn nhãn tài khoản", dán email, chọn "Thành viên nhóm"
--                               hoặc "Tài khoản test". Tài khoản trước 06/12 thường là nhóm hoặc test.
--   FG13 form test còn mở    → người đăng bấm "Đóng bài sớm" ở trang Form của tôi (runbook mục "Sau khi chạy xong").
--   FG14 lượt test chưa xong → người đăng xử lý ở trang Quản lý lượt (Duyệt / Từ chối), hoặc quản trị xử lý trên /admin.
--   FG15 robot còn kết nối   → form đang chạy có google_form_id: robot đang TẮT nên form này không được tự đối soát.
--                               Báo người đăng đối soát bằng mã. [Vercel] xác nhận KHÔNG có GOOGLE_SA_EMAIL,
--                               GOOGLE_SA_PRIVATE_KEY, NEXT_PUBLIC_ROBOT_EMAIL (docs/env-checklist.md).
--   FG16 chỉ số quản trị lỗi → trang /admin sẽ lỗi. Ghi nguyên văn chi_tiet và báo Claude Code.
--
-- PHỤ LỤC ở cuối file: các truy vấn xem danh sách đầy đủ (đều chỉ đọc), bỏ dấu "--" rồi chạy riêng khi cần.
-- =====================================================================================================

begin;
set transaction read only;

-- FG16 cần giả lập phiên đăng nhập của một quản trị để gọi fn_admin_metrics (hàm stable, chỉ đọc).
-- Kết quả cất vào biến phiên tạm "fg.fg16" (mất khi rollback), câu select cuối đọc lại.
do $$
declare
  v_admin uuid;
  v_res   jsonb;
begin
  select p.id into v_admin from public.profiles p where p.is_admin order by p.created_at limit 1;
  if v_admin is null then
    perform set_config('fg.fg16', 'loi: không có tài khoản nào is_admin = true', true);
    return;
  end if;
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', v_admin::text, true);
  begin
    v_res := public.fn_admin_metrics();
    perform set_config('fg.fg16',
      'ok: trả về các khóa ' || coalesce((select string_agg(k, ', ' order by k) from jsonb_object_keys(v_res) k), '(rỗng)'), true);
  exception when others then
    perform set_config('fg.fg16', 'loi ' || sqlstate || ': ' || sqlerrm, true);
  end;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
end;
$$;

with
-- ---------------------------------------------------------------- FG01. Migration đã chạy
repo_migrations(version) as (
  values ('20261127095607'), ('20261127095620'), ('20261127095632'), ('20261128002659'), ('20261129141806'),
         ('20261129153737'), ('20261130030000'), ('20261130060000'), ('20261203100000'), ('20261204090000'),
         ('20261205100000'), ('20261205200000'), ('20261205300000'), ('20261205310000'), ('20261206090000'),
         ('20261206100000'), ('20261206110000'), ('20261206120000'), ('20261207090000'), ('20261207100000')
),
fg01 as (
  select
    not exists (select 1 from repo_migrations r
                where r.version not in (select m.version from supabase_migrations.schema_migrations m)) as dat,
    concat_ws(' | ',
      'repo có ' || (select count(*) from repo_migrations) || ' migration',
      'thiếu: ' || coalesce((select string_agg(r.version, ', ' order by r.version) from repo_migrations r
                             where r.version not in (select m.version from supabase_migrations.schema_migrations m)), 'không'),
      'có trên DB mà repo không có: ' || coalesce((select string_agg(m.version, ', ' order by m.version)
                             from supabase_migrations.schema_migrations m
                             where m.version not in (select version from repo_migrations)), 'không')
    ) as chi_tiet
),
-- ---------------------------------------------------------------- FG02. Quyền gọi hàm của anon/authenticated
-- Danh sách được phép rút từ các dòng grant execute trong supabase/migrations (sau revoke và drop, tới 20261207100000).
-- vai = 'both': anon và authenticated; vai = 'auth': chỉ authenticated.
allow(sig, vai) as (
  values
    ('public.fn_get_survey_by_slug(text)', 'both'),
    ('public.fn_plugin_targets(text,uuid)', 'both'),
    ('public.fn_plugin_submit(text,uuid,text,timestamptz,boolean)', 'both'),
    ('public.fn_plugin_mark_synced(text,uuid,text)', 'both'),
    ('public.fn_relay_context(text,uuid,uuid)', 'both'),
    ('public.fn_relay_trap_failed(text,uuid,text,integer)', 'both'),
    ('public.fn_auto_accept_due(text)', 'both'),
    ('public.fn_run_deadlines(text)', 'both'),
    ('public.fn_run_boost_orders(text)', 'both'),
    ('public.fn_accept_terms(boolean,boolean,boolean)', 'auth'),
    ('public.fn_complete_onboarding()', 'auth'),
    ('public.fn_start_turn(uuid,jsonb)', 'auth'),
    ('public.fn_report_submitted(uuid)', 'auth'),
    ('public.fn_reconcile(uuid,text[])', 'auth'),
    ('public.fn_accept_turns(uuid[])', 'auth'),
    ('public.fn_submit_survey(uuid)', 'auth'),
    ('public.fn_save_survey_draft(uuid,jsonb)', 'auth'),
    ('public.fn_my_surveys()', 'auth'),
    ('public.fn_list_surveys_for_me()', 'auth'),
    ('public.fn_close_survey(uuid,public.close_reason)', 'auth'),
    ('public.fn_my_turns()', 'auth'),
    ('public.fn_my_wallet()', 'auth'),
    ('public.fn_submit_feedback(text,integer,integer,text,uuid,text)', 'auth'),
    ('public.fn_connect_google_form(uuid,text,text,text,text,text,text)', 'auth'),
    ('public.fn_admin_metrics()', 'auth'),
    ('public.fn_admin_list_feedback(integer)', 'auth'),
    ('public.fn_survey_pending_turns(uuid)', 'auth'),
    ('public.fn_set_survey_fill(uuid,text,text,jsonb)', 'auth'),
    ('public.fn_get_survey_traps(uuid)', 'auth'),
    ('public.fn_reject_turns(uuid[],public.reject_reason,text)', 'auth'),
    ('public.fn_admin_label_accounts(text[],text)', 'auth'),
    ('public.fn_admin_set_survey_label(uuid,text,boolean)', 'auth'),
    ('public.fn_admin_find_user(text)', 'auth'),
    ('public.fn_admin_adjust(uuid,integer,text,uuid)', 'auth'),
    ('public.fn_submit_appeal(uuid,text)', 'auth'),
    ('public.fn_ops_resolve_appeal(bigint,boolean,text)', 'auth'),
    ('public.fn_admin_list_disputes(integer)', 'auth'),
    ('public.fn_admin_queue_surveys()', 'auth'),
    ('public.fn_admin_queue_flagged()', 'auth'),
    ('public.fn_admin_queue_unmatched()', 'auth'),
    ('public.fn_admin_queue_ops()', 'auth'),
    ('public.fn_admin_queue_disputes()', 'auth'),
    ('public.fn_admin_review_survey(uuid,text,integer,text,boolean[])', 'auth'),
    ('public.fn_ops_decide_turn(uuid,boolean,text)', 'auth'),
    ('public.fn_track(text,uuid,jsonb)', 'auth'),
    ('public.fn_my_notifications(integer)', 'auth'),
    ('public.fn_notifications_unread()', 'auth'),
    ('public.fn_mark_notifications_read(bigint[])', 'auth'),
    ('public.fn_create_boost_order(uuid,integer)', 'auth'),
    ('public.fn_mark_order_paid(uuid)', 'auth'),
    ('public.fn_my_boost_orders()', 'auth'),
    ('public.fn_admin_review_supply(uuid,boolean,text)', 'auth'),
    ('public.fn_admin_confirm_order(uuid,text)', 'auth'),
    ('public.fn_admin_payment_mismatch(uuid,integer,text)', 'auth'),
    ('public.fn_admin_mark_refunded(uuid,text)', 'auth'),
    ('public.fn_admin_list_orders(integer)', 'auth')
),
allow_oid as (
  select a.sig, a.vai, to_regprocedure(a.sig)::oid as oid from allow a
),
pub_fn as (
  -- Hàm trong schema public, bỏ hàm thuộc extension và hàm trigger (gọi trực tiếp sẽ lỗi, vô hại)
  select p.oid, p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' as ten,
         p.prorettype = 'trigger'::regtype as la_trigger
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
),
fg02_extra as (
  select f.ten, r.vai_tro
  from pub_fn f
  cross join (values ('anon'), ('authenticated')) r(vai_tro)
  where not f.la_trigger
    and has_function_privilege(r.vai_tro::name, f.oid, 'EXECUTE')
    and not exists (select 1 from allow_oid a
                    where a.oid = f.oid and (a.vai = 'both' or r.vai_tro = 'authenticated'))
),
fg02_missing as (
  select a.sig, r.vai_tro
  from allow_oid a
  cross join (values ('anon'), ('authenticated')) r(vai_tro)
  where (a.vai = 'both' or r.vai_tro = 'authenticated')
    and (a.oid is null or not has_function_privilege(r.vai_tro::name, a.oid, 'EXECUTE'))
),
fg02 as (
  select
    not exists (select 1 from fg02_extra) and not exists (select 1 from fg02_missing) as dat,
    concat_ws(' | ',
      'mở thừa: ' || coalesce((select string_agg(e.vai_tro || ' ' || e.ten, '; ' order by e.ten, e.vai_tro) from fg02_extra e), 'không'),
      'thiếu quyền hoặc không có hàm: ' || coalesce((select string_agg(m.vai_tro || ' ' || replace(m.sig, 'public.', ''), '; ' order by m.sig)
                                                     from fg02_missing m), 'không'),
      'hàm trigger anon/authenticated gọi được: ' || (select count(*) from pub_fn f where f.la_trigger
         and (has_function_privilege('anon', f.oid, 'EXECUTE') or has_function_privilege('authenticated', f.oid, 'EXECUTE')))
    ) as chi_tiet
),
-- ---------------------------------------------------------------- FG03. RLS bật trên mọi bảng public
fg03_off as (
  select c.relname
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind in ('r', 'p') and not c.relrowsecurity
),
fg03 as (
  select not exists (select 1 from fg03_off) as dat,
         'bảng public: ' || (select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace
                             where n.nspname = 'public' and c.relkind in ('r', 'p'))
         || ' | chưa bật RLS: ' || coalesce((select string_agg(relname, ', ' order by relname) from fg03_off), 'không') as chi_tiet
),
-- ---------------------------------------------------------------- FG04. Sổ xu cân
-- Công thức: với mỗi người, tổng amount trong point_transactions = tổng remaining của mọi lô point_batches
-- (kể cả lô khóa và lô đã quá hạn, vì chưa có tác vụ ghi giao dịch hết hạn).
-- Vì sao cân: starter_grant +10 tạo lô 10; starter_unlock 0 xu; earn/paid_grant +n tạo lô mới n;
-- hold -n trừ remaining của lô; release +n trả về lô gốc hoặc lô gia hạn; admin_adjust ±n cộng/trừ lô.
-- Xu đã chuyển vào quỹ form (fund_allocations) không còn trong lô của người đăng nên không tính ở đây.
fg04_users as (
  select user_id from public.wallets
  union select user_id from public.point_batches
  union select user_id from public.point_transactions
),
fg04_diff as (
  select u.user_id,
         coalesce((select sum(t.amount) from public.point_transactions t where t.user_id = u.user_id), 0) as tong_giao_dich,
         coalesce((select sum(b.remaining) from public.point_batches b where b.user_id = u.user_id), 0) as tong_lo
  from fg04_users u
),
fg04 as (
  select not exists (select 1 from fg04_diff where tong_giao_dich <> tong_lo) as dat,
         'người có ví: ' || (select count(*) from fg04_users)
         || ' | tổng giao dịch ' || (select coalesce(sum(tong_giao_dich), 0) from fg04_diff)
         || ', tổng lô ' || (select coalesce(sum(tong_lo), 0) from fg04_diff)
         || ' | lệch (user_id: giao dịch - lô): '
         || coalesce((select string_agg(user_id::text || ': ' || (tong_giao_dich - tong_lo), '; ' order by user_id)
                      from fg04_diff where tong_giao_dich <> tong_lo), 'không') as chi_tiet
),
-- ---------------------------------------------------------------- FG05. Không có số âm
fg05_neg as (
  select 'lô ' || b.id::text || ' remaining ' || b.remaining as dong
    from public.point_batches b where b.remaining < 0
  union all
  select 'phân bổ quỹ ' || f.id::text || ' points_remaining ' || f.points_remaining
    from public.fund_allocations f where f.points_remaining < 0
  union all
  select 'quỹ trống form ' || s.id::text || ' = ' || public.fund_free_points(s.id)
    from public.surveys s
    where exists (select 1 from public.fund_allocations f where f.survey_id = s.id)
      and public.fund_free_points(s.id) < 0
  union all
  -- Suất Paid: số lượt đơn đã bán trừ số lượt đang giữ suất (cùng điều kiện fn__order_slots_left, không chặn ở 0)
  select 'suất đơn ' || o.id::text || ' = ' || (o.turns - (
           select count(*) from public.turns t
           where t.order_id = o.id
             and (   (t.status = 'filling' and t.hold_until >= now())
                  or t.status in ('pending_review', 'ops_review', 'disputed', 'accepted')
                  or (t.status = 'rejected' and t.dispute_until > now()))))
    from public.boost_orders o
    where o.turns - (
           select count(*) from public.turns t
           where t.order_id = o.id
             and (   (t.status = 'filling' and t.hold_until >= now())
                  or t.status in ('pending_review', 'ops_review', 'disputed', 'accepted')
                  or (t.status = 'rejected' and t.dispute_until > now()))) < 0
),
fg05 as (
  select not exists (select 1 from fg05_neg) as dat,
         'đã xét lô xu, phân bổ quỹ, quỹ trống của form, suất đơn Gói Tăng tốc | âm: '
         || coalesce((select string_agg(dong, '; ') from fg05_neg), 'không') as chi_tiet
),
-- ---------------------------------------------------------------- FG06. Lượt chấp nhận không vượt mục tiêu
-- Free: lượt nguồn free được chấp nhận <= surveys.turns_needed. Paid: lượt của mỗi đơn <= boost_orders.turns.
fg06_over as (
  select 'form ' || s.id::text || ' free ' || count(t.id) || '/' || s.turns_needed as dong
  from public.surveys s
  join public.turns t on t.survey_id = s.id and t.status = 'accepted' and t.source = 'free'
  group by s.id, s.turns_needed
  having count(t.id) > coalesce(s.turns_needed, 0)
  union all
  select 'đơn ' || o.id::text || ' ' || count(t.id) || '/' || o.turns
  from public.boost_orders o
  join public.turns t on t.order_id = o.id and t.status = 'accepted'
  group by o.id, o.turns
  having count(t.id) > o.turns
),
fg06 as (
  select not exists (select 1 from fg06_over) as dat,
         'form có lượt chấp nhận: ' || (select count(distinct t.survey_id) from public.turns t where t.status = 'accepted')
         || ' | vượt: ' || coalesce((select string_agg(dong, '; ') from fg06_over), 'không') as chi_tiet
),
-- ---------------------------------------------------------------- FG07. Không trùng reference_code
-- Ràng buộc unique là (reference_code, type, user_id). Mã "starter:<id>" dùng chung cho starter_grant và
-- starter_unlock là đúng thiết kế, nên chỉ coi là lỗi khi trùng cả bộ ba.
fg07_dup as (
  select reference_code, type::text as loai, user_id, count(*) as so
  from public.point_transactions
  group by reference_code, type, user_id
  having count(*) > 1
),
fg07 as (
  select not exists (select 1 from fg07_dup) as dat,
         'giao dịch: ' || (select count(*) from public.point_transactions)
         || ' | trùng (mã, loại, người): ' || coalesce((select string_agg(reference_code || ' ' || loai || ' x' || so, '; ') from fg07_dup), 'không')
         || ' | mã dùng chung nhiều loại (thông tin, không phải lỗi): '
         || (select count(*) from (select reference_code, user_id from public.point_transactions
                                   group by reference_code, user_id having count(distinct type) > 1) x) as chi_tiet
),
-- ---------------------------------------------------------------- FG08. Mốc thời gian
fg08_cfg as (
  select k.key, k.muc_tieu, c.value
  from (values ('hold_minutes', 60), ('pause_hours', 48), ('auto_accept_hours', 72), ('ops_hours', 120)) k(key, muc_tieu)
  left join public.app_config c on c.key = k.key
),
fg08 as (
  select bool_and(value is not distinct from muc_tieu) as dat,
         string_agg(key || ' = ' || coalesce(value::text, '(thiếu)') || case when value is distinct from muc_tieu
                    then ' (phải là ' || muc_tieu || ')' else '' end, ', ' order by muc_tieu) as chi_tiet
  from fg08_cfg
),
-- ---------------------------------------------------------------- FG09. Thu tiền tắt
fg09 as (
  select coalesce((select lower(btrim(value)) from public.app_settings where name = 'paid_enabled'), 'false') = 'false' as dat,
         'app_settings.paid_enabled = ' || coalesce((select value from public.app_settings where name = 'paid_enabled'), '(không có dòng, app coi là false)')
         || ' | trên Vercel: NEXT_PUBLIC_PAID_ENABLED không có hoặc là false (xem docs/env-checklist.md)' as chi_tiet
),
-- ---------------------------------------------------------------- FG10. Cron chạy đều
fg10_last5 as (
  select * from public.job_runs order by started_at desc limit 5
),
fg10 as (
  select
    exists (select 1 from public.job_runs where started_at >= now() - interval '15 minutes')
      and not exists (select 1 from fg10_last5 where error is not null)
      and (select count(*) from fg10_last5) > 0 as dat,
    'lần chạy gần nhất: ' || coalesce((select to_char(max(started_at) at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM/YYYY')
                                       from public.job_runs), '(chưa có)') || ' giờ VN'
    || ' | số lần trong 15 phút: ' || (select count(*) from public.job_runs where started_at >= now() - interval '15 minutes')
    || ' | 5 lần gần nhất có lỗi: ' || (select count(*) from fg10_last5 where error is not null)
    || ', chưa ghi giờ kết thúc: ' || (select count(*) from fg10_last5 where finished_at is null)
    || coalesce(' | lỗi gần nhất: ' || (select left(error, 120) from fg10_last5 where error is not null order by started_at desc limit 1), '') as chi_tiet
),
-- ---------------------------------------------------------------- FG11. Đã hoàn tất hồ sơ thì có dấu đồng ý
fg11_miss as (
  select p.email from public.profiles p
  where p.onboarded_at is not null and (p.agreed_terms_at is null or p.agreed_data_at is null)
),
fg11 as (
  select not exists (select 1 from fg11_miss) as dat,
         'đã hoàn tất hồ sơ: ' || (select count(*) from public.profiles where onboarded_at is not null)
         || ' | thiếu agreed_terms_at hoặc agreed_data_at: ' || (select count(*) from fg11_miss)
         || coalesce(' (' || (select string_agg(email, ', ') from fg11_miss) || ')', '') as chi_tiet
),
-- ---------------------------------------------------------------- FG12. Nhãn tài khoản
fg12_unlabeled_old as (
  select p.email from public.profiles p
  where not p.is_team_member and not p.is_test
    and p.created_at < timestamptz '2026-12-06 00:00:00+07'
),
fg12 as (
  select not exists (select 1 from fg12_unlabeled_old) as dat,
         'thành viên nhóm: ' || (select count(*) from public.profiles where is_team_member)
         || ', test: ' || (select count(*) from public.profiles where is_test)
         || ', chưa nhãn: ' || (select count(*) from public.profiles where not is_team_member and not is_test)
         || ' | chưa nhãn và tạo trước 00:00 06/12 giờ VN: ' || (select count(*) from fg12_unlabeled_old)
         || coalesce(' (' || (select string_agg(email, ', ' order by email) from fg12_unlabeled_old) || ')', '') as chi_tiet
),
-- ---------------------------------------------------------------- FG13. Form test còn hoạt động
fg13_forms as (
  select s.id, s.title, s.status, s.is_test from public.surveys s
  where (s.is_test or s.title ilike '%test%')
    and s.status in ('pending_review', 'open', 'paused')
),
fg13 as (
  select not exists (select 1 from fg13_forms) as dat,
         'form test chờ duyệt/đang mở/tạm dừng: ' || (select count(*) from fg13_forms)
         || coalesce(' | ' || (select string_agg(id::text || ' "' || left(coalesce(title, ''), 40) || '" ' || status
                                                  || case when is_test then ' is_test' else ' CHƯA is_test' end, '; ')
                                from fg13_forms), '') as chi_tiet
),
-- ---------------------------------------------------------------- FG14. Lượt của form test chưa có kết quả cuối
fg14_turns as (
  select t.code, t.status, t.submit_source, t.matched_at,
         exists (select 1 from public.plugin_events e where e.survey_id = t.survey_id and e.code = t.code) as co_plugin
  from public.turns t
  where t.survey_id in (select s.id from public.surveys s where s.is_test or s.title ilike '%test%')
    and t.status in ('filling', 'pending_review', 'ops_review', 'disputed')
),
fg14 as (
  select not exists (select 1 from fg14_turns) as dat,
         'lượt chưa có kết quả cuối: ' || (select count(*) from fg14_turns)
         || coalesce(' | ' || (select string_agg(code || ' ' || status || ' nguồn=' || coalesce(submit_source, '-')
                                                  || ' plugin=' || case when co_plugin then 'có' else 'không' end
                                                  || ' khớp=' || coalesce(to_char(matched_at at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM'), 'chưa'), '; ')
                                from fg14_turns), '') as chi_tiet
),
-- ---------------------------------------------------------------- FG15. Robot tắt
-- DB chỉ có dấu vết robot là cột surveys.google_form_id (form đã kết nối). Robot bật hay tắt do biến môi trường
-- trên Vercel quyết định, SQL không thấy được.
fg15_forms as (
  select s.id, s.title, s.status from public.surveys s
  where s.google_form_id is not null and s.status in ('pending_review', 'open', 'paused')
),
fg15 as (
  select not exists (select 1 from fg15_forms) as dat,
         'form đang chạy còn kết nối robot: ' || (select count(*) from fg15_forms)
         || coalesce(' (' || (select string_agg(id::text || ' ' || status, '; ') from fg15_forms) || ')', '')
         || ' | robot bật/tắt do biến môi trường: kiểm tra trên Vercel không có GOOGLE_SA_EMAIL, GOOGLE_SA_PRIVATE_KEY, NEXT_PUBLIC_ROBOT_EMAIL' as chi_tiet
),
-- ---------------------------------------------------------------- FG16. Chỉ số quản trị chạy được
fg16 as (
  select coalesce(current_setting('fg.fg16', true), '') like 'ok%' as dat,
         coalesce(nullif(current_setting('fg.fg16', true), ''), 'khối do $$ ở trên chưa chạy') as chi_tiet
)
select ma, kiem_tra, dat, left(chi_tiet, 300) as chi_tiet
from (
            select 'FG01' as ma, 'Đủ 20 migration của repo đã ghi trong schema_migrations' as kiem_tra, dat, chi_tiet from fg01
  union all select 'FG02', 'anon/authenticated chỉ gọi được đúng các hàm đã grant trong migration', dat, chi_tiet from fg02
  union all select 'FG03', 'Mọi bảng trong schema public đã bật RLS', dat, chi_tiet from fg03
  union all select 'FG04', 'Sổ xu cân: tổng giao dịch = tổng xu còn trong các lô, theo từng người', dat, chi_tiet from fg04
  union all select 'FG05', 'Không có số dư âm, quỹ âm hay suất âm', dat, chi_tiet from fg05
  union all select 'FG06', 'Số lượt được chấp nhận không vượt mục tiêu (form Free, đơn Paid)', dat, chi_tiet from fg06
  union all select 'FG07', 'Không trùng reference_code trong sổ xu', dat, chi_tiet from fg07
  union all select 'FG08', 'Mốc thời gian: giữ chỗ 60 phút, tạm dừng 48 giờ, tự chấp nhận 72 giờ, vận hành 120 giờ', dat, chi_tiet from fg08
  union all select 'FG09', 'Thu tiền đang tắt (app_settings.paid_enabled = false)', dat, chi_tiet from fg09
  union all select 'FG10', 'Tác vụ định kỳ chạy trong 15 phút qua, 5 lần gần nhất không lỗi', dat, chi_tiet from fg10
  union all select 'FG11', 'Người đã hoàn tất hồ sơ đều có thời điểm đồng ý Điều khoản và Thông báo dữ liệu', dat, chi_tiet from fg11
  union all select 'FG12', 'Tài khoản tạo trước Free GO đều đã gắn nhãn nhóm hoặc test', dat, chi_tiet from fg12
  union all select 'FG13', 'Không còn form test ở trạng thái chờ duyệt, đang mở hoặc tạm dừng', dat, chi_tiet from fg13
  union all select 'FG14', 'Không còn lượt của form test chưa có kết quả cuối', dat, chi_tiet from fg14
  union all select 'FG15', 'Robot Google Form tắt: không form đang chạy nào còn kết nối robot', dat, chi_tiet from fg15
  union all select 'FG16', 'fn_admin_metrics chạy được với phiên quản trị', dat, chi_tiet from fg16
) x
order by ma;

rollback;

-- =====================================================================================================
-- PHỤ LỤC: xem danh sách đầy đủ khi chi_tiet bị cắt ở 300 ký tự. Mỗi khối tự bọc read only.
-- Bỏ "-- " ở đầu các dòng của MỘT khối rồi bôi đen khối đó và Run.
-- =====================================================================================================
-- P04. Lệch sổ xu theo người
-- begin; set transaction read only;
-- select u.user_id, p.email,
--        (select coalesce(sum(t.amount), 0) from public.point_transactions t where t.user_id = u.user_id) as tong_giao_dich,
--        (select coalesce(sum(b.remaining), 0) from public.point_batches b where b.user_id = u.user_id) as tong_lo
-- from (select user_id from public.wallets union select user_id from public.point_batches
--       union select user_id from public.point_transactions) u
-- left join public.profiles p on p.id = u.user_id
-- where (select coalesce(sum(t.amount), 0) from public.point_transactions t where t.user_id = u.user_id)
--    <> (select coalesce(sum(b.remaining), 0) from public.point_batches b where b.user_id = u.user_id);
-- rollback;
--
-- P10. 10 lần chạy gần nhất của tác vụ định kỳ (giờ VN)
-- begin; set transaction read only;
-- select id, to_char(started_at at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI:SS DD/MM') as bat_dau,
--        to_char(finished_at at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI:SS DD/MM') as ket_thuc,
--        holds_expired, forms_paused, auto_accepted, moved_to_ops, forms_closed, error
-- from public.job_runs order by started_at desc limit 10;
-- rollback;
--
-- P12. Tài khoản chưa gắn nhãn
-- begin; set transaction read only;
-- select email, to_char(created_at at time zone 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM/YYYY') as tao_luc, onboarded_at is not null as da_xong_ho_so
-- from public.profiles where not is_team_member and not is_test order by created_at;
-- rollback;
--
-- P13-14. Form test còn hoạt động và lượt chưa có kết quả cuối
-- begin; set transaction read only;
-- select s.id as form_id, s.title, s.status as form_status, s.is_test, t.code, t.status as turn_status,
--        t.submit_source, t.matched_at, t.decided_by,
--        exists (select 1 from public.plugin_events e where e.survey_id = s.id and e.code = t.code) as co_plugin_events
-- from public.surveys s
-- left join public.turns t on t.survey_id = s.id and t.status in ('filling', 'pending_review', 'ops_review', 'disputed')
-- where (s.is_test or s.title ilike '%test%') and (s.status in ('pending_review', 'open', 'paused') or t.id is not null)
-- order by s.created_at, t.started_at;
-- rollback;
