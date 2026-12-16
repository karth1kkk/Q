-- Phase 1 schema additions used by the Flutter client RPCs.

alter table public.users
  add column if not exists email text;

alter table public.runner_profiles
  add column if not exists last_lat numeric,
  add column if not exists last_lng numeric,
  add column if not exists last_location_at timestamptz;

alter table public.jobs
  add column if not exists handoff_token uuid default gen_random_uuid();

update public.jobs
set handoff_token = gen_random_uuid()
where handoff_token is null;

alter table public.jobs
  alter column handoff_token set not null;

create index if not exists jobs_runner_id_idx on public.jobs (runner_id);
create index if not exists jobs_status_idx on public.jobs (status);
create index if not exists bookings_diner_id_idx on public.bookings (diner_id);

insert into storage.buckets (id, name, public)
values ('receipts', 'receipts', false)
on conflict (id) do nothing;

drop policy if exists "receipts_runner_insert" on storage.objects;
create policy "receipts_runner_insert"
on storage.objects for insert to authenticated
with check (
  bucket_id = 'receipts'
  and (storage.foldername(name))[1] = auth.uid()::text
);

drop policy if exists "receipts_runner_select" on storage.objects;
create policy "receipts_runner_select"
on storage.objects for select to authenticated
using (
  bucket_id = 'receipts'
  and (storage.foldername(name))[1] = auth.uid()::text
);

create or replace function public.haversine_m(
  lat1 numeric,
  lng1 numeric,
  lat2 numeric,
  lng2 numeric
) returns numeric
language sql
immutable
as $$
  select 6371000 * 2 * asin(sqrt(
    power(sin(radians((lat2 - lat1) / 2)), 2) +
    cos(radians(lat1)) * cos(radians(lat2)) *
    power(sin(radians((lng2 - lng1) / 2)), 2)
  ));
$$;

create or replace function public.current_user_role()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select role from public.users where id = auth.uid();
$$;

create or replace function public.update_runner_location(
  p_lat numeric,
  p_lng numeric
) returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'Not authenticated';
  end if;
  if public.current_user_role() is distinct from 'runner' then
    raise exception 'Only runners can update location';
  end if;

  insert into public.runner_profiles (user_id, last_lat, last_lng, last_location_at)
  values (auth.uid(), p_lat, p_lng, now())
  on conflict (user_id) do update
    set last_lat = excluded.last_lat,
        last_lng = excluded.last_lng,
        last_location_at = excluded.last_location_at;
end;
$$;

create or replace function public.create_booking(
  p_restaurant_id uuid,
  p_party_size int,
  p_preorder_items jsonb,
  p_slot_start timestamptz,
  p_slot_end timestamptz
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_food numeric := 0;
  v_item jsonb;
  v_menu record;
  v_booking public.bookings%rowtype;
  v_convenience numeric := 12;
  v_booking_fee numeric := 2;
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
  if not exists (
    select 1 from public.restaurants
    where id = p_restaurant_id and is_active and proxy_queuing_allowed
  ) then
    raise exception 'Restaurant is not available for Table Relay';
  end if;

  for v_item in select * from jsonb_array_elements(coalesce(p_preorder_items, '[]'::jsonb))
  loop
    select * into v_menu
    from public.menu_items
    where id = (v_item->>'menu_item_id')::uuid
      and restaurant_id = p_restaurant_id
      and is_available;
    if not found then
      raise exception 'Menu item is unavailable';
    end if;
    v_food := v_food + (v_menu.price * greatest((v_item->>'qty')::int, 1));
  end loop;

  insert into public.bookings (
    diner_id, restaurant_id, slot_start, slot_end, party_size, preorder_items,
    convenience_fee, booking_fee, food_deposit, status
  ) values (
    auth.uid(), p_restaurant_id, p_slot_start, p_slot_end, p_party_size,
    coalesce(p_preorder_items, '[]'::jsonb),
    v_convenience, v_booking_fee, v_food, 'pending_payment'
  )
  returning * into v_booking;

  return jsonb_build_object(
    'booking_id', v_booking.id,
    'convenience_fee', v_booking.convenience_fee,
    'booking_fee', v_booking.booking_fee,
    'food_deposit', v_booking.food_deposit,
    'amount_sen', round((v_booking.convenience_fee + v_booking.booking_fee + v_booking.food_deposit) * 100),
    'status', v_booking.status
  );
end;
$$;

create or replace function public.mark_booking_paid(
  p_booking_id uuid,
  p_provider_ref text default null
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_booking public.bookings%rowtype;
  v_job_id uuid;
begin
  select * into v_booking from public.bookings where id = p_booking_id for update;
  if not found then
    raise exception 'Booking not found';
  end if;
  if v_booking.status not in ('pending_payment', 'paid', 'matching') then
    return jsonb_build_object('booking_id', v_booking.id, 'status', v_booking.status);
  end if;

  if v_booking.status = 'pending_payment' then
    update public.bookings
    set status = 'matching'
    where id = p_booking_id;

    insert into public.transactions (job_id, type, amount, status, provider_ref)
    values (null, 'diner_payment', v_booking.convenience_fee + v_booking.booking_fee + v_booking.food_deposit, 'succeeded', p_provider_ref);
  end if;

  select id into v_job_id from public.jobs where booking_id = p_booking_id;
  if v_job_id is null then
    insert into public.jobs (booking_id, payout_amount, commission_amount, status)
    values (p_booking_id, 10, 4, 'available')
    returning id into v_job_id;
  end if;

  return jsonb_build_object(
    'booking_id', p_booking_id,
    'job_id', v_job_id,
    'status', 'matching'
  );
end;
$$;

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
begin
  if auth.uid() is null then
    raise exception 'Not authenticated';
  end if;
  if public.current_user_role() is distinct from 'runner' then
    raise exception 'Only runners can accept jobs';
  end if;

  select * into v_job from public.jobs where id = p_job_id for update;
  if not found then
    raise exception 'Job not found';
  end if;
  if v_job.status is distinct from 'available' then
    raise exception 'Job is no longer available';
  end if;

  select * into v_booking from public.bookings where id = v_job.booking_id;
  if v_booking.status not in ('paid', 'matching') then
    raise exception 'Booking is not ready for matching';
  end if;

  select * into v_restaurant from public.restaurants where id = v_booking.restaurant_id;
  v_distance := public.haversine_m(p_lat, p_lng, v_restaurant.lat, v_restaurant.lng);

  update public.jobs
  set runner_id = auth.uid(),
      status = 'accepted',
      accepted_at = now()
  where id = p_job_id;

  update public.bookings
  set status = 'runner_assigned'
  where id = v_booking.id;

  perform public.update_runner_location(p_lat, p_lng);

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

  select * into v_booking from public.bookings where id = v_job.booking_id;
  select * into v_restaurant from public.restaurants where id = v_booking.restaurant_id;
  v_distance := public.haversine_m(p_lat, p_lng, v_restaurant.lat, v_restaurant.lng);

  if v_distance > 250 then
    raise exception 'Move closer to the restaurant to check in (% m away)', round(v_distance);
  end if;

  update public.jobs
  set status = 'checked_in',
      checked_in_at = now()
  where id = p_job_id;

  perform public.update_runner_location(p_lat, p_lng);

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
begin
  select * into v_job from public.jobs where id = p_job_id for update;
  if not found or v_job.runner_id is distinct from auth.uid() then
    raise exception 'Job not found';
  end if;
  if v_job.status is distinct from 'checked_in' then
    raise exception 'Check in before marking seated';
  end if;

  update public.jobs
  set status = 'seated',
      seated_at = now()
  where id = p_job_id;

  return jsonb_build_object('job_id', p_job_id, 'status', 'seated');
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
begin
  select * into v_job from public.jobs where id = p_job_id for update;
  if not found or v_job.runner_id is distinct from auth.uid() then
    raise exception 'Job not found';
  end if;
  if v_job.status is distinct from 'seated' then
    raise exception 'Mark seated before ordering food';
  end if;
  if p_receipt_photo_url is null or length(trim(p_receipt_photo_url)) = 0 then
    raise exception 'Receipt photo is required';
  end if;

  update public.jobs
  set status = 'ordered',
      ordered_at = now(),
      receipt_photo_url = p_receipt_photo_url
  where id = p_job_id;

  update public.bookings
  set status = 'runner_seated'
  where id = v_job.booking_id;

  return jsonb_build_object(
    'job_id', p_job_id,
    'status', 'ordered',
    'handoff_token', v_job.handoff_token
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

  select * into v_booking from public.bookings where id = v_job.booking_id;
  if v_booking.diner_id is distinct from auth.uid()
     and v_job.runner_id is distinct from auth.uid() then
    raise exception 'Not allowed to confirm this handoff';
  end if;
  if v_job.status is distinct from 'ordered' then
    raise exception 'Food must be ordered before handoff';
  end if;
  if p_token is not null and p_token is distinct from v_job.handoff_token then
    raise exception 'Handoff QR does not match this job';
  end if;
  if public.current_user_role() = 'diner' and p_token is null then
    raise exception 'Scan the runner QR to confirm handoff';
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
      payout_amount = coalesce(payout_amount, 10) + v_penalty
  where id = p_job_id;

  update public.bookings
  set status = 'completed'
  where id = v_booking.id;

  update public.runner_profiles
  set jobs_completed = jobs_completed + 1
  where user_id = v_job.runner_id;

  insert into public.transactions (job_id, type, amount, status)
  values
    (p_job_id, 'runner_payout', coalesce(v_job.payout_amount, 10) + v_penalty, 'pending'),
    (p_job_id, 'platform_commission', coalesce(v_job.commission_amount, 4), 'pending');

  return jsonb_build_object(
    'job_id', p_job_id,
    'status', 'completed',
    'minutes_late', v_late_mins,
    'penalty_rm', v_penalty
  );
end;
$$;

revoke all on function public.mark_booking_paid(uuid, text) from public, anon, authenticated;
grant execute on function public.haversine_m(numeric, numeric, numeric, numeric) to authenticated;
grant execute on function public.current_user_role() to authenticated;
grant execute on function public.update_runner_location(numeric, numeric) to authenticated;
grant execute on function public.create_booking(uuid, int, jsonb, timestamptz, timestamptz) to authenticated;
grant execute on function public.accept_job(uuid, numeric, numeric) to authenticated;
grant execute on function public.mark_checked_in(uuid, numeric, numeric) to authenticated;
grant execute on function public.mark_seated(uuid) to authenticated;
grant execute on function public.mark_food_ready(uuid, text) to authenticated;
grant execute on function public.confirm_handoff(uuid, uuid) to authenticated;
