-- «خصم ومرتجع»: a numbered document against the original invoice, original
-- cost from the sale allocations, stock back to the right place, and the edge
-- cases refused. Run inside a transaction that ends in ROLLBACK.

do $test$
declare
  v_user uuid; v_model uuid; v_sale jsonb; v_sale_id uuid; v_invoice_id uuid;
  v_line uuid; v_doc text; v_res jsonb; v_n int; v_stock_before int; v_stock_after int;
  v_cost numeric; v_alloc_cost numeric; v_credit numeric; v_bal_before numeric; v_bal_after numeric;
  v_raised boolean; v_msg text;
  v_supplier uuid; v_material uuid; v_purchase uuid; v_pline uuid; v_qty numeric;
  v_layer_before numeric; v_layer_after numeric; v_payable_before numeric; v_payable_after numeric;
  v_rc numeric; v_rdc numeric;
begin
  select fm.user_id into v_user from public.factory_memberships fm where fm.active order by fm.created_at, fm.user_id limit 1;
  perform set_config('request.jwt.claims', json_build_object('sub', v_user::text)::text, true);

  select model_id into v_model from public.ready_lots where remaining_pieces > 0 group by model_id having sum(remaining_pieces) >= 3 order by model_id limit 1;
  if v_model is null then raise exception 'TEST SETUP: no READY stock'; end if;
  select coalesce(sum(remaining_pieces),0) into v_stock_before from public.ready_lots where model_id = v_model;

  -- a real sale: 3 pieces at 100
  v_sale := public.post_sale_and_invoice_v2(
    'QA-DR-SALE-' || substr(md5(random()::text),1,6), current_date,
    jsonb_build_array(jsonb_build_object('model_id', v_model, 'quantity', 3, 'unit_price', 100)),
    (select id from public.customers order by created_at limit 1), null, 'qa'
  );
  v_sale_id := (v_sale->>'sale_id')::uuid;
  select id into v_line from public.sale_lines where sale_id = v_sale_id limit 1;
  select coalesce(sum(a.quantity * a.unit_cost_snapshot),0)/nullif(sum(a.quantity),0)
    into v_alloc_cost from public.sale_ready_allocations a where a.sale_line_id = v_line;
  select net_balance into v_bal_before from public.v_customer_account_balances
    where customer_id = (select customer_id from public.sales where id = v_sale_id);

  -- 1. one good piece back
  v_doc := 'QA-RET-' || substr(md5(random()::text),1,6);
  v_res := public.post_sale_discount_return(v_doc, v_sale_id, current_date,
    jsonb_build_array(jsonb_build_object('sale_line_id', v_line, 'quantity', 1, 'condition', 'good_ready')),
    'قطعة مقاس غلط');
  if (v_res->>'return_id') is null then raise exception 'FAIL: no return document'; end if;
  select count(*) into v_n from public.returns where return_number = v_doc;
  if v_n <> 1 then raise exception 'FAIL: document not stored'; end if;
  select financial_credit_amount into v_credit from public.return_lines where return_id = (v_res->>'return_id')::uuid;
  if v_credit <> 100 then raise exception 'FAIL: credit is % instead of 100', v_credit; end if;
  select unit_cost_snapshot into v_cost from public.return_line_sale_ready_allocations
    where return_line_id = (select id from public.return_lines where return_id = (v_res->>'return_id')::uuid);
  if v_cost is distinct from v_alloc_cost then raise exception 'FAIL: cost % is not the original %', v_cost, v_alloc_cost; end if;
  select coalesce(sum(remaining_pieces),0) into v_stock_after from public.ready_lots where model_id = v_model;
  if v_stock_after <> v_stock_before - 3 + 1 then raise exception 'FAIL: ready stock % instead of %', v_stock_after, v_stock_before - 2; end if;
  if not exists (select 1 from public.ready_lots where source_return_line_id = (select id from public.return_lines where return_id = (v_res->>'return_id')::uuid)) then
    raise exception 'FAIL: the returned lot was not created';
  end if;

  -- 2. a damaged piece goes to the damage lots, not to sellable stock
  v_res := public.post_sale_discount_return('QA-RET-D-' || substr(md5(random()::text),1,6), v_sale_id, current_date,
    jsonb_build_array(jsonb_build_object('sale_line_id', v_line, 'quantity', 1, 'condition', 'repair')),
    'قطعة تالفة');
  if not exists (select 1 from public.return_damage_lots where return_line_id = (select id from public.return_lines where return_id = (v_res->>'return_id')::uuid)) then
    raise exception 'FAIL: damaged piece did not go to the damage lots';
  end if;
  select coalesce(sum(remaining_pieces),0) into v_stock_after from public.ready_lots where model_id = v_model;
  if v_stock_after <> v_stock_before - 2 then raise exception 'FAIL: damaged piece changed sellable stock'; end if;

  -- 3. more than what is left is refused (sold 3, returned 2, so 2 must fail)
  v_raised := false;
  begin
    perform public.post_sale_discount_return('QA-RET-X-' || substr(md5(random()::text),1,6), v_sale_id, current_date,
      jsonb_build_array(jsonb_build_object('sale_line_id', v_line, 'quantity', 2, 'condition', 'good_ready')), 'زيادة');
  exception when others then v_raised := true; v_msg := sqlerrm;
  end;
  if not v_raised then raise exception 'FAIL: an over-return was accepted'; end if;
  if position('أكبر من الباقي' in coalesce(v_msg,'')) = 0 then raise exception 'FAIL: unclear over-return message: %', v_msg; end if;

  -- 4. a repeated document number is refused
  v_raised := false;
  begin
    perform public.post_sale_discount_return(v_doc, v_sale_id, current_date,
      jsonb_build_array(jsonb_build_object('sale_line_id', v_line, 'quantity', 1, 'condition', 'good_ready')), 'مكرر');
  exception when others then v_raised := true;
  end;
  if not v_raised then raise exception 'FAIL: a duplicate document number was accepted'; end if;

  -- 5. the last piece can still go back, and then the line is exhausted
  v_res := public.post_sale_discount_return('QA-RET-L-' || substr(md5(random()::text),1,6), v_sale_id, current_date,
    jsonb_build_array(jsonb_build_object('sale_line_id', v_line, 'quantity', 1, 'condition', 'good_ready')), 'آخر قطعة');
  v_raised := false;
  begin
    perform public.post_sale_discount_return('QA-RET-E-' || substr(md5(random()::text),1,6), v_sale_id, current_date,
      jsonb_build_array(jsonb_build_object('sale_line_id', v_line, 'quantity', 1, 'condition', 'good_ready')), 'بعد ما خلص');
  exception when others then v_raised := true; v_msg := sqlerrm;
  end;
  if not v_raised then raise exception 'FAIL: a return after the sold quantity was exhausted was accepted'; end if;

  -- 6. the customer owes 300 less, and the report shows the discount and its cost
  select net_balance into v_bal_after from public.v_customer_account_balances
    where customer_id = (select customer_id from public.sales where id = v_sale_id);
  if round(v_bal_before - v_bal_after, 2) <> 300 then
    raise exception 'FAIL: the customer balance moved by % instead of 300', round(v_bal_before - v_bal_after, 2);
  end if;
  select coalesce(sum(return_credits),0), coalesce(sum(returned_cogs),0) into v_rc, v_rdc
  from public.v_reporting_daily_financials where report_date = current_date;
  if v_rc < 300 then raise exception 'FAIL: the report shows % of return credits', v_rc; end if;
  if v_rdc <= 0 then raise exception 'FAIL: the report shows no returned cost'; end if;

  -- 7. purchase side: 10 units at 50, return 4
  select id into v_supplier from public.suppliers order by created_at limit 1;
  select id into v_material from public.materials order by created_at limit 1;
  if v_supplier is null or v_material is null then raise exception 'TEST SETUP: no supplier or material'; end if;

  v_purchase := public.post_purchase(
    'QA-DR-PUR-' || substr(md5(random()::text),1,6), v_supplier, current_date,
    jsonb_build_array(jsonb_build_object('material_id', v_material, 'quantity', 10, 'unit_price', 50, 'color', 'qa')), 'qa'
  );
  select id into v_pline from public.purchase_lines order by created_at desc limit 1;
  select coalesce(sum(remaining_quantity),0) into v_layer_before from public.inventory_layers where source_purchase_line_id = v_pline;
  select payable_balance into v_payable_before from public.v_supplier_account_balances where supplier_id = v_supplier;

  v_res := public.post_purchase_discount_return('QA-PRET-' || substr(md5(random()::text),1,6), v_supplier, current_date,
    jsonb_build_array(jsonb_build_object('purchase_line_id', v_pline, 'quantity', 4)), 'خامة بايظة');
  select coalesce(sum(remaining_quantity),0) into v_layer_after from public.inventory_layers where source_purchase_line_id = v_pline;
  if v_layer_after <> v_layer_before - 4 then raise exception 'FAIL: layer went from % to %', v_layer_before, v_layer_after; end if;
  select payable_balance into v_payable_after from public.v_supplier_account_balances where supplier_id = v_supplier;
  if round(v_payable_before - v_payable_after, 2) <> 200 then
    raise exception 'FAIL: supplier payable moved by % instead of 200', round(v_payable_before - v_payable_after, 2);
  end if;
  if (v_res->>'total')::numeric <> 200 then raise exception 'FAIL: purchase document total %', v_res->>'total'; end if;
  if not exists (select 1 from public.inventory_movements where supplier_return_line_id = (v_res->'lines'->0->>'supplier_return_line_id')::uuid) then
    raise exception 'FAIL: no inventory movement for the purchase return';
  end if;

  -- 8. returning more than the layers still hold is refused
  v_raised := false;
  begin
    perform public.post_purchase_discount_return('QA-PRET-X-' || substr(md5(random()::text),1,6), v_supplier, current_date,
      jsonb_build_array(jsonb_build_object('purchase_line_id', v_pline, 'quantity', 7)), 'زيادة');
  exception when others then v_raised := true; v_msg := sqlerrm;
  end;
  if not v_raised then raise exception 'FAIL: a purchase over-return was accepted'; end if;

  raise notice 'discount and return: all checks passed';
end
$test$;

select 'discount and return: ALL CHECKS PASSED' as result;
