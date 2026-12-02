-- =====================================================================
-- 쇼츠 도우미 — 질문 게시판 (설치 오류·문제·궁금한 점)
-- setup.sql 을 먼저 실행한 프로젝트에서,
-- Supabase 대시보드 → SQL Editor → 새 쿼리에 전체를 붙여넣고 [Run]
-- 여러 번 실행해도 안전합니다.
--
-- 규칙
--  - 글쓰기: 승인된 회원(과 관리자)
--  - 답변(댓글): 관리자만. 글쓴이는 자기 글을 고쳐서 내용을 덧붙임
--  - 읽기: 승인된 회원은 공개 글 전체, 비공개 글은 쓴 사람과 관리자만
--  - 관리자가 댓글을 달면 그 글은 '답변 완료'로 표시
--  - 해결됨 표시: 글쓴이 또는 관리자
-- =====================================================================

-- 1) 글 --------------------------------------------------------------
create table if not exists public.board_posts (
  id             bigint generated always as identity primary key,
  author_id      uuid not null default auth.uid() references public.members(id) on delete cascade,
  author_name    text,
  category       text not null default 'question'
                   check (category in ('install', 'error', 'question', 'etc')),
  title          text not null check (char_length(title) between 1 and 200),
  body           text not null check (char_length(body) between 1 and 20000),
  images         text[] not null default '{}',
  is_private     boolean not null default false,
  status         text not null default 'open' check (status in ('open', 'solved')),
  answered       boolean not null default false,   -- 관리자 답변이 달렸는지
  comment_count  int not null default 0,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  last_activity  timestamptz not null default now()
);
create index if not exists board_posts_activity_idx on public.board_posts (last_activity desc);
alter table public.board_posts enable row level security;

-- 2) 답변 (관리자만) -------------------------------------------------------
create table if not exists public.board_comments (
  id           bigint generated always as identity primary key,
  post_id      bigint not null references public.board_posts(id) on delete cascade,
  author_id    uuid not null default auth.uid() references public.members(id) on delete cascade,
  author_name  text,
  is_admin     boolean not null default false,
  body         text not null check (char_length(body) between 1 and 20000),
  images       text[] not null default '{}',
  created_at   timestamptz not null default now()
);
create index if not exists board_comments_post_idx on public.board_comments (post_id, created_at);
alter table public.board_comments enable row level security;

-- 3) 글쓴이 정보는 서버가 채움 (다른 사람 이름으로 쓰는 것 방지) -------
create or replace function public.board_display_name()
returns text language sql stable security definer set search_path = public as $$
  select coalesce(nullif(trim(name), ''), split_part(email, '@', 1))
    from public.members where id = auth.uid();
$$;

create or replace function public.board_posts_before()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.author_id     := auth.uid();
    new.author_name   := public.board_display_name();
    new.status        := 'open';
    new.answered      := false;
    new.comment_count := 0;
    new.created_at    := now();
    new.updated_at    := now();
    new.last_activity := now();
  else
    -- 바꿀 수 없는 칸
    new.author_id     := old.author_id;
    new.author_name   := old.author_name;
    new.created_at    := old.created_at;
    -- 답변 여부·댓글 수·활동 시각은 댓글 트리거만 바꿈
    if current_setting('board.internal', true) is distinct from 'on' then
      new.answered      := old.answered;
      new.comment_count := old.comment_count;
      new.last_activity := old.last_activity;
      if new.title is distinct from old.title or new.body is distinct from old.body
         or new.images is distinct from old.images then
        new.updated_at    := now();
        new.last_activity := now();   -- 글쓴이가 내용을 덧붙이면 목록 위로
      end if;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists board_posts_before on public.board_posts;
create trigger board_posts_before
  before insert or update on public.board_posts
  for each row execute function public.board_posts_before();

create or replace function public.board_comments_before()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.author_id   := auth.uid();
    new.author_name := public.board_display_name();
    new.is_admin    := public.is_admin();
    new.created_at  := now();
  else
    new.post_id     := old.post_id;
    new.author_id   := old.author_id;
    new.author_name := old.author_name;
    new.is_admin    := old.is_admin;
    new.created_at  := old.created_at;
  end if;
  return new;
end;
$$;

drop trigger if exists board_comments_before on public.board_comments;
create trigger board_comments_before
  before insert or update on public.board_comments
  for each row execute function public.board_comments_before();

-- 댓글이 생기거나 지워지면 글의 댓글 수·답변 여부·최근 활동을 갱신
create or replace function public.board_comments_after()
returns trigger language plpgsql security definer set search_path = public as $$
declare pid bigint := coalesce(new.post_id, old.post_id);
begin
  perform set_config('board.internal', 'on', true);
  update public.board_posts p set
    comment_count = (select count(*) from public.board_comments c where c.post_id = pid),
    answered      = exists (select 1 from public.board_comments c where c.post_id = pid and c.is_admin),
    last_activity = case when tg_op = 'INSERT' then now() else p.last_activity end
  where p.id = pid;
  perform set_config('board.internal', 'off', true);
  return null;
end;
$$;

drop trigger if exists board_comments_after on public.board_comments;
create trigger board_comments_after
  after insert or delete on public.board_comments
  for each row execute function public.board_comments_after();

-- 4) 접근 규칙 --------------------------------------------------------
drop policy if exists "posts: read" on public.board_posts;
create policy "posts: read" on public.board_posts
  for select to authenticated
  using (public.is_admin() or author_id = auth.uid() or (public.is_approved() and not is_private));

drop policy if exists "posts: approved insert" on public.board_posts;
create policy "posts: approved insert" on public.board_posts
  for insert to authenticated
  with check (public.is_approved());

drop policy if exists "posts: author or admin update" on public.board_posts;
create policy "posts: author or admin update" on public.board_posts
  for update to authenticated
  using (author_id = auth.uid() or public.is_admin())
  with check (author_id = auth.uid() or public.is_admin());

drop policy if exists "posts: author or admin delete" on public.board_posts;
create policy "posts: author or admin delete" on public.board_posts
  for delete to authenticated
  using (author_id = auth.uid() or public.is_admin());

-- 댓글은 그 글을 볼 수 있는 사람만 보고 쓸 수 있음
drop policy if exists "comments: read" on public.board_comments;
create policy "comments: read" on public.board_comments
  for select to authenticated
  using (exists (select 1 from public.board_posts p where p.id = post_id));

-- 답변은 관리자만 쓰고·고치고·지울 수 있음
drop policy if exists "comments: approved insert" on public.board_comments;
drop policy if exists "comments: admin insert" on public.board_comments;
create policy "comments: admin insert" on public.board_comments
  for insert to authenticated
  with check (public.is_admin() and exists (select 1 from public.board_posts p where p.id = post_id));

drop policy if exists "comments: author or admin update" on public.board_comments;
drop policy if exists "comments: admin update" on public.board_comments;
create policy "comments: admin update" on public.board_comments
  for update to authenticated
  using (public.is_admin()) with check (public.is_admin());

drop policy if exists "comments: author or admin delete" on public.board_comments;
drop policy if exists "comments: admin delete" on public.board_comments;
create policy "comments: admin delete" on public.board_comments
  for delete to authenticated
  using (public.is_admin());

grant select, insert, update, delete on public.board_posts to authenticated;
grant select, insert, update, delete on public.board_comments to authenticated;
grant execute on function public.board_display_name() to authenticated;

-- 5) 첨부 사진 보관함 (비공개, 사진만, 한 장 5MB까지) -------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('board', 'board', false, 5242880, array['image/png', 'image/jpeg', 'image/gif', 'image/webp'])
on conflict (id) do update set
  public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "board: approved read" on storage.objects;
create policy "board: approved read" on storage.objects
  for select to authenticated
  using (bucket_id = 'board' and public.is_approved());

--    자기 폴더(회원 id)에만 올릴 수 있음
drop policy if exists "board: approved insert own" on storage.objects;
create policy "board: approved insert own" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'board' and public.is_approved()
              and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "board: own or admin delete" on storage.objects;
create policy "board: own or admin delete" on storage.objects
  for delete to authenticated
  using (bucket_id = 'board' and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin()));
