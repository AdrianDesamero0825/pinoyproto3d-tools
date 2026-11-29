create table public.customer_inquiries (
  id uuid primary key default gen_random_uuid(),
  customer_name text not null check (char_length(btrim(customer_name)) between 1 and 120),
  contact text not null check (char_length(btrim(contact)) between 3 and 160),
  service text not null check (service in (
    '3D Modelling & Design',
    '3D Printing',
    'Prototype or custom part',
    'Not sure yet'
  )),
  project_name text not null check (char_length(btrim(project_name)) between 1 and 120),
  details text not null check (char_length(btrim(details)) between 1 and 10000),
  reference_url text check (
    reference_url is null
    or (char_length(reference_url) <= 500 and reference_url ~* '^https?://')
  ),
  status text not null default 'new' check (status in ('new', 'reviewing', 'closed')),
  consented_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);

create index customer_inquiries_created_at_idx
  on public.customer_inquiries (created_at desc);

alter table public.customer_inquiries enable row level security;

revoke all on table public.customer_inquiries from public, anon, authenticated;
grant select, update (status) on table public.customer_inquiries to authenticated;
grant select, insert on table public.customer_inquiries to service_role;

create policy customer_inquiries_member_read
  on public.customer_inquiries
  for select
  to authenticated
  using (public.is_business_member());

create policy customer_inquiries_admin_update
  on public.customer_inquiries
  for update
  to authenticated
  using (public.is_business_admin())
  with check (public.is_business_admin());
