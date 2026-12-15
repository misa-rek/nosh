-- =====================================================================
-- NOSH (Nelson Off-Shift Hangouts) - database setup, step 2
-- Paste all of this into Supabase > SQL Editor > New query, then Run.
-- It creates the tables, the invite-code check and the safety rules.
-- No patient information should ever be stored in NOSH.
-- =====================================================================

-- 1. Settings: holds the invite code. Nobody can read this from the app.
create table public.app_settings (
  id int primary key default 1 check (id = 1),
  invite_code text not null
);
alter table public.app_settings enable row level security;
revoke all on public.app_settings from anon, authenticated;
insert into public.app_settings (invite_code) values ('change-me');

-- 2. Profiles: one per doctor. Only nickname, department, RMO/SMO, interests.
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  nickname text not null check (char_length(nickname) between 1 and 30),
  department text not null check (char_length(department) between 1 and 40),
  grade text not null check (grade in ('RMO', 'SMO')),
  interests text check (char_length(interests) <= 120),
  is_admin boolean not null default false,
  created_at timestamptz not null default now()
);
alter table public.profiles enable row level security;

-- Helper checks used by the safety rules below.
create or replace function public.is_member() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where id = auth.uid());
$$;

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where id = auth.uid() and is_admin);
$$;

grant execute on function public.is_member() to authenticated;
grant execute on function public.is_admin() to authenticated;

-- 3. Events (plans people post).
create table public.events (
  id uuid primary key default gen_random_uuid(),
  host_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  title text not null check (char_length(title) between 1 and 60),
  starts_at timestamptz not null,
  place text not null check (char_length(place) between 1 and 80),
  details text check (char_length(details) <= 300),
  kids_ok boolean not null default false,
  activity text not null check (activity in ('Outdoors', 'Food', 'Games', 'Creative', 'Other')),
  effort text not null check (effort in ('Chill', 'Moderate', 'Hard')),
  spot_limit int check (spot_limit between 2 and 100),
  created_at timestamptz not null default now()
);
alter table public.events enable row level security;

-- 4. RSVPs ("I'm in").
create table public.rsvps (
  event_id uuid not null references public.events(id) on delete cascade,
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (event_id, user_id)
);
alter table public.rsvps enable row level security;

-- 5. Short replies on events (140 characters max).
create table public.replies (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references public.events(id) on delete cascade,
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 140),
  created_at timestamptz not null default now()
);
alter table public.replies enable row level security;

-- =====================================================================
-- Safety rules: only members can see anything; people change only their own things;
-- admins (you) can delete any event or reply.
-- =====================================================================

-- Let the app reach these tables (the safety rules below still decide who sees what).
grant usage on schema public to authenticated;
grant select on public.profiles to authenticated;
grant select, insert, update, delete on public.events to authenticated;
grant select, insert, delete on public.rsvps to authenticated;
grant select, insert, delete on public.replies to authenticated;
revoke all on public.profiles, public.events, public.rsvps, public.replies from anon;

create policy "members read profiles" on public.profiles
  for select to authenticated using (public.is_member());
create policy "edit own profile" on public.profiles
  for update to authenticated using (id = auth.uid()) with check (id = auth.uid());
-- People can edit their details but can never make themselves admin.
revoke update on public.profiles from anon, authenticated;
grant update (nickname, department, grade, interests) on public.profiles to authenticated;

create policy "members read events" on public.events
  for select to authenticated using (public.is_member());
create policy "members post events" on public.events
  for insert to authenticated with check (host_id = auth.uid() and public.is_member());
create policy "hosts edit own events" on public.events
  for update to authenticated using (host_id = auth.uid()) with check (host_id = auth.uid());
create policy "hosts or admin delete events" on public.events
  for delete to authenticated using (host_id = auth.uid() or public.is_admin());

create policy "members read rsvps" on public.rsvps
  for select to authenticated using (public.is_member());
create policy "members rsvp themselves" on public.rsvps
  for insert to authenticated with check (user_id = auth.uid() and public.is_member());
create policy "members cancel own rsvp" on public.rsvps
  for delete to authenticated using (user_id = auth.uid());

create policy "members read replies" on public.replies
  for select to authenticated using (public.is_member());
create policy "members post replies" on public.replies
  for insert to authenticated with check (user_id = auth.uid() and public.is_member());
create policy "own or admin delete replies" on public.replies
  for delete to authenticated using (user_id = auth.uid() or public.is_admin());

-- =====================================================================
-- Joining with the invite code.
-- =====================================================================
create or replace function public.join_nosh(
  code text, p_nickname text, p_department text, p_grade text, p_interests text
) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then
    raise exception 'Please sign in first';
  end if;
  if not exists (select 1 from app_settings where lower(invite_code) = lower(trim(code))) then
    raise exception 'Invite code not recognised';
  end if;
  insert into profiles (id, nickname, department, grade, interests)
  values (auth.uid(), trim(p_nickname), trim(p_department), p_grade, nullif(trim(p_interests), ''))
  on conflict (id) do update
    set nickname = excluded.nickname,
        department = excluded.department,
        grade = excluded.grade,
        interests = excluded.interests;
end;
$$;
revoke all on function public.join_nosh(text, text, text, text, text) from public, anon;
grant execute on function public.join_nosh(text, text, text, text, text) to authenticated;

-- =====================================================================
-- Automatic helpers.
-- =====================================================================

-- The host is automatically "in" for their own plan.
create or replace function public.host_joins() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into rsvps (event_id, user_id) values (new.id, new.host_id)
  on conflict do nothing;
  return new;
end;
$$;
create trigger events_host_joins
  after insert on public.events
  for each row execute function public.host_joins();

-- Stop RSVPs once a plan with a spot limit is full.
create or replace function public.check_spots() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  lim int;
  taken int;
begin
  select spot_limit into lim from events where id = new.event_id for update;
  if lim is not null then
    select count(*) into taken from rsvps where event_id = new.event_id;
    if taken >= lim then
      raise exception 'Sorry, this plan is full';
    end if;
  end if;
  return new;
end;
$$;
create trigger rsvps_spot_check
  before insert on public.rsvps
  for each row execute function public.check_spots();

-- "New faces": how many different people someone has been to a past plan with.
create or replace function public.new_faces(p_user uuid) returns int
language sql stable security definer set search_path = public as $$
  select case when public.is_member() then (
    select count(distinct r2.user_id)::int
    from rsvps r1
    join rsvps r2 on r2.event_id = r1.event_id and r2.user_id <> r1.user_id
    join events e on e.id = r1.event_id
    where r1.user_id = p_user and e.starts_at < now()
  ) else 0 end;
$$;
revoke all on function public.new_faces(uuid) from public, anon;
grant execute on function public.new_faces(uuid) to authenticated;
