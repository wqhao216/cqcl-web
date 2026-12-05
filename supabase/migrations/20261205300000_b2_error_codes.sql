-- Batch B2 · 05/12/2026 · Sửa tận gốc lỗi 502 "upstream connect error ... protocol error".
--
-- Vì sao: PostgREST đọc SQLSTATE dạng PTxyz thành HTTP status xyz. Mã của Fillback là PT001 đến PT021,
-- tức HTTP status 1 đến 21, không hợp lệ, nên cổng mạng Supabase cắt kết nối và trình duyệt chỉ thấy 502,
-- mất câu báo lỗi thật.
--
-- Cách sửa: đổi lớp mã từ PT sang FB (Fillback), giữ nguyên số: PT005 thành FB005. Lớp FB không phải lớp
-- chuẩn của Postgres và PostgREST không gán nghĩa riêng, nên trả HTTP 400 kèm đúng mã FB005 ở "code"
-- và đúng câu "OPEN_LIMIT_REACHED: ..." ở "message".
--
-- Cách làm: đọc định nghĩa đang chạy của từng hàm trong schema public còn chứa mã PT0xx
-- (cả "errcode = 'PT0xx'" lẫn "exception when sqlstate 'PT0xx'"), thay PT0xx bằng FB0xx rồi chạy lại
-- CREATE OR REPLACE. Create or replace giữ nguyên chủ sở hữu, quyền execute, security definer, search_path
-- và trigger đang gắn. Không chép tay từng hàm nên không có nguy cơ chép sai phần thân.
-- Chạy lại nhiều lần: lần sau không còn hàm nào chứa PT0xx nên không làm gì.
--
-- LƯU Ý cho các batch sau: các file migration cũ vẫn ghi PT0xx. Khi chép một hàm từ file cũ sang
-- migration mới, phải đổi PT0xx thành FB0xx. Test b2_error_codes_test.sql (E1) sẽ bắt nếu sót.

do $$
declare
  r      record;
  v_def  text;
  v_n    integer := 0;
begin
  for r in
    select p.oid, p.oid::regprocedure as sig
    from pg_catalog.pg_proc p
    join pg_catalog.pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.prokind = 'f'
      and p.prosrc ~ '\mPT0[0-9]{2}\M'
      -- bỏ qua hàm do extension cài vào public (nếu có)
      and not exists (select 1 from pg_catalog.pg_depend d
                      where d.classid = 'pg_catalog.pg_proc'::regclass and d.objid = p.oid and d.deptype = 'e')
  loop
    v_def := pg_catalog.pg_get_functiondef(r.oid);
    v_def := pg_catalog.regexp_replace(v_def, '\mPT(0[0-9]{2})\M', 'FB\1', 'g');
    execute v_def;
    v_n := v_n + 1;
    raise notice 'B2: đổi mã lỗi trong %', r.sig;
  end loop;
  raise notice 'B2: đã đổi % hàm', v_n;

  -- Chốt: không còn hàm nào trong public dùng mã PT0xx; còn thì hủy cả migration.
  if exists (select 1
             from pg_catalog.pg_proc p
             join pg_catalog.pg_namespace n on n.oid = p.pronamespace
             where n.nspname = 'public' and p.prokind = 'f' and p.prosrc ~ '\mPT0[0-9]{2}\M'
               and not exists (select 1 from pg_catalog.pg_depend d
                               where d.classid = 'pg_catalog.pg_proc'::regclass and d.objid = p.oid and d.deptype = 'e')) then
    raise exception 'B2: vẫn còn hàm dùng mã PT0xx sau khi đổi';
  end if;
end;
$$;
