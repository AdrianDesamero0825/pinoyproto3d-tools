alter table public.customer_trackers
  add column if not exists archived_at timestamptz,
  add column if not exists archive_reason text,
  add column if not exists production_checklist jsonb not null default '[]'::jsonb,
  add column if not exists delivery_method text,
  add column if not exists delivery_reference text;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conname = 'customer_trackers_archive_state_valid'
      and conrelid = 'public.customer_trackers'::regclass
  ) then
    alter table public.customer_trackers
      add constraint customer_trackers_archive_state_valid
      check (
        (archived_at is null and archive_reason is null)
        or (
          archived_at is not null
          and archive_reason is not null
          and length(btrim(archive_reason)) between 1 and 500
        )
      );
  end if;

  if not exists (
    select 1
    from pg_constraint
    where conname = 'customer_trackers_production_checklist_array'
      and conrelid = 'public.customer_trackers'::regclass
  ) then
    alter table public.customer_trackers
      add constraint customer_trackers_production_checklist_array
      check (
        case
          when jsonb_typeof(production_checklist) = 'array'
            then jsonb_array_length(production_checklist) <= 100
          else false
        end
      );
  end if;

  if not exists (
    select 1
    from pg_constraint
    where conname = 'customer_trackers_delivery_fields_length'
      and conrelid = 'public.customer_trackers'::regclass
  ) then
    alter table public.customer_trackers
      add constraint customer_trackers_delivery_fields_length
      check (
        (delivery_method is null or length(delivery_method) <= 80)
        and (delivery_reference is null or length(delivery_reference) <= 160)
      );
  end if;
end
$$;

create index if not exists customer_trackers_active_target_date_idx
  on public.customer_trackers(target_date, created_at desc)
  where archived_at is null;

comment on column public.customer_trackers.archived_at is
  'When set, the tracker is hidden from active project views but its history is retained.';

comment on column public.customer_trackers.archive_reason is
  'Required explanation for archiving a tracker; cleared when the tracker is restored.';

comment on column public.customer_trackers.production_checklist is
  'JSON array of production tasks; the Customer Tracker UI stores each task ID, label, and completion state.';

notify pgrst, 'reload schema';
