-- Batch NT1 · 11/12/2026 · Ghim Fillback ra màn hình chính (PWA), thông báo đẩy (Web Push), tin gộp 08:00 và 20:00,
-- tin form đủ lượt, banner điền lại.
--
-- Mục lục
--   Phần 1. Fillback dạng app: bảng pwa_seen, fn_pwa_seen (đếm người mở từ biểu tượng màn hình chính).
--
-- File này CHỈ là migration: không có begin/rollback hay phần test (test ở supabase/manual-tests/nt1_push_digest_test.sql,
-- chạy ở tab khác của SQL Editor). Chạy lại nhiều lần không lỗi.
-- Không ghi sổ xu, không đổi trạng thái lượt hay form.


-- ============================================================================
-- Phần 1. Fillback dạng app: ai đã mở Fillback từ biểu tượng màn hình chính (để làm báo cáo)
-- ============================================================================
create table if not exists public.pwa_seen (
  user_id       uuid primary key references public.profiles (id) on delete cascade,
  platform      text check (platform in ('android_chrome', 'ios_safari', 'ios_other', 'in_app', 'desktop', 'other')),
  first_seen_at timestamptz not null default now(),
  last_seen_at  timestamptz not null default now()
);
alter table public.pwa_seen enable row level security;
revoke all on public.pwa_seen from public, anon, authenticated;

-- Client gọi tối đa 1 lần mỗi ngày khi đang chạy dạng app (lib/pwa.ts isStandalone).
create or replace function public.fn_pwa_seen(p_platform text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_pf  text := case when p_platform in ('android_chrome', 'ios_safari', 'ios_other', 'in_app', 'desktop', 'other')
                     then p_platform else 'other' end;
begin
  if v_uid is null or not exists (select 1 from public.profiles p where p.id = v_uid) then
    return;
  end if;
  insert into public.pwa_seen (user_id, platform) values (v_uid, v_pf)
  on conflict (user_id) do update set platform = excluded.platform, last_seen_at = now();
end;
$$;


-- ============================================================================
-- Quyền
-- ============================================================================
revoke all on function public.fn_pwa_seen(text) from public, anon, authenticated;
grant execute on function public.fn_pwa_seen(text) to authenticated;
