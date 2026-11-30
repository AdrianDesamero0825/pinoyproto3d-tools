create or replace function public.get_dashboard_payment_summary(p_start_date date)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
begin
  if auth.uid() is null or not public.is_business_member() then
    raise exception 'Only active business members can view dashboard payment summaries';
  end if;

  if p_start_date is null then
    raise exception 'A payment summary start date is required';
  end if;

  return jsonb_build_object(
    'tracker_totals',
    coalesce((
      select jsonb_agg(jsonb_build_object(
        'tracker_id', totals.source_tracker_id,
        'paid_total', totals.paid_total
      ))
      from (
        select
          payment.source_tracker_id,
          sum(case
            when payment.entry_type in ('payment', 'opening_balance', 'adjustment_increase') then payment.amount
            when payment.entry_type in ('refund', 'adjustment_decrease') then -payment.amount
            else 0
          end) as paid_total
        from public.payments payment
        where payment.source_tracker_id is not null
        group by payment.source_tracker_id
      ) totals
    ), '[]'::jsonb),
    'monthly_totals',
    coalesce((
      select jsonb_agg(jsonb_build_object(
        'month', totals.month_start,
        'total', totals.month_total
      ) order by totals.month_start)
      from (
        select
          date_trunc('month', payment.payment_date)::date as month_start,
          sum(case
            when payment.entry_type in ('payment', 'opening_balance', 'adjustment_increase') then payment.amount
            when payment.entry_type in ('refund', 'adjustment_decrease') then -payment.amount
            else 0
          end) as month_total
        from public.payments payment
        where payment.payment_date >= p_start_date
        group by date_trunc('month', payment.payment_date)::date
      ) totals
    ), '[]'::jsonb),
    'unassigned_payment_count',
    (
      select count(*)::integer
      from public.payments payment
      where payment.source_tracker_id is null
    )
  );
end;
$$;

revoke all on function public.get_dashboard_payment_summary(date)
  from public, anon, authenticated;
grant execute on function public.get_dashboard_payment_summary(date)
  to authenticated;

notify pgrst, 'reload schema';
