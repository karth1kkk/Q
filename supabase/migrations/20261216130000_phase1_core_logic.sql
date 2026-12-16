-- Phase 1: service types, restaurant participation rules, booking lifecycle,
-- runner matching constraints, payment integrity, and tighter RLS.
-- Additive. Does not drop existing diner/runner flows.

-- ---------------------------------------------------------------------------
-- Restaurant participation
-- ---------------------------------------------------------------------------

alter table public.restaurants
  add column if not exists is_sample boolean not null default false,
  add column if not exists queue_relay_enabled boolean not null default false,
  add column if not exists preorder_enabled boolean not null default false,
  add column if not exists runner_allowed boolean not null default false,
  add column if not exists runner_can_order boolean not null default false,
  add column if not exists seating_hold_allowed boolean not null default false,
  add column if not exists accepting_requests boolean not null default true,
  add column if not exists confirmation_required boolean not null default false,
  add column if not exists runner_required_for_preorder boolean not null default true,
  add column if not exists max_party_size int not null default 8,
  add column if not exists max_concurrent_jobs int not null default 5,
  add column if not exists match_radius_m int not null default 12000,
  add column if not exists handoff_procedure text,
  add column if not exists paused_reason text;

alter table public.restaurants
  drop constraint if exists restaurants_max_party_size_check;
alter table public.restaurants
  add constraint restaurants_max_party_size_check check (max_party_size >= 1);

alter table public.restaurants
  drop constraint if exists restaurants_match_radius_check;
alter table public.restaurants
  add constraint restaurants_match_radius_check check (match_radius_m > 0);

-- Sample venues stay labelled as samples. They are not treated as consented partners.
update public.restaurants
set
  is_sample = true,
  queue_relay_enabled = coalesce(proxy_queuing_allowed, false),
  preorder_enabled = true,
  runner_allowed = coalesce(proxy_queuing_allowed, false),
  runner_can_order = true,
  seating_hold_allowed = false,
  accepting_requests = is_active,
  confirmation_required = false,
  runner_required_for_preorder = true,
  max_party_size = 8,
  max_concurrent_jobs = 5,
  match_radius_m = 12000,
  handoff_procedure = 'Meet restaurant staff at the entrance. Table Relay does not hold seating unless the venue has approved that procedure.',
  consent_signed_at = null
where consent_signed_at is null;

-- ---------------------------------------------------------------------------
-- Booking / job lifecycle columns and statuses
-- ---------------------------------------------------------------------------

alter table public.bookings
  add column if not exists service_type text,
  add column if not exists fulfilment_type text,
  add column if not exists quoted_payout numeric,
  add column if not exists cancel_reason text,
  add column if not exists arrival_deadline timestamptz,
  add column if not exists restaurant_confirmed_at timestamptz,
  add column if not exists ready_at timestamptz;

update public.bookings
set service_type = coalesce(service_type, 'queue_relay')
where service_type is null;

alter table public.bookings
  alter column service_type set default 'queue_relay',
  alter column service_type set not null;

alter table public.bookings
  drop constraint if exists bookings_service_type_check;
alter table public.bookings
  add constraint bookings_service_type_check
  check (service_type in ('queue_relay', 'preorder_relay'));

alter table public.bookings
  drop constraint if exists bookings_fulfilment_type_check;
alter table public.bookings
  add constraint bookings_fulfilment_type_check
  check (fulfilment_type is null or fulfilment_type in ('dine_in', 'pickup'));

alter table public.bookings drop constraint if exists bookings_status_check;
alter table public.bookings
  add constraint bookings_status_check check (status in (
    'pending_payment','paid','awaiting_restaurant','matching','runner_assigned',
    'runner_checked_in','runner_seated','restaurant_acknowledged','ready_for_handoff',
    'handoff_pending','completed','cancelled','cannot_fulfil','no_show','disputed','expired'
  ));

alter table public.jobs
  add column if not exists service_type text,
  add column if not exists quoted_payout numeric,
  add column if not exists arrival_sla_at timestamptz,
  add column if not exists handoff_token_expires_at timestamptz,
  add column if not exists handoff_consumed_at timestamptz;

update public.jobs j
set service_type = coalesce(j.service_type, b.service_type, 'queue_relay'),
    quoted_payout = coalesce(j.quoted_payout, j.payout_amount, 10)
from public.bookings b
where b.id = j.booking_id;

alter table public.jobs drop constraint if exists jobs_status_check;
alter table public.jobs
  add constraint jobs_status_check check (status in (
    'available','accepted','checked_in','seated','restaurant_acknowledged',
    'ordered','ready_for_handoff','handoff_pending','completed','cancelled',
    'cannot_fulfil','disputed','expired'
  ));

create unique index if not exists jobs_booking_id_uidx on public.jobs (booking_id);

create unique index if not exists jobs_one_active_per_runner_uidx
  on public.jobs (runner_id)
  where runner_id is not null
    and status not in ('completed','cancelled','cannot_fulfil','disputed','expired');

create unique index if not exists bookings_one_open_per_diner_restaurant_service_uidx
  on public.bookings (diner_id, restaurant_id, service_type)
  where status not in ('completed','cancelled','cannot_fulfil','no_show','disputed','expired');

-- ---------------------------------------------------------------------------
-- Snapshots, audit, payments
-- ---------------------------------------------------------------------------

create table if not exists public.booking_items (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null references public.bookings(id) on delete cascade,
  menu_item_id uuid references public.menu_items(id),
  name text not null,
  unit_price numeric not null,
  qty int not null check (qty >= 1),
  line_total numeric not null,
  created_at timestamptz not null default now()
);

create table if not exists public.booking_events (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null references public.bookings(id) on delete cascade,
  job_id uuid references public.jobs(id) on delete set null,
  actor_id uuid references public.users(id),
  event_type text not null,
  from_status text,
  to_status text,
  payload jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

alter table public.transactions
  add column if not exists booking_id uuid references public.bookings(id) on delete cascade,
  add column if not exists ledger_kind text not null default 'internal_ledger';

alter table public.transactions
  drop constraint if exists transactions_ledger_kind_check;
alter table public.transactions
  add constraint transactions_ledger_kind_check
  check (ledger_kind in ('processor_collected','internal_ledger','payable','transferred'));

update public.transactions t
set booking_id = j.booking_id
from public.jobs j
where t.job_id = j.id
  and t.booking_id is null;

create unique index if not exists transactions_provider_ref_uidx
  on public.transactions (provider_ref)
  where provider_ref is not null;

create table if not exists public.payment_attempts (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null references public.bookings(id) on delete cascade,
  diner_id uuid not null references public.users(id),
  amount_sen int not null check (amount_sen >= 0),
  currency text not null default 'myr',
  provider text not null default 'stripe',
  checkout_session_id text,
  payment_intent_id text,
  status text not null default 'open' check (status in ('open','succeeded','failed','expired','cancelled')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index if not exists payment_attempts_one_open_uidx
  on public.payment_attempts (booking_id)
  where status = 'open';

create table if not exists public.stripe_events (
  event_id text primary key,
  event_type text not null,
  booking_id uuid,
  processed_at timestamptz not null default now()
);

alter table public.booking_items enable row level security;
alter table public.booking_events enable row level security;
alter table public.payment_attempts enable row level security;
alter table public.stripe_events enable row level security;

-- ---------------------------------------------------------------------------
-- Authorization hardening
-- ---------------------------------------------------------------------------

create or replace function public.protect_user_role()
returns trigger
language plpgsql
as $$
begin
  if tg_op = 'INSERT' then
    if new.role is null or new.role not in ('diner', 'runner') then
      raise exception 'Role must be diner or runner';
    end if;
  elsif tg_op = 'UPDATE' then
    if new.role is distinct from old.role then
      raise exception 'Role cannot be changed';
    end if;
    if new.id is distinct from old.id then
      raise exception 'User id cannot be changed';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists users_protect_role on public.users;
create trigger users_protect_role
before insert or update on public.users
for each row execute function public.protect_user_role();

create or replace function public.protect_runner_profile()
returns trigger
language plpgsql
as $$
begin
  -- Direct client writes use the authenticated role. Server RPCs run as owner.
  if current_user in ('authenticated', 'anon') then
    if tg_op = 'INSERT' then
      new.ic_verified := false;
      new.deposit_status := 'none';
      new.deposit_amount := 0;
    elsif tg_op = 'UPDATE' then
      if new.ic_verified is distinct from old.ic_verified then
        raise exception 'IC verification can only be changed by administrators';
      end if;
      if new.deposit_status is distinct from old.deposit_status
         or new.deposit_amount is distinct from old.deposit_amount then
        raise exception 'Deposit status can only be changed after a collected payment';
      end if;
      if new.jobs_completed is distinct from old.jobs_completed
         or new.rating_avg is distinct from old.rating_avg then
        raise exception 'Runner stats are updated by the server only';
      end if;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists runner_profiles_protect on public.runner_profiles;
create trigger runner_profiles_protect
before insert or update on public.runner_profiles
for each row execute function public.protect_runner_profile();

drop policy if exists "users_insert_own" on public.users;
create policy "users_insert_own" on public.users
for insert with check (auth.uid() = id and role in ('diner', 'runner'));

drop policy if exists "users_update_own" on public.users;
create policy "users_update_own" on public.users
for update using (auth.uid() = id)
with check (auth.uid() = id);

drop policy if exists "runner_profiles_read" on public.runner_profiles;
create policy "runner_profiles_read" on public.runner_profiles
for select using (auth.uid() = user_id);

drop policy if exists "bookings_diner_insert" on public.bookings;
drop policy if exists "bookings_diner_update" on public.bookings;

drop policy if exists "jobs_runner_update" on public.jobs;

revoke select on public.jobs from anon, authenticated;
grant select (
  id, booking_id, runner_id, accepted_at, checked_in_at, seated_at, ordered_at,
  receipt_photo_url, handoff_confirmed_at, payout_amount, commission_amount, status,
  service_type, quoted_payout, arrival_sla_at, handoff_token_expires_at, handoff_consumed_at
) on public.jobs to authenticated;

drop policy if exists "transactions_involved_read" on public.transactions;
create policy "transactions_involved_read" on public.transactions
for select using (
  exists (
    select 1
    from public.bookings b
    where b.id = transactions.booking_id
      and (
        b.diner_id = auth.uid()
        or exists (
          select 1 from public.jobs j
          where j.booking_id = b.id and j.runner_id = auth.uid()
        )
      )
  )
);

drop policy if exists "ratings_insert" on public.ratings;
create policy "ratings_insert" on public.ratings
for insert with check (
  auth.uid() = from_user_id
  and exists (
    select 1
    from public.jobs j
    join public.bookings b on b.id = j.booking_id
    where j.id = job_id
      and j.status = 'completed'
      and (
        (auth.uid() = b.diner_id and to_user_id = j.runner_id)
        or (auth.uid() = j.runner_id and to_user_id = b.diner_id)
      )
  )
);

create unique index if not exists ratings_job_from_user_uidx
  on public.ratings (job_id, from_user_id);

drop policy if exists "booking_items_read" on public.booking_items;
create policy "booking_items_read" on public.booking_items
for select using (
  exists (
    select 1 from public.bookings b
    where b.id = booking_id
      and (
        b.diner_id = auth.uid()
        or public.runner_can_read_booking(b.id)
      )
  )
);

drop policy if exists "booking_events_read" on public.booking_events;
create policy "booking_events_read" on public.booking_events
for select using (
  exists (
    select 1 from public.bookings b
    where b.id = booking_id
      and (
        b.diner_id = auth.uid()
        or exists (
          select 1 from public.jobs j
          where j.booking_id = b.id and j.runner_id = auth.uid()
        )
      )
  )
);

drop policy if exists "payment_attempts_diner_read" on public.payment_attempts;
create policy "payment_attempts_diner_read" on public.payment_attempts
for select using (auth.uid() = diner_id);

drop policy if exists "receipts_diner_select" on storage.objects;
create policy "receipts_diner_select"
on storage.objects for select to authenticated
using (
  bucket_id = 'receipts'
  and exists (
    select 1
    from public.jobs j
    join public.bookings b on b.id = j.booking_id
    where b.diner_id = auth.uid()
      and j.receipt_photo_url = name
  )
);

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

create or replace function public.log_booking_event(
  p_booking_id uuid,
  p_event_type text,
  p_from_status text default null,
  p_to_status text default null,
  p_job_id uuid default null,
  p_payload jsonb default '{}'::jsonb
) returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.booking_events (
    booking_id, job_id, actor_id, event_type, from_status, to_status, payload
  ) values (
    p_booking_id, p_job_id, auth.uid(), p_event_type, p_from_status, p_to_status, coalesce(p_payload, '{}'::jsonb)
  );
end;
$$;

create or replace function public.restaurant_is_listed(p_restaurant public.restaurants)
returns boolean
language sql
immutable
as $$
  select p_restaurant.is_active
    and (p_restaurant.consent_signed_at is not null or p_restaurant.is_sample)
    and (p_restaurant.queue_relay_enabled or p_restaurant.preorder_enabled);
$$;

create or replace function public.booking_amount_sen(p_booking public.bookings)
returns int
language sql
immutable
as $$
  select round((p_booking.convenience_fee + p_booking.booking_fee + p_booking.food_deposit) * 100)::int;
$$;

create or replace function public.booking_needs_runner(p_booking public.bookings, p_restaurant public.restaurants)
returns boolean
language sql
stable
as $$
  select case
    when p_booking.service_type = 'queue_relay' then p_restaurant.runner_allowed
    when p_booking.service_type = 'preorder_relay' then
      p_restaurant.runner_allowed and p_restaurant.runner_required_for_preorder
    else false
  end;
$$;

-- ---------------------------------------------------------------------------
-- create_booking: keep old arguments, add service type
-- ---------------------------------------------------------------------------

drop function if exists public.create_booking(uuid, int, jsonb, timestamptz, timestamptz);

create or replace function public.create_booking(
  p_restaurant_id uuid,
  p_party_size int,
  p_preorder_items jsonb,
  p_slot_start timestamptz,
  p_slot_end timestamptz,
  p_service_type text default null
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_food numeric := 0;
  v_item jsonb;
  v_menu public.menu_items%rowtype;
  v_booking public.bookings%rowtype;
  v_restaurant public.restaurants%rowtype;
  v_convenience numeric := 12;
  v_booking_fee numeric := 2;
  v_service text;
  v_qty int;
  v_items jsonb := coalesce(p_preorder_items, '[]'::jsonb);
  v_open_jobs int;
begin
  if auth.uid() is null then
    raise exception 'Not authenticated';
  end if;
  if public.current_user_role() is distinct from 'diner' then
    raise exception 'Only diners can create bookings';
  end if;
  if p_party_size is null or p_party_size < 1 then
    raise exception 'Party size must be at least 1';
  end if;

  select * into v_restaurant from public.restaurants where id = p_restaurant_id;
  if not found or not public.restaurant_is_listed(v_restaurant) then
    raise exception 'Restaurant is not available for Table Relay';
  end if;
  if not v_restaurant.accepting_requests then
    raise exception 'Restaurant is not accepting requests right now';
  end if;
  if p_party_size > v_restaurant.max_party_size then
    raise exception 'Party size exceeds what this restaurant can take';
  end if;

  v_service := coalesce(nullif(trim(p_service_type), ''), case
    when v_restaurant.queue_relay_enabled then 'queue_relay'
    when v_restaurant.preorder_enabled then 'preorder_relay'
    else null
  end);
  if v_service not in ('queue_relay', 'preorder_relay') then
    raise exception 'Unknown service type';
  end if;
  if v_service = 'queue_relay' and not v_restaurant.queue_relay_enabled then
    raise exception 'This restaurant does not offer Queue Relay';
  end if;
  if v_service = 'preorder_relay' and not v_restaurant.preorder_enabled then
    raise exception 'This restaurant does not offer Pre-order Relay';
  end if;
  if v_service = 'queue_relay' and not v_restaurant.runner_allowed then
    raise exception 'This restaurant has not approved runner queue assistance';
  end if;
  if jsonb_typeof(v_items) is distinct from 'array' then
    raise exception 'Pre-order items must be a list';
  end if;
  if v_service = 'preorder_relay' and jsonb_array_length(v_items) = 0 then
    raise exception 'Add at least one item to pre-order';
  end if;
  if jsonb_array_length(v_items) > 0 and not v_restaurant.preorder_enabled then
    raise exception 'This restaurant does not accept pre-orders';
  end if;

  select count(*) into v_open_jobs
  from public.bookings b
  where b.restaurant_id = p_restaurant_id
    and b.status not in ('pending_payment','completed','cancelled','cannot_fulfil','no_show','disputed','expired');
  if v_open_jobs >= v_restaurant.max_concurrent_jobs then
    raise exception 'Restaurant is at capacity for Table Relay requests';
  end if;

  if exists (
    select 1 from public.bookings
    where diner_id = auth.uid()
      and restaurant_id = p_restaurant_id
      and service_type = v_service
      and status not in ('completed','cancelled','cannot_fulfil','no_show','disputed','expired')
  ) then
    raise exception 'You already have an open booking for this service at this restaurant';
  end if;

  for v_item in select * from jsonb_array_elements(v_items)
  loop
    v_qty := greatest(coalesce((v_item->>'qty')::int, 0), 0);
    if v_qty < 1 then
      raise exception 'Quantity must be at least 1';
    end if;
    select * into v_menu
    from public.menu_items
    where id = (v_item->>'menu_item_id')::uuid
      and restaurant_id = p_restaurant_id
      and is_available;
    if not found then
      raise exception 'Menu item is unavailable';
    end if;
    v_food := v_food + (v_menu.price * v_qty);
  end loop;

  insert into public.bookings (
    diner_id, restaurant_id, slot_start, slot_end, party_size, preorder_items,
    convenience_fee, booking_fee, food_deposit, status, service_type, fulfilment_type,
    quoted_payout
  ) values (
    auth.uid(), p_restaurant_id, p_slot_start, p_slot_end, p_party_size, v_items,
    v_convenience, v_booking_fee, v_food, 'pending_payment', v_service,
    case when v_service = 'preorder_relay' then 'dine_in' else 'dine_in' end,
    10
  )
  returning * into v_booking;

  for v_item in select * from jsonb_array_elements(v_items)
  loop
    select * into v_menu
    from public.menu_items
    where id = (v_item->>'menu_item_id')::uuid;
    insert into public.booking_items (booking_id, menu_item_id, name, unit_price, qty, line_total)
    values (
      v_booking.id,
      v_menu.id,
      v_menu.name,
      v_menu.price,
      (v_item->>'qty')::int,
      v_menu.price * (v_item->>'qty')::int
    );
  end loop;

  perform public.log_booking_event(
    v_booking.id, 'booking_created', null, 'pending_payment', null,
    jsonb_build_object('service_type', v_service, 'amount_sen', public.booking_amount_sen(v_booking))
  );

  return jsonb_build_object(
    'booking_id', v_booking.id,
    'service_type', v_booking.service_type,
    'convenience_fee', v_booking.convenience_fee,
    'booking_fee', v_booking.booking_fee,
    'food_deposit', v_booking.food_deposit,
    'amount_sen', public.booking_amount_sen(v_booking),
    'status', v_booking.status
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Payment completion
-- ---------------------------------------------------------------------------

drop function if exists public.mark_booking_paid(uuid, text);

create or replace function public.mark_booking_paid(
  p_booking_id uuid,
  p_provider_ref text default null,
  p_amount_sen int default null
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_booking public.bookings%rowtype;
  v_restaurant public.restaurants%rowtype;
  v_job_id uuid;
  v_next text;
  v_needs_runner boolean;
  v_expected int;
begin
  select * into v_booking from public.bookings where id = p_booking_id for update;
  if not found then
    raise exception 'Booking not found';
  end if;

  v_expected := public.booking_amount_sen(v_booking);
  if p_amount_sen is not null and p_amount_sen is distinct from v_expected then
    raise exception 'Paid amount does not match booking total';
  end if;

  if v_booking.status not in ('pending_payment', 'paid', 'awaiting_restaurant', 'matching', 'ready_for_handoff') then
    return jsonb_build_object('booking_id', v_booking.id, 'status', v_booking.status);
  end if;

  select * into v_restaurant from public.restaurants where id = v_booking.restaurant_id;
  v_needs_runner := public.booking_needs_runner(v_booking, v_restaurant);

  if v_booking.status = 'pending_payment' then
    if v_restaurant.confirmation_required then
      v_next := 'awaiting_restaurant';
    elsif v_needs_runner then
      v_next := 'matching';
    else
      v_next := 'ready_for_handoff';
    end if;

    update public.bookings
    set status = v_next
    where id = p_booking_id;

    if p_provider_ref is not null and exists (
      select 1 from public.transactions where provider_ref = p_provider_ref
    ) then
      null;
    else
      insert into public.transactions (
        booking_id, job_id, type, amount, status, provider_ref, ledger_kind
      ) values (
        p_booking_id, null, 'diner_payment',
        v_booking.convenience_fee + v_booking.booking_fee + v_booking.food_deposit,
        'succeeded', p_provider_ref, 'processor_collected'
      );
    end if;

    update public.payment_attempts
    set status = 'succeeded',
        payment_intent_id = coalesce(p_provider_ref, payment_intent_id),
        updated_at = now()
    where booking_id = p_booking_id
      and status = 'open';

    perform public.log_booking_event(
      p_booking_id, 'payment_recorded', 'pending_payment', v_next, null,
      jsonb_build_object('provider_ref', p_provider_ref, 'amount_sen', v_expected)
    );
  else
    v_next := v_booking.status;
  end if;

  if v_needs_runner and v_next = 'matching' then
    select id into v_job_id from public.jobs where booking_id = p_booking_id;
    if v_job_id is null then
      insert into public.jobs (
        booking_id, payout_amount, commission_amount, status, service_type, quoted_payout
      ) values (
        p_booking_id, 10, 4, 'available', v_booking.service_type, 10
      )
      returning id into v_job_id;
    end if;
  end if;

  return jsonb_build_object(
    'booking_id', p_booking_id,
    'job_id', v_job_id,
    'status', v_next
  );
end;
$$;

create or replace function public.record_payment_attempt(
  p_booking_id uuid,
  p_amount_sen int,
  p_checkout_session_id text default null,
  p_payment_intent_id text default null
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_booking public.bookings%rowtype;
  v_attempt public.payment_attempts%rowtype;
begin
  select * into v_booking from public.bookings where id = p_booking_id for update;
  if not found then
    raise exception 'Booking not found';
  end if;
  if v_booking.status is distinct from 'pending_payment' then
    raise exception 'Booking is not awaiting payment';
  end if;
  if p_amount_sen is distinct from public.booking_amount_sen(v_booking) then
    raise exception 'Payment amount does not match booking total';
  end if;

  select * into v_attempt
  from public.payment_attempts
  where booking_id = p_booking_id and status = 'open'
  for update;

  if found then
    update public.payment_attempts
    set checkout_session_id = coalesce(p_checkout_session_id, checkout_session_id),
        payment_intent_id = coalesce(p_payment_intent_id, payment_intent_id),
        updated_at = now()
    where id = v_attempt.id
    returning * into v_attempt;
  else
    insert into public.payment_attempts (
      booking_id, diner_id, amount_sen, checkout_session_id, payment_intent_id, status
    ) values (
      p_booking_id, v_booking.diner_id, p_amount_sen, p_checkout_session_id, p_payment_intent_id, 'open'
    )
    returning * into v_attempt;
  end if;

  return jsonb_build_object(
    'attempt_id', v_attempt.id,
    'checkout_session_id', v_attempt.checkout_session_id,
    'payment_intent_id', v_attempt.payment_intent_id,
    'amount_sen', v_attempt.amount_sen
  );
end;
$$;

create or replace function public.record_stripe_event(
  p_event_id text,
  p_event_type text,
  p_booking_id uuid default null
) returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.stripe_events (event_id, event_type, booking_id)
  values (p_event_id, p_event_type, p_booking_id);
  return true;
exception
  when unique_violation then
    return false;
end;
$$;

-- ---------------------------------------------------------------------------
-- Runner matching and job progress
-- ---------------------------------------------------------------------------

create or replace function public.accept_job(
  p_job_id uuid,
  p_lat numeric,
  p_lng numeric
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_job public.jobs%rowtype;
  v_booking public.bookings%rowtype;
  v_restaurant public.restaurants%rowtype;
  v_distance numeric;
  v_profile public.runner_profiles%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Not authenticated';
  end if;
  if public.current_user_role() is distinct from 'runner' then
    raise exception 'Only runners can accept jobs';
  end if;
  if p_lat is null or p_lng is null then
    raise exception 'Location is required to accept a job';
  end if;

  select * into v_profile from public.runner_profiles where user_id = auth.uid();
  if not found or v_profile.is_active is not true then
    raise exception 'Runner profile is not active';
  end if;

  if exists (
    select 1 from public.jobs
    where runner_id = auth.uid()
      and status not in ('completed','cancelled','cannot_fulfil','disputed','expired')
  ) then
    raise exception 'Finish your current job before accepting another';
  end if;

  select * into v_job from public.jobs where id = p_job_id for update;
  if not found then
    raise exception 'Job not found';
  end if;
  if v_job.status is distinct from 'available' then
    raise exception 'Job is no longer available';
  end if;

  select * into v_booking from public.bookings where id = v_job.booking_id for update;
  if v_booking.status not in ('paid', 'matching') then
    raise exception 'Booking is not ready for matching';
  end if;

  select * into v_restaurant from public.restaurants where id = v_booking.restaurant_id;
  if not v_restaurant.accepting_requests then
    raise exception 'Restaurant is not accepting requests right now';
  end if;

  v_distance := public.haversine_m(p_lat, p_lng, v_restaurant.lat, v_restaurant.lng);
  if v_distance > v_restaurant.match_radius_m then
    raise exception 'You are too far from this restaurant to accept the job (% m away)', round(v_distance);
  end if;

  update public.jobs
  set runner_id = auth.uid(),
      status = 'accepted',
      accepted_at = now(),
      arrival_sla_at = now() + interval '45 minutes'
  where id = p_job_id;

  update public.bookings
  set status = 'runner_assigned'
  where id = v_booking.id;

  perform public.update_runner_location(p_lat, p_lng);
  perform public.log_booking_event(
    v_booking.id, 'job_accepted', v_booking.status, 'runner_assigned', p_job_id,
    jsonb_build_object('distance_m', round(v_distance), 'quoted_payout', v_job.quoted_payout)
  );

  return jsonb_build_object(
    'job_id', p_job_id,
    'distance_m', round(v_distance),
    'status', 'accepted'
  );
end;
$$;

create or replace function public.mark_checked_in(
  p_job_id uuid,
  p_lat numeric,
  p_lng numeric
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_job public.jobs%rowtype;
  v_booking public.bookings%rowtype;
  v_restaurant public.restaurants%rowtype;
  v_distance numeric;
begin
  if auth.uid() is null then
    raise exception 'Not authenticated';
  end if;

  select * into v_job from public.jobs where id = p_job_id for update;
  if not found or v_job.runner_id is distinct from auth.uid() then
    raise exception 'Job not found';
  end if;
  if v_job.status is distinct from 'accepted' then
    raise exception 'Job is not ready for check-in';
  end if;

  select * into v_booking from public.bookings where id = v_job.booking_id for update;
  select * into v_restaurant from public.restaurants where id = v_booking.restaurant_id;
  v_distance := public.haversine_m(p_lat, p_lng, v_restaurant.lat, v_restaurant.lng);

  if v_distance > 250 then
    raise exception 'Move closer to the restaurant to check in (% m away)', round(v_distance);
  end if;

  update public.jobs
  set status = 'checked_in',
      checked_in_at = now()
  where id = p_job_id;

  update public.bookings
  set status = 'runner_checked_in'
  where id = v_booking.id;

  perform public.update_runner_location(p_lat, p_lng);
  perform public.log_booking_event(
    v_booking.id, 'runner_checked_in', v_booking.status, 'runner_checked_in', p_job_id,
    jsonb_build_object('distance_m', round(v_distance))
  );

  return jsonb_build_object(
    'job_id', p_job_id,
    'distance_m', round(v_distance),
    'status', 'checked_in'
  );
end;
$$;

create or replace function public.mark_seated(
  p_job_id uuid
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_job public.jobs%rowtype;
  v_booking public.bookings%rowtype;
  v_restaurant public.restaurants%rowtype;
  v_job_status text;
  v_booking_status text;
begin
  select * into v_job from public.jobs where id = p_job_id for update;
  if not found or v_job.runner_id is distinct from auth.uid() then
    raise exception 'Job not found';
  end if;
  if v_job.status is distinct from 'checked_in' then
    raise exception 'Check in before recording restaurant acknowledgement';
  end if;

  select * into v_booking from public.bookings where id = v_job.booking_id for update;
  select * into v_restaurant from public.restaurants where id = v_booking.restaurant_id;

  if v_restaurant.seating_hold_allowed then
    v_job_status := 'seated';
    v_booking_status := 'runner_seated';
  else
    v_job_status := 'restaurant_acknowledged';
    v_booking_status := 'restaurant_acknowledged';
  end if;

  update public.jobs
  set status = v_job_status,
      seated_at = now()
  where id = p_job_id;

  update public.bookings
  set status = v_booking_status
  where id = v_booking.id;

  perform public.log_booking_event(
    v_booking.id, 'restaurant_acknowledged', v_booking.status, v_booking_status, p_job_id,
    jsonb_build_object('seating_hold_allowed', v_restaurant.seating_hold_allowed)
  );

  return jsonb_build_object('job_id', p_job_id, 'status', v_job_status);
end;
$$;

create or replace function public.mark_food_ready(
  p_job_id uuid,
  p_receipt_photo_url text default null
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_job public.jobs%rowtype;
  v_booking public.bookings%rowtype;
  v_restaurant public.restaurants%rowtype;
  v_has_preorder boolean;
  v_next_job text := 'ready_for_handoff';
begin
  select * into v_job from public.jobs where id = p_job_id for update;
  if not found or v_job.runner_id is distinct from auth.uid() then
    raise exception 'Job not found';
  end if;
  if v_job.status not in ('seated', 'restaurant_acknowledged') then
    raise exception 'Record restaurant acknowledgement before marking ready';
  end if;

  select * into v_booking from public.bookings where id = v_job.booking_id for update;
  select * into v_restaurant from public.restaurants where id = v_booking.restaurant_id;
  v_has_preorder := jsonb_array_length(coalesce(v_booking.preorder_items, '[]'::jsonb)) > 0;

  if v_has_preorder then
    if not v_restaurant.runner_can_order then
      raise exception 'This restaurant does not allow a runner to place the order';
    end if;
    if p_receipt_photo_url is null or length(trim(p_receipt_photo_url)) = 0 then
      raise exception 'Receipt photo is required';
    end if;
    if split_part(p_receipt_photo_url, '/', 1) is distinct from auth.uid()::text
       or split_part(p_receipt_photo_url, '/', 2) is distinct from p_job_id::text || '.jpg' then
      raise exception 'Receipt path does not match this job';
    end if;
    v_next_job := 'ordered';
  end if;

  update public.jobs
  set status = v_next_job,
      ordered_at = now(),
      receipt_photo_url = case when v_has_preorder then p_receipt_photo_url else receipt_photo_url end,
      handoff_token_expires_at = now() + interval '45 minutes'
  where id = p_job_id;

  update public.bookings
  set status = 'ready_for_handoff',
      ready_at = now()
  where id = v_job.booking_id;

  perform public.log_booking_event(
    v_booking.id, 'ready_for_handoff', v_booking.status, 'ready_for_handoff', p_job_id,
    jsonb_build_object('has_preorder', v_has_preorder)
  );

  return jsonb_build_object(
    'job_id', p_job_id,
    'status', v_next_job
  );
end;
$$;

create or replace function public.get_runner_handoff_token(
  p_job_id uuid
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_job public.jobs%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Not authenticated';
  end if;

  select * into v_job from public.jobs where id = p_job_id;
  if not found or v_job.runner_id is distinct from auth.uid() then
    raise exception 'Job not found';
  end if;
  if v_job.status not in ('ordered', 'ready_for_handoff') then
    raise exception 'Handoff code is not available yet';
  end if;
  if v_job.handoff_consumed_at is not null then
    raise exception 'Handoff code has already been used';
  end if;
  if v_job.handoff_token_expires_at is not null and v_job.handoff_token_expires_at < now() then
    raise exception 'Handoff code has expired';
  end if;

  return jsonb_build_object(
    'job_id', v_job.id,
    'handoff_token', v_job.handoff_token,
    'expires_at', v_job.handoff_token_expires_at
  );
end;
$$;

create or replace function public.confirm_handoff(
  p_job_id uuid,
  p_token uuid default null
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_job public.jobs%rowtype;
  v_booking public.bookings%rowtype;
  v_late_mins int := 0;
  v_penalty numeric := 0;
begin
  if auth.uid() is null then
    raise exception 'Not authenticated';
  end if;

  select * into v_job from public.jobs where id = p_job_id for update;
  if not found then
    raise exception 'Job not found';
  end if;

  select * into v_booking from public.bookings where id = v_job.booking_id for update;
  if v_booking.diner_id is distinct from auth.uid() then
    raise exception 'Only the diner can confirm this handoff';
  end if;
  if v_job.status not in ('ordered', 'ready_for_handoff') then
    raise exception 'This booking is not ready for handoff';
  end if;
  if p_token is null then
    raise exception 'Scan the runner QR to confirm handoff';
  end if;
  if p_token is distinct from v_job.handoff_token then
    raise exception 'Handoff QR does not match this job';
  end if;
  if v_job.handoff_consumed_at is not null then
    raise exception 'Handoff code has already been used';
  end if;
  if v_job.handoff_token_expires_at is not null and v_job.handoff_token_expires_at < now() then
    raise exception 'Handoff code has expired';
  end if;

  if v_job.ordered_at is not null then
    v_late_mins := greatest(0, floor(extract(epoch from (now() - v_job.ordered_at)) / 60)::int - 10);
  end if;
  if v_late_mins > 0 then
    v_penalty := 1;
  end if;

  update public.jobs
  set status = 'completed',
      handoff_confirmed_at = now(),
      handoff_consumed_at = now(),
      payout_amount = coalesce(payout_amount, 10) + v_penalty
  where id = p_job_id;

  update public.bookings
  set status = 'completed'
  where id = v_booking.id;

  update public.runner_profiles
  set jobs_completed = jobs_completed + 1
  where user_id = v_job.runner_id;

  insert into public.transactions (booking_id, job_id, type, amount, status, ledger_kind)
  values
    (v_booking.id, p_job_id, 'runner_payout', coalesce(v_job.payout_amount, 10) + v_penalty, 'pending', 'payable'),
    (v_booking.id, p_job_id, 'platform_commission', coalesce(v_job.commission_amount, 4), 'pending', 'internal_ledger');

  perform public.log_booking_event(
    v_booking.id, 'handoff_confirmed', v_booking.status, 'completed', p_job_id,
    jsonb_build_object('minutes_late', v_late_mins, 'penalty_rm', v_penalty)
  );

  return jsonb_build_object(
    'job_id', p_job_id,
    'status', 'completed',
    'minutes_late', v_late_mins,
    'penalty_rm', v_penalty
  );
end;
$$;

revoke all on function public.mark_booking_paid(uuid, text, int) from public, anon, authenticated;
revoke all on function public.record_payment_attempt(uuid, int, text, text) from public, anon, authenticated;
revoke all on function public.record_stripe_event(text, text, uuid) from public, anon, authenticated;
revoke all on function public.log_booking_event(uuid, text, text, text, uuid, jsonb) from public, anon, authenticated;
grant execute on function public.mark_booking_paid(uuid, text, int) to service_role;
grant execute on function public.record_payment_attempt(uuid, int, text, text) to service_role;
grant execute on function public.record_stripe_event(text, text, uuid) to service_role;

grant execute on function public.create_booking(uuid, int, jsonb, timestamptz, timestamptz, text) to authenticated;
grant execute on function public.accept_job(uuid, numeric, numeric) to authenticated;
grant execute on function public.mark_checked_in(uuid, numeric, numeric) to authenticated;
grant execute on function public.mark_seated(uuid) to authenticated;
grant execute on function public.mark_food_ready(uuid, text) to authenticated;
grant execute on function public.confirm_handoff(uuid, uuid) to authenticated;
grant execute on function public.get_runner_handoff_token(uuid) to authenticated;
grant execute on function public.restaurant_is_listed(public.restaurants) to authenticated;
grant execute on function public.booking_amount_sen(public.bookings) to authenticated;

grant select on public.booking_items to authenticated;
grant select on public.booking_events to authenticated;
grant select on public.payment_attempts to authenticated;

notify pgrst, 'reload schema';
