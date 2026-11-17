-- Run once in the Supabase SQL editor.

create table public.projects (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null default auth.uid() references auth.users on delete cascade,
  name       text not null check (char_length(name) between 1 and 200),
  position   float8 not null default 0,
  created_at timestamptz not null default now(),
  -- Last change to the project or its issues; the Projects page lists the most recent first.
  updated_at timestamptz not null default now(),
  -- Secret of the invite link; null until the project is first shared.
  invite_token uuid unique
);

create table public.project_members (
  project_id uuid not null references public.projects on delete cascade,
  user_id    uuid not null default auth.uid() references auth.users on delete cascade,
  joined_at  timestamptz not null default now(),
  primary key (project_id, user_id)
);

create table public.issues (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null default auth.uid() references auth.users on delete cascade,
  project_id uuid not null references public.projects on delete cascade,
  title      text not null check (char_length(title) between 1 and 500),
  body       text not null default '',
  status     text not null default 'todo' check (status in ('todo', 'doing', 'done')),
  priority   smallint check (priority between 0 and 3),
  position   float8 not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  -- Who made the last change, set by issues_updated_by.
  updated_by uuid default auth.uid() references auth.users on delete set null,
  -- Set by issues_done_at when the issue enters "done", cleared when it leaves.
  done_at    timestamptz,
  -- The larger issue this one unblocks, in the same project (enforced by the app).
  parent_id  uuid references public.issues on delete set null,
  constraint issues_not_own_parent check (parent_id <> id)
);

-- Loose ideas, not tied to a project yet; one can be turned into an issue.
create table public.notes (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null default auth.uid() references auth.users on delete cascade,
  body       text not null check (char_length(body) between 1 and 100000),
  kind       text not null default 'pro' check (kind in ('pro', 'perso', 'lessons')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- A pseudo per account, shown as the author of the last change.
create table public.profiles (
  user_id uuid primary key default auth.uid() references auth.users on delete cascade,
  pseudo  text not null check (char_length(pseudo) between 1 and 40)
);

-- Former bodies of the issues an agent account rewrote or appended to, the last 20 per issue (keep_issue_body).
-- Restore one: update issues set body = (select body from issue_body_history where id = ...) where id = '...';
create table public.issue_body_history (
  id       bigint generated always as identity primary key,
  issue_id uuid not null references public.issues on delete cascade,
  body     text not null,
  saved_at timestamptz not null default now(),
  saved_by uuid references auth.users on delete set null
);

create index issues_project_idx on public.issues (project_id, status, position);
create index issues_parent_idx on public.issues (parent_id) where parent_id is not null;
create index projects_user_idx on public.projects (user_id, position);
create index notes_user_idx on public.notes (user_id, created_at);
create index project_members_user_idx on public.project_members (user_id);
create index issue_body_history_issue_idx on public.issue_body_history (issue_id, id);

create function public.touch_updated_at() returns trigger
language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end $$;

create trigger issues_touch before update on public.issues
for each row execute function public.touch_updated_at();

-- The client cannot claim another author: the session's user wins.
create function public.issues_updated_by() returns trigger
language plpgsql as $$
begin
  new.updated_by = coalesce(auth.uid(), new.updated_by);
  return new;
end $$;

create trigger issues_updated_by before insert or update on public.issues
for each row execute function public.issues_updated_by();

create trigger notes_touch before update on public.notes
for each row execute function public.touch_updated_at();

-- Renaming counts as a change; sharing the project (invite_token) does not.
create function public.projects_touch() returns trigger
language plpgsql as $$
begin
  if new.name is distinct from old.name then
    new.updated_at = now();
  end if;
  return new;
end $$;

create trigger projects_touch before update on public.projects
for each row execute function public.projects_touch();

-- Security definer so an agent account (is_agent), barred from updating projects, still bumps updated_at.
create function public.touch_project() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update projects set updated_at = now() where id = coalesce(new.project_id, old.project_id);
  return null;
end $$;

create trigger issues_touch_project after insert or update or delete on public.issues
for each row execute function public.touch_project();

create function public.set_done_at() returns trigger
language plpgsql as $$
begin
  if new.status <> 'done' then
    new.done_at = null;
  elsif new.done_at is null then
    new.done_at = now();
  end if;
  return new;
end $$;

create trigger issues_done_at before insert or update on public.issues
for each row execute function public.set_done_at();

-- True for unflagged accounts; flagged ones need a TOTP code less than 91 days old. The app asks for one after 90 days:
-- the extra day keeps an open tab from seeing empty lists before it notices.
create function public.mfa_satisfied() returns boolean
language sql stable as $$
  select coalesce((auth.jwt() -> 'app_metadata' ->> 'mfa_required')::boolean, false) is not true
    or (
      auth.jwt() ->> 'aal' = 'aal2'
      and exists (
        select 1 from jsonb_array_elements(coalesce(auth.jwt() -> 'amr', '[]')) as entry
        where entry ->> 'method' = 'totp'
          and (entry ->> 'timestamp')::bigint > extract(epoch from now() - interval '91 days')
      )
    )
$$;

-- Accounts flagged with app_metadata.agent (the MCP server's account): no deleting issues, no changing projects, no notes.
-- Flag one with: update auth.users set raw_app_meta_data = raw_app_meta_data || '{"agent": true}' where email = '...';
create function public.is_agent() returns boolean
language sql stable as $$
  select coalesce((auth.jwt() -> 'app_metadata' ->> 'agent')::boolean, false)
$$;

-- Security definer: issue_body_history has no insert policy.
create function public.keep_issue_body() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if public.is_agent() and new.body is distinct from old.body then
    insert into issue_body_history (issue_id, body, saved_by) values (old.id, old.body, auth.uid());
    delete from issue_body_history
    where issue_id = old.id
      and id not in (select id from issue_body_history where issue_id = old.id order by id desc limit 20);
  end if;
  return new;
end $$;

create trigger issues_keep_body before update of body on public.issues
for each row execute function public.keep_issue_body();

-- Security definer so policies on projects and issues can check membership without recursing into RLS.
create function public.is_member(pid uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from project_members where project_id = pid and user_id = auth.uid())
$$;

-- Security definer so the profiles policy can look at memberships without recursing into RLS.
create function public.shares_project(other uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from project_members a join project_members b on a.project_id = b.project_id
    where a.user_id = auth.uid() and b.user_id = other
  )
$$;

-- New accounts start with the part of their email before the @.
create function public.add_profile() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into profiles (user_id, pseudo) values (new.id, left(coalesce(split_part(new.email, '@', 1), 'user'), 40))
  on conflict do nothing;
  return new;
end $$;

create trigger users_add_profile after insert on auth.users
for each row execute function public.add_profile();

create function public.add_creator() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into project_members (project_id, user_id) values (new.id, new.user_id) on conflict do nothing;
  return new;
end $$;

create trigger projects_add_creator after insert on public.projects
for each row execute function public.add_creator();

create function public.join_project(token uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  pid uuid;
begin
  if not public.mfa_satisfied() then
    raise exception 'mfa required' using errcode = '42501';
  end if;
  select id into pid from projects where invite_token = token;
  if pid is null then
    raise exception 'invalid invite' using errcode = 'P0002';
  end if;
  insert into project_members (project_id, user_id) values (pid, auth.uid()) on conflict do nothing;
  return pid;
end $$;

-- The last member to leave deletes the project; otherwise the creator role passes to the oldest member left.
create function public.leave_project(pid uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.mfa_satisfied() then
    raise exception 'mfa required' using errcode = '42501';
  end if;
  delete from project_members where project_id = pid and user_id = auth.uid();
  if not found then
    return;
  end if;
  if not exists (select 1 from project_members where project_id = pid) then
    delete from projects where id = pid;
  else
    update projects
    set user_id = (select user_id from project_members where project_id = pid order by joined_at limit 1)
    where id = pid and user_id = auth.uid();
  end if;
end $$;

revoke execute on function public.join_project(uuid), public.leave_project(uuid) from public, anon;
grant execute on function public.join_project(uuid), public.leave_project(uuid) to authenticated;

alter table public.projects enable row level security;
alter table public.project_members enable row level security;
alter table public.issues   enable row level security;
alter table public.notes    enable row level security;
alter table public.profiles enable row level security;
alter table public.issue_body_history enable row level security;

-- The creator check lets a new project pass RLS before the trigger has added its membership.
create policy "member projects" on public.projects
  for all to authenticated
  using (user_id = (select auth.uid()) or public.is_member(id))
  with check (user_id = (select auth.uid()) or public.is_member(id));

create policy "members of my projects" on public.project_members
  for select to authenticated
  using (public.is_member(project_id));

create policy "member issues" on public.issues
  for all to authenticated
  using (public.is_member(project_id))
  with check (public.is_member(project_id));

create policy "own notes" on public.notes
  for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create policy "profiles of my teammates" on public.profiles
  for select to authenticated
  using (user_id = (select auth.uid()) or public.shares_project(user_id));

create policy "own profile" on public.profiles
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

alter publication supabase_realtime add table public.projects, public.project_members, public.issues, public.notes, public.profiles;

-- Images of the notes: private, each user reaches only their own folder (<user id>/<file>).
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('note-images', 'note-images', false, 2097152, array['image/webp', 'image/jpeg', 'application/gzip']);

create policy "read own note images" on storage.objects
  for select to authenticated
  using (bucket_id = 'note-images' and (storage.foldername(name))[1] = (select auth.uid())::text);

create policy "add own note images" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'note-images' and (storage.foldername(name))[1] = (select auth.uid())::text);

-- Images of the issues: same bucket, under the project's folder (<project id>/<file>), open to its members.
-- By text: a folder is a user id or a project id, and a cast to uuid must not fail on anything else.
create function public.is_member_folder(folder text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from project_members where project_id::text = folder and user_id = auth.uid())
$$;

create policy "read project images" on storage.objects
  for select to authenticated
  using (bucket_id = 'note-images' and public.is_member_folder((storage.foldername(name))[1]));

create policy "add project images" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'note-images' and public.is_member_folder((storage.foldername(name))[1]));

create policy "mfa satisfied" on public.projects as restrictive
  for all to authenticated
  using ((select public.mfa_satisfied())) with check ((select public.mfa_satisfied()));

create policy "mfa satisfied" on public.project_members as restrictive
  for all to authenticated
  using ((select public.mfa_satisfied())) with check ((select public.mfa_satisfied()));

create policy "mfa satisfied" on public.issues as restrictive
  for all to authenticated
  using ((select public.mfa_satisfied())) with check ((select public.mfa_satisfied()));

create policy "mfa satisfied" on public.notes as restrictive
  for all to authenticated
  using ((select public.mfa_satisfied())) with check ((select public.mfa_satisfied()));

create policy "mfa satisfied" on storage.objects as restrictive
  for all to authenticated
  using (bucket_id <> 'note-images' or (select public.mfa_satisfied()))
  with check (bucket_id <> 'note-images' or (select public.mfa_satisfied()));

create policy "mfa satisfied" on public.profiles as restrictive
  for all to authenticated
  using ((select public.mfa_satisfied())) with check ((select public.mfa_satisfied()));

create policy "member issue history" on public.issue_body_history
  for select to authenticated
  using (exists (select 1 from public.issues i where i.id = issue_id and public.is_member(i.project_id)));

create policy "mfa satisfied" on public.issue_body_history as restrictive
  for all to authenticated
  using ((select public.mfa_satisfied())) with check ((select public.mfa_satisfied()));

create policy "not agent" on public.issues as restrictive
  for delete to authenticated
  using (not (select public.is_agent()));

create policy "not agent insert" on public.projects as restrictive
  for insert to authenticated
  with check (not (select public.is_agent()));

create policy "not agent update" on public.projects as restrictive
  for update to authenticated
  using (not (select public.is_agent()));

create policy "not agent delete" on public.projects as restrictive
  for delete to authenticated
  using (not (select public.is_agent()));

create policy "not agent" on public.notes as restrictive
  for all to authenticated
  using (not (select public.is_agent())) with check (not (select public.is_agent()));

create policy "not agent" on storage.objects as restrictive
  for insert to authenticated
  with check (bucket_id <> 'note-images' or not (select public.is_agent()));
