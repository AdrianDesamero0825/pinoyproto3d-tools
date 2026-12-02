create or replace function public.create_quotation_workflow(
  p_record jsonb,
  p_quoted_amount numeric,
  p_supersedes_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  input_record record;
  source_quote public.quotations%rowtype;
  saved_quotation public.quotations%rowtype;
  project_record public.projects%rowtype;
  tracker_record public.customer_trackers%rowtype;
  tracker_created boolean := false;
  next_revision integer;
  is_revision boolean := p_supersedes_id is not null;
  has_existing_quote boolean := false;
  quotation_status text := 'saved';
begin
  if auth.uid() is null or not public.is_business_operator() then
    raise exception 'Only active business operators can create quotations';
  end if;

  select *
  into input_record
  from jsonb_to_record(p_record) as record_input(
    quotation_number text,
    project_name text,
    quotation_year integer,
    quotation_date date,
    customer_name text,
    contact text,
    address text,
    bill_to text,
    ship_to text,
    business_name text,
    business_contact text,
    business_email text,
    items jsonb,
    terms jsonb,
    payments jsonb,
    images jsonb,
    updated_at timestamptz
  );

  if nullif(trim(input_record.quotation_number), '') is null
     or nullif(trim(input_record.customer_name), '') is null
     or nullif(trim(input_record.project_name), '') is null then
    raise exception 'Quotation number, customer name, and project name are required';
  end if;

  insert into public.projects (customer_name, project_name)
  values (trim(input_record.customer_name), trim(input_record.project_name))
  on conflict (customer_key, project_key) do update
    set customer_name = excluded.customer_name,
        project_name = excluded.project_name
  returning * into project_record;

  select exists (
    select 1
    from public.quotations existing_quote
    where existing_quote.project_id = project_record.id
  )
  into has_existing_quote;

  if is_revision then
    select *
    into source_quote
    from public.quotations
    where id = p_supersedes_id
    for update;

    if not found then
      raise exception 'The quotation to revise no longer exists';
    end if;

    if source_quote.status = 'superseded' then
      raise exception 'This quotation has already been replaced. Start from the latest quotation instead';
    end if;

    if source_quote.project_id is distinct from project_record.id
       or source_quote.tracker_id is null then
      raise exception 'A quotation revision must keep the original linked customer and project';
    end if;

    if exists (
      select 1
      from public.quotations newer_quote
      where newer_quote.project_id = source_quote.project_id
        and newer_quote.revision_number > source_quote.revision_number
    ) then
      raise exception 'This quotation is not the latest revision. Start from the latest quotation instead';
    end if;

    select *
    into tracker_record
    from public.customer_trackers
    where id = source_quote.tracker_id
    for update;

    if not found or tracker_record.project_id is distinct from project_record.id then
      raise exception 'The quotation and Customer Tracker project links do not match';
    end if;

    if source_quote.status <> 'pending_acceptance'
       and exists (
         select 1
         from public.quotations pending_quote
         where pending_quote.tracker_id = tracker_record.id
           and pending_quote.status = 'pending_acceptance'
       ) then
      raise exception 'A quotation revision is already pending. Continue from that revision or accept it before creating another';
    end if;

    quotation_status := 'pending_acceptance';
  else
    select *
    into tracker_record
    from public.customer_trackers
    where customer_key = project_record.customer_key
      and project_key = project_record.project_key
    order by created_at desc
    limit 1
    for update;

    if tracker_record.id is null then
      insert into public.customer_trackers (
        customer_name,
        project_name,
        project_id,
        stage,
        quoted_amount,
        paid_amount,
        updated_at
      )
      values (
        trim(input_record.customer_name),
        trim(input_record.project_name),
        project_record.id,
        'Quotation Sent',
        p_quoted_amount,
        0,
        now()
      )
      returning * into tracker_record;
      tracker_created := true;
    else
      update public.customer_trackers
      set project_id = project_record.id,
          quoted_amount = case
            when not has_existing_quote and tracker_record.stage in ('Inquiry', 'Quotation Sent') then p_quoted_amount
            else quoted_amount
          end,
          stage = case
            when not has_existing_quote and tracker_record.stage in ('Inquiry', 'Quotation Sent') then 'Quotation Sent'
            else stage
          end,
          updated_at = now()
      where id = tracker_record.id
      returning * into tracker_record;
    end if;
  end if;

  select coalesce(max(revision_number), 0) + 1
  into next_revision
  from public.quotations
  where project_id = project_record.id;

  insert into public.quotations (
    quotation_number,
    project_name,
    quotation_year,
    quotation_date,
    customer_name,
    contact,
    address,
    bill_to,
    ship_to,
    business_name,
    business_contact,
    business_email,
    items,
    terms,
    payments,
    images,
    total_amount,
    status,
    supersedes_id,
    project_id,
    tracker_id,
    revision_number
  )
  values (
    input_record.quotation_number,
    input_record.project_name,
    input_record.quotation_year,
    input_record.quotation_date,
    input_record.customer_name,
    input_record.contact,
    input_record.address,
    input_record.bill_to,
    input_record.ship_to,
    input_record.business_name,
    input_record.business_contact,
    input_record.business_email,
    coalesce(input_record.items, '[]'::jsonb),
    coalesce(input_record.terms, '[]'::jsonb),
    coalesce(input_record.payments, '[]'::jsonb),
    coalesce(input_record.images, '[]'::jsonb),
    p_quoted_amount,
    quotation_status,
    p_supersedes_id,
    project_record.id,
    tracker_record.id,
    next_revision
  )
  returning * into saved_quotation;

  if is_revision and source_quote.status = 'pending_acceptance' then
    update public.quotations
    set status = 'superseded'
    where id = source_quote.id;
  end if;

  return jsonb_build_object(
    'quotation_id', saved_quotation.id,
    'quotation_number', saved_quotation.quotation_number,
    'project_id', project_record.id,
    'tracker_id', tracker_record.id,
    'tracker_created', tracker_created,
    'stage', tracker_record.stage,
    'tracker_quoted_amount', tracker_record.quoted_amount,
    'revision_number', next_revision,
    'status', quotation_status
  );
end;
$$;

create or replace function public.accept_quotation_revision(p_quotation_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  quotation_record public.quotations%rowtype;
  tracker_record public.customer_trackers%rowtype;
  paid_total numeric(12, 2);
begin
  if auth.uid() is null or not public.is_business_admin() then
    raise exception 'Only active business admins can accept quotation revisions';
  end if;

  select *
  into quotation_record
  from public.quotations
  where id = p_quotation_id
  for update;

  if not found then
    raise exception 'The quotation revision no longer exists';
  end if;

  if quotation_record.status <> 'pending_acceptance' then
    raise exception 'Only a pending quotation revision can be accepted';
  end if;

  if exists (
    select 1
    from public.quotations newer_quote
    where newer_quote.project_id = quotation_record.project_id
      and newer_quote.revision_number > quotation_record.revision_number
  ) then
    raise exception 'This quotation is no longer the latest revision. Review the latest quotation before accepting';
  end if;

  if quotation_record.tracker_id is null or quotation_record.project_id is null then
    raise exception 'The quotation revision has no linked Customer Tracker project';
  end if;

  select *
  into tracker_record
  from public.customer_trackers
  where id = quotation_record.tracker_id
  for update;

  if not found or tracker_record.project_id is distinct from quotation_record.project_id then
    raise exception 'The quotation and Customer Tracker project links do not match';
  end if;

  select coalesce(sum(
    case
      when entry_type in ('payment', 'opening_balance', 'adjustment_increase') then amount
      when entry_type in ('refund', 'adjustment_decrease') then -amount
      else 0
    end
  ), 0)
  into paid_total
  from public.payments
  where source_tracker_id = tracker_record.id;

  if quotation_record.total_amount < paid_total then
    raise exception 'The revised total (%) is below the amount already paid (%). Adjust the payment ledger before accepting this quotation',
      quotation_record.total_amount, paid_total;
  end if;

  update public.quotations
  set status = 'superseded'
  where tracker_id = tracker_record.id
    and project_id = tracker_record.project_id
    and revision_number < quotation_record.revision_number
    and status <> 'superseded'
    and id <> quotation_record.id;

  update public.quotations
  set status = 'accepted'
  where id = quotation_record.id;

  update public.customer_trackers
  set quoted_amount = quotation_record.total_amount,
      stage = case
        when stage = 'Paid Fullpayment' and paid_total < quotation_record.total_amount then 'Paid Downpayment'
        else stage
      end,
      updated_at = now()
  where id = tracker_record.id
  returning * into tracker_record;

  return jsonb_build_object(
    'quotation_id', quotation_record.id,
    'quotation_number', quotation_record.quotation_number,
    'tracker_id', tracker_record.id,
    'quoted_amount', tracker_record.quoted_amount,
    'paid_amount', paid_total,
    'stage', tracker_record.stage,
    'status', 'accepted'
  );
end;
$$;

revoke all on function public.accept_quotation_revision(uuid) from public, anon, authenticated;
grant execute on function public.accept_quotation_revision(uuid) to authenticated;

alter function public.create_quotation_workflow(jsonb, numeric, uuid) set search_path = public, pg_temp;
alter function public.accept_quotation_revision(uuid) set search_path = public, pg_temp;

notify pgrst, 'reload schema';
