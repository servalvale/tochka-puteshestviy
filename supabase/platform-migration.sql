-- Точка путешествий: туры, бронирования, модерация, отзывы, жалобы и сезонные промокоды
-- Выполнить один раз в Supabase → SQL Editor → New query → Run.
-- ВАЖНО: это расширение существующей схемы. Не удаляет profiles, favorites или bookings.

-- 1. Администраторы. Добавлять сюда только доверенный аккаунт взрослого владельца проекта.
create table if not exists public.site_admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);
alter table public.site_admins enable row level security;

create or replace function public.is_site_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.site_admins a where a.user_id = auth.uid()
  );
$$;

revoke all on function public.is_site_admin() from public;
grant execute on function public.is_site_admin() to authenticated;

-- Таблица администраторов не доступна для самостоятельного просмотра/изменения через сайт.
revoke all on public.site_admins from anon, authenticated;

-- 2. Предложения организаторов.
create table if not exists public.tours (
  id uuid primary key default gen_random_uuid(),
  organizer_id uuid not null references auth.users(id) on delete cascade,
  title text not null check (length(trim(title)) between 3 and 160),
  tour_type text not null check (tour_type in ('excursion','mini_tour','multi_day','with_tickets')),
  region text not null,
  city text not null,
  start_location text not null,
  description text not null,
  duration_text text,
  price numeric(12,2) not null check (price >= 0),
  capacity integer check (capacity is null or capacity > 0),
  includes text,
  start_date date,
  end_date date,
  status text not null default 'pending'
    check (status in ('pending','approved','changes_requested','rejected','archived')),
  moderation_note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (end_date is null or start_date is null or end_date >= start_date)
);
alter table public.tours enable row level security;

drop policy if exists "Public can view approved tours" on public.tours;
create policy "Public can view approved tours" on public.tours
for select to anon, authenticated using (status = 'approved');

drop policy if exists "Organizers view own tours" on public.tours;
create policy "Organizers view own tours" on public.tours
for select to authenticated using (organizer_id = auth.uid());

drop policy if exists "Organizers submit tours for review" on public.tours;
create policy "Organizers submit tours for review" on public.tours
for insert to authenticated
with check (
  organizer_id = auth.uid()
  and status = 'pending'
  and exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.role = 'organizer' and p.organizer_status = 'approved'
  )
);

drop policy if exists "Organizers edit own unpublished tours" on public.tours;
create policy "Organizers edit own unpublished tours" on public.tours
for update to authenticated
using (
  organizer_id = auth.uid()
  and status in ('pending','changes_requested','rejected')
)
with check (
  organizer_id = auth.uid()
  and status in ('pending','changes_requested','rejected')
);

drop policy if exists "Admins manage all tours" on public.tours;
create policy "Admins manage all tours" on public.tours
for all to authenticated using (public.is_site_admin()) with check (public.is_site_admin());

grant select on public.tours to anon, authenticated;
grant insert, update on public.tours to authenticated;

-- 3. Расширяем уже существующие бронирования.
alter table public.bookings
  add column if not exists tour_id uuid references public.tours(id) on delete set null,
  add column if not exists organizer_id uuid references auth.users(id) on delete set null,
  add column if not exists contact_name text,
  add column if not exists contact_phone text,
  add column if not exists cancel_reason text,
  add column if not exists rejection_reason text,
  add column if not exists promo_code text,
  add column if not exists discount_amount numeric(12,2) not null default 0 check (discount_amount >= 0);

alter table public.bookings drop constraint if exists bookings_status_check;
alter table public.bookings add constraint bookings_status_check
  check (status in ('new','confirmed','rejected','cancelled_by_tourist','cancelled_by_organizer','completed'));

drop policy if exists "Users create own bookings" on public.bookings;
create policy "Users create own bookings" on public.bookings
for insert to authenticated
with check (
  user_id = auth.uid()
  and status = 'new'
  and (cancel_reason is null or length(trim(cancel_reason)) = 0)
);

drop policy if exists "Organizers view bookings for own tours" on public.bookings;
create policy "Organizers view bookings for own tours" on public.bookings
for select to authenticated
using (organizer_id = auth.uid());

drop policy if exists "Organizers update bookings for own tours" on public.bookings;
create policy "Organizers update bookings for own tours" on public.bookings
for update to authenticated
using (organizer_id = auth.uid())
with check (
  organizer_id = auth.uid()
  and (
    status in ('new','confirmed','rejected','cancelled_by_organizer','completed')
  )
);

drop policy if exists "Users cancel own bookings" on public.bookings;
create policy "Users cancel own bookings" on public.bookings
for update to authenticated
using (user_id = auth.uid())
with check (
  user_id = auth.uid()
  and status in ('new','confirmed','cancelled_by_tourist')
  and (
    status <> 'cancelled_by_tourist'
    or length(trim(coalesce(cancel_reason,''))) >= 3
  )
);

drop policy if exists "Admins manage all bookings" on public.bookings;
create policy "Admins manage all bookings" on public.bookings
for all to authenticated using (public.is_site_admin()) with check (public.is_site_admin());

grant select, insert, update on public.bookings to authenticated;

-- 4. Отзывы. Отзыв доступен только после завершённого бронирования.
create table if not exists public.reviews (
  id uuid primary key default gen_random_uuid(),
  booking_id bigint not null unique references public.bookings(id) on delete cascade,
  tour_id uuid references public.tours(id) on delete set null,
  tourist_id uuid not null references auth.users(id) on delete cascade,
  organizer_id uuid not null references auth.users(id) on delete cascade,
  rating integer not null check (rating between 1 and 5),
  review_text text not null check (length(trim(review_text)) between 3 and 3000),
  photos text[] not null default '{}',
  status text not null default 'published' check (status in ('published','hidden')),
  created_at timestamptz not null default now()
);
alter table public.reviews enable row level security;

drop policy if exists "Public read published reviews" on public.reviews;
create policy "Public read published reviews" on public.reviews
for select to anon, authenticated using (status = 'published');

drop policy if exists "Tourists add review for own completed booking" on public.reviews;
create policy "Tourists add review for own completed booking" on public.reviews
for insert to authenticated
with check (
  tourist_id = auth.uid()
  and exists (
    select 1 from public.bookings b
    where b.id = booking_id and b.user_id = auth.uid()
      and b.status = 'completed'
      and b.organizer_id = reviews.organizer_id
      and (b.tour_id = reviews.tour_id or (b.tour_id is null and reviews.tour_id is null))
  )
);

drop policy if exists "Admins moderate reviews" on public.reviews;
create policy "Admins moderate reviews" on public.reviews
for all to authenticated using (public.is_site_admin()) with check (public.is_site_admin());

grant select, insert on public.reviews to anon, authenticated;

-- 5. Публичные ответы организаторов на отзывы.
create table if not exists public.review_replies (
  id uuid primary key default gen_random_uuid(),
  review_id uuid not null unique references public.reviews(id) on delete cascade,
  organizer_id uuid not null references auth.users(id) on delete cascade,
  reply_text text not null check (length(trim(reply_text)) between 3 and 2000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.review_replies enable row level security;

drop policy if exists "Public read replies" on public.review_replies;
create policy "Public read replies" on public.review_replies
for select to anon, authenticated using (
  exists (select 1 from public.reviews r where r.id = review_id and r.status = 'published')
);

drop policy if exists "Organizers reply to reviews about them" on public.review_replies;
create policy "Organizers reply to reviews about them" on public.review_replies
for insert to authenticated
with check (
  organizer_id = auth.uid()
  and exists (select 1 from public.reviews r where r.id = review_id and r.organizer_id = auth.uid() and r.status = 'published')
);

drop policy if exists "Organizers edit own replies" on public.review_replies;
create policy "Organizers edit own replies" on public.review_replies
for update to authenticated
using (organizer_id = auth.uid()) with check (organizer_id = auth.uid());

drop policy if exists "Admins manage replies" on public.review_replies;
create policy "Admins manage replies" on public.review_replies
for all to authenticated using (public.is_site_admin()) with check (public.is_site_admin());

grant select, insert, update on public.review_replies to anon, authenticated;

-- 6. Жалобы туристов и организаторов. Вложения пока хранятся как ссылки.
create table if not exists public.complaints (
  id uuid primary key default gen_random_uuid(),
  author_id uuid not null references auth.users(id) on delete cascade,
  target_type text not null check (target_type in ('organizer','tour','booking','review','reply')),
  target_id text not null,
  reason text not null check (length(trim(reason)) >= 3),
  details text,
  attachment_urls text[] not null default '{}',
  status text not null default 'new'
    check (status in ('new','in_review','need_info','resolved','rejected')),
  admin_note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.complaints enable row level security;

drop policy if exists "Users create complaints" on public.complaints;
create policy "Users create complaints" on public.complaints
for insert to authenticated with check (author_id = auth.uid() and status = 'new');

drop policy if exists "Users read own complaints" on public.complaints;
create policy "Users read own complaints" on public.complaints
for select to authenticated using (author_id = auth.uid());

drop policy if exists "Admins manage complaints" on public.complaints;
create policy "Admins manage complaints" on public.complaints
for all to authenticated using (public.is_site_admin()) with check (public.is_site_admin());

grant select, insert on public.complaints to authenticated;

-- 7. Сезонные промокоды. Управление — только администратором.
create table if not exists public.promo_codes (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code = upper(code)),
  title text not null,
  seasonal_label text,
  discount_percent numeric(5,2) check (discount_percent is null or (discount_percent > 0 and discount_percent <= 100)),
  discount_amount numeric(12,2) check (discount_amount is null or discount_amount > 0),
  min_order_amount numeric(12,2) not null default 0 check (min_order_amount >= 0),
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  max_uses integer check (max_uses is null or max_uses > 0),
  used_count integer not null default 0 check (used_count >= 0),
  active boolean not null default false,
  created_at timestamptz not null default now(),
  check (ends_at > starts_at),
  check ((discount_percent is not null) <> (discount_amount is not null))
);
alter table public.promo_codes enable row level security;

drop policy if exists "Public can view currently active promo codes" on public.promo_codes;
create policy "Public can view currently active promo codes" on public.promo_codes
for select to anon, authenticated
using (active = true and now() between starts_at and ends_at and (max_uses is null or used_count < max_uses));

drop policy if exists "Admins manage promo codes" on public.promo_codes;
create policy "Admins manage promo codes" on public.promo_codes
for all to authenticated using (public.is_site_admin()) with check (public.is_site_admin());

grant select on public.promo_codes to anon, authenticated;

-- 8. Индексы для списков личного кабинета и панели модерации.
create index if not exists tours_status_created_idx on public.tours(status, created_at desc);
create index if not exists tours_organizer_idx on public.tours(organizer_id, created_at desc);
create index if not exists bookings_organizer_status_idx on public.bookings(organizer_id, status, created_at desc);
create index if not exists reviews_organizer_idx on public.reviews(organizer_id, created_at desc);
create index if not exists complaints_status_created_idx on public.complaints(status, created_at desc);


-- 9. Права администратора на проверку профилей организаторов.
drop policy if exists "Admins manage organizer profiles" on public.profiles;
create policy "Admins manage organizer profiles" on public.profiles
for all to authenticated using (public.is_site_admin()) with check (public.is_site_admin());
grant select on public.profiles to authenticated;
grant update (organizer_status) on public.profiles to authenticated;

-- 10. Проверяем каждое изменение бронирования на стороне базы данных.
-- Турист может только отменить собственную заявку и обязан указать причину.
-- Организатор может подтвердить/отклонить новую заявку, завершить или отменить подтверждённую.
create or replace function public.guard_booking_changes()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  tour_owner uuid;
  tour_state text;
begin
  if tg_op = 'INSERT' then
    if auth.uid() is null or new.user_id <> auth.uid() then
      raise exception 'Можно создавать только собственное бронирование';
    end if;
    if new.status <> 'new' then
      raise exception 'Новое бронирование должно иметь статус new';
    end if;
    if new.tour_id is not null then
      select organizer_id, status into tour_owner, tour_state
      from public.tours where id = new.tour_id;
      if tour_owner is null or tour_state <> 'approved' then
        raise exception 'Этот тур сейчас недоступен для бронирования';
      end if;
      new.organizer_id := tour_owner;
    end if;
    return new;
  end if;

  if public.is_site_admin() then
    return new;
  end if;

  if auth.uid() = old.user_id then
    if new.user_id is distinct from old.user_id
      or new.organizer_id is distinct from old.organizer_id
      or new.tour_id is distinct from old.tour_id
      or new.tour_title is distinct from old.tour_title
      or new.city is distinct from old.city
      or new.travel_date is distinct from old.travel_date
      or new.guests is distinct from old.guests
      or new.contact_name is distinct from old.contact_name
      or new.contact_phone is distinct from old.contact_phone
      or new.promo_code is distinct from old.promo_code
      or new.discount_amount is distinct from old.discount_amount
      or new.rejection_reason is distinct from old.rejection_reason then
      raise exception 'Нельзя менять данные бронирования';
    end if;
    if old.status not in ('new','confirmed')
      or new.status <> 'cancelled_by_tourist'
      or length(trim(coalesce(new.cancel_reason,''))) < 3 then
      raise exception 'Для отмены укажи причину';
    end if;
    return new;
  end if;

  if auth.uid() = old.organizer_id then
    if new.user_id is distinct from old.user_id
      or new.organizer_id is distinct from old.organizer_id
      or new.tour_id is distinct from old.tour_id
      or new.tour_title is distinct from old.tour_title
      or new.city is distinct from old.city
      or new.travel_date is distinct from old.travel_date
      or new.guests is distinct from old.guests
      or new.contact_name is distinct from old.contact_name
      or new.contact_phone is distinct from old.contact_phone
      or new.promo_code is distinct from old.promo_code
      or new.discount_amount is distinct from old.discount_amount then
      raise exception 'Нельзя менять данные туриста и заказа';
    end if;
    if old.status = 'new' and new.status = 'rejected'
      and length(trim(coalesce(new.rejection_reason,''))) < 3 then
      raise exception 'При отклонении заявки укажи причину';
    end if;
    if old.status = 'confirmed' and new.status = 'cancelled_by_organizer'
      and length(trim(coalesce(new.cancel_reason,''))) < 3 then
      raise exception 'При отмене подтверждённого тура укажи причину';
    end if;
    if not (
      (old.status = 'new' and new.status in ('confirmed','rejected'))
      or (old.status = 'confirmed' and new.status in ('completed','cancelled_by_organizer'))
    ) then
      raise exception 'Недопустимое изменение статуса бронирования';
    end if;
    return new;
  end if;

  raise exception 'Нет прав на изменение этого бронирования';
end;
$$;

drop trigger if exists bookings_guard_changes on public.bookings;
create trigger bookings_guard_changes
before insert or update on public.bookings
for each row execute function public.guard_booking_changes();

-- Убираем широкие права UPDATE: разрешены только поля, нужные для смены статуса и причин.
revoke update on public.bookings from authenticated;
grant update (status, cancel_reason, rejection_reason) on public.bookings to authenticated;

-- Дополнительные SQL-права для действий в панели администратора.
grant update on public.reviews to authenticated;
grant select, insert, update on public.complaints to authenticated;
grant select, insert, update, delete on public.promo_codes to authenticated;
