-- Sidney Water Taxi: database setup for Supabase.
-- Paste all of this into Supabase > SQL Editor > New query, then click Run. Safe to run again.

-- 1. Who owns the business. The account that signs up with this email becomes the Owner.
create table if not exists public.app_owner (email text primary key);
insert into public.app_owner(email) values ('sidneywatertaxi@gmail.com') on conflict do nothing;
alter table public.app_owner enable row level security;  -- no policies: nobody reads it from the app

-- 2. People: one row per account. role is customer, crew_pending, crew or owner.
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text,
  name text not null default '',
  phone text not null default '',
  role text not null default 'customer' check (role in ('customer','crew_pending','crew','owner')),
  meta jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
alter table public.profiles enable row level security;

create or replace function public.my_role() returns text
language sql stable security definer set search_path = public as
$$ select coalesce((select role from public.profiles where id = auth.uid()), 'anon') $$;
create or replace function public.is_owner() returns boolean
language sql stable security definer set search_path = public as
$$ select public.my_role() = 'owner' $$;

-- New sign-ups get a profile automatically.
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare want text := coalesce(new.raw_user_meta_data->>'want', 'customer');
begin
  insert into public.profiles(id, email, name, phone, role, meta)
  values (new.id, new.email,
          coalesce(new.raw_user_meta_data->>'name', ''),
          coalesce(new.raw_user_meta_data->>'phone', ''),
          case when exists (select 1 from public.app_owner o where lower(o.email) = lower(new.email)) then 'owner'
               when want = 'crew' then 'crew_pending' else 'customer' end,
          coalesce(new.raw_user_meta_data->'crew', '{}'::jsonb))
  on conflict (id) do nothing;
  return new;
end $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

drop policy if exists "read own or owner" on public.profiles;
create policy "read own or owner" on public.profiles for select
  using (id = auth.uid() or public.is_owner());
drop policy if exists "update own or owner" on public.profiles;
create policy "update own or owner" on public.profiles for update
  using (id = auth.uid() or public.is_owner());
-- People can edit their own name and phone, but never their own role.
create or replace function public.guard_role() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.role is distinct from old.role and not public.is_owner() then new.role := old.role; end if;
  return new;
end $$;
drop trigger if exists profiles_guard_role on public.profiles;
create trigger profiles_guard_role before update on public.profiles
  for each row execute function public.guard_role();

-- 3. Business settings: prices, routes, hours, blocked times, crew schedule, books.
create table if not exists public.config (
  key text primary key,
  data jsonb not null,
  updated_at timestamptz not null default now()
);
alter table public.config enable row level security;
drop policy if exists "read settings" on public.config;
create policy "read settings" on public.config for select using (
  key in ('avail','pricing','routes','fleet','ais','paused','roster')
  or (key = 'skippers' and public.my_role() in ('crew','owner'))
  or public.is_owner());
drop policy if exists "owner writes settings" on public.config;
create policy "owner writes settings" on public.config for all
  using (public.is_owner()) with check (public.is_owner());

-- 4. Bookings, shared rides, tour requests, notices, crew availability and boat issues.
create table if not exists public.records (
  id text primary key,
  kind text not null check (kind in ('booking','run','enquiry','note','offer','issue')),
  owner_id uuid references auth.users(id) on delete set null default auth.uid(),
  captain_id uuid references auth.users(id) on delete set null,
  data jsonb not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists records_kind on public.records(kind);
create index if not exists records_owner on public.records(owner_id);
alter table public.records enable row level security;

drop policy if exists "read records" on public.records;
create policy "read records" on public.records for select using (
  public.is_owner()
  or owner_id = auth.uid()
  -- confirmed shared rides are visible to signed-in customers so they can join
  or (kind = 'run' and auth.uid() is not null and (data->>'confirmed')::boolean is true));
drop policy if exists "create records" on public.records;
create policy "create records" on public.records for insert with check (
  public.is_owner()
  or (auth.uid() is not null and owner_id = auth.uid()
      and (kind in ('booking','run','enquiry') or (kind in ('offer','issue') and public.my_role() = 'crew'))));
drop policy if exists "update records" on public.records;
create policy "update records" on public.records for update using (
  public.is_owner() or owner_id = auth.uid());
drop policy if exists "owner deletes records" on public.records;
create policy "owner deletes records" on public.records for delete using (public.is_owner());

-- Customers can't change what the owner controls on their booking (price, confirmation, charges, captain).
create or replace function public.guard_records() returns trigger
language plpgsql security definer set search_path = public as $$
declare k text;
begin
  if public.is_owner() or current_setting('swt.trusted', true) = '1' then new.updated_at := now(); return new; end if;
  if tg_op = 'INSERT' then
    if new.kind = 'booking' then
      new.data := (new.data - array['cap','split','crewPay','refund']) ||
        jsonb_build_object('ok', false, 'paid', false, 'charged', 0,
          'status', case when new.data->>'status' = 'cancelled' then 'cancelled' else 'requested' end);
    end if;
    new.captain_id := null;
    return new;
  end if;
  new.owner_id := old.owner_id; new.captain_id := old.captain_id; new.kind := old.kind;
  if new.kind = 'booking' then
    foreach k in array array['ok','paid','charged','price','fare','retFare','refund','cap','split','crewPay'] loop
      new.data := case when old.data ? k then jsonb_set(new.data, array[k], old.data->k) else new.data - k end;
    end loop;
    -- a customer may only cancel, not mark a trip done or confirmed
    if new.data->>'status' is distinct from old.data->>'status' and new.data->>'status' <> 'cancelled' then
      new.data := jsonb_set(new.data, '{status}', old.data->'status');
    end if;
  end if;
  new.updated_at := now();
  return new;
end $$;
drop trigger if exists records_guard on public.records;
create trigger records_guard before insert or update on public.records
  for each row execute function public.guard_records();

-- Joining someone else's confirmed ride: adds your party to it (seat check included).
create or replace function public.join_run(rid text, bid text, pax int) returns void
language plpgsql security definer set search_path = public as $$
declare r jsonb; used int;
begin
  if auth.uid() is null then raise exception 'sign in first'; end if;
  if not exists (select 1 from public.records where id = bid and kind = 'booking' and owner_id = auth.uid()) then
    raise exception 'booking not found'; end if;
  select data into r from public.records where id = rid and kind = 'run' for update;
  if r is null or (r->>'confirmed')::boolean is not true then raise exception 'ride not available'; end if;
  if exists (select 1 from jsonb_array_elements(coalesce(r->'joiners','[]')) j where j->>'bid' = bid) then return; end if;
  select coalesce((r->>'party')::int,0) + coalesce(sum((j->>'pax')::int),0) into used
    from jsonb_array_elements(coalesce(r->'joiners','[]')) j;
  if used + pax > coalesce((r->>'seats')::int,6) then raise exception 'not enough seats'; end if;
  perform set_config('swt.trusted', '1', true);
  update public.records set data = jsonb_set(data, '{joiners}', coalesce(data->'joiners','[]') ||
    jsonb_build_array(jsonb_build_object('bid', bid, 'name', (select name from public.profiles where id = auth.uid()), 'pax', pax, 'pending', true))),
    updated_at = now() where id = rid;
end $$;

-- Crew: their assigned trips, without the fare or anything the customer paid.
create or replace function public.crew_records() returns setof public.records
language sql stable security definer set search_path = public as $$
  select id, kind, owner_id, captain_id,
         case when kind = 'booking'
              then data - array['price','fare','retFare','refund','charged','card','pay','paid']
              else data end,
         created_at, updated_at
  from public.records
  where public.my_role() in ('crew','owner')
    and ((kind = 'booking' and captain_id = auth.uid()) or (kind in ('offer','issue') and owner_id = auth.uid()))
$$;

-- Crew accepts or declines a trip offered to them.
create or replace function public.crew_respond(bid text, accept boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform set_config('swt.trusted', '1', true);
  update public.records
     set data = case when accept then jsonb_set(data, '{status}', '"confirmed"')
                     else (data - 'cap' - 'split' - 'crewPay') || jsonb_build_object('status','requested','declined',data->'cap') end,
         captain_id = case when accept then captain_id else null end,
         updated_at = now()
   where id = bid and kind = 'booking' and captain_id = auth.uid() and data->>'status' = 'offered';
end $$;

-- 5. Live updates: the owner sees new bookings appear without refreshing.
do $$ begin
  alter publication supabase_realtime add table public.records;
exception when others then null; end $$;
do $$ begin
  alter publication supabase_realtime add table public.config;
exception when others then null; end $$;

grant execute on function public.join_run(text,text,int), public.crew_records(), public.crew_respond(text,boolean),
  public.my_role(), public.is_owner() to authenticated;

-- 6. Let the app reach these tables (the security rules above still decide what each person sees).
grant usage on schema public to anon, authenticated;
grant select on public.config, public.records to anon;
grant select, insert, update, delete on public.profiles, public.config, public.records to authenticated;

-- After the owner has signed up in the app, this should show one row with role = owner:
-- select email, role from public.profiles where role = 'owner';
