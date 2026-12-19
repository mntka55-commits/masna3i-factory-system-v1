-- The factory wants the expense to go through even when the account does not
-- hold enough, and the negative balance to be visible instead of blocked.
--
-- post_expense goes back to writing the expense and the money movement without
-- a balance test. The expense screen warns before saving, and the accounts and
-- reports screens show a negative balance in red.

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

  if not exists (select 1 from public.money_accounts where id = p_account_id and active) then
    raise exception 'cash/bank account not found or inactive';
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
