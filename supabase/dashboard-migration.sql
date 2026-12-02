-- Личный кабинет: профиль, избранное и бронирования
-- Выполнить один раз в Supabase → SQL Editor → New query → Run.

-- Пользователь может менять только свои контактные данные, но не роль/статус.
grant update (full_name, phone, organization_name) on public.profiles to authenticated;
drop policy if exists "Users update own profile" on public.profiles;
create policy "Users update own profile" on public.profiles
for update to authenticated using (auth.uid() = id) with check (auth.uid() = id);

create table if not exists public.favorites (
 id bigint generated always as identity primary key,
 user_id uuid not null references auth.users(id) on delete cascade,
 item_type text not null default 'city' check (item_type in ('city','tour')),
 item_slug text not null,
 item_title text not null,
 created_at timestamptz not null default now(),
 unique(user_id,item_type,item_slug)
);
alter table public.favorites enable row level security;
drop policy if exists "Users manage own favorites" on public.favorites;
create policy "Users manage own favorites" on public.favorites
for all to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);
grant select, insert, delete on public.favorites to authenticated;
grant usage, select on sequence public.favorites_id_seq to authenticated;

create table if not exists public.bookings (
 id bigint generated always as identity primary key,
 user_id uuid not null references auth.users(id) on delete cascade,
 tour_title text not null,
 city text not null,
 travel_date date,
 guests integer not null default 1 check (guests > 0),
 status text not null default 'new' check (status in ('new','confirmed','cancelled','completed')),
 created_at timestamptz not null default now()
);
alter table public.bookings enable row level security;
drop policy if exists "Users read own bookings" on public.bookings;
create policy "Users read own bookings" on public.bookings
for select to authenticated using (auth.uid() = user_id);
grant select on public.bookings to authenticated;
