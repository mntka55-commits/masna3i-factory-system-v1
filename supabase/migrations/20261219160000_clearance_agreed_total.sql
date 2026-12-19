-- بيع تصفية بإجمالي متفق عليه.
--
-- The clearance screen may take one agreed total for the whole lot. The total
-- is distributed over the lines by each line's original cost, and the last line
-- absorbs the rounding so the shares add up to the agreed total to the piaster.
-- When the total is left empty nothing changes: each line keeps its own price.
--
-- The agreed total is stored on the invoice, each line's share on the invoice
-- line, and the money views read the share when it exists.

alter table public.invoices
  add column if not exists agreed_total numeric(16,2);

alter table public.invoice_lines
  add column if not exists agreed_line_total numeric(16,2);

alter table public.invoice_lines
  drop constraint if exists invoice_lines_agreed_line_total_nonnegative;
alter table public.invoice_lines
  add constraint invoice_lines_agreed_line_total_nonnegative
  check (agreed_line_total is null or agreed_line_total >= 0);

create or replace view public.v_sales_report
with (security_invoker=true)
as
select
  i.id as invoice_id,
  i.invoice_number,
  i.invoice_date,
  s.id as sale_id,
  s.customer_id,
  s.sale_kind,
  coalesce(sum(il.quantity),0)::integer as pieces,
  coalesce(sum(coalesce(il.agreed_line_total, il.line_total)),0)::numeric(16,2) as sales_amount
from public.invoices i
join public.sales s on s.id=i.sale_id
left join public.invoice_lines il on il.invoice_id=i.id
group by i.id,i.invoice_number,i.invoice_date,s.id,s.customer_id,s.sale_kind;

create or replace view public.v_invoice_balances
with (security_invoker=true)
as
select
  i.id as invoice_id,
  i.invoice_number,
  i.invoice_date,
  s.customer_id,
  coalesce(sum(coalesce(il.agreed_line_total, il.line_total)),0)::numeric(16,2) as invoice_total,
  coalesce((select sum(ca.amount) from public.collection_allocations ca where ca.invoice_id=i.id),0)::numeric(16,2) as collected_total,
  greatest(
    coalesce(sum(coalesce(il.agreed_line_total, il.line_total)),0)
    - coalesce((select sum(ca.amount) from public.collection_allocations ca where ca.invoice_id=i.id),0)
    - coalesce((
      select sum(rl.financial_credit_amount)
      from public.return_lines rl join public.returns r on r.id=rl.return_id
      where r.sale_id=i.sale_id
    ),0),0
  )::numeric(16,2) as outstanding_total,
  s.sale_kind,
  coalesce((
    select sum(rl.financial_credit_amount)
    from public.return_lines rl join public.returns r on r.id=rl.return_id
    where r.sale_id=i.sale_id
  ),0)::numeric(16,2) as returned_credit_total
from public.invoices i
join public.sales s on s.id=i.sale_id
left join public.invoice_lines il on il.invoice_id=i.id
group by i.id,i.invoice_number,i.invoice_date,s.customer_id,s.sale_kind,i.sale_id;

create or replace view public.v_invoice_totals
with (security_invoker=true)
as
select
  i.id as invoice_id,
  i.invoice_number,
  i.sale_id,
  i.invoice_date,
  s.customer_id,
  coalesce(sum(coalesce(il.agreed_line_total, il.line_total)),0)::numeric(16,2) as invoice_total
from public.invoices i
join public.sales s on s.id = i.sale_id
left join public.invoice_lines il on il.invoice_id = i.id
group by i.id, i.invoice_number, i.sale_id, i.invoice_date, s.customer_id;

-- Clearance on its own line: revenue, cost of the pieces, and the result.
create or replace view public.v_reporting_daily_clearance
with (security_invoker=true)
as
with sales as (
  select i.factory_id, i.invoice_date as report_date,
         coalesce(sum(sr.sales_amount),0)::numeric(16,2) as clearance_sales
  from public.v_sales_report sr
  join public.invoices i on i.id = sr.invoice_id
  where sr.sale_kind = 'clearance_sale'
  group by i.factory_id, i.invoice_date
),
cogs as (
  select i.factory_id, hc.sale_date as report_date,
         coalesce(sum(hc.cogs_amount),0)::numeric(16,2) as clearance_cogs
  from public.v_historical_cogs hc
  join public.invoices i on i.id = hc.invoice_id
  where hc.sale_kind = 'clearance_sale'
  group by i.factory_id, hc.sale_date
),
dates as (
  select factory_id, report_date from sales
  union
  select factory_id, report_date from cogs
)
select
  d.factory_id,
  d.report_date,
  coalesce(s.clearance_sales,0)::numeric(16,2) as clearance_sales,
  coalesce(c.clearance_cogs,0)::numeric(16,2) as clearance_cogs,
  (coalesce(s.clearance_sales,0) - coalesce(c.clearance_cogs,0))::numeric(16,2) as clearance_result
from dates d
left join sales s using (factory_id, report_date)
left join cogs c using (factory_id, report_date);

grant select on public.v_reporting_daily_clearance to authenticated;
revoke all on public.v_reporting_daily_clearance from anon;

create or replace function public.post_clearance_sale_and_invoice_v3(
  p_invoice_number text,
  p_sale_date date,
  p_items jsonb,
  p_customer_id uuid default null,
  p_external_customer_name text default null,
  p_notes text default null,
  p_agreed_total numeric default null
)
returns jsonb
language plpgsql
security invoker
set search_path to 'public'
as $function$
declare
  v_res jsonb;
  v_sale_id uuid;
  v_invoice_id uuid;
  v_items jsonb;
  v_item jsonb;
  v_i int;
  v_n int;
  v_model uuid;
  v_qty int;
  v_left int;
  v_take int;
  v_lot record;
  v_line_cost numeric;
  v_cost_total numeric := 0;
  v_qty_total int := 0;
  v_costs numeric[] := '{}';
  v_shares numeric[] := '{}';
  v_remaining numeric;
  v_share numeric;
  v_price numeric;
  v_ext text;
  v_dist jsonb := '[]'::jsonb;
begin
  v_ext := nullif(btrim(coalesce(p_external_customer_name,'')), '');
  if p_customer_id is not null and v_ext is not null then
    raise exception 'اختار عميل مسجل أو عميل خارجي، مش الاتنين';
  end if;

  if p_agreed_total is null then
    v_res := private.clearance_sale_and_invoice_core(p_invoice_number, p_sale_date, p_items, p_customer_id, p_notes);
    v_sale_id := (v_res->>'sale_id')::uuid;
    if v_ext is not null then
      update public.sales set external_customer_name = v_ext where id = v_sale_id;
    end if;
    return v_res || jsonb_build_object('agreed_total', null);
  end if;

  if p_agreed_total < 0 then
    raise exception 'الإجمالي المتفق عليه مينفعش يكون بالسالب';
  end if;
  if p_items is null or jsonb_array_length(p_items) = 0 then
    raise exception 'بيع التصفية لازم يكون فيه بند واحد على الأقل';
  end if;

  v_n := jsonb_array_length(p_items);

  -- تكلفة كل بند من الدفعات الأصلية بنفس ترتيب الدالة الأساسية
  for v_i in 0 .. v_n - 1 loop
    v_item := p_items->v_i;
    v_model := nullif(btrim(coalesce(v_item->>'model_id','')), '')::uuid;
    v_qty := nullif(v_item->>'quantity','')::int;
    if v_model is null then raise exception 'كل بند لازم يكون له موديل'; end if;
    if v_qty is null or v_qty <= 0 then raise exception 'كمية كل بند لازم تكون أكبر من صفر'; end if;

    v_left := v_qty;
    v_line_cost := 0;
    for v_lot in
      select id, remaining_pieces, unit_cost_snapshot
      from public.ready_lots
      where model_id = v_model and remaining_pieces > 0
      order by created_at, id
    loop
      exit when v_left <= 0;
      v_take := least(v_left, v_lot.remaining_pieces);
      v_line_cost := v_line_cost + v_take * coalesce(v_lot.unit_cost_snapshot, 0);
      v_left := v_left - v_take;
    end loop;
    if v_left > 0 then
      raise exception 'المخزون الجاهز مش كافي للموديل المطلوب';
    end if;

    v_costs := v_costs || v_line_cost;
    v_cost_total := v_cost_total + v_line_cost;
    v_qty_total := v_qty_total + v_qty;
  end loop;

  -- التوزيع بنسبة التكلفة، والبند الأخير يظبط الكسر
  v_remaining := p_agreed_total;
  for v_i in 1 .. v_n loop
    if v_i = v_n then
      v_share := v_remaining;
    elsif v_cost_total > 0 then
      v_share := round(p_agreed_total * v_costs[v_i] / v_cost_total, 2);
    else
      v_share := round(p_agreed_total * ((p_items->(v_i-1)->>'quantity')::numeric) / v_qty_total, 2);
    end if;
    if v_share < 0 then
      raise exception 'الإجمالي المتفق عليه صغير جدًا على عدد البنود';
    end if;
    v_shares := v_shares || v_share;
    v_remaining := v_remaining - v_share;
  end loop;

  -- سعر القطعة لكل بند بعد التوزيع
  v_items := '[]'::jsonb;
  for v_i in 1 .. v_n loop
    v_item := p_items->(v_i-1);
    v_qty := (v_item->>'quantity')::int;
    v_price := round(v_shares[v_i] / v_qty, 2);
    v_items := v_items || jsonb_build_object(
      'model_id', v_item->>'model_id',
      'quantity', v_qty,
      'unit_price', v_price
    );
    v_dist := v_dist || jsonb_build_object(
      'model_id', v_item->>'model_id',
      'quantity', v_qty,
      'cost', round(v_costs[v_i], 2),
      'share', v_shares[v_i],
      'unit_price', v_price
    );
  end loop;

  v_res := private.clearance_sale_and_invoice_core(p_invoice_number, p_sale_date, v_items, p_customer_id, p_notes);
  v_sale_id := (v_res->>'sale_id')::uuid;
  v_invoice_id := (v_res->>'invoice_id')::uuid;

  if v_ext is not null then
    update public.sales set external_customer_name = v_ext where id = v_sale_id;
  end if;

  update public.invoices set agreed_total = p_agreed_total where id = v_invoice_id;

  for v_i in 1 .. v_n loop
    update public.invoice_lines
    set agreed_line_total = v_shares[v_i]
    where invoice_id = v_invoice_id
      and model_id = (v_items->(v_i-1)->>'model_id')::uuid
      and quantity = (v_items->(v_i-1)->>'quantity')::int
      and unit_price = (v_items->(v_i-1)->>'unit_price')::numeric;
  end loop;

  return v_res || jsonb_build_object(
    'agreed_total', p_agreed_total,
    'total_cost', round(v_cost_total, 2),
    'distribution', v_dist
  );
end;
$function$;

revoke all on function public.post_clearance_sale_and_invoice_v3(text, date, jsonb, uuid, text, text, numeric) from public, anon;
grant execute on function public.post_clearance_sale_and_invoice_v3(text, date, jsonb, uuid, text, text, numeric) to authenticated;
