-- =====================================================================
-- 쇼츠 도우미 — 회원 등급 (일반 회원 / 승인 담당자 / 관리자)
-- setup.sql 을 한 번 실행한 뒤, 이 파일 전체를 SQL Editor 에 붙여넣고 [Run]
-- 여러 번 실행해도 안전합니다.
--
--   일반 회원    : 설치 파일 받기, 질문 게시판
--   승인 담당자  : 위 + 사용 신청 승인 / 승인 취소 (일반 회원만)
--   관리자       : 전부 (설치 파일 올리기, 등급 정하기, 게시판 답변)
-- =====================================================================

-- 1) 회원 표에 칸 추가 ---------------------------------------------------
alter table public.members add column if not exists is_approver boolean not null default false;
alter table public.members add column if not exists approved_by uuid references public.members(id) on delete set null;

-- 2) 권한 확인 함수 ------------------------------------------------------
create or replace function public.is_approver()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select is_approver or is_admin from public.members where id = auth.uid()), false);
$$;

-- 승인 담당자도 당연히 '승인된 회원'으로 봄
create or replace function public.is_approved()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select approved or is_admin or is_approver from public.members where id = auth.uid()), false);
$$;

-- 3) 승인 담당자는 회원 목록을 볼 수 있음 (고치는 것은 아래 함수로만) ----
drop policy if exists "members: read own or admin" on public.members;
create policy "members: read own or admin" on public.members
  for select to authenticated
  using (id = auth.uid() or public.is_admin() or public.is_approver());

-- 4) 승인 기록 ------------------------------------------------------------
create table if not exists public.member_approval_log (
  id         bigint generated always as identity primary key,
  actor_id   uuid references public.members(id) on delete set null,
  target_id  uuid references public.members(id) on delete cascade,
  action     text not null,            -- approve / revoke / role:member / role:approver
  created_at timestamptz not null default now()
);
alter table public.member_approval_log enable row level security;

drop policy if exists "approval log: admin read" on public.member_approval_log;
create policy "approval log: admin read" on public.member_approval_log
  for select to authenticated
  using (public.is_admin());

-- 5) 승인 / 승인 취소 (관리자 + 승인 담당자) -----------------------------
--    승인 담당자는 '일반 회원'만 승인·취소할 수 있습니다.
--    관리자·다른 승인 담당자·자기 자신은 건드릴 수 없습니다.
create or replace function public.set_member_approval(target uuid, approve boolean)
returns void language plpgsql security definer set search_path = public as $$
declare
  me  public.members%rowtype;
  t   public.members%rowtype;
begin
  select * into me from public.members where id = auth.uid();
  if not found or not (me.is_admin or me.is_approver) then
    raise exception '승인 권한이 없습니다.';
  end if;
  select * into t from public.members where id = target;
  if not found then
    raise exception '회원을 찾을 수 없습니다.';
  end if;
  if t.id = me.id then
    raise exception '자기 자신의 승인 상태는 바꿀 수 없습니다.';
  end if;
  if t.is_admin then
    raise exception '관리자의 승인 상태는 바꿀 수 없습니다.';
  end if;
  if t.is_approver and not me.is_admin then
    raise exception '승인 담당자의 승인 상태는 관리자만 바꿀 수 있습니다.';
  end if;

  update public.members
     set approved    = approve,
         approved_at = case when approve then now() else null end,
         approved_by = case when approve then me.id else approved_by end,
         is_approver = case when approve then is_approver else false end   -- 승인 취소하면 담당자 권한도 해제
   where id = target;

  insert into public.member_approval_log (actor_id, target_id, action)
  values (me.id, target, case when approve then 'approve' else 'revoke' end);
end;
$$;

-- 6) 등급 정하기 (관리자만) ----------------------------------------------
--    role: 'member'(일반 회원) / 'approver'(승인 담당자)
--    승인 담당자로 정하면 승인도 함께 됩니다.
create or replace function public.set_member_role(target uuid, new_role text)
returns void language plpgsql security definer set search_path = public as $$
declare
  me  public.members%rowtype;
  t   public.members%rowtype;
begin
  select * into me from public.members where id = auth.uid();
  if not found or not me.is_admin then
    raise exception '등급은 관리자만 정할 수 있습니다.';
  end if;
  if new_role not in ('member', 'approver') then
    raise exception '알 수 없는 등급입니다: %', new_role;
  end if;
  select * into t from public.members where id = target;
  if not found then
    raise exception '회원을 찾을 수 없습니다.';
  end if;
  if t.is_admin then
    raise exception '관리자의 등급은 여기서 바꿀 수 없습니다.';
  end if;

  update public.members
     set is_approver = (new_role = 'approver'),
         approved    = case when new_role = 'approver' then true else approved end,
         approved_at = case when new_role = 'approver' and not approved then now() else approved_at end,
         approved_by = case when new_role = 'approver' and not approved then me.id else approved_by end
   where id = target;

  insert into public.member_approval_log (actor_id, target_id, action)
  values (me.id, target, 'role:' || new_role);
end;
$$;

-- 7) 사용 권한 ------------------------------------------------------------
grant select on public.member_approval_log to authenticated;
grant execute on function public.is_approver() to authenticated;
grant execute on function public.is_approved() to authenticated;
grant execute on function public.set_member_approval(uuid, boolean) to authenticated;
grant execute on function public.set_member_role(uuid, text) to authenticated;
revoke execute on function public.set_member_approval(uuid, boolean) from anon, public;
revoke execute on function public.set_member_role(uuid, text) from anon, public;
