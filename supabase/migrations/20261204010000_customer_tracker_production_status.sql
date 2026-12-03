alter table public.customer_trackers
  add column if not exists production_status text not null default 'Pending';

update public.customer_trackers
set production_status = case
  when stage = 'In production' then 'In production'
  when stage in ('For delivery', 'Completed') then 'Completed'
  else 'Pending'
end
where production_status = 'Pending'
  and stage in ('In production', 'For delivery', 'Completed');

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conname = 'customer_trackers_production_status_valid'
      and conrelid = 'public.customer_trackers'::regclass
  ) then
    alter table public.customer_trackers
      add constraint customer_trackers_production_status_valid
      check (production_status in ('Pending', 'In production', 'Completed'));
  end if;
end
$$;

comment on column public.customer_trackers.production_status is
  'Production sub-status kept separate from the customer tracker lifecycle stage.';

notify pgrst, 'reload schema';
