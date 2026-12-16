-- Phase 4: internal administration for restaurants, runners, live bookings,
-- refunds, disputes, and payout reconciliation. Additive. Prices unchanged.

drop policy if exists "users_admin_read" on public.users;
create policy "users_admin_read" on public.users
for select using (public.is_admin());

drop policy if exists "runner_profiles_admin_read" on public.runner_profiles;
create policy "runner_profiles_admin_read" on public.runner_profiles
for select using (public.is_admin());

drop policy if exists "transactions_admin_read" on public.transactions;
create policy "transactions_admin_read" on public.transactions
for select using (public.is_admin());

drop policy if exists "booking_events_admin_read" on public.booking_events;
create policy "booking_events_admin_read" on public.booking_events
for select using (public.is_admin());

drop view if exists public.jobs_client;

create view public.jobs_client
with (security_barrier = true) as
select
  j.id,
  j.booking_id,
  j.runner_id,
  j.accepted_at,
  j.checked_in_at,
  j.seated_at,
  j.ordered_at,
  j.receipt_photo_url,
  j.handoff_confirmed_at,
  j.payout_amount,
  j.commission_amount,
  j.status,
  j.service_type,
  j.quoted_payout,
  j.arrival_sla_at,
  j.handoff_token_expires_at,
  j.handoff_consumed_at
from public.jobs j
where j.status = 'available'
   or j.runner_id = auth.uid()
   or public.is_admin()
   or exists (
     select 1
     from public.bookings b
     where b.id = j.booking_id
       and b.diner_id = auth.uid()
   );

revoke all on public.jobs_client from public, anon;
grant select on public.jobs_client to authenticated;
revoke select on public.jobs from anon, authenticated;

create or replace function public.admin_update_restaurant(
  p_restaurant_id uuid,
  p_is_active boolean default null,
  p_accepting_requests boolean default null,
  p_queue_relay_enabled boolean default null,
  p_preorder_enabled boolean default null,
  p_runner_allowed boolean default null,
  p_confirmation_required boolean default null,
  p_paused_reason text default null,
  p_handoff_procedure text default null,
  p_record_consent boolean default false
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_restaurant public.restaurants%rowtype;
begin
  if not public.is_admin() then
    raise exception 'Only operations can manage restaurants';
  end if;

  select * into v_restaurant from public.restaurants where id = p_restaurant_id for update;
  if not found then
    raise exception 'Restaurant not found';
  end if;

  update public.restaurants
  set
    is_active = coalesce(p_is_active, is_active),
    accepting_requests = coalesce(p_accepting_requests, accepting_requests),
    queue_relay_enabled = coalesce(p_queue_relay_enabled, queue_relay_enabled),
    preorder_enabled = coalesce(p_preorder_enabled, preorder_enabled),
    runner_allowed = coalesce(p_runner_allowed, runner_allowed),
    confirmation_required = coalesce(p_confirmation_required, confirmation_required),
    paused_reason = case
      when p_accepting_requests is true then null
      when p_paused_reason is not null then p_paused_reason
      else paused_reason
    end,
    handoff_procedure = coalesce(p_handoff_procedure, handoff_procedure),
    consent_signed_at = case
      when p_record_consent then coalesce(consent_signed_at, now())
      else consent_signed_at
    end
  where id = p_restaurant_id
  returning * into v_restaurant;

  return jsonb_build_object(
    'restaurant_id', v_restaurant.id,
    'is_active', v_restaurant.is_active,
    'accepting_requests', v_restaurant.accepting_requests,
    'consent_signed_at', v_restaurant.consent_signed_at
  );
end;
$$;

create or replace function public.admin_set_runner_verification(
  p_user_id uuid,
  p_verified boolean
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception 'Only operations can verify runners';
  end if;

  update public.runner_profiles
  set ic_verified = p_verified
  where user_id = p_user_id;

  if not found then
    raise exception 'Runner profile not found';
  end if;

  return jsonb_build_object('user_id', p_user_id, 'ic_verified', p_verified);
end;
$$;

create or replace function public.admin_set_runner_active(
  p_user_id uuid,
  p_active boolean
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception 'Only operations can change runner access';
  end if;

  update public.runner_profiles
  set is_active = p_active
  where user_id = p_user_id;

  if not found then
    raise exception 'Runner profile not found';
  end if;

  return jsonb_build_object('user_id', p_user_id, 'is_active', p_active);
end;
$$;

create or replace function public.admin_reconcile_payout(
  p_transaction_id uuid
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_tx public.transactions%rowtype;
begin
  if not public.is_admin() then
    raise exception 'Only operations can reconcile payouts';
  end if;

  select * into v_tx from public.transactions where id = p_transaction_id for update;
  if not found then
    raise exception 'Transaction not found';
  end if;
  if v_tx.type is distinct from 'runner_payout' then
    raise exception 'Only runner payouts can be reconciled here';
  end if;
  if v_tx.status is distinct from 'pending' then
    return jsonb_build_object(
      'transaction_id', v_tx.id,
      'status', v_tx.status,
      'ledger_kind', v_tx.ledger_kind,
      'duplicate', true
    );
  end if;

  update public.transactions
  set status = 'succeeded',
      ledger_kind = 'transferred'
  where id = p_transaction_id
  returning * into v_tx;

  if v_tx.booking_id is not null then
    perform public.log_booking_event(
      v_tx.booking_id, 'payout_reconciled', null, null, v_tx.job_id,
      jsonb_build_object('transaction_id', v_tx.id, 'amount', v_tx.amount)
    );
  end if;

  return jsonb_build_object(
    'transaction_id', v_tx.id,
    'status', v_tx.status,
    'ledger_kind', v_tx.ledger_kind
  );
end;
$$;

revoke all on function public.admin_update_restaurant(uuid, boolean, boolean, boolean, boolean, boolean, boolean, text, text, boolean) from public, anon;
revoke all on function public.admin_set_runner_verification(uuid, boolean) from public, anon;
revoke all on function public.admin_set_runner_active(uuid, boolean) from public, anon;
revoke all on function public.admin_reconcile_payout(uuid) from public, anon;

grant execute on function public.admin_update_restaurant(uuid, boolean, boolean, boolean, boolean, boolean, boolean, text, text, boolean) to authenticated;
grant execute on function public.admin_set_runner_verification(uuid, boolean) to authenticated;
grant execute on function public.admin_set_runner_active(uuid, boolean) to authenticated;
grant execute on function public.admin_reconcile_payout(uuid) to authenticated;

notify pgrst, 'reload schema';
