-- Proves there is one callable write path per money document, and that the
-- surviving path still posts a real sale.
-- Run inside a transaction that ends in ROLLBACK.

do $test$
declare
  v_user uuid; v_model uuid; v_stock integer; v_doc text;
  v_res jsonb; v_n integer;
begin
  if to_regprocedure('public.post_sale_and_invoice(text,date,jsonb,uuid,text)') is not null then
    raise exception 'FAIL: the old sale writer is still callable from public';
  end if;
  if to_regprocedure('public.post_clearance_sale_and_invoice(text,date,jsonb,uuid,text)') is not null then
    raise exception 'FAIL: the old clearance writer is still callable from public';
  end if;
  if to_regprocedure('private.sale_and_invoice_core(text,date,jsonb,uuid,text)') is null then
    raise exception 'FAIL: the sale core is missing from the private schema';
  end if;
  if has_function_privilege('authenticated', 'private.sale_and_invoice_core(text,date,jsonb,uuid,text)', 'EXECUTE') then
    raise exception 'FAIL: authenticated can still reach the sale core directly';
  end if;
  if has_function_privilege('authenticated', 'public.post_customer_collection(uuid,numeric,date,uuid,jsonb,text,text)', 'EXECUTE') then
    raise exception 'FAIL: the old collection writer is still callable';
  end if;
  if not has_function_privilege('authenticated', 'public.post_sale_and_invoice_v2(text,date,jsonb,uuid,text,text)', 'EXECUTE') then
    raise exception 'FAIL: the live sale path lost its grant';
  end if;
  if not has_function_privilege('authenticated', 'public.post_clearance_sale_and_invoice_v2(text,date,jsonb,uuid,text,text)', 'EXECUTE') then
    raise exception 'FAIL: the live clearance path lost its grant';
  end if;
  if not has_function_privilege('authenticated', 'public.post_customer_collection_account(uuid,numeric,date,uuid,text,text)', 'EXECUTE') then
    raise exception 'FAIL: the live collection path lost its grant';
  end if;

  -- And the surviving sale path still works end to end.
  select fm.user_id into v_user
  from public.factory_memberships fm where fm.active order by fm.created_at, fm.user_id limit 1;
  perform set_config('request.jwt.claims', json_build_object('sub', v_user::text)::text, true);

  select model_id, sum(remaining_pieces)::integer into v_model, v_stock
  from public.ready_lots where remaining_pieces > 0 group by model_id order by model_id limit 1;
  if v_model is null or v_stock < 1 then
    raise exception 'TEST SETUP: no READY stock to sell';
  end if;

  v_doc := 'QA-SALE-' || substr(md5(random()::text), 1, 8);
  v_res := public.post_sale_and_invoice_v2(
    v_doc, current_date,
    jsonb_build_array(jsonb_build_object('model_id', v_model, 'quantity', 1, 'unit_price', 10)),
    null, 'QA single writer test', null
  );
  if (v_res->>'invoice_id') is null then
    raise exception 'FAIL: the live sale path returned no invoice';
  end if;

  select count(*) into v_n from public.invoices where invoice_number = v_doc;
  if v_n <> 1 then
    raise exception 'FAIL: % invoices for one sale document', v_n;
  end if;

  raise notice 'single writer: all checks passed';
end
$test$;

select 'single writer: ALL CHECKS PASSED' as result;
