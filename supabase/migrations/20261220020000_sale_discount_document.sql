-- فصل «خصم» عن «مرتجع»: الخصم مستند مالي على الفاتورة من غير أي حركة مخزون.
-- المرتجع فضل زي ما هو (بيرجّع قطع للمخزون وبيخصم قيمتها).
-- المستندين منفصلين تمامًا: جدول لوحده، رقم مستند لوحده، وسبب إلزامي.
create table if not exists public.sale_discounts (
  id uuid primary key default gen_random_uuid(),
  factory_id uuid references public.factories(id) on delete cascade,
  document_number text not null,
  sale_id uuid not null references public.sales(id),
  discount_date date not null,
  amount numeric(16,2) not null,
  reason text not null,
  created_at timestamptz not null default now(),
  constraint sale_discounts_amount_positive check (amount > 0),
  constraint sale_discounts_reason_len check (length(btrim(reason)) >= 3)
);

create unique index if not exists sale_discounts_document_number_key
  on public.sale_discounts(document_number);
create index if not exists idx_sale_discounts_sale on public.sale_discounts(sale_id);

alter table public.sale_discounts enable row level security;

drop policy if exists factory_scope_select on public.sale_discounts;
create policy factory_scope_select on public.sale_discounts
  for select using (factory_id = private.current_factory_id());
drop policy if exists factory_scope_insert on public.sale_discounts;
create policy factory_scope_insert on public.sale_discounts
  for insert with check (factory_id = private.current_factory_id());
drop policy if exists factory_scope_update on public.sale_discounts;
create policy factory_scope_update on public.sale_discounts
  for update using (factory_id = private.current_factory_id())
  with check (factory_id = private.current_factory_id());
drop policy if exists factory_scope_delete on public.sale_discounts;
create policy factory_scope_delete on public.sale_discounts
  for delete using (factory_id = private.current_factory_id());

drop trigger if exists set_factory_scope on public.sale_discounts;
create trigger set_factory_scope before insert on public.sale_discounts
  for each row execute function private.set_factory_scope();

drop trigger if exists lock_document_mutation on public.sale_discounts;
create trigger lock_document_mutation before update or delete on public.sale_discounts
  for each row execute function private.block_committed_document_change();

-- مستند الخصم: مبلغ على الفاتورة، من غير أي حركة مخزون
create or replace function public.post_sale_discount(
  p_sale_id uuid,
  p_document_number text,
  p_amount numeric,
  p_reason text,
  p_discount_date date default null
) returns uuid language plpgsql set search_path to 'public' as $function$
declare
  v_reason text;
  v_number text;
  v_date date;
  v_sale record;
  v_invoice_total numeric;
  v_already_discounted numeric;
  v_already_returned numeric;
  v_id uuid;
begin
  v_reason := nullif(btrim(coalesce(p_reason, '')), '');
  if v_reason is null or length(v_reason) < 3 then
    raise exception 'سبب الخصم مطلوب (٣ حروف على الأقل)';
  end if;
  v_number := nullif(btrim(coalesce(p_document_number, '')), '');
  if v_number is null then
    raise exception 'رقم مستند الخصم مطلوب';
  end if;
  if p_sale_id is null then raise exception 'الفاتورة مطلوبة'; end if;
  if p_amount is null or p_amount <= 0 then
    raise exception 'مبلغ الخصم لازم يكون أكبر من صفر';
  end if;
  if exists (select 1 from public.sale_discounts where document_number = v_number) then
    raise exception 'رقم مستند الخصم مستخدم قبل كده: %', v_number using errcode = '23505';
  end if;

  select s.id, s.factory_id into v_sale from public.sales s where s.id = p_sale_id for update;
  if not found then raise exception 'الفاتورة غير موجودة'; end if;

  v_date := coalesce(p_discount_date, current_date);

  select coalesce(sum(sl.quantity * sl.unit_price), 0) into v_invoice_total
  from public.sale_lines sl where sl.sale_id = p_sale_id;

  select coalesce(sum(rl.financial_credit_amount), 0) into v_already_returned
  from public.return_lines rl
  join public.returns r on r.id = rl.return_id
  where r.sale_id = p_sale_id;

  select coalesce(sum(amount), 0) into v_already_discounted
  from public.sale_discounts where sale_id = p_sale_id;

  if v_already_returned + v_already_discounted + p_amount > v_invoice_total then
    raise exception 'الخصم أكبر من الباقي على الفاتورة: إجمالي % ورجع % واتخصم % قبل كده',
      v_invoice_total, v_already_returned, v_already_discounted;
  end if;

  insert into public.sale_discounts(document_number, sale_id, discount_date, amount, reason)
  values (v_number, p_sale_id, v_date, p_amount, v_reason)
  returning id into v_id;

  return v_id;
end;
$function$;

revoke all on function public.post_sale_discount(uuid,text,numeric,text,date) from public;
grant execute on function public.post_sale_discount(uuid,text,numeric,text,date) to authenticated;

-- كل خصومات ومستندات الخصم في مكان واحد للتقارير
create or replace view public.v_sale_discounts as
select d.id, d.factory_id, d.document_number, d.discount_date, d.amount, d.reason,
       d.sale_id, i.id as invoice_id, i.invoice_number
from public.sale_discounts d
join public.sales s on s.id = d.sale_id
left join public.invoices i on i.sale_id = d.sale_id;

revoke all on public.v_sale_discounts from anon;
grant select on public.v_sale_discounts to authenticated;

-- صلاحيات الجدول للمستخدم المسجل (RLS لوحدها مش كفاية)
revoke all on public.sale_discounts from anon;
grant select, insert, update, delete on public.sale_discounts to authenticated;
