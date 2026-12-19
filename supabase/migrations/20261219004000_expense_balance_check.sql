-- An expense could take a cash or bank account below zero.
--
-- post_expense wrote the money movement without looking at the balance, so the
-- factory could "pay" cash it never recorded. It now refuses the expense and
-- says why, in the words the expense screen shows.

create or replace function public.post_expense(
  p_expense_number text,
  p_category_id uuid,
  p_expense_date date,
  p_amount numeric,
  p_cost_type expense_cost_type,
  p_account_id uuid,
  p_description text default null,
  p_notes text default null
)
returns uuid
language plpgsql
set search_path to 'public'
as $function$
declare
  v_expense_id uuid;
  v_account_name text;
  v_balance numeric;
begin
  if nullif(trim(p_expense_number),'') is null then raise exception 'expense number is required'; end if;
  if p_category_id is null then raise exception 'expense category is required'; end if;
  if p_expense_date is null then raise exception 'expense date is required'; end if;
  if p_amount is null or p_amount <= 0 then raise exception 'expense amount must be greater than zero'; end if;
  if p_cost_type is null then raise exception 'expense cost type is required'; end if;
  if p_account_id is null then raise exception 'cash/bank account is required for posted expense'; end if;

  if not exists (select 1 from public.expense_categories where id = p_category_id and active) then
    raise exception 'expense category not found or inactive';
  end if;

  select name into v_account_name
  from public.money_accounts where id = p_account_id and active;

  if v_account_name is null then
    raise exception 'cash/bank account not found or inactive';
  end if;

  select coalesce(sum(case when direction = 'in' then amount else -amount end), 0)
  into v_balance
  from public.money_movements
  where account_id = p_account_id;

  if v_balance < p_amount then
    raise exception 'رصيد حساب «%» الحالي % فقط، والمصروف المطلوب %. سجّل رصيداً افتتاحياً أو تحصيلاً أولاً، أو اختر حساباً آخر.',
      v_account_name, to_char(v_balance, 'FM999999999990.00'), to_char(p_amount, 'FM999999999990.00')
      using errcode = 'check_violation';
  end if;

  insert into public.expenses(expense_number, category_id, expense_date, amount, cost_type, account_id, description, notes)
  values (trim(p_expense_number), p_category_id, p_expense_date, p_amount, p_cost_type, p_account_id, p_description, p_notes)
  returning id into v_expense_id;

  insert into public.money_movements(account_id, direction, amount, source_type, source_id, movement_date, reference, notes)
  values (p_account_id, 'out', p_amount, 'expense', v_expense_id, p_expense_date, p_expense_number, p_description);

  return v_expense_id;
exception
  when unique_violation then
    raise exception 'expense number already exists: %', p_expense_number;
end;
$function$;
