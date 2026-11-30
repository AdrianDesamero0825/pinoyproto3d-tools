create table public.filament_inventory (
  id uuid primary key default gen_random_uuid(),
  color_name text not null check (
    color_name = btrim(color_name)
    and char_length(color_name) between 1 and 80
  ),
  color_hex text not null check (color_hex ~ '^#[0-9A-Fa-f]{6}$'),
  spools_available integer not null default 0 check (spools_available >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index filament_inventory_color_name_unique
  on public.filament_inventory (lower(color_name));

alter table public.filament_inventory enable row level security;

revoke all on table public.filament_inventory from public, anon, authenticated;
grant select, insert, update on table public.filament_inventory to authenticated;
grant select on table public.filament_inventory to service_role;

-- The inventory API uses the service role only to read color names and swatches.
-- It must not be able to modify stock or read timestamps through table grants.
revoke insert, update, delete, truncate, references, trigger
  on table public.filament_inventory from service_role;

insert into public.filament_inventory (color_name, color_hex, spools_available)
values ('Matte Black', '#202020', 4);

create policy filament_inventory_admin_manage
  on public.filament_inventory
  for all
  to authenticated
  using (public.is_business_admin())
  with check (public.is_business_admin());

create trigger filament_inventory_set_updated_at
  before update on public.filament_inventory
  for each row
  execute function public.set_business_updated_at();
