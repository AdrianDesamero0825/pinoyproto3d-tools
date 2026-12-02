create or replace function public.prevent_tracker_return_to_inquiry()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if new.stage = 'Inquiry' and old.stage is distinct from 'Inquiry' then
    raise exception 'A customer tracker cannot be moved back to Inquiry';
  end if;

  return new;
end;
$$;

revoke all on function public.prevent_tracker_return_to_inquiry() from public, anon, authenticated;

drop trigger if exists customer_trackers_prevent_return_to_inquiry on public.customer_trackers;
create trigger customer_trackers_prevent_return_to_inquiry
before update of stage on public.customer_trackers
for each row execute function public.prevent_tracker_return_to_inquiry();

notify pgrst, 'reload schema';
