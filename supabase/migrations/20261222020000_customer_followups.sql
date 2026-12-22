create table if not exists public.followup_settings (
  id boolean primary key default true check (id),
  enabled boolean not null default false,
  frequency_days integer not null default 21,
  initial_delay_days integer not null default 21,
  max_attempts integer not null default 3,
  start_hour integer not null default 9,
  end_hour integer not null default 19,
  preferred_channels text[] not null default array['email','sms','whatsapp','push'],
  updated_at timestamptz not null default now(),
  updated_by uuid
);

insert into public.followup_settings (id)
values (true)
on conflict (id) do nothing;

create table if not exists public.customer_preferences (
  id uuid primary key default gen_random_uuid(),
  customer_name text,
  phone text,
  email text,
  preferred_channel text,
  consent_followup boolean not null default false,
  consent_marketing boolean not null default false,
  unsubscribed_at timestamptz,
  preferred_services text[] not null default '{}',
  preferences jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index if not exists customer_preferences_phone_uidx
  on public.customer_preferences (phone)
  where phone is not null;
create unique index if not exists customer_preferences_email_uidx
  on public.customer_preferences (email)
  where email is not null;

create table if not exists public.followup_messages (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid references public.customer_preferences(id) on delete cascade,
  booking_id uuid references public.bookings(id) on delete set null,
  channel text not null,
  status text not null default 'scheduled',
  attempt integer not null default 1,
  scheduled_at timestamptz not null,
  sent_at timestamptz,
  delivered_at timestamptz,
  failed_at timestamptz,
  failure_reason text,
  template_key text not null default 'three_week_rebook',
  message text,
  provider_message_id text,
  response text,
  response_received_at timestamptz,
  interested_in_rebooking boolean,
  follow_up_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists followup_messages_scheduled_idx
  on public.followup_messages (status, scheduled_at);
create index if not exists followup_messages_customer_idx
  on public.followup_messages (customer_id);

create table if not exists public.followup_optouts (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid references public.customer_preferences(id) on delete cascade,
  channel text,
  reason text,
  requested_at timestamptz not null default now()
);

create table if not exists public.followup_conversions (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid references public.customer_preferences(id) on delete cascade,
  followup_message_id uuid references public.followup_messages(id) on delete set null,
  booking_id uuid references public.bookings(id) on delete set null,
  revenue numeric(12,2),
  created_at timestamptz not null default now()
);

alter table public.followup_settings enable row level security;
alter table public.customer_preferences enable row level security;
alter table public.followup_messages enable row level security;
alter table public.followup_optouts enable row level security;
alter table public.followup_conversions enable row level security;

drop policy if exists "Owners manage followup settings" on public.followup_settings;
create policy "Owners manage followup settings"
  on public.followup_settings for all to authenticated
  using (public.is_owner_or_admin())
  with check (public.is_owner_or_admin());

drop policy if exists "Owners manage customer preferences" on public.customer_preferences;
create policy "Owners manage customer preferences"
  on public.customer_preferences for all to authenticated
  using (public.is_owner_or_admin())
  with check (public.is_owner_or_admin());

drop policy if exists "Owners manage followup messages" on public.followup_messages;
create policy "Owners manage followup messages"
  on public.followup_messages for all to authenticated
  using (public.is_owner_or_admin())
  with check (public.is_owner_or_admin());

drop policy if exists "Owners manage followup optouts" on public.followup_optouts;
create policy "Owners manage followup optouts"
  on public.followup_optouts for all to authenticated
  using (public.is_owner_or_admin())
  with check (public.is_owner_or_admin());

drop policy if exists "Owners manage followup conversions" on public.followup_conversions;
create policy "Owners manage followup conversions"
  on public.followup_conversions for all to authenticated
  using (public.is_owner_or_admin())
  with check (public.is_owner_or_admin());

create or replace function public.normalize_customer_phone(value text)
returns text
language sql
immutable
as $$
  select nullif(regexp_replace(coalesce(value, ''), '[^0-9]', '', 'g'), '');
$$;

create or replace function public.schedule_customer_followups()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  settings_row public.followup_settings%rowtype;
  booking_row record;
  customer_row record;
  channel text;
  due_at timestamptz;
  inserted_count integer := 0;
begin
  select * into settings_row
  from public.followup_settings
  where id = true;

  if settings_row.enabled is not true then
    return 0;
  end if;

  for booking_row in
    select b.*
    from public.bookings b
    where b.status = 'completed'
      and b.booking_date >= current_date - (settings_row.max_attempts * settings_row.frequency_days + 30)
  loop
    due_at := ((booking_row.booking_date::timestamp
      + interval '1 day' * settings_row.initial_delay_days)
      at time zone 'America/New_York');

    if due_at > now() then
      continue;
    end if;

    select * into customer_row
    from public.customer_preferences cp
    where (cp.phone is not null and public.normalize_customer_phone(cp.phone) =
           public.normalize_customer_phone(booking_row.phone))
       or (cp.email is not null and lower(cp.email) = lower(booking_row.email))
    limit 1;

    if customer_row.id is null then
      insert into public.customer_preferences (
        customer_name, phone, email, preferred_channel,
        consent_followup, consent_marketing, preferred_services
      )
      values (
        booking_row.customer_name,
        booking_row.phone,
        booking_row.email,
        settings_row.preferred_channels[1],
        false,
        false,
        '{}'::text[]
      )
      returning * into customer_row;
    end if;

    if customer_row.consent_followup is not true
      or customer_row.unsubscribed_at is not null
      or exists (
        select 1
        from public.bookings future
        where future.status in ('pending', 'confirmed')
          and public.normalize_customer_phone(future.phone) =
              public.normalize_customer_phone(customer_row.phone)
          and future.booking_date >= current_date
      ) then
      continue;
    end if;

    channel := coalesce(customer_row.preferred_channel,
                        settings_row.preferred_channels[1]);

    if not exists (
      select 1
      from public.followup_messages fm
      where fm.booking_id = booking_row.id
        and fm.channel = channel
        and fm.status in ('scheduled', 'sending', 'sent', 'delivered')
    ) then
      insert into public.followup_messages (
        customer_id, booking_id, channel, status, attempt, scheduled_at
      )
      values (
        customer_row.id, booking_row.id, channel, 'scheduled', 1, now()
      );
      inserted_count := inserted_count + 1;
    end if;
  end loop;

  return inserted_count;
end;
$$;

revoke all on function public.schedule_customer_followups() from public;

create extension if not exists pg_cron;

do $$
begin
  if not exists (
    select 1
    from cron.job
    where jobname = 'faithhairstyle-three-week-followups'
  ) then
    perform cron.schedule(
      'faithhairstyle-three-week-followups',
      '0 * * * *',
      'select public.schedule_customer_followups();'
    );
  end if;
end;
$$;
