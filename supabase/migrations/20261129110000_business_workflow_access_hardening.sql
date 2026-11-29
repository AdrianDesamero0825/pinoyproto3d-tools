-- Remove legacy quotation policies whose true predicates bypass role checks.
drop policy if exists quotations_update_admin on public.quotations;
drop policy if exists quotations_delete_admin on public.quotations;

-- Business records are available only after sign-in; RLS still enforces member roles.
revoke all on table
  public.projects,
  public.customer_trackers,
  public.quotations,
  public.payments,
  public.audit_events,
  public.team_members
from public, anon;

-- TRUNCATE bypasses row-level policies and is not needed by browser clients.
revoke truncate, references, trigger on table
  public.projects,
  public.customer_trackers,
  public.quotations,
  public.payments,
  public.audit_events,
  public.team_members
from authenticated;

-- Expose only the workflow RPCs used by the signed-in site.
revoke all on function public.create_quotation_workflow(jsonb, numeric, uuid) from public, anon, authenticated;
grant execute on function public.create_quotation_workflow(jsonb, numeric, uuid) to authenticated;

revoke all on function public.record_customer_payment(uuid, numeric, text, date, text, text, text, uuid) from public, anon, authenticated;
grant execute on function public.record_customer_payment(uuid, numeric, text, date, text, text, text, uuid) to authenticated;

-- The former quotation sync RPC is unused by the site and can mutate existing quotes.
revoke all on function public.sync_quotation_workflow(uuid, text, text, numeric, uuid) from public, anon, authenticated;

-- Membership predicates are called by RLS and authenticated workflow code.
revoke all on function public.is_business_member() from public, anon;
revoke all on function public.is_business_admin() from public, anon;
revoke all on function public.is_business_operator() from public, anon;
grant execute on function public.is_business_member() to authenticated;
grant execute on function public.is_business_admin() to authenticated;
grant execute on function public.is_business_operator() to authenticated;

-- Trigger functions are not API RPCs; keep their direct execution private.
revoke all on function public.set_business_actor_fields() from public, anon, authenticated;
revoke all on function public.write_business_audit_event() from public, anon, authenticated;
revoke all on function public.set_business_updated_at() from public, anon, authenticated;

alter function public.is_business_member() set search_path = public, pg_temp;
alter function public.is_business_admin() set search_path = public, pg_temp;
alter function public.is_business_operator() set search_path = public, pg_temp;
alter function public.set_business_actor_fields() set search_path = public, pg_temp;
alter function public.write_business_audit_event() set search_path = public, pg_temp;
alter function public.set_business_updated_at() set search_path = public, pg_temp;
alter function public.create_quotation_workflow(jsonb, numeric, uuid) set search_path = public, pg_temp;

notify pgrst, 'reload schema';
