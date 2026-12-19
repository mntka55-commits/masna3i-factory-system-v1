-- An expense posts even when the account does not hold enough, and the
-- account balance then reads negative.

do $test$
declare
  v_user uuid; v_acct uuid; v_cat uuid; v_id uuid; v_bal numeric; v_view numeric;
begin
  select fm.user_id into v_user from public.factory_memberships fm where fm.active order by fm.created_at, fm.user_id limit 1;
  perform set_config('request.jwt.claims', json_build_object('sub', v_user::text)::text, true);
  select id into v_acct from public.money_accounts where active order by created_at limit 1;
  select id into v_cat from public.expense_categories where active order by created_at limit 1;
  if v_acct is null or v_cat is null then raise exception 'TEST SETUP: no active money account or expense category'; end if;

  select coalesce(sum(case when direction = 'in' then amount else -amount end), 0)
  into v_bal from public.money_movements where account_id = v_acct;

  v_id := public.post_expense('QA-EXP-NEG', v_cat, current_date, 50, 'variable', v_acct, 'qa', null);
  if v_id is null then raise exception 'FAIL: the expense was not posted'; end if;

  select coalesce(sum(case when direction = 'in' then amount else -amount end), 0)
  into v_bal from public.money_movements where account_id = v_acct;
  if v_bal >= 0 then raise exception 'FAIL: balance after the expense is %, expected negative', v_bal; end if;

  select balance into v_view from public.v_money_balances where account_id = v_acct;
  if v_view <> v_bal then raise exception 'FAIL: the accounts view shows % while the movements say %', v_view, v_bal; end if;

  raise notice 'expense on an empty account posted, balance %', v_bal;
end
$test$;

select 'expense allows negative balance: ALL CHECKS PASSED' as result;
