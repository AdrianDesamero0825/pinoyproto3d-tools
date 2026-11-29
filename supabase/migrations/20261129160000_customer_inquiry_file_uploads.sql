alter table public.customer_inquiries
  add column if not exists uploaded_files jsonb not null default '[]'::jsonb;

alter table public.customer_inquiries
  drop constraint if exists customer_inquiries_details_check;

alter table public.customer_inquiries
  add constraint customer_inquiries_details_check
  check (char_length(btrim(details)) between 1 and 10000);

alter table public.customer_inquiries
  add constraint customer_inquiries_uploaded_files_array_check
  check (jsonb_typeof(uploaded_files) = 'array' and jsonb_array_length(uploaded_files) <= 5);

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'customer-inquiry-files',
  'customer-inquiry-files',
  false,
  104857600,
  array['application/octet-stream']::text[]
)
on conflict (id) do update set
  public = false,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "Business members read customer inquiry files" on storage.objects;
create policy "Business members read customer inquiry files"
on storage.objects for select to authenticated
using (bucket_id = 'customer-inquiry-files' and public.is_business_member());
