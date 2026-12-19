-- إلغاء المستندات المالية: مصروف، تحصيل عميل، دفع مورد.
-- المستند الأصلي ما بيتعدلش وما بيتمسحش. الإلغاء مستند جديد برقمه وسببه،
-- بيعكس المستند الأصلي بإشارة معاكسة، فكل الإجماليات الموجودة بتتسوّى لوحدها
-- (الخزنة، المصروفات، التحصيلات، أرصدة العملاء والموردين، تخصيصات الفواتير).

-- 1) ربط الإلغاء بالأصل
alter table public.expenses
  add column if not exists reversal_of_id uuid references public.expenses(id);
alter table public.collections
  add column if not exists reversal_of_id uuid references public.collections(id);
alter table public.supplier_payments
  add column if not exists reversal_of_id uuid references public.supplier_payments(id);

create unique index if not exists expenses_reversal_unique
  on public.expenses(reversal_of_id) where reversal_of_id is not null;
create unique index if not exists collections_reversal_unique
  on public.collections(reversal_of_id) where reversal_of_id is not null;
create unique index if not exists supplier_payments_reversal_unique
  on public.supplier_payments(reversal_of_id) where reversal_of_id is not null;

-- 2) المبالغ السالبة مسموحة بس في صف الإلغاء
alter table public.expenses drop constraint if exists expenses_amount_positive;
alter table public.expenses add constraint expenses_amount_positive
  check (amount > 0 or reversal_of_id is not null);

alter table public.collections drop constraint if exists collections_amount_positive;
alter table public.collections add constraint collections_amount_positive
  check (amount > 0 or reversal_of_id is not null);

alter table public.supplier_payments drop constraint if exists supplier_payments_amount_positive;
alter table public.supplier_payments add constraint supplier_payments_amount_positive
  check (amount > 0 or reversal_of_id is not null);

alter table public.collection_allocations drop constraint if exists collection_allocations_amount_positive;
alter table public.collection_allocations add constraint collection_allocations_amount_positive
  check (amount <> 0);

alter table public.supplier_payment_allocations drop constraint if exists supplier_payment_allocations_amount_positive;
alter table public.supplier_payment_allocations add constraint supplier_payment_allocations_amount_positive
  check (amount <> 0);

-- 3) إلغاء مصروف
create or replace function public.post_expense_reversal(
  p_expense_id uuid,
  p_document_number text,
  p_reason text,
  p_reversal_date date default null
) returns uuid language plpgsql set search_path to 'public' as $function$
declare
  v_exp record;
  v_mov record;
  v_id uuid;
  v_reason text;
  v_date date;
begin
  v_reason := nullif(btrim(coalesce(p_reason, '')), '');
  if v_reason is null or length(v_reason) < 3 then
    raise exception 'سبب الإلغاء مطلوب (٣ حروف على الأقل)';
  end if;
  if nullif(btrim(coalesce(p_document_number, '')), '') is null then
    raise exception 'رقم مستند الإلغاء مطلوب';
  end if;
  v_date := coalesce(p_reversal_date, current_date);

  select * into v_exp from public.expenses where id = p_expense_id for update;
  if not found then raise exception 'المصروف غير موجود'; end if;
  if v_exp.reversal_of_id is not null then
    raise exception 'ده مستند إلغاء، مينفعش يتلغي';
  end if;
  if exists (select 1 from public.expenses where reversal_of_id = p_expense_id) then
    raise exception 'المصروف ده اتلغى قبل كده';
  end if;

  insert into public.expenses(
    expense_number, category_id, expense_date, amount, cost_type, account_id, description, notes, reversal_of_id
  ) values (
    btrim(p_document_number), v_exp.category_id, v_date, -v_exp.amount, v_exp.cost_type, v_exp.account_id,
    'إلغاء مصروف ' || v_exp.expense_number, v_reason, p_expense_id
  ) returning id into v_id;

  select * into v_mov from public.money_movements
  where source_type = 'expense' and source_id = p_expense_id
  order by created_at limit 1;

  if v_mov.id is not null then
    if v_mov.direction::text = 'in' then
      insert into public.money_movements(account_id, direction, amount, source_type, source_id, movement_date, reference, notes)
      values (v_mov.account_id, 'out', v_mov.amount, 'expense', v_id, v_date, btrim(p_document_number), v_reason);
    else
      insert into public.money_movements(account_id, direction, amount, source_type, source_id, movement_date, reference, notes)
      values (v_mov.account_id, 'in', v_mov.amount, 'expense', v_id, v_date, btrim(p_document_number), v_reason);
    end if;
  end if;

  return v_id;
end;
$function$;

-- 4) إلغاء تحصيل عميل
create or replace function public.post_collection_reversal(
  p_collection_id uuid,
  p_document_number text,
  p_reason text,
  p_reversal_date date default null
) returns uuid language plpgsql set search_path to 'public' as $function$
declare
  v_col record;
  v_mov record;
  v_id uuid;
  v_reason text;
  v_date date;
begin
  v_reason := nullif(btrim(coalesce(p_reason, '')), '');
  if v_reason is null or length(v_reason) < 3 then
    raise exception 'سبب الإلغاء مطلوب (٣ حروف على الأقل)';
  end if;
  if nullif(btrim(coalesce(p_document_number, '')), '') is null then
    raise exception 'رقم مستند الإلغاء مطلوب';
  end if;
  v_date := coalesce(p_reversal_date, current_date);

  select * into v_col from public.collections where id = p_collection_id for update;
  if not found then raise exception 'التحصيل غير موجود'; end if;
  if v_col.reversal_of_id is not null then
    raise exception 'ده مستند إلغاء، مينفعش يتلغي';
  end if;
  if exists (select 1 from public.collections where reversal_of_id = p_collection_id) then
    raise exception 'التحصيل ده اتلغى قبل كده';
  end if;

  insert into public.collections(
    account_id, customer_id, collection_date, amount, reference, notes, reversal_of_id
  ) values (
    v_col.account_id, v_col.customer_id, v_date, -v_col.amount, btrim(p_document_number), v_reason, p_collection_id
  ) returning id into v_id;

  insert into public.collection_allocations(collection_id, invoice_id, amount)
  select v_id, invoice_id, -amount
  from public.collection_allocations
  where collection_id = p_collection_id;

  select * into v_mov from public.money_movements
  where source_type = 'collection' and source_id = p_collection_id
  order by created_at limit 1;

  if v_mov.id is not null then
    if v_mov.direction::text = 'in' then
      insert into public.money_movements(account_id, direction, amount, source_type, source_id, movement_date, reference, notes)
      values (v_mov.account_id, 'out', v_mov.amount, 'collection', v_id, v_date, btrim(p_document_number), v_reason);
    else
      insert into public.money_movements(account_id, direction, amount, source_type, source_id, movement_date, reference, notes)
      values (v_mov.account_id, 'in', v_mov.amount, 'collection', v_id, v_date, btrim(p_document_number), v_reason);
    end if;
  end if;

  return v_id;
end;
$function$;

-- 5) إلغاء دفع مورد
create or replace function public.post_supplier_payment_reversal(
  p_supplier_payment_id uuid,
  p_document_number text,
  p_reason text,
  p_reversal_date date default null
) returns uuid language plpgsql set search_path to 'public' as $function$
declare
  v_pay record;
  v_mov record;
  v_id uuid;
  v_reason text;
  v_date date;
begin
  v_reason := nullif(btrim(coalesce(p_reason, '')), '');
  if v_reason is null or length(v_reason) < 3 then
    raise exception 'سبب الإلغاء مطلوب (٣ حروف على الأقل)';
  end if;
  if nullif(btrim(coalesce(p_document_number, '')), '') is null then
    raise exception 'رقم مستند الإلغاء مطلوب';
  end if;
  v_date := coalesce(p_reversal_date, current_date);

  select * into v_pay from public.supplier_payments where id = p_supplier_payment_id for update;
  if not found then raise exception 'دفعة المورد غير موجودة'; end if;
  if v_pay.reversal_of_id is not null then
    raise exception 'ده مستند إلغاء، مينفعش يتلغي';
  end if;
  if exists (select 1 from public.supplier_payments where reversal_of_id = p_supplier_payment_id) then
    raise exception 'الدفعة دي اتلغت قبل كده';
  end if;

  insert into public.supplier_payments(
    account_id, supplier_id, payment_date, amount, reference, notes, reversal_of_id
  ) values (
    v_pay.account_id, v_pay.supplier_id, v_date, -v_pay.amount, btrim(p_document_number), v_reason, p_supplier_payment_id
  ) returning id into v_id;

  insert into public.supplier_payment_allocations(supplier_payment_id, purchase_invoice_id, amount)
  select v_id, purchase_invoice_id, -amount
  from public.supplier_payment_allocations
  where supplier_payment_id = p_supplier_payment_id;

  select * into v_mov from public.money_movements
  where source_type = 'supplier_payment' and source_id = p_supplier_payment_id
  order by created_at limit 1;

  if v_mov.id is not null then
    if v_mov.direction::text = 'in' then
      insert into public.money_movements(account_id, direction, amount, source_type, source_id, movement_date, reference, notes)
      values (v_mov.account_id, 'out', v_mov.amount, 'supplier_payment', v_id, v_date, btrim(p_document_number), v_reason);
    else
      insert into public.money_movements(account_id, direction, amount, source_type, source_id, movement_date, reference, notes)
      values (v_mov.account_id, 'in', v_mov.amount, 'supplier_payment', v_id, v_date, btrim(p_document_number), v_reason);
    end if;
  end if;

  return v_id;
end;
$function$;

-- 6) كل مستندات الإلغاء في مكان واحد، للتقارير والشاشات
create or replace view public.v_reversal_documents as
select 'expense'::text as document_type, e.id as reversal_id, e.expense_number as document_number,
       e.expense_date as document_date, e.amount as signed_amount, e.reversal_of_id as original_id,
       o.expense_number as original_number, e.notes as reason, e.factory_id
from public.expenses e join public.expenses o on o.id = e.reversal_of_id
where e.reversal_of_id is not null
union all
select 'collection', c.id, c.reference, c.collection_date, c.amount, c.reversal_of_id,
       oc.reference, c.notes, c.factory_id
from public.collections c join public.collections oc on oc.id = c.reversal_of_id
where c.reversal_of_id is not null
union all
select 'supplier_payment', s.id, s.reference, s.payment_date, s.amount, s.reversal_of_id,
       os.reference, s.notes, s.factory_id
from public.supplier_payments s join public.supplier_payments os on os.id = s.reversal_of_id
where s.reversal_of_id is not null;

-- 7) الصلاحيات
revoke all on function public.post_expense_reversal(uuid,text,text,date) from public;
revoke all on function public.post_collection_reversal(uuid,text,text,date) from public;
revoke all on function public.post_supplier_payment_reversal(uuid,text,text,date) from public;
grant execute on function public.post_expense_reversal(uuid,text,text,date) to authenticated;
grant execute on function public.post_collection_reversal(uuid,text,text,date) to authenticated;
grant execute on function public.post_supplier_payment_reversal(uuid,text,text,date) to authenticated;

-- 8) عرض مستندات الإلغاء للقراءة من الشاشات
revoke all on public.v_reversal_documents from anon;
grant select on public.v_reversal_documents to authenticated;
