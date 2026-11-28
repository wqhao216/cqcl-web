-- Migration 4 · Có Qua Có Lại · 28/11/2026
-- Bịt quyền mặc định, tạo hồ sơ khi đăng ký, onboarding, danh mục trường và nhóm ngành,
-- cột mới cho lượt và bài, mã lỗi PT. Xem docs/contracts.md bản 1.1.

-- Phần 1. Quyền mặc định cho đối tượng tạo sau
-- Quyền execute của PUBLIC trên hàm là quyền toàn cục, chỉ thu được khi không ghi "in schema".
alter default privileges for role postgres revoke execute on functions from public;
alter default privileges for role postgres in schema public revoke execute on functions from anon, authenticated;
alter default privileges for role postgres in schema public revoke all on tables from anon, authenticated;
alter default privileges for role postgres in schema public revoke all on sequences from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;

-- Phần 2. Mã lỗi PT cho 2 trigger có sẵn (create or replace giữ nguyên quyền và trigger đang gắn)
create or replace function public.tg_append_only()
returns trigger language plpgsql set search_path = '' as $$
begin
  raise exception 'APPEND_ONLY: bảng % chỉ được thêm dòng, không sửa hoặc xóa', TG_TABLE_NAME
    using errcode = 'PT020';
end;
$$;

create or replace function public.tg_surveys_guard_open()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_points integer := case when new.approved_minutes is null then 99
                           when new.approved_minutes <= 5 then 1 else 2 end;
begin
  if new.status = 'open' and old.status is distinct from 'open'
     and public.fund_free_points(new.id) < v_points then
    raise exception 'SURVEY_OPEN_NEEDS_FUND: chỉ mở bài qua fn_review_survey sau khi đã giữ trước điểm'
      using errcode = 'PT019';
  end if;
  return new;
end;
$$;

-- Phần 3. Danh mục trường và nhóm ngành
create table public.schools (
  code       text primary key check (code ~ '^[A-Z0-9_]{2,12}$'),
  label      text not null,
  sort_order smallint not null,
  is_active  boolean not null default true
);

insert into public.schools (code, label, sort_order) values
  ('UEH',   'Đại học Kinh tế TP.HCM', 1),
  ('UFM',   'Đại học Tài chính – Marketing', 2),
  ('UEL',   'Đại học Kinh tế – Luật', 3),
  ('HUB',   'Đại học Ngân hàng TP.HCM', 4),
  ('FTU2',  'Đại học Ngoại thương Cơ sở II', 5),
  ('OTHER', 'Trường khác', 99);

create table public.major_groups (
  code       text primary key check (code ~ '^[A-Z0-9_]{2,12}$'),
  label      text not null,
  sort_order smallint not null,
  is_active  boolean not null default true
);

insert into public.major_groups (code, label, sort_order) values
  ('KT',   'Kinh tế', 1),
  ('QTKD', 'Quản trị kinh doanh, Marketing', 2),
  ('TCNH', 'Tài chính, Ngân hàng, Bảo hiểm', 3),
  ('KTKT', 'Kế toán, Kiểm toán', 4),
  ('KDQT', 'Kinh doanh quốc tế, Thương mại, Logistics', 5),
  ('LUAT', 'Luật', 6),
  ('CNTT', 'Công nghệ thông tin, Hệ thống thông tin, Khoa học dữ liệu', 7),
  ('NNTT', 'Ngôn ngữ, Truyền thông, Du lịch', 8),
  ('KTCN', 'Kỹ thuật, Công nghệ', 9),
  ('XHNV', 'Khoa học xã hội, Nhân văn', 10),
  ('YD',   'Y, Dược, Sức khỏe', 11),
  ('KHAC', 'Khác', 99);

alter table public.schools      enable row level security;
alter table public.major_groups enable row level security;

create policy schools_read_all on public.schools
  for select to anon, authenticated using (true);
create policy major_groups_read_all on public.major_groups
  for select to anon, authenticated using (true);

grant select on public.schools, public.major_groups to anon, authenticated;

-- Phần 4. Ràng buộc hồ sơ
alter table public.profiles
  add constraint profiles_school_fk foreign key (school) references public.schools (code),
  add constraint profiles_major_group_fk foreign key (major_group) references public.major_groups (code),
  add constraint profiles_school_other_when_onboarded check (
    onboarded_at is null or school is distinct from 'OTHER'
    or length(trim(coalesce(school_other, ''))) > 0),
  add constraint profiles_gender_codes check (
    gender is null or gender in ('female', 'male', 'other', 'na')),
  add constraint profiles_age_range_codes check (
    age_range is null or age_range in ('18_19', '20_21', '22_23', '24_plus')),
  add constraint profiles_employment_codes check (
    employment_status is null or employment_status in ('none', 'part_time', 'full_time'));

-- Đã có nhãn "đã xác thực trường" thì giữ nguyên trường học
create function public.tg_profiles_lock_verified_school()
returns trigger language plpgsql set search_path = '' as $$
begin
  if old.school_verified then
    new.school := old.school;
    new.school_other := old.school_other;
  end if;
  return new;
end;
$$;

create trigger profiles_lock_verified_school
  before update on public.profiles
  for each row execute function public.tg_profiles_lock_verified_school();

-- Phần 5. Cột mới trên turns và surveys
alter table public.turns
  add column dispute_until timestamptz,
  add column ops_reasons text[] not null default '{}',
  add constraint turns_ops_reasons_valid check (
    ops_reasons <@ array['unmatched', 'flagged', 'over_daily', 'restricted', 'dispute_open']::text[]),
  add constraint turns_ops_reasons_required check (
    status <> 'ops_review' or cardinality(ops_reasons) > 0);

alter table public.surveys
  add column release_seq integer not null default 0 check (release_seq >= 0);

-- Phần 6. Quỹ còn trống: tính cả lượt bị từ chối còn trong hạn khiếu nại vào phần đang khóa
create or replace function public.fund_free_points(p_survey_id uuid)
returns integer language sql stable security definer set search_path = '' as $$
  select (
    coalesce((select sum(f.points_remaining)
              from public.fund_allocations f
              where f.survey_id = p_survey_id), 0)
    - coalesce((select sum(t.points)
                from public.turns t
                where t.survey_id = p_survey_id
                  and (   (t.status = 'filling' and t.hold_until >= now())
                       or t.status in ('pending_review', 'ops_review', 'disputed')
                       or (t.status = 'rejected' and t.dispute_until > now()))), 0)
  )::integer;
$$;

-- Phần 7. Tạo hồ sơ khi đăng ký
-- Trigger không được làm hỏng việc đăng ký: lỗi thì chỉ ghi cảnh báo,
-- fn_accept_terms sẽ tự tạo hồ sơ nếu còn thiếu.
create function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  begin
    insert into public.profiles (id, email)
    values (new.id, coalesce(new.email, ''))
    on conflict (id) do nothing;
  exception when others then
    raise warning 'handle_new_user lỗi với %: %', new.id, sqlerrm;
  end;
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- Tạo bù hồ sơ cho tài khoản đã có trước migration này
insert into public.profiles (id, email)
select u.id, coalesce(u.email, '')
from auth.users u
on conflict (id) do nothing;

-- Phần 8. Hai hàm onboarding
create function public.fn_accept_terms(p_is_18 boolean, p_agree_terms boolean, p_agree_data boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid   uuid := auth.uid();
  v_email text;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'PT003';
  end if;

  if p_is_18 is not true then
    if exists (select 1 from public.wallets w where w.user_id = v_uid) then
      raise exception 'INVALID_STATE: tài khoản đã có ví, không tự xóa được' using errcode = 'PT002';
    end if;
    begin
      delete from auth.users where id = v_uid;
    exception when insufficient_privilege then
      return jsonb_build_object('result', 'delete_failed');
    end;
    return jsonb_build_object('result', 'deleted');
  end if;

  if p_agree_terms is not true or p_agree_data is not true then
    raise exception 'CONSENT_REQUIRED: cần đồng ý Điều khoản và Thông báo xử lý dữ liệu' using errcode = 'PT014';
  end if;

  select u.email into v_email from auth.users u where u.id = v_uid;
  insert into public.profiles (id, email)
  values (v_uid, coalesce(v_email, ''))
  on conflict (id) do nothing;

  update public.profiles p
     set confirmed_18_at = coalesce(p.confirmed_18_at, now()),
         agreed_terms_at = coalesce(p.agreed_terms_at, now()),
         agreed_data_at  = coalesce(p.agreed_data_at, now())
   where p.id = v_uid;

  return jsonb_build_object('result', 'accepted');
end;
$$;

create function public.fn_complete_onboarding()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid   uuid := auth.uid();
  v_p     public.profiles%rowtype;
  v_batch uuid;
begin
  if v_uid is null then
    raise exception 'NOT_OWNER: cần đăng nhập' using errcode = 'PT003';
  end if;

  -- Thứ tự khóa: profiles, rồi wallets, rồi point_batches
  select * into v_p from public.profiles where id = v_uid for update;
  if not found then
    raise exception 'PROFILE_INCOMPLETE: chưa có hồ sơ' using errcode = 'PT006';
  end if;

  if v_p.confirmed_18_at is null or v_p.agreed_terms_at is null or v_p.agreed_data_at is null then
    raise exception 'CONSENT_REQUIRED: chưa xác nhận 18 tuổi và đồng ý' using errcode = 'PT014';
  end if;

  if v_p.school is null or v_p.year_of_study is null or v_p.major_group is null
     or (v_p.school = 'OTHER' and length(trim(coalesce(v_p.school_other, ''))) = 0) then
    raise exception 'PROFILE_INCOMPLETE: thiếu trường học, năm học hoặc nhóm ngành' using errcode = 'PT006';
  end if;

  update public.profiles set onboarded_at = coalesce(onboarded_at, now()) where id = v_uid;

  insert into public.wallets (user_id) values (v_uid) on conflict (user_id) do nothing;
  perform 1 from public.wallets where user_id = v_uid for update;

  if not exists (select 1 from public.point_batches b
                 where b.user_id = v_uid and b.source = 'starter') then
    insert into public.point_batches
      (user_id, source, amount_original, remaining, is_locked, expires_at, source_ref)
    values (v_uid, 'starter', 10, 10, true, null, 'starter:' || v_uid::text)
    returning id into v_batch;

    insert into public.point_transactions
      (user_id, type, amount, reference_code, batch_breakdown, actor_id)
    values (v_uid, 'starter_grant', 10, 'starter:' || v_uid::text,
            jsonb_build_array(jsonb_build_object('batch', v_batch, 'points', 10)), v_uid)
    on conflict on constraint point_transactions_one_event do nothing;
  end if;

  return jsonb_build_object('result', 'onboarded');
end;
$$;

-- Phần 9. View
alter view public.v_my_wallet set (security_invoker = on);

comment on view public.v_poster_turns is
  'CHẠY BẰNG QUYỀN CHỦ SỞ HỮU, bỏ qua RLS. Bắt buộc lọc poster_id = auth.uid(), không có filler_id hay thông tin cá nhân người điền, chỉ grant cho authenticated. View mới mặc định dùng security_invoker = on.';

-- Phần 10. Quyền cho hàm mới: thu hết, rồi chỉ mở 2 RPC
revoke all on function public.tg_profiles_lock_verified_school() from public, anon, authenticated;
revoke all on function public.handle_new_user() from public, anon, authenticated;
revoke all on function public.fn_accept_terms(boolean, boolean, boolean) from public, anon, authenticated;
revoke all on function public.fn_complete_onboarding() from public, anon, authenticated;

grant execute on function public.fn_accept_terms(boolean, boolean, boolean) to authenticated;
grant execute on function public.fn_complete_onboarding() to authenticated;
