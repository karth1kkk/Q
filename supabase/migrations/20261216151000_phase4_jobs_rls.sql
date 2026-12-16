-- jobs SELECT was revoked so handoff_token stays hidden. RLS policies that
-- still query public.jobs as the invoker fail for authenticated users.
-- Keep those checks in security definer helpers. Additive.

create or replace function public.is_assigned_runner_for_booking(p_booking_id uuid)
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
      and j.runner_id = auth.uid()
  );
$$;

create or replace function public.is_job_runner(p_job_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.jobs j
    where j.id = p_job_id
      and j.runner_id = auth.uid()
  );
$$;

create or replace function public.can_read_involved_transaction(
  p_booking_id uuid,
  p_job_id uuid
) returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select
    public.is_admin()
    or (
      p_booking_id is not null
      and exists (
        select 1 from public.bookings b
        where b.id = p_booking_id and b.diner_id = auth.uid()
      )
    )
    or (
      p_booking_id is not null
      and public.is_assigned_runner_for_booking(p_booking_id)
    )
    or (
      p_job_id is not null
      and public.is_job_runner(p_job_id)
    );
$$;

create or replace function public.can_rate_job(
  p_job_id uuid,
  p_to_user_id uuid
) returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.jobs j
    join public.bookings b on b.id = j.booking_id
    where j.id = p_job_id
      and j.status = 'completed'
      and (
        (auth.uid() = b.diner_id and p_to_user_id = j.runner_id)
        or (auth.uid() = j.runner_id and p_to_user_id = b.diner_id)
      )
  );
$$;

create or replace function public.diner_can_read_receipt(p_object_name text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.jobs j
    join public.bookings b on b.id = j.booking_id
    where b.diner_id = auth.uid()
      and j.receipt_photo_url = p_object_name
  );
$$;

revoke all on function public.is_assigned_runner_for_booking(uuid) from public, anon;
revoke all on function public.is_job_runner(uuid) from public, anon;
revoke all on function public.can_read_involved_transaction(uuid, uuid) from public, anon;
revoke all on function public.can_rate_job(uuid, uuid) from public, anon;
revoke all on function public.diner_can_read_receipt(text) from public, anon;

grant execute on function public.is_assigned_runner_for_booking(uuid) to authenticated;
grant execute on function public.is_job_runner(uuid) to authenticated;
grant execute on function public.can_read_involved_transaction(uuid, uuid) to authenticated;
grant execute on function public.can_rate_job(uuid, uuid) to authenticated;
grant execute on function public.diner_can_read_receipt(text) to authenticated;

drop policy if exists "transactions_involved_read" on public.transactions;
create policy "transactions_involved_read" on public.transactions
for select using (public.can_read_involved_transaction(booking_id, job_id));

drop policy if exists "booking_events_read" on public.booking_events;
create policy "booking_events_read" on public.booking_events
for select using (
  public.is_admin()
  or exists (
    select 1 from public.bookings b
    where b.id = booking_id and b.diner_id = auth.uid()
  )
  or public.is_assigned_runner_for_booking(booking_id)
);

drop policy if exists "disputes_read" on public.disputes;
create policy "disputes_read" on public.disputes
for select using (
  public.is_admin()
  or opened_by = auth.uid()
  or exists (
    select 1 from public.bookings b
    where b.id = booking_id and b.diner_id = auth.uid()
  )
  or public.is_job_runner(job_id)
);

drop policy if exists "ratings_insert" on public.ratings;
create policy "ratings_insert" on public.ratings
for insert with check (
  auth.uid() = from_user_id
  and public.can_rate_job(job_id, to_user_id)
);

drop policy if exists "receipts_diner_select" on storage.objects;
create policy "receipts_diner_select"
on storage.objects for select to authenticated
using (
  bucket_id = 'receipts'
  and public.diner_can_read_receipt(name)
);

notify pgrst, 'reload schema';
