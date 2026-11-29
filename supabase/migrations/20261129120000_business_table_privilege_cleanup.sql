-- TRUNCATE bypasses row-level security; browser roles do not need these privileges.
revoke truncate, references, trigger on table
  public.projects,
  public.customer_trackers,
  public.quotations,
  public.payments,
  public.audit_events,
  public.team_members
from public, anon, authenticated;

notify pgrst, 'reload schema';
