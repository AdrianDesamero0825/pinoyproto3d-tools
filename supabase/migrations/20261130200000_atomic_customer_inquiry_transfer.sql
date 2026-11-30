alter table public.customer_inquiries
  add column tracker_id uuid;

do $$
declare
  ambiguous_inquiry_count integer;
begin
  select count(*)
  into ambiguous_inquiry_count
  from (
    select inquiry.id
    from public.customer_inquiries inquiry
    join public.customer_trackers tracker
      on strpos(
        coalesce(tracker.notes, ''),
        '[Customer inquiry: ' || inquiry.id::text || ']'
      ) > 0
    group by inquiry.id
    having count(*) > 1
  ) ambiguous;

  if ambiguous_inquiry_count > 0 then
    raise exception
      'Cannot link customer inquiries: % inquiry markers appear on multiple trackers',
      ambiguous_inquiry_count;
  end if;
end;
$$;

with matches as (
  select
    inquiry.id as inquiry_id,
    tracker.id as tracker_id,
    count(*) over (partition by inquiry.id) as match_count
  from public.customer_inquiries inquiry
  join public.customer_trackers tracker
    on strpos(
      coalesce(tracker.notes, ''),
      '[Customer inquiry: ' || inquiry.id::text || ']'
    ) > 0
)
update public.customer_inquiries inquiry
set tracker_id = matches.tracker_id
from matches
where matches.inquiry_id = inquiry.id
  and matches.match_count = 1;

alter table public.customer_inquiries
  add constraint customer_inquiries_tracker_id_fkey
  foreign key (tracker_id)
  references public.customer_trackers(id)
  on delete restrict;

create index customer_inquiries_tracker_id_idx
  on public.customer_inquiries(tracker_id);

create or replace function public.transfer_customer_inquiry_to_tracker(p_inquiry_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  inquiry_record public.customer_inquiries%rowtype;
  project_record public.projects%rowtype;
  existing_tracker public.customer_trackers%rowtype;
  tracker_record public.customer_trackers%rowtype;
  matched_tracker_id uuid;
  matching_tracker_count integer := 0;
  tracker_created boolean := false;
  inquiry_note text;
begin
  if auth.uid() is null or not public.is_business_admin() then
    raise exception 'Only active business admins can transfer customer inquiries';
  end if;

  select *
  into inquiry_record
  from public.customer_inquiries
  where id = p_inquiry_id
  for update;

  if not found then
    raise exception 'Customer inquiry not found';
  end if;

  if inquiry_record.tracker_id is not null then
    update public.customer_inquiries
    set status = 'closed'
    where id = inquiry_record.id
      and status <> 'closed';

    return jsonb_build_object(
      'inquiry_id', inquiry_record.id,
      'tracker_id', inquiry_record.tracker_id,
      'tracker_created', false,
      'already_transferred', true
    );
  end if;

  insert into public.projects (customer_name, project_name)
  values (trim(inquiry_record.customer_name), trim(inquiry_record.project_name))
  on conflict (customer_key, project_key) do update
    set customer_name = excluded.customer_name,
        project_name = excluded.project_name
  returning * into project_record;

  for existing_tracker in
    select *
    from public.customer_trackers
    where customer_key = project_record.customer_key
      and project_key = project_record.project_key
    order by created_at desc
    for update
  loop
    matching_tracker_count := matching_tracker_count + 1;
    if matching_tracker_count = 1 then
      matched_tracker_id := existing_tracker.id;
    else
      raise exception
        'More than one Customer project matches this inquiry. Resolve duplicate trackers before transferring it.';
    end if;
  end loop;

  inquiry_note := concat_ws(
    E'\n',
    'Received: ' || inquiry_record.created_at::text,
    'Requested service: ' || inquiry_record.service,
    'Customer contact: ' || inquiry_record.contact,
    inquiry_record.details,
    case
      when inquiry_record.reference_url is not null
        then 'Customer reference: ' || inquiry_record.reference_url
      else null
    end
  );

  if matched_tracker_id is not null then
    update public.customer_trackers
    set project_id = project_record.id,
        notes = concat_ws(E'\n\n', nullif(trim(notes), ''), inquiry_note),
        updated_at = now()
    where id = matched_tracker_id
    returning * into tracker_record;
  else
    insert into public.customer_trackers (
      customer_name,
      customer_contact,
      project_name,
      project_id,
      stage,
      quoted_amount,
      paid_amount,
      target_date,
      notes,
      model_file_path,
      model_file_name,
      model_file_url,
      updated_at
    )
    values (
      trim(inquiry_record.customer_name),
      inquiry_record.contact,
      trim(inquiry_record.project_name),
      project_record.id,
      'Inquiry',
      0,
      0,
      null,
      inquiry_note,
      null,
      null,
      null,
      now()
    )
    returning * into tracker_record;
    tracker_created := true;
  end if;

  update public.customer_inquiries
  set tracker_id = tracker_record.id,
      status = 'closed'
  where id = inquiry_record.id;

  return jsonb_build_object(
    'inquiry_id', inquiry_record.id,
    'tracker_id', tracker_record.id,
    'tracker_created', tracker_created,
    'already_transferred', false
  );
end;
$$;

revoke all on function public.transfer_customer_inquiry_to_tracker(uuid)
  from public, anon, authenticated;
grant execute on function public.transfer_customer_inquiry_to_tracker(uuid)
  to authenticated;

create or replace function public.delete_customer_tracker(p_tracker_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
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

  if exists (
    select 1
    from public.customer_inquiries
    where tracker_id = p_tracker_id
  ) then
    raise exception 'This tracker has linked customer inquiries and cannot be deleted. No changes were made.';
  end if;

  update public.quotations
  set tracker_id = null
  where tracker_id = p_tracker_id;

  delete from public.customer_trackers
  where id = p_tracker_id;
end;
$$;

revoke all on function public.delete_customer_tracker(uuid)
  from public, anon, authenticated;
grant execute on function public.delete_customer_tracker(uuid)
  to authenticated;

notify pgrst, 'reload schema';
