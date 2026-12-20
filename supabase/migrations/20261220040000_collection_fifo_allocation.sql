-- تخصيص التحصيلات على الفواتير تلقائيًا (FIFO) جوه نفس معاملة التحصيل،
-- مع إمكانية إعادة التوزيع يدويًا وسجل تدقيق لكل تعديل.
-- ما بيتغيّرش منطق التحصيل نفسه: نفس التحقق من الرصيد ونفس الحركة المالية.

-- 1) سجل تعديلات التوزيع
create table if not exists public.collection_allocation_changes (
  id uuid primary key default gen_random_uuid(),
  factory_id uuid references public.factories(id) on delete cascade,
  collection_id uuid not null references public.collections(id),
  changed_at timestamptz not null default now(),
  changed_by uuid,
  before_allocations jsonb not null default '[]'::jsonb,
  after_allocations jsonb not null default '[]'::jsonb,
  reason text
);
create index if not exists idx_collection_alloc_changes_collection
  on public.collection_allocation_changes(collection_id);

alter table public.collection_allocation_changes enable row level security;
drop policy if exists factory_scope_select on public.collection_allocation_changes;
create policy factory_scope_select on public.collection_allocation_changes
  for select using (factory_id = private.current_factory_id());
drop policy if exists factory_scope_insert on public.collection_allocation_changes;
create policy factory_scope_insert on public.collection_allocation_changes
  for insert with check (factory_id = private.current_factory_id());
drop trigger if exists set_factory_scope on public.collection_allocation_changes;
create trigger set_factory_scope before insert on public.collection_allocation_changes
  for each row execute function private.set_factory_scope();

revoke all on public.collection_allocation_changes from anon;
grant select, insert on public.collection_allocation_changes to authenticated;

-- 2) التحصيل: نفس المنطق + توزيع FIFO في نفس المعاملة
create or replace function public.post_customer_collection_account(
  p_customer_id uuid,
  p_amount numeric,
  p_collection_date date,
  p_account_id uuid,
  p_reference text default null,
  p_notes text default null
) returns uuid language plpgsql set search_path to 'public' as $function$
declare
  v_factory_id uuid;
  v_collection_id uuid;
  v_balance numeric(16,2);
  v_remaining numeric(16,2);
  v_take numeric(16,2);
  v_inv record;
begin
  v_factory_id := private.current_factory_id();
  if v_factory_id is null then raise exception 'active factory is required'; end if;
  if p_customer_id is null then raise exception 'customer is required'; end if;
  if p_amount is null or p_amount <= 0 then raise exception 'collection amount must be greater than zero'; end if;
  if p_collection_date is null then raise exception 'collection date is required'; end if;
  if p_account_id is null then raise exception 'cash/bank account is required'; end if;

  perform 1 from public.customers where id = p_customer_id and factory_id = v_factory_id for update;
  if not found then raise exception 'customer not found in current factory'; end if;

  if not exists (
    select 1 from public.money_accounts
    where id = p_account_id and factory_id = v_factory_id and active = true
  ) then
    raise exception 'active cash/bank account is required';
  end if;

  select coalesce(amount_due,0) into v_balance from public.v_customer_account_balances where customer_id = p_customer_id;
  v_balance := coalesce(v_balance,0);
  if p_amount > v_balance then
    raise exception 'collection exceeds customer account balance; balance is %', v_balance;
  end if;

  insert into public.collections(
    customer_id, collection_date, account_id, amount, reference, notes, factory_id
  ) values(
    p_customer_id, p_collection_date, p_account_id, round(p_amount,2),
    nullif(trim(p_reference), ''), nullif(trim(p_notes), ''), v_factory_id
  ) returning id into v_collection_id;

  insert into public.money_movements(
    account_id, direction, amount, source_type, source_id, movement_date, reference, notes, factory_id
  ) values(
    p_account_id, 'in', round(p_amount,2), 'collection', v_collection_id, p_collection_date,
    nullif(trim(p_reference), ''), nullif(trim(p_notes), ''), v_factory_id
  );

  -- توزيع تلقائي: أقدم فاتورة غير مدفوعة الأول، ولو نفس اليوم بالرقم
  v_remaining := round(p_amount, 2);
  for v_inv in
    select invoice_id, outstanding_total
    from public.v_invoice_balances
    where customer_id = p_customer_id
      and outstanding_total > 0
    order by invoice_date, invoice_number, invoice_id
  loop
    exit when v_remaining <= 0;
    v_take := least(v_remaining, v_inv.outstanding_total);
    if v_take > 0 then
      insert into public.collection_allocations(collection_id, invoice_id, amount, factory_id)
      values (v_collection_id, v_inv.invoice_id, v_take, v_factory_id);
      v_remaining := v_remaining - v_take;
    end if;
  end loop;
  -- أي باقي (مش ممكن دلوقتي لأن التحصيل أكبر من الرصيد بيترفض) بيفضل رصيد للعميل

  return v_collection_id;
end;
$function$;

-- 3) إعادة التوزيع يدويًا: الإجمالي ما بيتغيّرش أبدًا، وكل تعديل بيتسجل
create or replace function public.reallocate_collection(
  p_collection_id uuid,
  p_allocations jsonb,
  p_reason text default null
) returns void language plpgsql set search_path to 'public' as $function$
declare
  v_col record;
  v_item jsonb;
  v_total numeric(16,2) := 0;
  v_before jsonb;
  v_inv uuid;
  v_amt numeric(16,2);
  v_reason text;
begin
  v_reason := nullif(btrim(coalesce(p_reason, '')), '');

  select * into v_col from public.collections where id = p_collection_id for update;
  if not found then raise exception 'التحصيل غير موجود'; end if;
  if v_col.reversal_of_id is not null then
    raise exception 'ده مستند إلغاء، مينفعش يتوزع';
  end if;
  if p_allocations is null then raise exception 'التوزيع مطلوب'; end if;

  for v_item in select value from jsonb_array_elements(p_allocations) loop
    v_inv := nullif(btrim(coalesce(v_item->>'invoice_id','')), '')::uuid;
    v_amt := nullif(v_item->>'amount','')::numeric(16,2);
    if v_inv is null then raise exception 'كل سطر لازم يكون له فاتورة'; end if;
    if v_amt is null or v_amt <= 0 then raise exception 'كل مبلغ في التوزيع لازم يكون أكبر من صفر'; end if;
    if not exists (
      select 1 from public.invoices i join public.sales s on s.id = i.sale_id
      where i.id = v_inv and s.customer_id = v_col.customer_id
    ) then
      raise exception 'الفاتورة مش تابعة للعميل صاحب التحصيل';
    end if;
    v_total := v_total + v_amt;
  end loop;

  if v_total <> v_col.amount then
    raise exception 'مجموع التوزيع (%) لازم يساوي إجمالي التحصيل (%) بالظبط', v_total, v_col.amount;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('invoice_id', invoice_id, 'amount', amount)), '[]'::jsonb)
  into v_before
  from public.collection_allocations where collection_id = p_collection_id;

  perform set_config('masna3i.doc_write', 'on', true);
  delete from public.collection_allocations where collection_id = p_collection_id;
  for v_item in select value from jsonb_array_elements(p_allocations) loop
    insert into public.collection_allocations(collection_id, invoice_id, amount, factory_id)
    values (
      p_collection_id,
      (v_item->>'invoice_id')::uuid,
      (v_item->>'amount')::numeric(16,2),
      v_col.factory_id
    );
  end loop;
  perform set_config('masna3i.doc_write', 'off', true);

  insert into public.collection_allocation_changes(
    collection_id, changed_by, before_allocations, after_allocations, reason
  ) values (
    p_collection_id, auth.uid(), v_before, p_allocations, v_reason
  );
end;
$function$;

revoke all on function public.reallocate_collection(uuid,jsonb,text) from public;
grant execute on function public.reallocate_collection(uuid,jsonb,text) to authenticated;
