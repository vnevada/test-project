-- ĐỒ ÁN SEM4 | PostgreSQL / Supabase
-- Chạy toàn bộ file này trong Supabase SQL Editor.
begin;

create temporary table sem4_install_state on commit drop as
select to_regclass('public.reborn_phases') is null as fresh_install;

create extension if not exists pgcrypto;

create table if not exists public.reborn_phases (
  id text primary key,
  name varchar(160) not null,
  sort integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.reborn_tasks (
  id text primary key,
  phase_id text not null references public.reborn_phases(id) on delete restrict,
  title varchar(200) not null,
  status text not null default 'planned'
    check (status in ('planned','in_progress','review','blocked','completed')),
  brief text not null default '',
  sort integer not null default 0,
  revision integer not null default 1,
  updated_at timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists public.reborn_google_team_members (
  email text primary key check (email = lower(btrim(email)) and length(email) <= 254 and email ~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'),
  display_name varchar(100) not null,
  can_manage_team boolean not null default false,
  created_at timestamptz not null default now()
);

create table if not exists public.reborn_audit (
  id bigint generated always as identity primary key,
  actor text not null default 'System',
  entity text not null,
  entity_id text not null,
  action text not null check (action in ('INSERT','UPDATE','DELETE')),
  before_data jsonb,
  after_data jsonb,
  occurred_at timestamptz not null default now()
);

create index if not exists reborn_tasks_phase_sort_idx on public.reborn_tasks(phase_id, sort);
create index if not exists reborn_audit_time_idx on public.reborn_audit(occurred_at desc);

-- Check the verified Google identity in auth schema; never trust editable user_metadata.
create or replace function public.reborn_current_google_email()
returns text language sql stable security definer set search_path=pg_catalog,public,auth
as $$
  select lower(btrim(u.email))
  from auth.users u
  join auth.identities i on i.user_id=u.id and i.provider='google'
  where u.id=auth.uid() and u.email_confirmed_at is not null
    and lower(btrim(i.identity_data->>'email'))=lower(btrim(u.email))
    and i.identity_data->>'email_verified'='true'
  limit 1;
$$;

create or replace function public.reborn_role()
returns text language sql stable security definer set search_path=pg_catalog,public,auth
as $$
  select case when exists (
    select 1 from public.reborn_google_team_members m
    where m.email=public.reborn_current_google_email()
  ) then 'SEM4 Team' else 'Visitor' end;
$$;

create or replace function public.reborn_can_manage_team()
returns boolean language sql stable security definer set search_path=pg_catalog,public,auth
as $$
  select exists (
    select 1 from public.reborn_google_team_members m
    where m.email=public.reborn_current_google_email() and m.can_manage_team
  );
$$;

create or replace function public.reborn_private_tasks()
returns setof public.reborn_tasks
language sql stable security definer set search_path=public,auth
as $$
  select t.* from public.reborn_tasks t
  where public.reborn_role() = 'SEM4 Team'
  order by t.phase_id, t.sort, t.id;
$$;

-- Drop old RPC signatures (PostgreSQL cannot change output/parameter names in place).
drop function if exists public.reborn_team_list();
drop function if exists public.reborn_set_team(text,text,boolean);
create function public.reborn_team_list()
returns table(email text, display_name text, can_manage_team boolean)
language sql stable security definer set search_path=pg_catalog,public,auth
as $$
  select m.email,m.display_name::text,m.can_manage_team
  from public.reborn_google_team_members m
  where public.reborn_can_manage_team()
  order by m.display_name;
$$;

create function public.reborn_set_team(p_email text,p_display_name text,p_remove boolean default false)
returns void language plpgsql security definer set search_path=pg_catalog,public,auth
as $$
declare v_email text := lower(btrim(p_email));
begin
  if not public.reborn_can_manage_team() then raise exception 'Team Manager required'; end if;
  if v_email is null or length(v_email)>254 or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' then
    raise exception 'Invalid Google email';
  end if;
  if p_remove then
    delete from public.reborn_google_team_members where email=v_email and not can_manage_team;
  else
    if p_display_name is null or length(btrim(p_display_name)) not between 1 and 100 then raise exception 'Invalid display name'; end if;
    insert into public.reborn_google_team_members(email,display_name,can_manage_team)
    values(v_email,btrim(p_display_name),false)
    on conflict(email) do update set display_name=excluded.display_name
    where not reborn_google_team_members.can_manage_team;
  end if;
end;
$$;

-- Visitors see only public roadmap fields; full audit remains team-only.
create or replace function public.reborn_history()
returns setof public.reborn_audit
language sql stable security definer set search_path=pg_catalog,public,auth
as $$
  select a.id, case when public.reborn_role()='SEM4 Team' then a.actor else 'SEM4 Team' end,
    a.entity,a.entity_id,a.action,
    case when public.reborn_role()='SEM4 Team' then a.before_data else
      (select jsonb_object_agg(key,value) from jsonb_each(a.before_data) where key in ('id','title','name','status','phase_id','sort','revision','updated_at','created_at')) end,
    case when public.reborn_role()='SEM4 Team' then a.after_data else
      (select jsonb_object_agg(key,value) from jsonb_each(a.after_data) where key in ('id','title','name','status','phase_id','sort','revision','updated_at','created_at')) end,
    a.occurred_at
  from public.reborn_audit a
  where public.reborn_role()='SEM4 Team' or a.entity in ('reborn_phases','reborn_tasks')
  order by a.id desc;
$$;

create or replace function public.reborn_write_audit()
returns trigger language plpgsql security definer set search_path=public,auth
as $$
declare
  v_before jsonb;
  v_after jsonb;
  v_id text;
  v_action text;
begin
  if tg_op='INSERT' then
    v_after=to_jsonb(new); v_id=new.id; v_action='INSERT';
  elsif tg_op='UPDATE' then
    v_before=to_jsonb(old); v_after=to_jsonb(new); v_id=new.id; v_action='UPDATE';
  else
    v_before=to_jsonb(old); v_id=old.id; v_action='DELETE';
  end if;
  insert into public.reborn_audit(actor,entity,entity_id,action,before_data,after_data)
  values (
    coalesce((select m.display_name from public.reborn_google_team_members m where m.email=public.reborn_current_google_email()),'SEM4 Team'),
    case when tg_table_name='reborn_phases' then 'reborn_phases' else 'reborn_tasks' end,
    v_id,v_action,v_before,v_after
  );
  if tg_op='DELETE' then return old; else return new; end if;
end;
$$;

drop trigger if exists reborn_phases_audit on public.reborn_phases;
create trigger reborn_phases_audit after insert or update or delete on public.reborn_phases
for each row execute function public.reborn_write_audit();
drop trigger if exists reborn_tasks_audit on public.reborn_tasks;
create trigger reborn_tasks_audit after insert or update or delete on public.reborn_tasks
for each row execute function public.reborn_write_audit();

alter table public.reborn_phases enable row level security;
alter table public.reborn_tasks enable row level security;
alter table public.reborn_google_team_members enable row level security;
-- Legacy Discord grants are retained as data only; they no longer authorize access.
do $$ begin
  if to_regclass('public.reborn_team_members') is not null then
    execute 'alter table public.reborn_team_members enable row level security';
    execute 'drop policy if exists "SEM4 team member self read" on public.reborn_team_members';
    execute 'revoke all on public.reborn_team_members from public,anon,authenticated';
  end if;
end $$;
alter table public.reborn_audit enable row level security;

drop policy if exists "SEM4 phases readable" on public.reborn_phases;
create policy "SEM4 phases readable" on public.reborn_phases
for select using (true);
drop policy if exists "SEM4 team manages phases" on public.reborn_phases;
create policy "SEM4 team manages phases" on public.reborn_phases
for all to authenticated using (public.reborn_role()='SEM4 Team')
with check (public.reborn_role()='SEM4 Team');

drop policy if exists "SEM4 tasks public fields" on public.reborn_tasks;
create policy "SEM4 tasks public fields" on public.reborn_tasks
for select using (true);
drop policy if exists "SEM4 team manages tasks" on public.reborn_tasks;
create policy "SEM4 team manages tasks" on public.reborn_tasks
for all to authenticated using (public.reborn_role()='SEM4 Team')
with check (public.reborn_role()='SEM4 Team');

drop policy if exists "SEM4 google member self read" on public.reborn_google_team_members;
create policy "SEM4 google member self read" on public.reborn_google_team_members
for select to authenticated using (email=public.reborn_current_google_email() or public.reborn_can_manage_team());

drop policy if exists "SEM4 audit team read" on public.reborn_audit;
create policy "SEM4 audit team read" on public.reborn_audit
for select to authenticated using (public.reborn_role()='SEM4 Team');

grant usage on schema public to anon, authenticated;
grant select on public.reborn_phases to anon, authenticated;
revoke select on public.reborn_tasks from anon, authenticated;
grant select (id,phase_id,title,status,sort,revision,updated_at,created_at)
  on public.reborn_tasks to anon, authenticated;
grant insert,update,delete on public.reborn_phases, public.reborn_tasks to authenticated;
revoke all on public.reborn_google_team_members, public.reborn_audit from public,anon,authenticated;
grant select on public.reborn_google_team_members, public.reborn_audit to authenticated;
revoke execute on function public.reborn_current_google_email(),public.reborn_role(),public.reborn_can_manage_team(),public.reborn_private_tasks(),public.reborn_team_list(),public.reborn_set_team(text,text,boolean),public.reborn_history() from public,anon,authenticated;
grant execute on function public.reborn_current_google_email() to authenticated;
grant execute on function public.reborn_history() to anon,authenticated;
grant usage,select on sequence public.reborn_audit_id_seq to authenticated;
grant execute on function public.reborn_role() to anon,authenticated;
grant execute on function public.reborn_can_manage_team() to authenticated;
grant execute on function public.reborn_private_tasks() to authenticated;
grant execute on function public.reborn_team_list() to authenticated;
grant execute on function public.reborn_set_team(text,text,boolean) to authenticated;
grant execute on function public.reborn_history() to authenticated;

-- Existing projects: preserve every roadmap record and audit entry.
insert into public.reborn_phases(id,name,sort)
select '00','Đồ án SEM4 - Giai đoạn thử nghiệm',0 from sem4_install_state where fresh_install
on conflict(id) do nothing;
insert into public.reborn_tasks(id,phase_id,title,status,brief,sort,revision)
select '00-0','00','Task mẫu - Kiểm tra quản lý tiến độ','planned',
'Task dùng để kiểm tra: cập nhật trạng thái, chỉnh sửa nội dung và lưu dữ liệu.',0,1
from sem4_install_state where fresh_install on conflict(id) do nothing;

-- Private preview storage. Existing content is preserved.
insert into storage.buckets(id,name,public) values('reborn-previews','reborn-previews',false)
on conflict(id) do update set public=false;
drop policy if exists "SEM4 Google preview read" on storage.objects;
create policy "SEM4 Google preview read" on storage.objects for select to authenticated
using (bucket_id='reborn-previews' and public.reborn_role()='SEM4 Team');
drop policy if exists "SEM4 preview restrict" on storage.objects;
create policy "SEM4 preview restrict" on storage.objects as restrictive for select to anon,authenticated
using (bucket_id<>'reborn-previews' or public.reborn_role()='SEM4 Team');

commit;

-- CẤP QUYỀN MANAGER BAN ĐẦU (chạy riêng sau khi thay email thật):
-- insert into public.reborn_google_team_members(email,display_name,can_manage_team)
-- values (lower('YOUR_GMAIL@gmail.com'),'Project Admin',true)
-- on conflict(email) do update set can_manage_team=true,display_name=excluded.display_name;
