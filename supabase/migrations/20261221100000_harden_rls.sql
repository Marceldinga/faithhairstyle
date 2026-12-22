create or replace function public.is_owner_or_admin()
returns boolean
language sql
stable
as $$
  select coalesce(
    (auth.jwt()->'app_metadata'->>'role') in ('owner', 'admin'),
    false
  );
$$;

alter table public.services enable row level security;
alter table public.hair_colors enable row level security;
alter table public.bookings enable row level security;
alter table public.chat_sessions enable row level security;
alter table public.chat_messages enable row level security;

drop policy if exists "Public can read active services" on public.services;
create policy "Public can read active services"
  on public.services
  for select
  to anon, authenticated
  using (is_active = true);

drop policy if exists "Public can read active hair colors" on public.hair_colors;
create policy "Public can read active hair colors"
  on public.hair_colors
  for select
  to anon, authenticated
  using (is_active = true);

drop policy if exists "Public can create pending bookings" on public.bookings;
create policy "Public can create pending bookings"
  on public.bookings
  for insert
  to anon, authenticated
  with check (status = 'pending');

drop policy if exists "Owners can manage bookings" on public.bookings;
create policy "Owners can manage bookings"
  on public.bookings
  for all
  to authenticated
  using (public.is_owner_or_admin())
  with check (public.is_owner_or_admin());

drop policy if exists "Owners can read chat sessions" on public.chat_sessions;
create policy "Owners can read chat sessions"
  on public.chat_sessions
  for select
  to authenticated
  using (public.is_owner_or_admin());

drop policy if exists "Owners can manage chat sessions" on public.chat_sessions;
create policy "Owners can manage chat sessions"
  on public.chat_sessions
  for all
  to authenticated
  using (public.is_owner_or_admin())
  with check (public.is_owner_or_admin());

drop policy if exists "Owners can read chat messages" on public.chat_messages;
create policy "Owners can read chat messages"
  on public.chat_messages
  for select
  to authenticated
  using (public.is_owner_or_admin());

drop policy if exists "Owners can manage chat messages" on public.chat_messages;
create policy "Owners can manage chat messages"
  on public.chat_messages
  for all
  to authenticated
  using (public.is_owner_or_admin())
  with check (public.is_owner_or_admin());
