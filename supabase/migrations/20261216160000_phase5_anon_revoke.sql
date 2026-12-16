-- Phase 5: anonymous clients should not execute signed-in RPCs.
-- Function bodies already require auth.uid(); this is defense in depth.
-- Additive. Prices unchanged.

revoke all on function public.accept_job(uuid, numeric, numeric) from public, anon;
revoke all on function public.cancel_booking(uuid, text) from public, anon;
revoke all on function public.confirm_handoff(uuid, uuid) from public, anon;
revoke all on function public.confirm_restaurant_booking(uuid, text, text) from public, anon;
revoke all on function public.create_booking(uuid, integer, jsonb, timestamptz, timestamptz, text) from public, anon;
revoke all on function public.get_runner_handoff_token(uuid) from public, anon;
revoke all on function public.mark_checked_in(uuid, numeric, numeric) from public, anon;
revoke all on function public.mark_diner_no_show(uuid) from public, anon;
revoke all on function public.mark_food_ready(uuid, text) from public, anon;
revoke all on function public.mark_notification_read(uuid) from public, anon;
revoke all on function public.mark_seated(uuid) from public, anon;
revoke all on function public.open_dispute(uuid, text) from public, anon;
revoke all on function public.release_job(uuid, text) from public, anon;
revoke all on function public.report_restaurant_refusal(uuid, text) from public, anon;
revoke all on function public.resolve_dispute(uuid, text, text) from public, anon;
revoke all on function public.update_runner_location(numeric, numeric) from public, anon;
revoke all on function public.current_user_role() from public, anon;
revoke all on function public.is_admin() from public, anon;
revoke all on function public.runner_can_read_booking(uuid) from public, anon;

grant execute on function public.accept_job(uuid, numeric, numeric) to authenticated;
grant execute on function public.cancel_booking(uuid, text) to authenticated;
grant execute on function public.confirm_handoff(uuid, uuid) to authenticated;
grant execute on function public.confirm_restaurant_booking(uuid, text, text) to authenticated;
grant execute on function public.create_booking(uuid, integer, jsonb, timestamptz, timestamptz, text) to authenticated;
grant execute on function public.get_runner_handoff_token(uuid) to authenticated;
grant execute on function public.mark_checked_in(uuid, numeric, numeric) to authenticated;
grant execute on function public.mark_diner_no_show(uuid) to authenticated;
grant execute on function public.mark_food_ready(uuid, text) to authenticated;
grant execute on function public.mark_notification_read(uuid) to authenticated;
grant execute on function public.mark_seated(uuid) to authenticated;
grant execute on function public.open_dispute(uuid, text) to authenticated;
grant execute on function public.release_job(uuid, text) to authenticated;
grant execute on function public.report_restaurant_refusal(uuid, text) to authenticated;
grant execute on function public.resolve_dispute(uuid, text, text) to authenticated;
grant execute on function public.update_runner_location(numeric, numeric) to authenticated;
grant execute on function public.current_user_role() to authenticated;
grant execute on function public.is_admin() to authenticated;
grant execute on function public.runner_can_read_booking(uuid) to authenticated;

notify pgrst, 'reload schema';
