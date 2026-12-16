-- Hide handoff_token from the Data API. Clients read jobs through this view.
create or replace view public.jobs_client
with (security_invoker = true) as
select
  id,
  booking_id,
  runner_id,
  accepted_at,
  checked_in_at,
  seated_at,
  ordered_at,
  receipt_photo_url,
  handoff_confirmed_at,
  payout_amount,
  commission_amount,
  status,
  service_type,
  quoted_payout,
  arrival_sla_at,
  handoff_token_expires_at,
  handoff_consumed_at
from public.jobs;

revoke all on public.jobs_client from public, anon;
grant select on public.jobs_client to authenticated;

revoke select on public.jobs from anon, authenticated;

notify pgrst, 'reload schema';
