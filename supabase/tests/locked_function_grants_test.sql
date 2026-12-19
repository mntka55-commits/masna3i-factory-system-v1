-- No money writer answers the anonymous key; every one still answers a
-- signed-in user.

do $test$
begin
  if has_function_privilege('anon', 'public.post_customer_collection_account(uuid,numeric,date,uuid,text,text)', 'EXECUTE') then
    raise exception 'FAIL: anon can post a customer collection';
  end if;
  if has_function_privilege('anon', 'public.post_supplier_payment_account(uuid,numeric,date,uuid,text,text)', 'EXECUTE') then
    raise exception 'FAIL: anon can post a supplier payment';
  end if;
  if has_function_privilege('anon', 'public.post_opening_balance(opening_balance_kind,date,uuid,uuid,uuid,uuid,numeric,numeric,numeric,text,uuid)', 'EXECUTE') then
    raise exception 'FAIL: anon can post an opening balance';
  end if;

  if not has_function_privilege('authenticated', 'public.post_customer_collection_account(uuid,numeric,date,uuid,text,text)', 'EXECUTE') then
    raise exception 'FAIL: signed-in users lost the customer collection path';
  end if;
  if not has_function_privilege('authenticated', 'public.post_supplier_payment_account(uuid,numeric,date,uuid,text,text)', 'EXECUTE') then
    raise exception 'FAIL: signed-in users lost the supplier payment path';
  end if;
  if not has_function_privilege('authenticated', 'public.post_opening_balance(opening_balance_kind,date,uuid,uuid,uuid,uuid,numeric,numeric,numeric,text,uuid)', 'EXECUTE') then
    raise exception 'FAIL: signed-in users lost the opening balance path';
  end if;
  if not has_function_privilege('authenticated', 'public.post_expense(text,uuid,date,numeric,expense_cost_type,uuid,text,text)', 'EXECUTE') then
    raise exception 'FAIL: signed-in users lost the expense path';
  end if;
end
$test$;

select 'locked function grants: ALL CHECKS PASSED' as result;
