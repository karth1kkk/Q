-- Phase 2: restaurant confirmation, cancellation, no-show, disputes,
-- runner release/refusal, in-app notifications, and refund bookkeeping.
-- Additive. Existing RM12 / RM2 / RM10 amounts are unchanged.

-- Allow the database owner to assign the admin role. Clients still cannot.
create or replace function public.protect_user_role()
returns trigger
language plpgsql
as $$
begin
  if current_user in ('authenticated', 'anon') then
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
  elsif tg_op = 'INSERT' then
    if new.role is null or new.role not in ('diner', 'runner', 'admin') then
      raise exception 'Role must be diner, runner, or admin';
    end if;
  end if;
  return new;
end;
$$;

alter table public.bookings
  add column if not exists refund_status text not null default 'none',
  add column if not exists cancelled_at timestamptz,
  add column if not exists no_show_at timestamptz;

alter table public.bookings drop constraint if exists bookings_refund_status_check;
alter table public.bookings
  add constraint bookings_refund_status_check
  check (refund_status in ('none', 'pending', 'refunded', 'failed', 'not_applicable'));

create table if not exists public.restaurant_confirmations (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null references public.bookings(id) on delete cascade,
  actor_id uuid references public.users(id),
  outcome text not null check (outcome in ('confirmed', 'refused', 'cannot_fulfil')),
  notes text,
  created_at timestamptz not null default now()
);

create table if not exists public.disputes (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null references public.bookings(id) on delete cascade,
  job_id uuid references public.jobs(id) on delete set null,
  opened_by uuid not null references public.users(id),
  reason text not null,
  status text not null default 'open' check (status in ('open', 'resolved_diner', 'resolved_runner', 'resolved_split')),
  resolution_notes text,
  created_at timestamptz not null default now(),
  resolved_at timestamptz
);

create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.users(id) on delete cascade,
  booking_id uuid references public.bookings(id) on delete cascade,
  title text not null,
  body text not null,
  read_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists notifications_user_created_idx
  on public.notifications (user_id, created_at desc);
create index if not exists restaurant_confirmations_booking_idx
  on public.restaurant_confirmations (booking_id);
create unique index if not exists disputes_one_open_per_booking_uidx
  on public.disputes (booking_id)
  where status = 'open';

alter table public.restaurant_confirmations enable row level security;
alter table public.disputes enable row level security;
alter table public.notifications enable row level security;

-- Sample venues now require an ops confirmation before a runner is dispatched.
update public.restaurants
set confirmation_required = true
where is_sample = true;

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.current_user_role() = 'admin';
$$;

create or replace function public.notify_user(
  p_user_id uuid,
  p_booking_id uuid,
  p_title text,
  p_body text
) returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_user_id is null then
    return;
  end if;
  insert into public.notifications (user_id, booking_id, title, body)
  values (p_user_id, p_booking_id, p_title, p_body);
end;
$$;

create or replace function public.notify_booking_parties(
  p_booking public.bookings,
  p_title text,
  p_body text
) returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_runner uuid;
begin
  perform public.notify_user(p_booking.diner_id, p_booking.id, p_title, p_body);
  select runner_id into v_runner from public.jobs where booking_id = p_booking.id;
  if v_runner is not null then
    perform public.notify_user(v_runner, p_booking.id, p_title, p_body);
  end if;
end;
$$;

drop policy if exists "bookings_admin_read" on public.bookings;
create policy "bookings_admin_read" on public.bookings
for select using (public.is_admin());

drop policy if exists "restaurant_confirmations_read" on public.restaurant_confirmations;
create policy "restaurant_confirmations_read" on public.restaurant_confirmations
for select using (
  public.is_admin()
  or exists (
    select 1 from public.bookings b
    where b.id = booking_id and b.diner_id = auth.uid()
  )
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
  or exists (
    select 1 from public.jobs j
    where j.id = job_id and j.runner_id = auth.uid()
  )
);

drop policy if exists "notifications_own" on public.notifications;
create policy "notifications_own" on public.notifications
for select using (auth.uid() = user_id);

drop policy if exists "notifications_own_update" on public.notifications;
create policy "notifications_own_update" on public.notifications
for update using (auth.uid() = user_id)
with check (auth.uid() = user_id);

grant select on public.restaurant_confirmations to authenticated;
grant select on public.disputes to authenticated;
grant select, update on public.notifications to authenticated;

create or replace function public.confirm_restaurant_booking(
  p_booking_id uuid,
  p_outcome text,
  p_notes text default null
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_booking public.bookings%rowtype;
  v_restaurant public.restaurants%rowtype;
  v_next text;
  v_job_id uuid;
  v_needs_runner boolean;
begin
  if auth.uid() is null then
    raise exception 'Not authenticated';
  end if;
  if not public.is_admin() then
    raise exception 'Only operations can record restaurant confirmation';
  end if;
  if p_outcome not in ('confirmed', 'refused', 'cannot_fulfil') then
    raise exception 'Unknown confirmation outcome';
  end if;

  select * into v_booking from public.bookings where id = p_booking_id for update;
  if not found then
    raise exception 'Booking not found';
  end if;
  if v_booking.status is distinct from 'awaiting_restaurant' then
    raise exception 'Booking is not waiting for restaurant confirmation';
  end if;

  select * into v_restaurant from public.restaurants where id = v_booking.restaurant_id;
  v_needs_runner := public.booking_needs_runner(v_booking, v_restaurant);

  insert into public.restaurant_confirmations (booking_id, actor_id, outcome, notes)
  values (p_booking_id, auth.uid(), p_outcome, p_notes);

  if p_outcome = 'confirmed' then
    v_next := case when v_needs_runner then 'matching' else 'ready_for_handoff' end;
    update public.bookings
    set status = v_next,
        restaurant_confirmed_at = now()
    where id = p_booking_id;

    if v_needs_runner then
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

    perform public.notify_user(
      v_booking.diner_id, p_booking_id,
      'Restaurant confirmed',
      'The restaurant accepted this Table Relay request.'
    );
  else
    v_next := 'cannot_fulfil';
    update public.bookings
    set status = 'cannot_fulfil',
        cancel_reason = coalesce(p_notes, p_outcome),
        cancelled_at = now(),
        refund_status = case
          when exists (
            select 1 from public.transactions
            where booking_id = p_booking_id and type = 'diner_payment' and status = 'succeeded'
          ) then 'pending'
          else 'not_applicable'
        end
    where id = p_booking_id;

    perform public.notify_user(
      v_booking.diner_id, p_booking_id,
      'Restaurant could not fulfil the request',
      'This booking was closed because the restaurant could not proceed.'
    );
  end if;

  perform public.log_booking_event(
    p_booking_id, 'restaurant_confirmation', v_booking.status, v_next, v_job_id,
    jsonb_build_object('outcome', p_outcome, 'notes', p_notes)
  );

  return jsonb_build_object(
    'booking_id', p_booking_id,
    'status', v_next,
    'job_id', v_job_id,
    'refund_status', (select refund_status from public.bookings where id = p_booking_id)
  );
end;
$$;

create or replace function public.cancel_booking(
  p_booking_id uuid,
  p_reason text default null
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_booking public.bookings%rowtype;
  v_job public.jobs%rowtype;
  v_paid boolean;
  v_refund text;
begin
  if auth.uid() is null then
    raise exception 'Not authenticated';
  end if;

  select * into v_booking from public.bookings where id = p_booking_id for update;
  if not found then
    raise exception 'Booking not found';
  end if;
  if v_booking.diner_id is distinct from auth.uid() and not public.is_admin() then
    raise exception 'Only the diner can cancel this booking';
  end if;
  if v_booking.status in ('completed', 'cancelled', 'cannot_fulfil', 'no_show', 'disputed', 'expired') then
    raise exception 'This booking can no longer be cancelled';
  end if;
  if v_booking.status in ('ready_for_handoff', 'handoff_pending', 'runner_seated') then
    raise exception 'Cancel is closed after the restaurant is ready. Open a dispute if needed.';
  end if;

  select * into v_job from public.jobs where booking_id = p_booking_id for update;

  v_paid := exists (
    select 1 from public.transactions
    where booking_id = p_booking_id and type = 'diner_payment' and status = 'succeeded'
  );
  v_refund := case when v_paid then 'pending' else 'not_applicable' end;

  if v_job.id is not null and v_job.status not in ('completed', 'cancelled', 'cannot_fulfil', 'disputed', 'expired') then
    update public.jobs
    set status = 'cancelled'
    where id = v_job.id;

    if v_job.runner_id is not null and v_job.checked_in_at is not null then
      if not exists (
        select 1 from public.transactions
        where job_id = v_job.id and type = 'runner_payout'
      ) then
        insert into public.transactions (booking_id, job_id, type, amount, status, ledger_kind)
        values (
          p_booking_id, v_job.id, 'runner_payout',
          coalesce(v_job.quoted_payout, v_job.payout_amount, 10),
          'pending', 'payable'
        );
      end if;
    end if;
  end if;

  update public.bookings
  set status = 'cancelled',
      cancel_reason = coalesce(p_reason, 'diner_cancelled'),
      cancelled_at = now(),
      refund_status = v_refund
  where id = p_booking_id;

  perform public.notify_booking_parties(
    v_booking, 'Booking cancelled', 'This Table Relay booking was cancelled.'
  );
  perform public.log_booking_event(
    p_booking_id, 'booking_cancelled', v_booking.status, 'cancelled', v_job.id,
    jsonb_build_object('reason', p_reason, 'refund_status', v_refund)
  );

  return jsonb_build_object(
    'booking_id', p_booking_id,
    'status', 'cancelled',
    'refund_status', v_refund
  );
end;
$$;

create or replace function public.release_job(
  p_job_id uuid,
  p_reason text default null
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_job public.jobs%rowtype;
  v_booking public.bookings%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Not authenticated';
  end if;

  select * into v_job from public.jobs where id = p_job_id for update;
  if not found or v_job.runner_id is distinct from auth.uid() then
    raise exception 'Job not found';
  end if;
  if v_job.status is distinct from 'accepted' then
    raise exception 'A job can be released only before check-in';
  end if;

  select * into v_booking from public.bookings where id = v_job.booking_id for update;

  update public.jobs
  set runner_id = null,
      status = 'available',
      accepted_at = null,
      arrival_sla_at = null
  where id = p_job_id;

  update public.bookings
  set status = 'matching'
  where id = v_booking.id;

  perform public.notify_user(
    v_booking.diner_id, v_booking.id,
    'Runner released the job',
    'A new runner will be matched for this booking.'
  );
  perform public.log_booking_event(
    v_booking.id, 'job_released', v_booking.status, 'matching', p_job_id,
    jsonb_build_object('reason', p_reason)
  );

  return jsonb_build_object('job_id', p_job_id, 'status', 'available');
end;
$$;

create or replace function public.report_restaurant_refusal(
  p_job_id uuid,
  p_notes text default null
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_job public.jobs%rowtype;
  v_booking public.bookings%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Not authenticated';
  end if;

  select * into v_job from public.jobs where id = p_job_id for update;
  if not found or v_job.runner_id is distinct from auth.uid() then
    raise exception 'Job not found';
  end if;
  if v_job.status not in ('checked_in', 'seated', 'restaurant_acknowledged') then
    raise exception 'Check in before reporting a restaurant refusal';
  end if;

  select * into v_booking from public.bookings where id = v_job.booking_id for update;

  update public.jobs set status = 'cannot_fulfil' where id = p_job_id;
  update public.bookings
  set status = 'cannot_fulfil',
      cancel_reason = coalesce(p_notes, 'restaurant_refused'),
      cancelled_at = now(),
      refund_status = case
        when exists (
          select 1 from public.transactions
          where booking_id = v_booking.id and type = 'diner_payment' and status = 'succeeded'
        ) then 'pending'
        else 'not_applicable'
      end
  where id = v_booking.id;

  insert into public.restaurant_confirmations (booking_id, actor_id, outcome, notes)
  values (v_booking.id, auth.uid(), 'cannot_fulfil', p_notes);

  if not exists (
    select 1 from public.transactions
    where job_id = p_job_id and type = 'runner_payout'
  ) then
    insert into public.transactions (booking_id, job_id, type, amount, status, ledger_kind)
    values (
      v_booking.id, p_job_id, 'runner_payout',
      coalesce(v_job.quoted_payout, v_job.payout_amount, 10),
      'pending', 'payable'
    );
  end if;

  perform public.notify_user(
    v_booking.diner_id, v_booking.id,
    'Restaurant refused the request',
    'The runner reported that the restaurant could not proceed.'
  );
  perform public.log_booking_event(
    v_booking.id, 'restaurant_refused', v_booking.status, 'cannot_fulfil', p_job_id,
    jsonb_build_object('notes', p_notes)
  );

  return jsonb_build_object(
    'job_id', p_job_id,
    'status', 'cannot_fulfil',
    'refund_status', (select refund_status from public.bookings where id = v_booking.id)
  );
end;
$$;

create or replace function public.mark_diner_no_show(
  p_job_id uuid
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_job public.jobs%rowtype;
  v_booking public.bookings%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Not authenticated';
  end if;

  select * into v_job from public.jobs where id = p_job_id for update;
  if not found or (v_job.runner_id is distinct from auth.uid() and not public.is_admin()) then
    raise exception 'Job not found';
  end if;
  if v_job.status not in ('ordered', 'ready_for_handoff') then
    raise exception 'No-show can be recorded only after the booking is ready';
  end if;
  if v_job.ordered_at is null or v_job.ordered_at > now() - interval '20 minutes' then
    raise exception 'Wait until the 20-minute handoff window has passed';
  end if;

  select * into v_booking from public.bookings where id = v_job.booking_id for update;

  update public.jobs
  set status = 'completed',
      handoff_consumed_at = coalesce(handoff_consumed_at, now())
  where id = p_job_id;

  update public.bookings
  set status = 'no_show',
      no_show_at = now(),
      refund_status = case
        when exists (
          select 1 from public.transactions
          where booking_id = v_booking.id and type = 'diner_payment' and status = 'succeeded'
        ) then 'pending'
        else 'not_applicable'
      end
  where id = v_booking.id;

  if not exists (
    select 1 from public.transactions
    where job_id = p_job_id and type = 'runner_payout'
  ) then
    insert into public.transactions (booking_id, job_id, type, amount, status, ledger_kind)
    values (
      v_booking.id, p_job_id, 'runner_payout',
      coalesce(v_job.quoted_payout, v_job.payout_amount, 10),
      'pending', 'payable'
    );
  end if;

  perform public.notify_user(
    v_booking.diner_id, v_booking.id,
    'Marked as no-show',
    'The handoff window closed before arrival was confirmed.'
  );
  perform public.log_booking_event(
    v_booking.id, 'diner_no_show', v_booking.status, 'no_show', p_job_id, '{}'::jsonb
  );

  return jsonb_build_object(
    'job_id', p_job_id,
    'status', 'no_show',
    'refund_status', (select refund_status from public.bookings where id = v_booking.id)
  );
end;
$$;

create or replace function public.open_dispute(
  p_booking_id uuid,
  p_reason text
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_booking public.bookings%rowtype;
  v_job public.jobs%rowtype;
  v_dispute_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Not authenticated';
  end if;
  if p_reason is null or length(trim(p_reason)) < 4 then
    raise exception 'Please describe the dispute';
  end if;

  select * into v_booking from public.bookings where id = p_booking_id for update;
  if not found then
    raise exception 'Booking not found';
  end if;

  select * into v_job from public.jobs where booking_id = p_booking_id for update;
  if v_booking.diner_id is distinct from auth.uid()
     and (v_job.runner_id is distinct from auth.uid())
     and not public.is_admin() then
    raise exception 'Not allowed to dispute this booking';
  end if;
  if v_booking.status in ('pending_payment', 'cancelled', 'expired', 'disputed') then
    raise exception 'This booking cannot be disputed';
  end if;

  insert into public.disputes (booking_id, job_id, opened_by, reason)
  values (p_booking_id, v_job.id, auth.uid(), trim(p_reason))
  returning id into v_dispute_id;

  update public.bookings set status = 'disputed' where id = p_booking_id;
  if v_job.id is not null then
    update public.jobs set status = 'disputed' where id = v_job.id;
  end if;

  perform public.notify_booking_parties(
    v_booking, 'Dispute opened', 'Payout stays pending until operations reviews this booking.'
  );
  perform public.log_booking_event(
    p_booking_id, 'dispute_opened', v_booking.status, 'disputed', v_job.id,
    jsonb_build_object('reason', p_reason)
  );

  return jsonb_build_object('dispute_id', v_dispute_id, 'status', 'disputed');
end;
$$;

create or replace function public.resolve_dispute(
  p_dispute_id uuid,
  p_outcome text,
  p_notes text default null
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_dispute public.disputes%rowtype;
  v_booking public.bookings%rowtype;
begin
  if not public.is_admin() then
    raise exception 'Only operations can resolve disputes';
  end if;
  if p_outcome not in ('resolved_diner', 'resolved_runner', 'resolved_split') then
    raise exception 'Unknown dispute outcome';
  end if;

  select * into v_dispute from public.disputes where id = p_dispute_id for update;
  if not found or v_dispute.status is distinct from 'open' then
    raise exception 'Dispute is not open';
  end if;

  select * into v_booking from public.bookings where id = v_dispute.booking_id for update;

  update public.disputes
  set status = p_outcome,
      resolution_notes = p_notes,
      resolved_at = now()
  where id = p_dispute_id;

  if p_outcome = 'resolved_diner' then
    update public.bookings
    set status = 'cancelled',
        refund_status = 'pending',
        cancelled_at = now()
    where id = v_booking.id;
  else
    update public.bookings set status = 'completed' where id = v_booking.id;
    if v_dispute.job_id is not null then
      update public.jobs set status = 'completed' where id = v_dispute.job_id;
    end if;
  end if;

  perform public.notify_booking_parties(
    v_booking, 'Dispute resolved', coalesce(p_notes, 'Operations closed this dispute.')
  );
  perform public.log_booking_event(
    v_booking.id, 'dispute_resolved', 'disputed',
    case when p_outcome = 'resolved_diner' then 'cancelled' else 'completed' end,
    v_dispute.job_id,
    jsonb_build_object('outcome', p_outcome)
  );

  return jsonb_build_object('dispute_id', p_dispute_id, 'status', p_outcome);
end;
$$;

create or replace function public.mark_notification_read(
  p_notification_id uuid
) returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.notifications
  set read_at = now()
  where id = p_notification_id
    and user_id = auth.uid();
end;
$$;

create or replace function public.mark_refund_result(
  p_booking_id uuid,
  p_refund_status text,
  p_provider_ref text default null,
  p_amount numeric default null
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_booking public.bookings%rowtype;
begin
  if p_refund_status not in ('refunded', 'failed') then
    raise exception 'Unknown refund status';
  end if;

  select * into v_booking from public.bookings where id = p_booking_id for update;
  if not found then
    raise exception 'Booking not found';
  end if;
  if v_booking.refund_status = 'refunded' and p_refund_status = 'refunded' then
    return jsonb_build_object('booking_id', p_booking_id, 'refund_status', 'refunded', 'duplicate', true);
  end if;

  update public.bookings
  set refund_status = p_refund_status
  where id = p_booking_id;

  if p_refund_status = 'refunded' then
    if not exists (
      select 1 from public.transactions
      where booking_id = p_booking_id and type = 'refund'
    ) then
      insert into public.transactions (
        booking_id, job_id, type, amount, status, provider_ref, ledger_kind
      ) values (
        p_booking_id, null, 'refund',
        coalesce(p_amount, v_booking.convenience_fee + v_booking.booking_fee + v_booking.food_deposit),
        'refunded', p_provider_ref, 'processor_collected'
      );
    end if;
    update public.transactions
    set status = 'refunded'
    where booking_id = p_booking_id
      and type = 'diner_payment';
  end if;

  perform public.log_booking_event(
    p_booking_id, 'refund_updated', v_booking.status, v_booking.status, null,
    jsonb_build_object('refund_status', p_refund_status, 'provider_ref', p_provider_ref)
  );

  return jsonb_build_object('booking_id', p_booking_id, 'refund_status', p_refund_status);
end;
$$;

-- Notify on payment using the existing paid transition by wrapping is unnecessary;
-- payment function already logs events. Add diner notice after matching/awaiting.
create or replace function public.notify_after_payment()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if old.status = 'pending_payment' and new.status is distinct from old.status then
    perform public.notify_user(
      new.diner_id,
      new.id,
      case
        when new.status = 'awaiting_restaurant' then 'Waiting for restaurant confirmation'
        else 'Payment recorded'
      end,
      case
        when new.status = 'awaiting_restaurant' then 'Operations will confirm this request with the restaurant.'
        else 'Your Table Relay booking is moving to matching.'
      end
    );
  elsif new.status = 'ready_for_handoff' and old.status is distinct from new.status then
    perform public.notify_user(
      new.diner_id, new.id,
      'Ready for handoff',
      'Head to the restaurant and complete the approved handoff.'
    );
  elsif new.status = 'runner_assigned' and old.status is distinct from new.status then
    perform public.notify_user(
      new.diner_id, new.id,
      'Runner assigned',
      'A runner accepted your request and is heading to the restaurant.'
    );
  end if;
  return new;
end;
$$;

drop trigger if exists bookings_notify_status on public.bookings;
create trigger bookings_notify_status
after update of status on public.bookings
for each row execute function public.notify_after_payment();

grant execute on function public.is_admin() to authenticated;
grant execute on function public.confirm_restaurant_booking(uuid, text, text) to authenticated;
grant execute on function public.cancel_booking(uuid, text) to authenticated;
grant execute on function public.release_job(uuid, text) to authenticated;
grant execute on function public.report_restaurant_refusal(uuid, text) to authenticated;
grant execute on function public.mark_diner_no_show(uuid) to authenticated;
grant execute on function public.open_dispute(uuid, text) to authenticated;
grant execute on function public.resolve_dispute(uuid, text, text) to authenticated;
grant execute on function public.mark_notification_read(uuid) to authenticated;

revoke all on function public.mark_refund_result(uuid, text, text, numeric) from public, anon, authenticated;
grant execute on function public.mark_refund_result(uuid, text, text, numeric) to service_role;
revoke all on function public.notify_user(uuid, uuid, text, text) from public, anon, authenticated;
revoke all on function public.notify_booking_parties(public.bookings, text, text) from public, anon, authenticated;

notify pgrst, 'reload schema';
