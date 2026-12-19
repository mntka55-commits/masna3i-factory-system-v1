-- كشف حساب العميل: سطر «خصم» منفصل عن سطر «مرتجع»، والمرتجع بيوضح عدد القطع.
-- نفس أعمدة العرض ونفس الترتيب — التغيير الوحيد: بند جديد للخصم، وعدد القطع
-- في وصف المرتجع.
create or replace view public.v_customer_account_statement as
with events as (
  select ob.customer_id, ob.effective_date as event_date, 10 as event_rank,
         ob.created_at as source_created_at, ob.id as source_id,
         'opening_balance'::text as event_type, 'رصيد افتتاحي'::text as event_label,
         'OPENING'::text as reference, ob.notes,
         ob.amount as debit_amount, 0::numeric(16,2) as credit_amount
  from public.opening_balances ob
  where ob.kind = 'customer_receivable'::opening_balance_kind and ob.customer_id is not null

  union all
  select s.customer_id, i.invoice_date, 20, i.created_at, i.id,
         case when s.sale_kind = 'return_redelivery' then 'return_redelivery'
              when s.sale_kind = 'clearance_sale' then 'clearance_sale'
              else 'sale' end,
         case when s.sale_kind = 'return_redelivery' then 'إعادة تسليم مرتجع'
              when s.sale_kind = 'clearance_sale' then 'بيع تصفية'
              else 'بيع' end,
         i.invoice_number, s.notes,
         coalesce(sum(il.line_total), 0)::numeric(16,2), 0::numeric(16,2)
  from public.invoices i
  join public.sales s on s.id = i.sale_id
  left join public.invoice_lines il on il.invoice_id = i.id
  where s.customer_id is not null
  group by s.customer_id, i.invoice_date, i.created_at, i.id, s.sale_kind, i.invoice_number, s.notes

  union all
  select c.customer_id, c.collection_date, 30, c.created_at, c.id,
         'collection', 'تحصيل',
         coalesce(nullif(trim(c.reference), ''), c.id::text), c.notes,
         0::numeric(16,2), c.amount
  from public.collections c
  where c.customer_id is not null

  union all
  select s.customer_id, c.collection_date, 31, c.created_at, ca.id,
         'collection', 'تحصيل',
         coalesce(i.invoice_number, c.id::text), coalesce(nullif(trim(c.reference), ''), c.notes),
         0::numeric(16,2), ca.amount
  from public.collection_allocations ca
  join public.collections c on c.id = ca.collection_id
  join public.invoices i on i.id = ca.invoice_id
  join public.sales s on s.id = i.sale_id
  where c.customer_id is null and s.customer_id is not null

  union all
  select s.customer_id, r.return_date, 40, r.created_at, rl.id,
         'return', 'مرتجع عميل (' || rl.quantity || ' قطعة)',
         r.return_number, rl.notes,
         0::numeric(16,2), coalesce(rl.financial_credit_amount, 0)::numeric(16,2)
  from public.return_lines rl
  join public.returns r on r.id = rl.return_id
  join public.sales s on s.id = r.sale_id
  where s.customer_id is not null

  union all
  select s.customer_id, d.discount_date, 41, d.created_at, d.id,
         'discount', 'خصم على الفاتورة',
         d.document_number, d.reason,
         0::numeric(16,2), d.amount::numeric(16,2)
  from public.sale_discounts d
  join public.sales s on s.id = d.sale_id
  where s.customer_id is not null
)
select customer_id, event_date, event_rank, source_created_at, source_id,
       event_type, event_label, reference, notes, debit_amount, credit_amount,
       sum(debit_amount - credit_amount) over (
         partition by customer_id
         order by event_date, event_rank, source_created_at, source_id
         rows between unbounded preceding and current row
       )::numeric(16,2) as running_balance
from events;
