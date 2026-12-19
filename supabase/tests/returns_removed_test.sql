-- Proves the customer return writers are refused once the revoke is applied.
--
-- Run it inside a transaction that ends in ROLLBACK:
--   begin;
--   <this file>
--   rollback;

do $test$
declare
  v_fn     text;
  v_raised boolean;
begin
  foreach v_fn in array array[
    'public.post_return(text,uuid,date,jsonb,text)',
    'public.post_return_repair_to_ready(uuid,integer)',
    'public.post_return_redelivery(text,date,uuid,integer,numeric,text)'
  ] loop
    if has_function_privilege('authenticated', v_fn, 'EXECUTE') then
      raise exception 'FAIL: authenticated can still execute %', v_fn;
    end if;
  end loop;

  -- 2026-12-19: the purchase side is closed too, no returns screen at all.
  if has_function_privilege('authenticated',
        'public.post_supplier_return(text,uuid,date,jsonb,text)', 'EXECUTE') then
    raise exception 'FAIL: authenticated can still execute post_supplier_return';
  end if;

  -- And a real call as the application role is refused at runtime.
  execute 'set local role authenticated';
  v_raised := false;
  begin
    perform public.post_return('QA-NO-SUCH-RETURN', null, current_date, '[]'::jsonb, null);
  exception when insufficient_privilege then
    v_raised := true;
  end;
  execute 'reset role';

  if not v_raised then
    raise exception 'FAIL: post_return was executed by the authenticated role';
  end if;

  raise notice 'returns removal: all checks passed';
end
$test$;

select 'returns removal (database): ALL CHECKS PASSED' as result;
