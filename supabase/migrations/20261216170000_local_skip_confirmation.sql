-- Local testing helper: service role can confirm a waiting booking without
-- an operations login. Clients cannot execute this function.

create or replace function public.skip_restaurant_confirmation(
  p_booking_id uuid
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
  select * into v_booking from public.bookings where id = p_booking_id for update;
  if not found then
    raise exception 'Booking not found';
  end if;
  if v_booking.status is distinct from 'awaiting_restaurant' then
    return jsonb_build_object(
      'booking_id', v_booking.id,
      'status', v_booking.status,
      'skipped', false
    );
  end if;

  select * into v_restaurant from public.restaurants where id = v_booking.restaurant_id;
  v_needs_runner := public.booking_needs_runner(v_booking, v_restaurant);
  v_next := case when v_needs_runner then 'matching' else 'ready_for_handoff' end;

  insert into public.restaurant_confirmations (booking_id, actor_id, outcome, notes)
  values (p_booking_id, null, 'confirmed', 'Local test skip of restaurant confirmation');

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
    'Local testing skipped restaurant confirmation.'
  );
  perform public.log_booking_event(
    p_booking_id, 'restaurant_confirmation', 'awaiting_restaurant', v_next, v_job_id,
    jsonb_build_object('outcome', 'confirmed', 'notes', 'local_test_skip')
  );

  return jsonb_build_object(
    'booking_id', p_booking_id,
    'job_id', v_job_id,
    'status', v_next,
    'skipped', true
  );
end;
$$;

revoke all on function public.skip_restaurant_confirmation(uuid) from public, anon, authenticated;
grant execute on function public.skip_restaurant_confirmation(uuid) to service_role;

notify pgrst, 'reload schema';
