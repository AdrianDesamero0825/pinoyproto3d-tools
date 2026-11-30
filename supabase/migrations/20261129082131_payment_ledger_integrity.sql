alter table public.payments
  add column if not exists entry_type text not null default 'payment',
  add column if not exists idempotency_key uuid;

alter table public.payments
  alter column payment_date drop not null;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conname = 'payments_entry_type_check'
      and conrelid = 'public.payments'::regclass
  ) then
    alter table public.payments
      add constraint payments_entry_type_check
      check (entry_type in ('payment', 'opening_balance', 'refund', 'adjustment_increase', 'adjustment_decrease'))
      not valid;
  end if;

  if not exists (
    select 1
    from pg_constraint
    where conname = 'payments_date_by_entry_type_check'
      and conrelid = 'public.payments'::regclass
  ) then
    alter table public.payments
      add constraint payments_date_by_entry_type_check
      check (
        (entry_type = 'opening_balance' and payment_date is null)
        or (entry_type <> 'opening_balance' and payment_date is not null)
      )
      not valid;
  end if;

  if not exists (
    select 1
    from pg_constraint
    where conname = 'payments_idempotency_key_key'
      and conrelid = 'public.payments'::regclass
  ) then
    alter table public.payments
      add constraint payments_idempotency_key_key unique (idempotency_key);
  end if;
end;
$$;

alter table public.payments validate constraint payments_entry_type_check;
alter table public.payments validate constraint payments_date_by_entry_type_check;

with unique_tracker_projects as (
  select project_id, (array_agg(id))[1] as tracker_id
  from public.customer_trackers
  where project_id is not null
  group by project_id
  having count(*) = 1
)
update public.payments payment
set source_tracker_id = tracker.tracker_id,
    source_paid_total = null
from unique_tracker_projects tracker
where payment.source_tracker_id is null
  and payment.project_id = tracker.project_id;

do $$
begin
  if exists (
    select 1
    from public.customer_trackers tracker
    where coalesce(tracker.paid_amount, 0) > 0
      and tracker.project_id is null
  ) then
    raise exception 'Cannot import payment opening balances: a tracker with a paid total has no project link';
  end if;

  if exists (
    select 1
    from public.payments payment
    join public.customer_trackers tracker on tracker.id = payment.source_tracker_id
    where payment.project_id is distinct from tracker.project_id
  ) then
    raise exception 'Cannot import payment opening balances: a payment is linked to a different project than its tracker';
  end if;

  if exists (
    select 1
    from public.payments payment
    where payment.source_tracker_id is null
      and (
        select count(*)
        from public.customer_trackers tracker
        where tracker.project_id = payment.project_id
      ) > 1
  ) then
    raise exception 'Cannot import payment opening balances: a legacy payment matches multiple trackers; reconcile that project before applying this migration';
  end if;

  if exists (
    select 1
    from public.payments
    where source_tracker_id is null
  ) then
    raise exception 'Cannot import payment opening balances: a legacy payment is not linked to exactly one tracker; reconcile it before applying this migration';
  end if;

  if exists (
    select tracker.id
    from public.customer_trackers tracker
    left join public.payments payment on payment.source_tracker_id = tracker.id
    group by tracker.id, tracker.paid_amount
    having coalesce(sum(
      case
        when payment.entry_type in ('payment', 'opening_balance', 'adjustment_increase') then payment.amount
        when payment.entry_type in ('refund', 'adjustment_decrease') then -payment.amount
        else 0
      end
    ), 0) > coalesce(tracker.paid_amount, 0)
  ) then
    raise exception 'Cannot import payment opening balances: linked payment entries exceed a tracker paid total; reconcile before applying this migration';
  end if;
end;
$$;

insert into public.payments (
  project_id,
  source_tracker_id,
  amount,
  payment_date,
  entry_type,
  notes
)
select
  tracker.project_id,
  tracker.id,
  tracker.paid_amount - coalesce(sum(
    case
      when payment.entry_type in ('payment', 'opening_balance', 'adjustment_increase') then payment.amount
      when payment.entry_type in ('refund', 'adjustment_decrease') then -payment.amount
      else 0
    end
  ), 0),
  null,
  'opening_balance',
  'Imported legacy paid total; original payment dates are unknown.'
from public.customer_trackers tracker
left join public.payments payment on payment.source_tracker_id = tracker.id
group by tracker.id, tracker.project_id, tracker.paid_amount
having tracker.paid_amount - coalesce(sum(
  case
    when payment.entry_type in ('payment', 'opening_balance', 'adjustment_increase') then payment.amount
    when payment.entry_type in ('refund', 'adjustment_decrease') then -payment.amount
    else 0
  end
), 0) > 0;

create or replace function public.prevent_payment_ledger_mutation()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if tg_op = 'INSERT' then
    if current_setting('pinoyproto.payment_write', true) is distinct from 'on' then
      raise exception 'Record payments through the payment workflow; direct ledger inserts are disabled';
    end if;
    return new;
  end if;

  raise exception 'Payment ledger entries are immutable; record a refund or adjustment instead';
end;
$$;

drop trigger if exists payments_ledger_immutable on public.payments;
create trigger payments_ledger_immutable
before insert or update or delete on public.payments
for each row execute function public.prevent_payment_ledger_mutation();

drop policy if exists "Operators record payments" on public.payments;
drop policy if exists "Admins update payments" on public.payments;
drop policy if exists "Admins delete payments" on public.payments;
revoke insert, update, delete, truncate on public.payments from public, anon, authenticated;

create or replace function public.guard_tracker_paid_amount()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  ledger_total numeric(12, 2);
begin
  if tg_op = 'INSERT' then
    if coalesce(new.paid_amount, 0) <> 0 then
      raise exception 'Set tracker payments through the payment workflow';
    end if;
    return new;
  end if;

  if new.paid_amount is distinct from old.paid_amount then
    if current_setting('pinoyproto.payment_write', true) is distinct from 'on' then
      raise exception 'Paid totals are derived from the payment ledger; record a payment or adjustment instead';
    end if;

    select coalesce(sum(
      case
        when entry_type in ('payment', 'opening_balance', 'adjustment_increase') then amount
        when entry_type in ('refund', 'adjustment_decrease') then -amount
        else 0
      end
    ), 0)
    into ledger_total
    from public.payments
    where source_tracker_id = new.id;

    if new.paid_amount is distinct from ledger_total then
      raise exception 'Tracker paid total does not match its payment ledger';
    end if;
  end if;

  return new;
end;
$$;

drop trigger if exists customer_trackers_paid_amount_guard on public.customer_trackers;
create trigger customer_trackers_paid_amount_guard
before insert or update of paid_amount on public.customer_trackers
for each row execute function public.guard_tracker_paid_amount();

create or replace function public.record_customer_payment(
  p_tracker_id uuid,
  p_amount numeric,
  p_entry_type text,
  p_payment_date date,
  p_payment_method text,
  p_reference_number text,
  p_notes text,
  p_idempotency_key uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  tracker_record public.customer_trackers%rowtype;
  existing_payment public.payments%rowtype;
  payment_record public.payments%rowtype;
  current_total numeric(12, 2);
  next_total numeric(12, 2);
  signed_amount numeric(12, 2);
begin
  if auth.uid() is null or not public.is_business_operator() then
    raise exception 'Only active business operators can record payments';
  end if;

  if p_entry_type is null or p_entry_type not in ('payment', 'refund', 'adjustment_increase', 'adjustment_decrease') then
    raise exception 'Unsupported payment entry type';
  end if;

  if p_entry_type <> 'payment' and not public.is_business_admin() then
    raise exception 'Only active business admins can record refunds or adjustments';
  end if;

  if p_amount is null
     or p_amount <= 0
     or p_amount > 9999999999.99
     or p_amount <> round(p_amount, 2) then
    raise exception 'Enter an amount greater than zero with no more than two decimal places';
  end if;

  if p_payment_date is null or p_idempotency_key is null then
    raise exception 'A payment date and request key are required';
  end if;

  if length(coalesce(p_payment_method, '')) > 60
     or length(coalesce(p_reference_number, '')) > 120
     or length(coalesce(p_notes, '')) > 500 then
    raise exception 'Payment method, reference, or note is too long';
  end if;

  if p_entry_type <> 'payment' and nullif(trim(p_notes), '') is null then
    raise exception 'A reason is required for refunds and adjustments';
  end if;

  select *
  into tracker_record
  from public.customer_trackers
  where id = p_tracker_id
  for update;

  if not found then
    raise exception 'Customer tracker not found';
  end if;

  select *
  into existing_payment
  from public.payments
  where idempotency_key = p_idempotency_key;

  if found then
    if existing_payment.created_by is distinct from auth.uid()
       or existing_payment.source_tracker_id is distinct from p_tracker_id
       or existing_payment.amount is distinct from p_amount
       or existing_payment.entry_type is distinct from p_entry_type
       or existing_payment.payment_date is distinct from p_payment_date
       or existing_payment.payment_method is distinct from nullif(trim(p_payment_method), '')
       or existing_payment.reference_number is distinct from nullif(trim(p_reference_number), '')
       or existing_payment.notes is distinct from nullif(trim(p_notes), '') then
      raise exception 'This request key was already used for a different payment entry';
    end if;

    return jsonb_build_object(
      'payment_id', existing_payment.id,
      'paid_amount', coalesce(tracker_record.paid_amount, 0),
      'entry_type', existing_payment.entry_type,
      'duplicate', true
    );
  end if;

  select coalesce(sum(
    case
      when entry_type in ('payment', 'opening_balance', 'adjustment_increase') then amount
      when entry_type in ('refund', 'adjustment_decrease') then -amount
      else 0
    end
  ), 0)
  into current_total
  from public.payments
  where source_tracker_id = p_tracker_id;

  if current_total is distinct from coalesce(tracker_record.paid_amount, 0) then
    raise exception 'Payment history and tracker total do not match; contact an admin before recording another entry';
  end if;

  signed_amount := case
    when p_entry_type in ('payment', 'adjustment_increase') then p_amount
    else -p_amount
  end;
  next_total := current_total + signed_amount;

  if next_total < 0 then
    raise exception 'A refund or decrease cannot exceed the amount currently paid';
  end if;

  if p_entry_type = 'payment' then
    if coalesce(tracker_record.quoted_amount, 0) <= 0 then
      raise exception 'Save a quotation before recording a payment';
    end if;
    if next_total > tracker_record.quoted_amount then
      raise exception 'This payment exceeds the remaining quoted balance';
    end if;
  end if;

  if tracker_record.project_id is null then
    raise exception 'This tracker has no linked project; repair the project link before recording payments';
  end if;

  perform set_config('pinoyproto.payment_write', 'on', true);

  insert into public.payments (
    project_id,
    source_tracker_id,
    amount,
    payment_date,
    payment_method,
    reference_number,
    notes,
    entry_type,
    idempotency_key
  )
  values (
    tracker_record.project_id,
    p_tracker_id,
    p_amount,
    p_payment_date,
    nullif(trim(p_payment_method), ''),
    nullif(trim(p_reference_number), ''),
    nullif(trim(p_notes), ''),
    p_entry_type,
    p_idempotency_key
  )
  on conflict (idempotency_key) do nothing
  returning * into payment_record;

  if payment_record.id is null then
    select *
    into existing_payment
    from public.payments
    where idempotency_key = p_idempotency_key;

    if existing_payment.source_tracker_id is distinct from p_tracker_id
       or existing_payment.created_by is distinct from auth.uid()
       or existing_payment.amount is distinct from p_amount
       or existing_payment.entry_type is distinct from p_entry_type
       or existing_payment.payment_date is distinct from p_payment_date
       or existing_payment.payment_method is distinct from nullif(trim(p_payment_method), '')
       or existing_payment.reference_number is distinct from nullif(trim(p_reference_number), '')
       or existing_payment.notes is distinct from nullif(trim(p_notes), '') then
      raise exception 'This request key was already used for a different payment entry';
    end if;

    return jsonb_build_object(
      'payment_id', existing_payment.id,
      'paid_amount', coalesce(tracker_record.paid_amount, 0),
      'entry_type', existing_payment.entry_type,
      'duplicate', true
    );
  end if;

  update public.customer_trackers
  set paid_amount = next_total,
      updated_at = now()
  where id = p_tracker_id
  returning * into tracker_record;

  perform set_config('pinoyproto.payment_write', 'off', true);

  return jsonb_build_object(
    'payment_id', payment_record.id,
    'paid_amount', tracker_record.paid_amount,
    'entry_type', payment_record.entry_type,
    'duplicate', false
  );
end;
$$;

revoke all on function public.record_customer_payment(uuid, numeric, text, date, text, text, text, uuid) from public;
grant execute on function public.record_customer_payment(uuid, numeric, text, date, text, text, text, uuid) to authenticated;

notify pgrst, 'reload schema';
