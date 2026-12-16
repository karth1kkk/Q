-- security_invoker views still require SELECT on public.jobs, which would
-- expose handoff_token. Run this view as owner and enforce the same read rules.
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
   or exists (
     select 1
     from public.bookings b
     where b.id = j.booking_id
       and b.diner_id = auth.uid()
   );

revoke all on public.jobs_client from public, anon;
grant select on public.jobs_client to authenticated;
revoke select on public.jobs from anon, authenticated;

notify pgrst, 'reload schema';
