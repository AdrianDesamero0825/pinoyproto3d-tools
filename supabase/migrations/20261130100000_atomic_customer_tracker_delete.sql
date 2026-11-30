create or replace function public.delete_customer_tracker(p_tracker_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is null or not public.is_business_admin() then
    raise exception 'Only active business admins can delete customer trackers';
  end if;

  perform 1
  from public.customer_trackers
  where id = p_tracker_id
  for update;

  if not found then
    raise exception 'Customer tracker not found';
  end if;

  if exists (
    select 1
    from public.payments
    where source_tracker_id = p_tracker_id
  ) then
    raise exception 'This tracker has payment history and cannot be deleted. No changes were made.';
  end if;

  update public.quotations
  set tracker_id = null
  where tracker_id = p_tracker_id;

  delete from public.customer_trackers
  where id = p_tracker_id;
end;
$$;

revoke all on function public.delete_customer_tracker(uuid) from public, anon, authenticated;
grant execute on function public.delete_customer_tracker(uuid) to authenticated;

notify pgrst, 'reload schema';
