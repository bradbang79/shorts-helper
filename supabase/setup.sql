-- =====================================================================
-- 쇼츠 도우미 다운로드 사이트 — Supabase 초기 설정
-- Supabase 대시보드 → SQL Editor → 새 쿼리에 전체를 붙여넣고 [Run]
-- 여러 번 실행해도 안전하게 만들어 두었습니다.
-- =====================================================================

-- 1) 회원 표 -----------------------------------------------------------
create table if not exists public.members (
  id          uuid primary key references auth.users(id) on delete cascade,
  email       text not null,
  name        text,
  church      text,
  memo        text,                         -- 가입할 때 남긴 한마디
  approved    boolean not null default false,
  is_admin    boolean not null default false,
  created_at  timestamptz not null default now(),
  approved_at timestamptz
);

alter table public.members enable row level security;

-- 2) 권한 확인 함수 ------------------------------------------------------
create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select is_admin from public.members where id = auth.uid()), false);
$$;

create or replace function public.is_approved()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select approved or is_admin from public.members where id = auth.uid()), false);
$$;

-- 3) 회원 표 접근 규칙 ----------------------------------------------------
--    본인은 자기 줄만 읽을 수 있고, 수정(승인)·삭제는 관리자만 할 수 있습니다.
drop policy if exists "members: read own or admin" on public.members;
create policy "members: read own or admin" on public.members
  for select to authenticated
  using (id = auth.uid() or public.is_admin());

drop policy if exists "members: admin update" on public.members;
create policy "members: admin update" on public.members
  for update to authenticated
  using (public.is_admin()) with check (public.is_admin());

drop policy if exists "members: admin delete" on public.members;
create policy "members: admin delete" on public.members
  for delete to authenticated
  using (public.is_admin());

-- 4) 가입하면 회원 표에 '승인 대기'로 자동 등록 --------------------------
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.members (id, email, name, church, memo)
  values (
    new.id,
    new.email,
    new.raw_user_meta_data ->> 'name',
    new.raw_user_meta_data ->> 'church',
    new.raw_user_meta_data ->> 'memo'
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- 5) 다운로드 기록 -------------------------------------------------------
create table if not exists public.downloads (
  id         bigint generated always as identity primary key,
  member_id  uuid not null references public.members(id) on delete cascade,
  file_name  text,
  created_at timestamptz not null default now()
);
alter table public.downloads enable row level security;

drop policy if exists "downloads: approved insert own" on public.downloads;
create policy "downloads: approved insert own" on public.downloads
  for insert to authenticated
  with check (member_id = auth.uid() and public.is_approved());

drop policy if exists "downloads: admin read" on public.downloads;
create policy "downloads: admin read" on public.downloads
  for select to authenticated
  using (public.is_admin());

-- 5-1) 로그인한 사용자에게 표 사용 권한 주기 ------------------------------
--      (프로젝트를 만들 때 "새 테이블 API 액세스 자동 부여"를 껐어도 동작하도록)
--      실제로 무엇을 볼 수 있는지는 위의 접근 규칙(RLS)이 정합니다.
grant usage on schema public to anon, authenticated;
grant select, update, delete on public.members to authenticated;
grant select, insert on public.downloads to authenticated;
grant execute on function public.is_admin() to authenticated;
grant execute on function public.is_approved() to authenticated;

-- 6) 설치 파일 보관함 (비공개) -------------------------------------------
insert into storage.buckets (id, name, public)
values ('releases', 'releases', false)
on conflict (id) do update set public = false;

--    승인된 회원(과 관리자)만 파일 목록을 보고 내려받을 수 있습니다.
drop policy if exists "releases: approved read" on storage.objects;
create policy "releases: approved read" on storage.objects
  for select to authenticated
  using (bucket_id = 'releases' and public.is_approved());

--    올리기·바꾸기·지우기는 관리자만.
drop policy if exists "releases: admin insert" on storage.objects;
create policy "releases: admin insert" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'releases' and public.is_admin());

drop policy if exists "releases: admin update" on storage.objects;
create policy "releases: admin update" on storage.objects
  for update to authenticated
  using (bucket_id = 'releases' and public.is_admin());

drop policy if exists "releases: admin delete" on storage.objects;
create policy "releases: admin delete" on storage.objects
  for delete to authenticated
  using (bucket_id = 'releases' and public.is_admin());

-- =====================================================================
-- 7) 관리자 지정 (처음 한 번)
--    사이트에서 본인 이메일로 먼저 가입한 뒤, 아래 이메일을 바꿔서 이 줄만 실행하세요.
--
-- update public.members set is_admin = true, approved = true, approved_at = now()
--  where email = '관리자이메일@example.com';
-- =====================================================================
