create or replace function public.update_quotation_identity(
  p_quotation_id uuid,
  p_customer_name text,
  p_project_name text,
  p_quotation_date date
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  quotation_record public.quotations%rowtype;
  tracker_record public.customer_trackers%rowtype;
  candidate_tracker public.customer_trackers%rowtype;
  tracker_match_count integer := 0;
  target_tracker_id uuid;
  target_project_id uuid;
  identity_result jsonb;
  customer_name_value text := nullif(trim(p_customer_name), '');
  project_name_value text := nullif(trim(p_project_name), '');
begin
  if auth.uid() is null or not public.is_business_admin() then
    raise exception 'Only active business admins can update quotation identity';
  end if;

  if customer_name_value is null or project_name_value is null then
    raise exception 'Customer and project names are required';
  end if;

  select *
  into quotation_record
  from public.quotations
  where id = p_quotation_id
  for update;

  if not found then
    raise exception 'Quotation not found';
  end if;

  if quotation_record.tracker_id is not null then
    target_tracker_id := quotation_record.tracker_id;
  else
    for candidate_tracker in
      select *
      from public.customer_trackers
      where customer_key = lower(regexp_replace(trim(customer_name_value), '\s+', ' ', 'g'))
        and project_key = lower(regexp_replace(trim(project_name_value), '\s+', ' ', 'g'))
      order by created_at desc
      for update
    loop
      tracker_match_count := tracker_match_count + 1;
      if tracker_match_count > 1 then
        raise exception 'Multiple Customer trackers match these quotation labels. Resolve the duplicate trackers first.';
      end if;
      target_tracker_id := candidate_tracker.id;
    end loop;

    if target_tracker_id is null then
      raise exception 'No Customer tracker is linked to this quotation or matches the new labels. Create or rename the tracker first.';
    end if;
  end if;

  select *
  into tracker_record
  from public.customer_trackers
  where id = target_tracker_id
  for update;

  if not found then
    raise exception 'The quotation tracker no longer exists';
  end if;

  if tracker_record.project_id is null then
    raise exception 'The linked tracker has no project identity. Reconcile it before updating this quotation.';
  end if;

  target_project_id := tracker_record.project_id;

  if quotation_record.project_id is distinct from target_project_id then
    if exists (
      select 1
      from public.payments
      where quotation_id = quotation_record.id
    ) then
      raise exception 'This quotation has payment history and cannot be moved between project identities.';
    end if;

    if quotation_record.supersedes_id is not null
       and not exists (
         select 1
         from public.quotations parent
         where parent.id = quotation_record.supersedes_id
           and parent.project_id = target_project_id
       ) then
      raise exception 'This quotation belongs to a revision chain in another project. Reconcile the revision history before updating it.';
    end if;

    if exists (
      select 1
      from public.quotations child
      where child.supersedes_id = quotation_record.id
        and child.project_id is distinct from target_project_id
    ) then
      raise exception 'A later quotation revision belongs to another project. Reconcile the revision history before updating this quotation.';
    end if;

    if exists (
      select 1
      from public.quotations sibling
      where sibling.project_id = target_project_id
        and sibling.revision_number = quotation_record.revision_number
        and sibling.id <> quotation_record.id
    ) then
      raise exception 'The destination project already has this revision number. Reconcile quotation revisions before updating.';
    end if;

    update public.quotations
    set project_id = target_project_id
    where id = quotation_record.id;
  end if;

  identity_result := public.rename_customer_tracker_project(
    target_tracker_id,
    customer_name_value,
    project_name_value
  );
  target_project_id := nullif(identity_result ->> 'project_id', '')::uuid;

  if target_project_id is null then
    raise exception 'The linked project identity could not be confirmed';
  end if;

  update public.quotations
  set customer_name = customer_name_value,
      project_name = project_name_value,
      quotation_date = p_quotation_date,
      project_id = target_project_id,
      tracker_id = target_tracker_id,
      updated_at = now()
  where id = quotation_record.id
  returning * into quotation_record;

  return jsonb_build_object(
    'quotation_id', quotation_record.id,
    'tracker_id', quotation_record.tracker_id,
    'project_id', quotation_record.project_id
  );
end;
$$;

revoke all on function public.update_quotation_identity(uuid, text, text, date)
  from public, anon, authenticated;
grant execute on function public.update_quotation_identity(uuid, text, text, date)
  to authenticated;

notify pgrst, 'reload schema';
