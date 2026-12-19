-- بيع تصفية بإجمالي متفق عليه: التوزيع بنسبة التكلفة، والكسر في آخر بند،
-- والخسارة في سطر التصفية لوحدها. تشتغل جوه معاملة وترجع rollback.

do $test$
declare
  v_user uuid; v_a uuid; v_b uuid; v_res jsonb; v_sale uuid; v_inv uuid;
  v_total numeric; v_lines numeric; v_shares text; v_sales_amt numeric;
  v_clr numeric; v_clr_cost numeric; v_clr_res numeric; v_normal numeric;
  v_raised boolean; v_msg text; v_n int;
begin
  select fm.user_id into v_user from public.factory_memberships fm where fm.active order by fm.created_at, fm.user_id limit 1;
  perform set_config('request.jwt.claims', json_build_object('sub', v_user::text)::text, true);

  select model_id into v_a from public.ready_lots where remaining_pieces > 0 group by model_id having sum(remaining_pieces) >= 2 order by model_id limit 1;
  if v_a is null then raise exception 'TEST SETUP: no READY stock'; end if;
  -- مخزون إضافي جوه المعاملة المرتجعة عشان الحالات كلها تلاقي قطع (بيترجع مع rollback)
  update public.ready_lots
  set original_pieces = original_pieces + 20, remaining_pieces = remaining_pieces + 20
  where id = (select id from public.ready_lots where model_id = v_a order by created_at, id limit 1);

  -- 1. لوت من موديلين بإجمالي 100: تكلفة 40 و60 → 40 و60
  v_res := public.post_clearance_sale_and_invoice_v3('QA-AG-1-' || substr(md5(random()::text),1,5), current_date,
    jsonb_build_array(
      jsonb_build_object('model_id', v_a, 'quantity', 1, 'unit_price', 100),
      jsonb_build_object('model_id', v_a, 'quantity', 3, 'unit_price', 100)),
    null, null, 'qa agreed total', 100);
  v_sale := (v_res->>'sale_id')::uuid; v_inv := (v_res->>'invoice_id')::uuid;
  select agreed_total into v_total from public.invoices where id = v_inv;
  if v_total <> 100 then raise exception 'FAIL: agreed total stored as %', v_total; end if;
  select sum(agreed_line_total) into v_lines from public.invoice_lines where invoice_id = v_inv;
  if v_lines <> 100 then raise exception 'FAIL: shares add up to % instead of 100', v_lines; end if;
  select string_agg(agreed_line_total::text, ' | ' order by agreed_line_total) into v_shares from public.invoice_lines where invoice_id = v_inv;
  if v_shares <> '25.00 | 75.00' then raise exception 'FAIL: shares are % instead of 25 and 75', v_shares; end if;
  select sales_amount into v_sales_amt from public.v_sales_report where invoice_id = v_inv;
  if v_sales_amt <> 100 then raise exception 'FAIL: reported revenue is %', v_sales_amt; end if;

  -- 2. كسور: إجمالي 100.01 على نفس التكلفتين
  v_res := public.post_clearance_sale_and_invoice_v3('QA-AG-2-' || substr(md5(random()::text),1,5), current_date,
    jsonb_build_array(
      jsonb_build_object('model_id', v_a, 'quantity', 1, 'unit_price', 100),
      jsonb_build_object('model_id', v_a, 'quantity', 3, 'unit_price', 100)),
    null, null, 'qa rounding', 100.01);
  v_inv := (v_res->>'invoice_id')::uuid;
  select sum(agreed_line_total) into v_lines from public.invoice_lines where invoice_id = v_inv;
  if v_lines <> 100.01 then raise exception 'FAIL: rounding shares add up to %', v_lines; end if;

  -- 3. إجمالي أقل من التكلفة (50 مقابل تكلفة 100): الخسارة في سطر التصفية
  v_res := public.post_clearance_sale_and_invoice_v3('QA-AG-3-' || substr(md5(random()::text),1,5), current_date,
    jsonb_build_array(
      jsonb_build_object('model_id', v_a, 'quantity', 1, 'unit_price', 100),
      jsonb_build_object('model_id', v_a, 'quantity', 3, 'unit_price', 100)),
    null, null, 'qa loss', 50);
  v_inv := (v_res->>'invoice_id')::uuid;
  select coalesce(sum(clearance_sales),0), coalesce(sum(clearance_cogs),0), coalesce(sum(clearance_result),0)
    into v_clr, v_clr_cost, v_clr_res
  from public.v_reporting_daily_clearance where report_date = current_date;
  if v_clr_res >= 0 then raise exception 'FAIL: clearance result is % (expected a loss)', v_clr_res; end if;
  if v_clr_res <> round(v_clr - v_clr_cost, 2) then raise exception 'FAIL: clearance line does not reconcile'; end if;
  select coalesce(sum(normal_sales),0) into v_normal from public.v_reporting_daily_financials where report_date = current_date;
  if v_normal <> 0 then raise exception 'FAIL: the clearance loss leaked into normal sales (%)', v_normal; end if;

  -- 4. إجمالي صفر
  v_res := public.post_clearance_sale_and_invoice_v3('QA-AG-4-' || substr(md5(random()::text),1,5), current_date,
    jsonb_build_array(jsonb_build_object('model_id', v_a, 'quantity', 1, 'unit_price', 100)),
    null, null, 'qa zero', 0);
  v_inv := (v_res->>'invoice_id')::uuid;
  select coalesce(sum(agreed_line_total),0) into v_lines from public.invoice_lines where invoice_id = v_inv;
  if v_lines <> 0 then raise exception 'FAIL: zero total gave shares of %', v_lines; end if;
  select invoice_total into v_sales_amt from public.v_invoice_balances where invoice_id = v_inv;
  if v_sales_amt <> 0 then raise exception 'FAIL: invoice total with zero agreed total is %', v_sales_amt; end if;

  -- 5. بند واحد: ياخد الإجمالي كله
  v_res := public.post_clearance_sale_and_invoice_v3('QA-AG-5-' || substr(md5(random()::text),1,5), current_date,
    jsonb_build_array(jsonb_build_object('model_id', v_a, 'quantity', 2, 'unit_price', 10)),
    null, null, 'qa single line', 77);
  v_inv := (v_res->>'invoice_id')::uuid;
  select sum(agreed_line_total) into v_lines from public.invoice_lines where invoice_id = v_inv;
  if v_lines <> 77 then raise exception 'FAIL: single line got % instead of 77', v_lines; end if;
  select count(*) into v_n from public.invoice_lines where invoice_id = v_inv;
  if v_n <> 1 then raise exception 'FAIL: expected one line'; end if;

  -- 6. إجمالي أكبر من مجموع الأسعار: يتقبل (الاتفاق هو الأساس)
  v_res := public.post_clearance_sale_and_invoice_v3('QA-AG-6-' || substr(md5(random()::text),1,5), current_date,
    jsonb_build_array(jsonb_build_object('model_id', v_a, 'quantity', 1, 'unit_price', 10)),
    null, null, 'qa above list', 500);
  v_inv := (v_res->>'invoice_id')::uuid;
  select invoice_total into v_sales_amt from public.v_invoice_balances where invoice_id = v_inv;
  if v_sales_amt <> 500 then raise exception 'FAIL: above-list total gave %', v_sales_amt; end if;

  -- 7. من غير إجمالي: السلوك القديم بالظبط
  v_res := public.post_clearance_sale_and_invoice_v3('QA-AG-7-' || substr(md5(random()::text),1,5), current_date,
    jsonb_build_array(jsonb_build_object('model_id', v_a, 'quantity', 1, 'unit_price', 33)),
    null, null, 'qa unchanged', null);
  v_inv := (v_res->>'invoice_id')::uuid;
  select invoice_total into v_sales_amt from public.v_invoice_balances where invoice_id = v_inv;
  if v_sales_amt <> 33 then raise exception 'FAIL: unchanged path gave %', v_sales_amt; end if;
  if (select agreed_total from public.invoices where id = v_inv) is not null then
    raise exception 'FAIL: agreed total set on the unchanged path';
  end if;

  -- 8. إجمالي سالب مرفوض
  v_raised := false;
  begin
    perform public.post_clearance_sale_and_invoice_v3('QA-AG-8-' || substr(md5(random()::text),1,5), current_date,
      jsonb_build_array(jsonb_build_object('model_id', v_a, 'quantity', 1, 'unit_price', 10)), null, null, 'qa neg', -5);
  exception when others then v_raised := true; v_msg := sqlerrm;
  end;
  if not v_raised then raise exception 'FAIL: a negative agreed total was accepted'; end if;

  raise notice 'clearance agreed total: all checks passed';
end
$test$;

select 'clearance agreed total: ALL CHECKS PASSED' as result;
