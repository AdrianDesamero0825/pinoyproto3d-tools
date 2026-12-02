create or replace function public.validate_quotation_items_total()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  item jsonb;
  quantity_value numeric;
  price_value numeric;
  computed_total numeric := 0;
begin
  if jsonb_typeof(coalesce(new.items, '[]'::jsonb)) <> 'array' then
    raise exception 'Quotation items must be a JSON array';
  end if;

  if exists (
    select 1
    from jsonb_array_elements(coalesce(new.items, '[]'::jsonb)) as entries(value)
    where jsonb_typeof(entries.value) <> 'object'
       or coalesce(nullif(entries.value ->> 'qty', ''), '0') !~ '^[+-]?([0-9]+([.][0-9]*)?|[.][0-9]+)$'
       or coalesce(nullif(entries.value ->> 'price', ''), '0') !~ '^[+-]?([0-9]+([.][0-9]*)?|[.][0-9]+)$'
  ) then
    raise exception 'Quotation item quantities and prices must be valid numbers';
  end if;

  for item in
    select value
    from jsonb_array_elements(coalesce(new.items, '[]'::jsonb)) as entries(value)
  loop
    quantity_value := coalesce(nullif(item ->> 'qty', ''), '0')::numeric;
    price_value := coalesce(nullif(item ->> 'price', ''), '0')::numeric;

    if quantity_value < 0
       or quantity_value <> trunc(quantity_value)
       or price_value < 0
       or price_value <> round(price_value, 2) then
      raise exception 'Quotation quantities must be whole, non-negative numbers and prices must be non-negative with at most two decimals';
    end if;

    computed_total := computed_total + quantity_value * price_value;
  end loop;

  if new.total_amount is null
     or new.total_amount < 0
     or new.total_amount > 9999999999.99 then
    raise exception 'Quotation total must be between zero and 9999999999.99';
  end if;

  if round(computed_total, 2) <> new.total_amount then
    raise exception 'Quotation total does not match the item quantities and prices';
  end if;

  return new;
end;
$$;

revoke all on function public.validate_quotation_items_total() from public, anon, authenticated;

drop trigger if exists quotations_validate_items_total on public.quotations;
create trigger quotations_validate_items_total
before insert or update of items, total_amount on public.quotations
for each row execute function public.validate_quotation_items_total();

notify pgrst, 'reload schema';
