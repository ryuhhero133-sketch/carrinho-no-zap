-- ============================================================================
-- PDV Eduardo e Borges — 08 · Relatórios e gráficos reais
-- As views usam security_invoker, portanto respeitam a RLS de cada tabela.
-- ============================================================================

drop view if exists public.v_daily_sales;
create view public.v_daily_sales
with (security_invoker = true)
as
select
  s.org_id,
  (s.created_at at time zone o.timezone)::date as day,
  count(*)::int as sales_count,
  coalesce(sum(s.total), 0) as revenue,
  coalesce(sum(s.item_discount + s.discount), 0) as discounts,
  coalesce(avg(s.total), 0) as ticket
from public.sales s
join public.organizations o on o.id = s.org_id
where s.status = 'completed'
group by s.org_id, (s.created_at at time zone o.timezone)::date;

drop view if exists public.v_payment_summary;
create view public.v_payment_summary
with (security_invoker = true)
as
select
  s.org_id,
  p.method,
  count(distinct p.sale_id)::int as sales_count,
  coalesce(sum(p.amount), 0) as amount
from public.payments p
join public.sales s on s.id = p.sale_id
where s.status = 'completed'
group by s.org_id, p.method;

drop view if exists public.v_top_products;
create view public.v_top_products
with (security_invoker = true)
as
select
  s.org_id,
  si.product_id,
  si.product_name,
  sum(si.quantity) as quantity,
  sum(si.total) as revenue,
  sum(si.cost_total) as cost
from public.sale_items si
join public.sales s on s.id = si.sale_id
where s.status = 'completed'
group by s.org_id, si.product_id, si.product_name;

drop view if exists public.v_stock_alerts;
create view public.v_stock_alerts
with (security_invoker = true)
as
select
  p.org_id,
  p.id as product_id,
  p.name,
  coalesce(i.quantity, 0) as quantity,
  p.min_stock,
  p.cost_price,
  p.sale_price,
  case
    when coalesce(i.quantity, 0) <= 0 then 'esgotado'
    when coalesce(i.quantity, 0) <= p.min_stock then 'baixo'
    else 'ok'
  end as status
from public.products p
left join public.inventory i on i.product_id = p.id
where p.deleted_at is null and p.active;

drop view if exists public.v_customer_stats;
create view public.v_customer_stats
with (security_invoker = true)
as
select
  c.org_id,
  c.id as customer_id,
  c.name,
  c.whatsapp,
  c.email,
  count(s.id)::int as purchases,
  coalesce(sum(s.total), 0) as total_spent,
  max(s.created_at) as last_purchase_at
from public.customers c
left join public.sales s on s.customer_id = c.id and s.status = 'completed'
where c.active
group by c.org_id, c.id, c.name, c.whatsapp, c.email;

drop view if exists public.v_finance_summary;
create view public.v_finance_summary
with (security_invoker = true)
as
select
  f.org_id,
  (f.occurred_at at time zone o.timezone)::date as day,
  coalesce(sum(case when f.amount > 0 then f.amount else 0 end), 0) as income,
  coalesce(sum(case when f.amount < 0 then -f.amount else 0 end), 0) as expenses,
  coalesce(sum(f.amount), 0) as balance
from public.finance_entries f
join public.organizations o on o.id = f.org_id
group by f.org_id, (f.occurred_at at time zone o.timezone)::date;

-- ----------------------------------------------------------------------------
-- Dashboard usado por Financeiro e Relatórios. Filtro por período no servidor.
-- ----------------------------------------------------------------------------
create or replace function public.report_dashboard(p_from date default null, p_to date default null)
returns jsonb
language plpgsql
stable
security invoker
set search_path = public, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_tz text;
  v_from date := coalesce(p_from, current_date - 29);
  v_to date := coalesce(p_to, current_date);
  v_revenue numeric := 0;
  v_cost numeric := 0;
  v_items numeric := 0;
  v_sales integer := 0;
  v_discounts numeric := 0;
  v_income numeric := 0;
  v_expenses numeric := 0;
begin
  if v_org is null or not public.is_staff() then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  if v_from > v_to then
    raise exception 'INVALID_PERIOD' using errcode = '22023';
  end if;

  if v_to - v_from > 366 then
    raise exception 'PERIOD_TOO_LONG' using errcode = '22023';
  end if;

  select o.timezone into v_tz from public.organizations o where o.id = v_org;
  v_tz := coalesce(v_tz, 'America/Recife');

  select
    coalesce(sum(s.total), 0),
    count(*)::int,
    coalesce(sum(s.item_discount + s.discount), 0)
  into v_revenue, v_sales, v_discounts
  from public.sales s
  where s.org_id = v_org
    and s.status = 'completed'
    and (s.created_at at time zone v_tz)::date between v_from and v_to;

  select
    coalesce(sum(si.cost_total), 0),
    coalesce(sum(si.quantity), 0)
  into v_cost, v_items
  from public.sale_items si
  join public.sales s on s.id = si.sale_id
  where s.org_id = v_org
    and s.status = 'completed'
    and (s.created_at at time zone v_tz)::date between v_from and v_to;

  select
    coalesce(sum(case when f.amount > 0 then f.amount else 0 end), 0),
    coalesce(sum(case when f.amount < 0 then -f.amount else 0 end), 0)
  into v_income, v_expenses
  from public.finance_entries f
  where f.org_id = v_org
    and (f.occurred_at at time zone v_tz)::date between v_from and v_to;

  return jsonb_build_object(
    'period', jsonb_build_object('from', v_from, 'to', v_to),
    'totals', jsonb_build_object(
      'revenue', v_revenue,
      'cost', v_cost,
      'profit', v_revenue - v_cost,
      'ticket', case when v_sales > 0 then round(v_revenue / v_sales, 2) else 0 end,
      'sales_count', v_sales,
      'items_sold', v_items,
      'discounts', v_discounts,
      'income', v_income,
      'expenses', v_expenses,
      'balance', v_income - v_expenses
    ),
    'daily', coalesce((
      select jsonb_agg(jsonb_build_object(
        'label', to_char(x.day, 'DD/MM'),
        'date', x.day,
        'value', x.revenue,
        'sales', x.sales_count
      ) order by x.day)
      from (
        select
          (s.created_at at time zone v_tz)::date as day,
          sum(s.total) as revenue,
          count(*)::int as sales_count
        from public.sales s
        where s.org_id = v_org
          and s.status = 'completed'
          and (s.created_at at time zone v_tz)::date between v_from and v_to
        group by 1
      ) x
    ), '[]'::jsonb),
    'payments', coalesce((
      select jsonb_agg(jsonb_build_object(
        'label', x.method,
        'value', x.amount,
        'sales', x.sales_count
      ) order by x.amount desc)
      from (
        select p.method, sum(p.amount) as amount, count(distinct p.sale_id)::int as sales_count
        from public.payments p
        join public.sales s on s.id = p.sale_id
        where s.org_id = v_org
          and s.status = 'completed'
          and (s.created_at at time zone v_tz)::date between v_from and v_to
        group by p.method
      ) x
    ), '[]'::jsonb),
    'top_products', coalesce((
      select jsonb_agg(jsonb_build_object(
        'label', x.product_name,
        'value', x.quantity,
        'revenue', x.revenue
      ) order by x.quantity desc)
      from (
        select si.product_name, sum(si.quantity) as quantity, sum(si.total) as revenue
        from public.sale_items si
        join public.sales s on s.id = si.sale_id
        where s.org_id = v_org
          and s.status = 'completed'
          and (s.created_at at time zone v_tz)::date between v_from and v_to
        group by si.product_name
        order by sum(si.quantity) desc
        limit 10
      ) x
    ), '[]'::jsonb),
    'monthly', coalesce((
      select jsonb_agg(jsonb_build_object(
        'label', x.label,
        'value', x.revenue,
        'sales', x.sales_count
      ) order by x.month_start)
      from (
        select
          min(date_trunc('month', s.created_at at time zone v_tz)) as month_start,
          to_char(date_trunc('month', s.created_at at time zone v_tz), 'MM/YYYY') as label,
          sum(s.total) as revenue,
          count(*)::int as sales_count
        from public.sales s
        where s.org_id = v_org
          and s.status = 'completed'
          and (s.created_at at time zone v_tz)::date between v_from and v_to
        group by date_trunc('month', s.created_at at time zone v_tz)
      ) x
    ), '[]'::jsonb),
    'expenses', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', x.id,
        'description', x.description,
        'amount', x.amount,
        'status', x.status,
        'expense_date', x.expense_date,
        'category', x.category,
        'payment_method', x.payment_method
      ) order by x.expense_date desc)
      from (
        select e.id, e.description, e.amount, e.status, e.expense_date,
               coalesce(ec.name, 'Outros') as category, e.payment_method
        from public.expenses e
        left join public.expense_categories ec on ec.id = e.category_id
        where e.org_id = v_org
          and e.expense_date between v_from and v_to
        order by e.expense_date desc
        limit 100
      ) x
    ), '[]'::jsonb),
    'stock', (
      select jsonb_build_object(
        'items', coalesce(sum(i.quantity), 0),
        'invested', coalesce(sum(p.cost_price * i.quantity), 0),
        'potential', coalesce(sum(p.sale_price * i.quantity), 0),
        'low', count(*) filter (where i.quantity > 0 and i.quantity <= p.min_stock),
        'zero', count(*) filter (where i.quantity <= 0)
      )
      from public.products p
      join public.inventory i on i.product_id = p.id
      where p.org_id = v_org and p.deleted_at is null and p.active
    )
  );
end;
$$;

revoke all on public.v_daily_sales, public.v_payment_summary, public.v_top_products,
  public.v_stock_alerts, public.v_customer_stats, public.v_finance_summary from anon;
grant select on public.v_daily_sales, public.v_payment_summary, public.v_top_products,
  public.v_stock_alerts, public.v_customer_stats, public.v_finance_summary to authenticated;

revoke all on function public.report_dashboard(date, date) from public;
grant execute on function public.report_dashboard(date, date) to authenticated;
