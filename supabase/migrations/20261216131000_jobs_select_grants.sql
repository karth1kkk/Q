-- PostgREST requires table-level SELECT. Hide only the handoff secret.
grant select on public.jobs to authenticated;
revoke select (handoff_token) on public.jobs from anon, authenticated;

notify pgrst, 'reload schema';
