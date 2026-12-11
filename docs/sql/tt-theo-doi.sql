-- =====================================================================================================
-- Fillback · Theo dõi hằng ngày cho các mục tăng trưởng (Batch TT1, TT2 trở đi)
-- =====================================================================================================
-- CHẠY Ở ĐÂU: Supabase Dashboard → dự án production → SQL Editor → New query → dán TOÀN BỘ file → Run.
-- AN TOÀN: file chỉ ĐỌC ("begin; set transaction read only; ... rollback;"). Không in email hay giá trị bí mật.
-- PHẠM VI: chỉ người dùng thật (bỏ tài khoản nhóm và tài khoản test), bỏ form test và form seed, tính từ 06/12/2026.
-- KẾT QUẢ: một bảng, mỗi dòng một chỉ số: ma, chi_so, gia_tri, ghi_chu.
--   Nếu SQL Editor chỉ báo "Success. No rows returned": bôi đen từ dòng "with" tới hết câu select (trước "rollback;")
--   rồi bấm Run lại.
-- KHÔNG đổi định nghĩa KPI: H8 vẫn đọc ở file xuất số liệu (c26_thay_loi_chao). File này chỉ để nhìn nhanh.

begin;
set transaction read only;

with
  ru as (select p.id from public.profiles p where not p.is_team_member and not p.is_test),
  sv as (select s.* from public.surveys s where not s.is_test and not s.is_seed),
  ev as (select e.* from public.events e
         where e.user_id in (select id from ru) and e.created_at >= timestamptz '2026-12-06 00:00:00+07'),
  od as (select o.* from public.boost_orders o
         where o.buyer_id in (select id from ru) and o.survey_id in (select id from sv)),
  -- Lúc TT1 bắt đầu chạy: sự kiện offer_view đầu tiên ở /pricing (moment 'pricing') của bất kỳ ai
  tt1 as (select min(e.created_at) as at from public.events e where e.name = 'offer_view' and e.props ->> 'moment' = 'pricing'),
  -- Form tạm dừng vì không còn suất trống, chia theo lý do thật
  hold as (
    select s.id,
           (select count(*) from public.turns t where t.survey_id = s.id and t.status = 'pending_review') as cho_doi_soat,
           (select count(*) from public.turns t
             where t.survey_id = s.id
               and (   (t.status = 'filling' and t.hold_until >= now())
                    or t.status in ('pending_review', 'ops_review', 'disputed')
                    or (t.status = 'rejected' and t.dispute_until > now()))) as giu_suat
    from sv s where s.status = 'paused' and s.paused_reason = 'insufficient_fund'),
  waiting as (
    select t.submitted_at from public.turns t join sv s on s.id = t.survey_id
    where t.status = 'pending_review' and s.status in ('open', 'paused', 'closed')),
  -- TT2: tin tóm tắt bản v2 (có phần đối soát) đã gửi cho người dùng thật, và người đăng có đối soát trong 24 giờ sau tin
  -- (dán mã, hoặc tự chấp nhận / từ chối một lượt trên form của mình)
  dg as (
    select d.user_id, d.slot_at, n.read_at,
           exists (select 1 from public.surveys s
                    where s.poster_id = d.user_id and s.last_paste_at > d.slot_at and s.last_paste_at <= d.slot_at + interval '24 hours')
           or exists (select 1 from public.turns t join public.surveys s on s.id = t.survey_id
                       where s.poster_id = d.user_id and t.decided_by_user = d.user_id
                         and t.decided_at > d.slot_at and t.decided_at <= d.slot_at + interval '24 hours') as acted
    from public.digest_log d left join public.notifications n on n.id = d.notification_id
    where d.variant = 'v2' and d.user_id in (select id from ru))
select * from (values
  ('TT01', 'Người đã thấy lời chào Gói Tăng tốc (offer_view)',
     (select count(distinct user_id) from ev where name = 'offer_view'), 'Mẫu số H8 trước khi trừ người bị chặn vì cung'),
  ('TT02', '… trong đó thấy ở trang /pricing',
     (select count(distinct user_id) from ev where name = 'offer_view' and props ->> 'moment' = 'pricing'), 'Chỉ có từ khi TT1 chạy'),
  ('TT03', '… trong đó thấy ở thẻ chào bán (a, b, c)',
     (select count(distinct user_id) from ev where name = 'offer_view' and props ->> 'moment' in ('a', 'b', 'c')), null),
  ('TT04', 'Người đã tạo đơn Gói Tăng tốc',
     (select count(distinct buyer_id) from od), null),
  ('TT05', 'Người tạo đơn SAU khi TT1 chạy mà chưa có offer_view trước đó',
     (select count(distinct o.buyer_id) from od o, tt1
       where tt1.at is not null and o.created_at > tt1.at
         and not exists (select 1 from ev e where e.name = 'offer_view' and e.user_id = o.buyer_id and e.created_at <= o.created_at)),
     'Phải bằng 0. Khác 0 thì còn chỗ hiện lời chào chưa ghi offer_view: báo Claude Code'),
  ('TT06', 'Form tạm dừng vì không còn suất trống',
     (select count(*) from hold), null),
  ('TT07', '… trong đó còn lượt chờ người đăng đối soát',
     (select count(*) from hold where cho_doi_soat > 0), 'Thẻ hiện "đang chờ bạn đối soát" kèm nút Đối soát'),
  ('TT08', '… trong đó suất chỉ đang được giữ (đang điền, chờ vận hành, khiếu nại)',
     (select count(*) from hold where cho_doi_soat = 0 and giu_suat > 0), 'Form tự chạy lại khi hết giữ'),
  ('TT09', '… trong đó thật sự thiếu xu (không lượt nào giữ suất)',
     (select count(*) from hold where giu_suat = 0), 'Chỉ nhóm này thấy lời chào bán ở thời điểm (c)'),
  ('TT10', 'Lượt chờ đối soát quá 6 giờ',
     (select count(*) from waiting where submitted_at < now() - interval '6 hours'), 'Đo trước và sau mục (b)'),
  ('TT11', 'Lượt chờ đối soát quá 24 giờ',
     (select count(*) from waiting where submitted_at < now() - interval '24 hours'), 'Đo trước và sau mục (b)'),
  ('TT12', 'Tin tóm tắt bản mới (v2) đã gửi',
     (select count(*) from dg), 'Từ lúc bật digest_reconcile_v2'),
  ('TT13', '… trong đó người nhận đã mở tin',
     (select count(*) from dg where read_at is not null), 'Bấm vào tin hoặc "đọc hết" đều tính là mở'),
  ('TT14', '… tin gửi quá 24 giờ trước',
     (select count(*) from dg where slot_at < now() - interval '24 hours'), 'Mẫu số của TT15'),
  ('TT15', '… trong đó người đăng đã đối soát trong 24 giờ sau tin',
     (select count(*) from dg where slot_at < now() - interval '24 hours' and acted), 'Dán mã, chấp nhận hoặc từ chối lượt')
) as r(ma, chi_so, gia_tri, ghi_chu);

rollback;
