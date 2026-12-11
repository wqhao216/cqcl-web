-- =====================================================================================================
-- Fillback · Theo dõi hằng ngày cho các mục tăng trưởng (Batch TT1, TT2, TT3, D1, EX2 trở đi)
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
    where d.variant = 'v2' and d.user_id in (select id from ru)),
  -- D1: tin "sắp đủ lượt" (khóa recipnear:<người nhận>:<form>) và người nhận có nộp lượt cho form đó trong 48 giờ
  nr as (
    select n.user_id, n.created_at, n.read_at,
           exists (select 1 from public.turns t
                    where t.filler_id = n.user_id and t.survey_id::text = split_part(n.dedupe_key, ':', 3)
                      and t.submitted_at > n.created_at and t.submitted_at <= n.created_at + interval '48 hours') as filled
    from public.notifications n
    where n.kind = 'reciprocity_open' and n.dedupe_key like 'recipnear:%' and n.user_id in (select id from ru)),
  -- D1: tin mời nhóm B, C và người nhận có nộp lượt (bất kỳ form nào) trong 48 giờ sau tin
  fi as (
    select l.user_id, l.grp, l.attempt, l.created_at, n.read_at,
           exists (select 1 from public.turns t
                    where t.filler_id = l.user_id
                      and t.submitted_at > l.created_at and t.submitted_at <= l.created_at + interval '48 hours') as filled
    from public.filler_invite_log l left join public.notifications n on n.id = l.notification_id
    where l.user_id in (select id from ru)),
  -- EX2: gia hạn và đăng lại, cùng định nghĩa với khối "Gia hạn và đăng lại" (EXT1 tới EXT8) của file xuất số liệu.
  -- Phạm vi thật như file xuất: form thật CỦA người đăng thật, lượt của người điền thật.
  svr as (select s.* from sv s where s.poster_id in (select id from ru)),
  ttr as (select t.* from public.turns t join svr s on s.id = t.survey_id where t.filler_id in (select id from ru)),
  -- Gia hạn có hiệu lực: applied (gia hạn ngay) hoặc approved (kèm sửa, đã duyệt); có hiệu lực lúc duyệt nếu có
  exr as (select e.*, coalesce(e.reviewed_at, e.created_at) as hieu_luc from public.survey_extensions e
          where e.status in ('applied', 'approved') and e.survey_id in (select id from svr)),
  fgh as (select survey_id, min(hieu_luc) as dau from exr group by survey_id),
  rqr as (select e.status from public.survey_extensions e where e.kind = 'review' and e.survey_id in (select id from svr)),
  kr  as (select poster_id, form_key, count(*) as n from svr where form_key is not null group by poster_id, form_key),
  gui as (select poster_id, count(*) as n from svr where submitted_at is not null group by poster_id)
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
     (select count(*) from dg where slot_at < now() - interval '24 hours' and acted), 'Dán mã, chấp nhận hoặc từ chối lượt'),
  -- TT3: thẻ chào đúng lúc (chỉ có số khi đã bật boost_offer_cards = 'on')
  ('TT16', 'TT3: người thấy thẻ mốc D (sắp hết suất)',
     (select count(distinct user_id) from ev where name = 'offer_card_view' and props ->> 'moment' = 'd'), 'offer_card_view, mọi trạng thái phần mua gói'),
  ('TT17', 'TT3: người thấy thẻ mốc E1 (tạm dừng vì hết suất thật)',
     (select count(distinct user_id) from ev where name = 'offer_card_view' and props ->> 'moment' = 'e1'), null),
  ('TT18', 'TT3: người thấy thẻ mốc E2 (vừa đủ lượt, chỉ gia hạn bằng xu)',
     (select count(distinct user_id) from ev where name = 'offer_card_view' and props ->> 'moment' = 'e2'), null),
  ('TT19', 'TT3: người thấy nút mua gói ở thẻ D hoặc E1',
     (select count(distinct user_id) from ev where name = 'offer_view' and props ->> 'moment' in ('d', 'e1')), 'Đã tính trong TT01 (mẫu số H8)'),
  ('TT20', 'TT3: người bấm "Báo tôi khi đủ người điền"',
     (select count(distinct user_id) from ev where name = 'offer_supply_wait'), 'Chỉ ghi sự kiện, Fillback không tự báo lại'),
  ('TT21', 'TT3: đơn tạo trong 24 giờ sau khi người mua thấy thẻ D hoặc E1 của chính form đó',
     (select count(*) from od o
       where exists (select 1 from ev e where e.name = 'offer_card_view' and e.props ->> 'moment' in ('d', 'e1')
                       and e.user_id = o.buyer_id and e.survey_id = o.survey_id
                       and e.created_at <= o.created_at and e.created_at > o.created_at - interval '24 hours')), 'Kể cả đơn không đạt cung'),
  ('TT22', '… trong đó đơn qua được kiểm tra cung',
     (select count(*) from od o
       where o.status <> 'supply_failed'
         and exists (select 1 from ev e where e.name = 'offer_card_view' and e.props ->> 'moment' in ('d', 'e1')
                       and e.user_id = o.buyer_id and e.survey_id = o.survey_id
                       and e.created_at <= o.created_at and e.created_at > o.created_at - interval '24 hours')), null),
  ('TT23', 'TT3: form gia hạn trong 24 giờ sau khi người đăng thấy thẻ E2',
     (select count(distinct x.survey_id) from public.survey_extensions x
       where x.status in ('applied', 'pending', 'approved')
         and exists (select 1 from ev e where e.name = 'offer_card_view' and e.props ->> 'moment' = 'e2'
                       and e.user_id = x.poster_id and e.survey_id = x.survey_id
                       and e.created_at <= x.created_at and e.created_at > x.created_at - interval '24 hours')),
     'Gia hạn ngay hoặc gửi yêu cầu gia hạn kèm sửa'),
  -- D1: tin "người từng giúp bạn sắp đủ lượt" (chỉ có số khi đã bật recip_near_full)
  ('TT24', 'D1: tin "sắp đủ lượt" đã tạo cho người dùng thật',
     (select count(*) from nr), 'Cùng loại reciprocity_open, khóa recipnear:'),
  ('TT25', '… trong đó người nhận đã mở tin',
     (select count(*) from nr where read_at is not null), null),
  ('TT26', '… trong đó người nhận đã nộp lượt cho đúng form đó trong 48 giờ sau tin',
     (select count(*) from nr where filled), 'So với 23% của tin "người từng giúp bạn" cũ'),
  -- D1: tin mời người chưa từng điền (chỉ có số khi đã bật filler_invites)
  ('TT27', 'D1: tin mời nhóm B đã gửi (đã đăng form, chưa điền)',
     (select count(*) from fi where grp = 'B'), 'Lần 1 và lần 2'),
  ('TT28', 'D1: tin mời nhóm C đã gửi (chưa đăng, chưa điền)',
     (select count(*) from fi where grp = 'C'), 'Lần 1 và lần 2'),
  ('TT29', '… trong đó người nhận đã mở tin',
     (select count(*) from fi where read_at is not null), null),
  ('TT30', '… trong đó người nhận đã nộp lượt đầu tiên trong 48 giờ sau tin',
     (select count(*) from fi where filled), 'Chia theo nhóm: xem TT31, TT32'),
  ('TT31', '… nhóm B nộp lượt trong 48 giờ',
     (select count(*) from fi where grp = 'B' and filled), null),
  ('TT32', '… nhóm C nộp lượt trong 48 giờ',
     (select count(*) from fi where grp = 'C' and filled), null),
  -- EX2: gia hạn form và đăng lại form (gia hạn có từ 11/12/2026, Batch GH1; số 0 trước đó không có nghĩa là không ai gia hạn)
  ('TT33', 'Form thật đã gia hạn (ít nhất 1 lần có hiệu lực)',
     (select count(*) from fgh),
     format('EXT1. Trên %s form thật đã mở', (select count(*) from svr where opened_at is not null))),
  ('TT34', 'Tổng lần gia hạn có hiệu lực',
     (select count(*) from exr), 'EXT2. Gia hạn ngay và yêu cầu kèm sửa đã duyệt'),
  ('TT35', '… trong đó gia hạn khi form đã đóng',
     (select count(*) from exr where before_status = 'closed'), 'EXT3'),
  ('TT36', 'Form có thêm lượt được chấp nhận sau lần gia hạn đầu',
     (select count(*) from fgh f
       where exists (select 1 from ttr t where t.survey_id = f.survey_id and t.status = 'accepted' and t.decided_at > f.dau)),
     'EXT4. Mẫu số = TT33'),
  ('TT37', 'Yêu cầu gia hạn kèm sửa đã gửi',
     (select count(*) from rqr),
     format('EXT5. Được duyệt %s, trả về %s, từ chối %s, đang chờ %s, đã rút %s',
            (select count(*) from rqr where status = 'approved'), (select count(*) from rqr where status = 'returned'),
            (select count(*) from rqr where status = 'rejected'), (select count(*) from rqr where status = 'pending'),
            (select count(*) from rqr where status = 'cancelled'))),
  ('TT38', 'Người đăng lại form cùng link (từ 2 form cùng mã form, kể cả form đã bỏ)',
     (select count(distinct poster_id) from kr where n >= 2 and poster_id in (select poster_id from gui)),
     format('EXT7. Trên %s người đăng có form thật đã gửi duyệt', (select count(*) from gui))),
  ('TT39', 'Người đăng từ 2 form thật trở lên (cùng link hoặc không)',
     (select count(*) from gui where n >= 2), 'EXT8. Cùng mẫu số TT38'),
  ('TT40', 'Lần rút form về Nháp',
     (select count(*) from public.audit_log a
       where a.action = 'survey_withdraw' and a.entity = 'survey' and a.entity_id in (select id from svr)),
     'Rút về Nháp có từ 09/12/2026 (Batch ED1)')
) as r(ma, chi_so, gia_tri, ghi_chu);

rollback;
