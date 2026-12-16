-- Runners need restaurant and party details on available and assigned jobs.
-- The original bookings policy only allowed diners to read their own rows,
-- so runner job cards could not resolve the restaurant name.
-- Use a security definer helper so bookings RLS does not recurse into jobs RLS.

create or replace function public.runner_can_read_booking(p_booking_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.jobs j
    where j.booking_id = p_booking_id
      and (j.status = 'available' or j.runner_id = auth.uid())
  );
$$;

revoke all on function public.runner_can_read_booking(uuid) from public;
grant execute on function public.runner_can_read_booking(uuid) to authenticated;

drop policy if exists "bookings_runner_read" on public.bookings;

create policy "bookings_runner_read" on public.bookings
for select
using (public.runner_can_read_booking(id));
