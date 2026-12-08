-- =====================================================================
--  장학금 & 수당 계좌 등록 — DB·보안 규칙 (운영 DB 기준, 2026-11-29 추출)
--  Supabase > SQL Editor 에 붙여넣고 Run. 여러 번 실행해도 안전합니다.
--  ※ 이 프로젝트에는 다른 앱(partners_day, mjc_eval)도 있습니다. 이 파일은
--    장학 시스템 객체(public 의 테이블 6개·함수 7개, student-docs 버킷)만 다룹니다.
-- =====================================================================

-- ---------- 관리자 ----------
create table if not exists public.admins (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  name       text,
  created_at timestamptz not null default now()
);
alter table public.admins enable row level security;
revoke all on public.admins from anon, authenticated;

-- 관리자 = admins 등록 + 이번 로그인이 2단계 인증(OTP)을 거친 세션(aal2)
create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.admins a where a.user_id = (select auth.uid()))
     and coalesce((select auth.jwt() ->> 'aal'), '') = 'aal2';
$$;
revoke all on function public.is_admin() from public;
grant execute on function public.is_admin() to anon, authenticated;

create or replace function public.kst_today()
returns date language sql stable set search_path = '' as $$
  select (now() at time zone 'Asia/Seoul')::date;
$$;
grant execute on function public.kst_today() to anon, authenticated;

-- ---------- 사업·대회 ----------
create table if not exists public.programs (
  id         uuid primary key default gen_random_uuid(),
  name       text not null check (char_length(btrim(name)) between 1 and 60),
  pay_type   text not null check (pay_type in ('경진대회','기타')),
  start_date date,
  end_date   date,
  active     boolean not null default true,
  created_at timestamptz not null default now(),
  constraint program_dates check (start_date is null or end_date is null or start_date <= end_date)
);
alter table public.programs enable row level security;
revoke all on public.programs from anon, authenticated;
grant select on public.programs to anon, authenticated;
grant insert (name, pay_type, start_date, end_date, active),
      update (name, pay_type, start_date, end_date, active) on public.programs to authenticated;
grant delete on public.programs to authenticated;

create or replace function public.program_open(pid uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.programs p
                  where p.id = pid and p.active
                    and (p.start_date is null or p.start_date <= public.kst_today())
                    and (p.end_date   is null or p.end_date   >= public.kst_today()));
$$;
grant execute on function public.program_open(uuid) to anon, authenticated;

drop policy if exists "programs_select_open" on public.programs;
create policy "programs_select_open" on public.programs for select to anon, authenticated
  using (active and (start_date is null or start_date <= (select public.kst_today()))
                and (end_date   is null or end_date   >= (select public.kst_today())));
drop policy if exists "programs_select_admin" on public.programs;
create policy "programs_select_admin" on public.programs for select to authenticated using ((select public.is_admin()));
drop policy if exists "programs_insert_admin" on public.programs;
create policy "programs_insert_admin" on public.programs for insert to authenticated with check ((select public.is_admin()));
drop policy if exists "programs_update_admin" on public.programs;
create policy "programs_update_admin" on public.programs for update to authenticated
  using ((select public.is_admin())) with check ((select public.is_admin()));
drop policy if exists "programs_delete_admin" on public.programs;
create policy "programs_delete_admin" on public.programs for delete to authenticated using ((select public.is_admin()));

-- ---------- 팀 ----------
create table if not exists public.teams (
  id         uuid primary key default gen_random_uuid(),
  program_id uuid not null references public.programs(id) on delete cascade,
  college    text check (college is null or char_length(college) <= 40),
  dept       text check (dept is null or char_length(dept) <= 60),
  name       text not null check (char_length(btrim(name)) between 1 and 60),
  created_at timestamptz not null default now(),
  constraint teams_unique_name unique (program_id, name)
);
create index if not exists teams_program_idx on public.teams (program_id);
alter table public.teams enable row level security;
revoke all on public.teams from anon, authenticated;
grant select on public.teams to anon, authenticated;
grant insert (program_id, college, dept, name), update (college, dept, name) on public.teams to authenticated;
grant delete on public.teams to authenticated;

drop policy if exists "teams_select_open" on public.teams;
create policy "teams_select_open" on public.teams for select to anon, authenticated
  using ((select public.program_open(teams.program_id)));
drop policy if exists "teams_select_admin" on public.teams;
create policy "teams_select_admin" on public.teams for select to authenticated using ((select public.is_admin()));
drop policy if exists "teams_insert_admin" on public.teams;
create policy "teams_insert_admin" on public.teams for insert to authenticated with check ((select public.is_admin()));
drop policy if exists "teams_update_admin" on public.teams;
create policy "teams_update_admin" on public.teams for update to authenticated
  using ((select public.is_admin())) with check ((select public.is_admin()));
drop policy if exists "teams_delete_admin" on public.teams;
create policy "teams_delete_admin" on public.teams for delete to authenticated using ((select public.is_admin()));

-- ---------- 신청서 ----------
create sequence if not exists public.applications_seq_no;

create table if not exists public.applications (
  id            uuid primary key default gen_random_uuid(),
  pay_type      text not null check (pay_type in ('경진대회','기타')),
  program_id    uuid references public.programs(id) on delete restrict,
  program       text check (program is null or char_length(program) <= 60), -- 신청 당시 사업명(서버 기록)
  stu_id        text not null check (stu_id ~ '^[0-9]{6,12}$'),
  name          text not null check (char_length(name) between 1 and 30),
  dept          text not null check (char_length(dept) between 1 and 60),
  grade         text check (grade is null or grade in ('','1','2','3','4')),
  phone         text not null check (phone ~ '^01[016789]-?[0-9]{3,4}-?[0-9]{4}$'),
  email         text check (email is null or email = '' or
                  (char_length(email) <= 100 and email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$')),
  bank          text not null check (char_length(bank) between 1 and 30),
  account       text not null check (account ~ '^[0-9-]{10,24}$'
                  and char_length(regexp_replace(account, '[^0-9]', '', 'g')) between 10 and 16),
  holder        text not null check (char_length(holder) between 1 and 30),
  bank_doc_path text,
  agreed        boolean not null check (agreed),
  status        text not null default '접수' constraint applications_status_check check (status in ('접수','확인완료','지급완료','반려')),
  status_at     timestamptz,                    -- 상태가 바뀐 시각(트리거가 기록, 보관기간 계산 기준)
  admin_memo    text check (admin_memo is null or char_length(admin_memo) <= 300),
  created_at    timestamptz not null default now(),
  team          text constraint applications_team_len check (team is null or char_length(team) <= 60),
  team_id       uuid references public.teams(id) on delete set null,
  seq           bigint not null,                -- 접수번호(트리거가 매김)
  constraint holder_matches_name check (replace(holder, ' ', '') = replace(name, ' ', '')),
  constraint bank_doc_path_format check (bank_doc_path is null or
    (bank_doc_path ~ '^[0-9a-f-]{36}/bankbook\.(jpg|png|pdf)$' and split_part(bank_doc_path, '/', 1) = id::text))
);
create index if not exists applications_stu_id_idx  on public.applications (stu_id);
create index if not exists applications_created_idx on public.applications (created_at desc);
create index if not exists applications_program_idx on public.applications (program_id);
create index if not exists applications_team_idx    on public.applications (team_id);
create unique index if not exists applications_seq_uidx on public.applications (seq);

-- 사업·대회별 접수번호(001, 002 …): 사업·대회마다 따로 매김. seq 는 전체 일련번호(내부용)로 유지
alter table public.applications add column if not exists prog_seq integer;
create table if not exists public.app_counters (
  scope text primary key,                     -- 사업 id 또는 'none'(사업 없이 신청)
  last  integer not null
);
alter table public.app_counters enable row level security;
revoke all on public.app_counters from anon, authenticated;   -- 트리거(서버)만 사용
-- 기존 신청서: 사업·대회별로 신청 순서대로 번호 채우기(다시 실행해도 이미 매긴 번호는 그대로)
with mx as (select coalesce(program_id::text, 'none') as sc, coalesce(max(prog_seq), 0) as m
              from public.applications group by 1),
     n  as (select id, coalesce(program_id::text, 'none') as sc,
                   row_number() over (partition by program_id order by created_at, id) as r
              from public.applications where prog_seq is null)
update public.applications a set prog_seq = mx.m + n.r from n join mx on mx.sc = n.sc where a.id = n.id;
insert into public.app_counters (scope, last)
  select coalesce(program_id::text, 'none'), max(prog_seq) from public.applications group by 1
on conflict (scope) do update set last = greatest(public.app_counters.last, excluded.last);
create unique index if not exists applications_prog_seq_uidx
  on public.applications (coalesce(program_id::text, 'none'), prog_seq);

alter table public.applications enable row level security;
revoke all on public.applications from anon, authenticated;
grant insert (id, pay_type, program_id, stu_id, name, dept, grade, phone, email,
              bank, account, holder, bank_doc_path, agreed, team, team_id) on public.applications to anon, authenticated;
grant select, delete on public.applications to authenticated;
grant update (status, admin_memo) on public.applications to authenticated;

drop policy if exists "applications_insert_anyone" on public.applications;
create policy "applications_insert_anyone" on public.applications for insert to anon, authenticated
  with check (true);                          -- 형식 검사는 check 제약과 트리거가 담당
drop policy if exists "applications_select_admin" on public.applications;
create policy "applications_select_admin" on public.applications for select to authenticated using ((select public.is_admin()));
drop policy if exists "applications_update_admin" on public.applications;
create policy "applications_update_admin" on public.applications for update to authenticated
  using ((select public.is_admin())) with check ((select public.is_admin()));
drop policy if exists "applications_delete_admin" on public.applications;
create policy "applications_delete_admin" on public.applications for delete to authenticated using ((select public.is_admin()));

-- 신청 직후 학생에게 접수번호만 보여 주기(30분 이내, id를 아는 경우)
create or replace function public.receipt_no(p_id uuid)
returns bigint language sql stable security definer set search_path = '' as $$
  select coalesce(a.prog_seq, a.seq) from public.applications a      -- 사업·대회별 접수번호
   where a.id = p_id and a.created_at > now() - interval '30 minutes'
$$;
grant execute on function public.receipt_no(uuid) to anon, authenticated;

create or replace function public.applications_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
declare p public.programs; t public.teams;
begin
  if new.program_id is not null then
    select * into p from public.programs where id = new.program_id;
    if not found or not (p.active
        and (p.start_date is null or p.start_date <= public.kst_today())
        and (p.end_date   is null or p.end_date   >= public.kst_today())) then
      raise exception 'PROGRAM_CLOSED' using errcode = 'P0001', hint = '모집중인 사업·대회가 아닙니다.';
    end if;
    if p.pay_type <> new.pay_type then
      raise exception 'PROGRAM_MISMATCH' using errcode = 'P0001', hint = '지급 구분과 사업·대회가 맞지 않습니다.';
    end if;
    new.program := p.name;                  -- 신청 당시 이름을 기록
  else
    new.program := null;
  end if;
  -- 팀: 팀 목록이 있는 사업이면 목록에서 골라야 함
  if new.team_id is not null then
    select * into t from public.teams where id = new.team_id;
    if not found or new.program_id is null or t.program_id <> new.program_id then
      raise exception 'TEAM_INVALID' using errcode = 'P0001', hint = '선택한 사업·대회의 팀이 아닙니다.';
    end if;
    new.team := t.name;
  elsif new.program_id is not null and exists (select 1 from public.teams x where x.program_id = new.program_id) then
    raise exception 'TEAM_REQUIRED' using errcode = 'P0001', hint = '팀 목록에서 팀을 선택해야 합니다.';
  end if;
  if (select count(*) from public.applications a
       where a.stu_id = new.stu_id and a.created_at > now() - interval '1 day') >= 5 then
    raise exception 'TOO_MANY' using errcode = 'P0001', hint = '같은 학번으로 하루 5회까지 신청할 수 있습니다.';
  end if;
  if new.bank_doc_path is null then        -- 통장 사본 필수
    raise exception 'BANKDOC_REQUIRED' using errcode = 'P0001', hint = '통장 사본을 첨부해야 합니다.';
  end if;
  new.seq := nextval('public.applications_seq_no');   -- 전체 일련번호(내부용)
  -- 사업·대회별 접수번호: 사업마다 1부터(삭제돼도 번호를 다시 쓰지 않음)
  insert into public.app_counters as c (scope, last) values (coalesce(new.program_id::text, 'none'), 1)
    on conflict (scope) do update set last = c.last + 1
    returning c.last into new.prog_seq;
  return new;
end $$;
revoke all on function public.applications_guard() from public;

-- 상태가 바뀐 시각 기록(지급완료·반려 후 1개월이 보관기간)
create or replace function public.applications_status_at()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.status is distinct from old.status then new.status_at := now(); end if;
  return new;
end $$;
revoke all on function public.applications_status_at() from public;
drop trigger if exists applications_status_at on public.applications;
create trigger applications_status_at before update on public.applications
  for each row execute function public.applications_status_at();

drop trigger if exists applications_guard on public.applications;
create trigger applications_guard before insert on public.applications
  for each row execute function public.applications_guard();

-- ---------- 삭제된 신청 건수(사업·대회별 누적 현황용, 개인정보 없음) ----------
create table if not exists public.application_deletions (
  id         bigint generated always as identity primary key,
  at         timestamptz not null default now(),
  program_id uuid,                              -- 삭제 당시 사업·대회(사업이 나중에 지워져도 숫자는 남음)
  program    text,
  status     text                               -- 삭제 당시 처리 상태
);
create index if not exists application_deletions_program_idx on public.application_deletions (program_id);
alter table public.application_deletions enable row level security;
revoke all on public.application_deletions from anon, authenticated;
grant select on public.application_deletions to authenticated;
drop policy if exists "application_deletions_select_admin" on public.application_deletions;
create policy "application_deletions_select_admin" on public.application_deletions for select to authenticated
  using ((select public.is_admin()));

-- 신청서가 삭제되면(개별·일괄 모두) 사업·상태만 자동 기록
create or replace function public.applications_deleted()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.application_deletions (program_id, program, status)
  values (old.program_id, old.program, old.status);
  return old;
end $$;
revoke all on function public.applications_deleted() from public;
drop trigger if exists applications_deleted on public.applications;
create trigger applications_deleted after delete on public.applications
  for each row execute function public.applications_deleted();

-- ---------- 작업 기록(수정·삭제 불가) ----------
create table if not exists public.admin_logs (
  id          bigint generated always as identity primary key,
  at          timestamptz not null default now(),
  admin_id    uuid not null default auth.uid(),
  admin_email text default (auth.jwt() ->> 'email'),
  action      text not null check (char_length(action) between 1 and 50),
  detail      text check (detail is null or char_length(detail) <= 300)
);
alter table public.admin_logs enable row level security;
revoke all on public.admin_logs from anon, authenticated;
grant insert (action, detail) on public.admin_logs to authenticated;
grant select on public.admin_logs to authenticated;

drop policy if exists "admin_logs_insert_admin" on public.admin_logs;
create policy "admin_logs_insert_admin" on public.admin_logs for insert to authenticated
  with check ((select public.is_admin()) and admin_id = (select auth.uid()));
drop policy if exists "admin_logs_select_admin" on public.admin_logs;
create policy "admin_logs_select_admin" on public.admin_logs for select to authenticated using ((select public.is_admin()));

-- ---------- 통장 사본 저장소(비공개) ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('student-docs', 'student-docs', false, 5242880, array['image/jpeg','image/png','application/pdf'])
on conflict (id) do update
  set public = false,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- 업로드: 누구나, 정해진 경로 형식만, 새 파일만(덮어쓰기 불가)
drop policy if exists "student_docs_insert_anyone" on storage.objects;
create policy "student_docs_insert_anyone" on storage.objects for insert to anon, authenticated
  with check (bucket_id = 'student-docs' and name ~ '^[0-9a-f-]{36}/bankbook\.(jpg|png|pdf)$');
-- 열람·삭제: 관리자만
drop policy if exists "student_docs_select_admin" on storage.objects;
create policy "student_docs_select_admin" on storage.objects for select to authenticated
  using (bucket_id = 'student-docs' and (select public.is_admin()));
drop policy if exists "student_docs_delete_admin" on storage.objects;
create policy "student_docs_delete_admin" on storage.objects for delete to authenticated
  using (bucket_id = 'student-docs' and (select public.is_admin()));

-- =====================================================================
--  [설치 후 1회] 관리자 지정 — 계정 생성 후 이메일만 바꿔 실행
--  insert into public.admins (user_id, name)
--  select id, '장학담당' from auth.users where email = 'admin@mjc.ac.kr';
--  ※ 관리자는 첫 로그인 때 OTP 앱 등록을 해야 신청내역을 볼 수 있습니다(is_admin 의 aal2 조건).
--
--  [선택] 보관기간 지난 신청내역 확인 (관리자 화면의 '보관기간 경과 자료 일괄 삭제'와 같은 기준)
--  select seq, status, created_at, status_at from public.applications
--   where (status in ('지급완료','반려') and coalesce(status_at, created_at) < now() - interval '1 month')
--      or (status = '접수' and created_at < now() - interval '1 month');
--  ※ 관리자 화면은 여기에 더해, 같은 사업·대회에서 최근 신청이 만료된 학번의 이전 신청(예전 계좌)도 함께 삭제합니다.
--  ※ 삭제는 관리자 화면에서 하면 통장 사본도 함께 삭제됩니다.
-- =====================================================================
