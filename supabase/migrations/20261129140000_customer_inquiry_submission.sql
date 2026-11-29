alter table public.customer_trackers
  add column if not exists customer_contact text;

create schema if not exists private;

create table if not exists private.customer_inquiry_rate_limits (
  ip_hash text primary key,
  window_started_at timestamptz not null default now(),
  request_count integer not null default 1 check (request_count > 0),
  updated_at timestamptz not null default now()
);

revoke all on schema private from public, anon, authenticated;
grant usage on schema private to service_role;
revoke all on private.customer_inquiry_rate_limits from public, anon, authenticated;
grant select, insert, update, delete on private.customer_inquiry_rate_limits to service_role;

create or replace function public.consume_customer_inquiry_rate_limit(p_ip_hash text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  current_count integer;
begin
  if p_ip_hash is null or p_ip_hash !~ '^[0-9a-f]{64}$' then
    return false;
  end if;

  delete from private.customer_inquiry_rate_limits
  where updated_at < now() - interval '7 days';

  insert into private.customer_inquiry_rate_limits (ip_hash, window_started_at, request_count, updated_at)
  values (p_ip_hash, now(), 1, now())
  on conflict (ip_hash) do update
    set window_started_at = case
          when private.customer_inquiry_rate_limits.window_started_at < now() - interval '1 hour' then now()
          else private.customer_inquiry_rate_limits.window_started_at
        end,
        request_count = case
          when private.customer_inquiry_rate_limits.window_started_at < now() - interval '1 hour' then 1
          else private.customer_inquiry_rate_limits.request_count + 1
        end,
        updated_at = now()
  returning request_count into current_count;

  return current_count <= 5;
end;
$$;

revoke all on function public.consume_customer_inquiry_rate_limit(text) from public, anon, authenticated;
grant execute on function public.consume_customer_inquiry_rate_limit(text) to service_role;
