-- Точка путешествий: профили пользователей
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null default '',
  role text not null default 'tourist' check (role in ('tourist','organizer')),
  organization_name text,
  phone text,
  organizer_status text not null default 'not_applicable'
    check (organizer_status in ('not_applicable','pending','approved','rejected')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.profiles enable row level security;

-- Пользователь может читать только свой профиль.
drop policy if exists "Users read own profile" on public.profiles;
create policy "Users read own profile"
on public.profiles for select
to authenticated
using (auth.uid() = id);

-- Пользователь может менять только безопасные поля своего профиля.
drop policy if exists "Users update own profile" on public.profiles;
create policy "Users update own profile"
on public.profiles for update
to authenticated
using (auth.uid() = id)
with check (
  auth.uid() = id
  and role = (select p.role from public.profiles p where p.id = auth.uid())
  and organizer_status = (select p.organizer_status from public.profiles p where p.id = auth.uid())
);

-- Создание профиля автоматически после регистрации в Supabase Auth.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  chosen_role text;
begin
  chosen_role := coalesce(new.raw_user_meta_data ->> 'role', 'tourist');
  if chosen_role not in ('tourist','organizer') then
    chosen_role := 'tourist';
  end if;

  insert into public.profiles (
    id, full_name, role, organization_name, phone, organizer_status
  ) values (
    new.id,
    coalesce(new.raw_user_meta_data ->> 'full_name', ''),
    chosen_role,
    nullif(new.raw_user_meta_data ->> 'organization_name', ''),
    nullif(new.raw_user_meta_data ->> 'phone', ''),
    case when chosen_role = 'organizer' then 'pending' else 'not_applicable' end
  );
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute procedure public.handle_new_user();

-- Обновление времени изменения профиля.
create or replace function public.set_profile_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists profiles_updated_at on public.profiles;
create trigger profiles_updated_at
before update on public.profiles
for each row execute procedure public.set_profile_updated_at();
