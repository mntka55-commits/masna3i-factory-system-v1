-- An expense may not take a cash or bank account below zero, and the refusal
-- has to say so in words the expense screen can show.

do $test$
declare
  v_user uuid; v_acct uuid; v_cat uuid; v_id uuid; v_msg text; v_bal numeric;
begin
  select fm.user_id into v_user from public.factory_memberships fm where fm.active order by fm.created_at, fm.user_id limit 1;
  perform set_config('request.jwt.claims', json_build_object('sub', v_user::text)::text, true);
  select id into v_acct from public.money_accounts where active order by created_at limit 1;
  select id into v_cat from public.expense_categories where active order by created_at limit 1;
  if v_acct is null or v_cat is null then raise exception 'TEST SETUP: no active money account or expense category'; end if;

  -- 1. an expense on an empty account is refused, with a readable reason
  begin
    perform public.post_expense('QA-EXP-1', v_cat, current_date, 50, 'variable', v_acct, 'qa', null);
    raise exception 'FAIL: an expense was posted on a zero balance';
  exception when check_violation then
    get stacked diagnostics v_msg = message_text;
    if position('رصيد' in v_msg) = 0 then
      raise exception 'FAIL: refusal message is not readable: %', v_msg;
    end if;
  end;

  -- 2. once the account holds money, an expense inside the balance posts
  insert into public.money_movements(account_id, direction, amount, source_type, movement_date, reference, notes)
  values (v_acct, 'in', 100, 'opening_balance', current_date, 'QA-OPEN', 'qa');

  v_id := public.post_expense('QA-EXP-2', v_cat, current_date, 50, 'variable', v_acct, 'qa', null);
  if v_id is null then raise exception 'FAIL: a valid expense was not posted'; end if;

  select coalesce(sum(case when direction = 'in' then amount else -amount end), 0)
  into v_bal from public.money_movements where account_id = v_acct;
  if v_bal <> 50 then raise exception 'FAIL: balance after the expense is %, expected 50', v_bal; end if;

  -- 3. an expense beyond what is left is refused
  begin
    perform public.post_expense('QA-EXP-3', v_cat, current_date, 80, 'variable', v_acct, 'qa', null);
    raise exception 'FAIL: an expense was posted beyond the balance';
  exception when check_violation then null;
  end;

  raise notice 'expense guard: all checks passed';
end
$test$;

select 'expense balance guard: ALL CHECKS PASSED' as result;
