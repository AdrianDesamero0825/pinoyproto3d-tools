create or replace function public.rename_customer_tracker_project(
  p_tracker_id uuid,
  p_customer_name text,
  p_project_name text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  tracker_record public.customer_trackers%rowtype;
  project_record public.projects%rowtype;
  target_project_id uuid;
  shared_tracker_id uuid;
  customer_name_value text := nullif(trim(p_customer_name), '');
  project_name_value text := nullif(trim(p_project_name), '');
begin
  if auth.uid() is null or not public.is_business_admin() then
    raise exception 'Only active business admins can rename customer tracker projects';
  end if;

  if customer_name_value is null or project_name_value is null then
    raise exception 'Customer and project names are required';
  end if;

  select *
  into tracker_record
  from public.customer_trackers
  where id = p_tracker_id
  for update;

  if not found then
    raise exception 'Customer tracker not found';
  end if;

  if tracker_record.project_id is not null
     and tracker_record.customer_name = customer_name_value
     and tracker_record.project_name = project_name_value then
    return jsonb_build_object(
      'tracker_id', tracker_record.id,
      'project_id', tracker_record.project_id
    );
  end if;

  if tracker_record.project_id is null then
    if exists (
      select 1
      from public.quotations
      where tracker_id = p_tracker_id
    ) or exists (
      select 1
      from public.payments
      where source_tracker_id = p_tracker_id
    ) then
      raise exception 'This tracker has linked records but no project identity. Reconcile its project link before renaming.';
    end if;

    insert into public.projects (customer_name, project_name)
    values (customer_name_value, project_name_value)
    on conflict (customer_key, project_key) do update
      set customer_name = excluded.customer_name,
          project_name = excluded.project_name
    returning * into project_record;
  else
    select *
    into project_record
    from public.projects
    where id = tracker_record.project_id
    for update;

    if not found then
      raise exception 'The tracker project identity is missing. Reconcile it before renaming.';
    end if;

    select id
    into shared_tracker_id
    from public.customer_trackers
    where project_id = tracker_record.project_id
      and id <> p_tracker_id
    limit 1
    for update;

    if found then
      raise exception 'This project identity is shared by another tracker. Resolve the shared trackers before renaming.';
    end if;

    if exists (
      select 1
      from public.quotations
      where tracker_id = p_tracker_id
        and project_id is distinct from tracker_record.project_id
    ) or exists (
      select 1
      from public.payments
      where source_tracker_id = p_tracker_id
        and project_id is distinct from tracker_record.project_id
    ) then
      raise exception 'Linked quotations or payment history already point to a different project identity. Reconcile those links before renaming.';
    end if;

    select id
    into target_project_id
    from public.projects
    where customer_key = lower(regexp_replace(trim(customer_name_value), '\s+', ' ', 'g'))
      and project_key = lower(regexp_replace(trim(project_name_value), '\s+', ' ', 'g'))
    for update;

    if found and target_project_id <> tracker_record.project_id then
      raise exception 'A different project already has that customer and project name. Resolve the project identities before renaming.';
    end if;

    begin
      update public.projects
      set customer_name = customer_name_value,
          project_name = project_name_value
      where id = tracker_record.project_id
      returning * into project_record;
    exception
      when unique_violation then
        raise exception 'A project with that customer and project name already exists. Resolve the project identities before renaming.';
    end;
  end if;

  -- Keep the project ID stable so quotation revisions and immutable payment entries remain attached.
  update public.customer_trackers
  set customer_name = customer_name_value,
      project_name = project_name_value,
      project_id = project_record.id,
      updated_at = now()
  where id = p_tracker_id
  returning * into tracker_record;

  return jsonb_build_object(
    'tracker_id', tracker_record.id,
    'project_id', tracker_record.project_id
  );
end;
$$;

revoke all on function public.rename_customer_tracker_project(uuid, text, text)
  from public, anon, authenticated;
grant execute on function public.rename_customer_tracker_project(uuid, text, text)
  to authenticated;

create or replace function public.prevent_tracker_project_reassignment_with_history()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.project_id is not distinct from old.project_id then
    return new;
  end if;

  if exists (
    select 1
    from public.quotations
    where tracker_id = old.id
  ) or exists (
    select 1
    from public.payments
    where source_tracker_id = old.id
  ) then
    raise exception 'Cannot change this tracker project link while it has linked quotations or payment history. Rename the existing project identity instead.';
  end if;

  return new;
end;
$$;

revoke all on function public.prevent_tracker_project_reassignment_with_history()
  from public, anon, authenticated;
drop trigger if exists customer_trackers_project_history_guard
  on public.customer_trackers;
create trigger customer_trackers_project_history_guard
before update of project_id on public.customer_trackers
for each row
execute function public.prevent_tracker_project_reassignment_with_history();

notify pgrst, 'reload schema';
