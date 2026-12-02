create schema if not exists private;

create table private.customer_inquiry_file_cleanup_jobs (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  uploaded_files jsonb not null,
  requested_by uuid not null,
  created_at timestamptz not null default now()
);

alter table private.customer_inquiry_file_cleanup_jobs enable row level security;
revoke all on table private.customer_inquiry_file_cleanup_jobs from public, anon, authenticated;

create or replace function public.delete_customer_inquiry(p_inquiry_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  inquiry_record public.customer_inquiries%rowtype;
  cleanup_job_id uuid;
begin
  if auth.uid() is null or not public.is_business_admin() then
    raise exception 'Only active business admins can delete customer inquiries';
  end if;

  select *
  into inquiry_record
  from public.customer_inquiries
  where id = p_inquiry_id
  for update;

  if not found then
    raise exception 'Customer inquiry not found';
  end if;

  insert into private.customer_inquiry_file_cleanup_jobs (uploaded_files, requested_by)
  values (coalesce(inquiry_record.uploaded_files, '[]'::jsonb), auth.uid())
  returning id into cleanup_job_id;

  delete from public.customer_inquiries
  where id = p_inquiry_id;

  return jsonb_build_object(
    'job_id', cleanup_job_id,
    'uploaded_files', coalesce(inquiry_record.uploaded_files, '[]'::jsonb)
  );
end;
$$;

create or replace function public.list_pending_customer_inquiry_file_cleanup()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or not public.is_business_admin() then
    raise exception 'Only active business admins can inspect inquiry file cleanup';
  end if;

  return coalesce(
    (
      select jsonb_agg(
        jsonb_build_object('id', job.id, 'uploaded_files', job.uploaded_files)
        order by job.created_at
      )
      from private.customer_inquiry_file_cleanup_jobs as job
    ),
    '[]'::jsonb
  );
end;
$$;

create or replace function public.complete_customer_inquiry_file_cleanup(p_job_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or not public.is_business_admin() then
    raise exception 'Only active business admins can complete inquiry file cleanup';
  end if;

  delete from private.customer_inquiry_file_cleanup_jobs
  where id = p_job_id;

  if not found then
    raise exception 'Customer inquiry cleanup job not found';
  end if;
end;
$$;

revoke all on function public.delete_customer_inquiry(uuid) from public, anon, authenticated;
grant execute on function public.delete_customer_inquiry(uuid) to authenticated;

revoke all on function public.list_pending_customer_inquiry_file_cleanup() from public, anon, authenticated;
grant execute on function public.list_pending_customer_inquiry_file_cleanup() to authenticated;

revoke all on function public.complete_customer_inquiry_file_cleanup(uuid) from public, anon, authenticated;
grant execute on function public.complete_customer_inquiry_file_cleanup(uuid) to authenticated;

drop policy if exists customer_inquiry_files_admin_delete on storage.objects;
create policy customer_inquiry_files_admin_delete
  on storage.objects
  for delete
  to authenticated
  using (
    bucket_id = 'customer-inquiry-files'
    and public.is_business_admin()
  );
