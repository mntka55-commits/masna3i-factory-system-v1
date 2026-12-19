-- إلغاء فاتورة بيع كامل: بيرجّع القطع للمخزون ويعكس الإيراد والتكلفة،
-- وبيرفض لو فيه تحصيلات أو لو الفاتورة ملغاة قبل كده. كله جوه rollback.
begin;

create temp table t_log(line text) on commit drop;

do $$
declare
  v_user uuid; v_model uuid; v_cust uuid; v_doc text; v_res jsonb;
  v_sale uuid; v_inv uuid; v_pieces int; v_ready0 int; v_ready1 int; v_ready2 int;
  v_net0 numeric; v_net1 numeric; v_cogs0 numeric; v_cogs1 numeric;
  v_credit numeric; v_col uuid;
begin
  select fm.user_id into v_user from public.factory_memberships fm where fm.active order by fm.created_at limit 1;
  perform set_config('request.jwt.claims', json_build_object('sub', v_user::text)::text, true);
  v_doc := 'QA-CAN-' || substr(md5(random()::text),1,6);

  select model_id into v_model from public.v_ready_balances where ready_pieces >= 1 order by model_id limit 1;
  select id into v_cust from public.customers order by created_at limit 1;
  if v_model is null or v_cust is null then
    insert into t_log values ('SKIP S0 مفيش مخزون جاهز أو عميل');
  else
    select coalesce(sum(ready_pieces),0) into v_ready0 from public.v_ready_balances where model_id = v_model;

    v_res := public.post_sale_and_invoice_v2(v_doc||'-S', current_date,
      jsonb_build_array(jsonb_build_object('model_id', v_model, 'quantity', 1, 'unit_price', 100)),
      v_cust, null, null);
    v_sale := (v_res->>'sale_id')::uuid;
    v_inv := (v_res->>'invoice_id')::uuid;

    select coalesce(sum(ready_pieces),0) into v_ready1 from public.v_ready_balances where model_id = v_model;
    select coalesce(net_sales,0) into v_net0 from public.v_reporting_daily_financials where report_date = current_date;
    if v_ready1 <> v_ready0 - 1 then
      insert into t_log values ('FAIL S1 البيع مانقّصش الجاهز');
    else
      insert into t_log values ('PASS S1 البيع نقّص الجاهز قطعة');
    end if;

    -- إلغاء الفاتورة
    v_res := public.cancel_sale_invoice(v_inv, v_doc||'-CAN', 'العميل والطلب اتلغى');
    v_pieces := (v_res->>'pieces')::int;

    select coalesce(sum(ready_pieces),0) into v_ready2 from public.v_ready_balances where model_id = v_model;
    if v_ready2 <> v_ready0 then
      insert into t_log values ('FAIL S2 الإلغاء مرجّعش المخزون ('||v_ready2||' بدل '||v_ready0||')');
    else
      insert into t_log values ('PASS S2 الإلغاء رجّع القطعة للمخزون ('||v_pieces||' قطعة)');
    end if;

    select coalesce(sum(rl.financial_credit_amount),0) into v_credit
    from public.return_lines rl join public.returns r on r.id = rl.return_id
    where r.sale_id = v_sale;
    if v_credit <> 100 then
      insert into t_log values ('FAIL S3 قيمة الإلغاء مش 100 ('||v_credit||')');
    else
      insert into t_log values ('PASS S3 قيمة الإلغاء = 100 (سعر البيع الأصلي)');
    end if;

    select coalesce(net_sales,0) into v_net1 from public.v_reporting_daily_financials where report_date = current_date;
    if v_net1 <> v_net0 - 100 then
      insert into t_log values ('FAIL S4 صافي المبيعات مش متساوي بعد الإلغاء ('||v_net1||' بدل '||v_net0||')');
    else
      insert into t_log values ('PASS S4 صافي المبيعات نقص 100 بعد الإلغاء');
    end if;

    -- إلغاء تاني
    begin
      perform public.cancel_sale_invoice(v_inv, v_doc||'-CAN2', 'محاولة تانية');
      insert into t_log values ('FAIL S5 إلغاء تاني اتنفذ');
    exception when others then
      insert into t_log values ('PASS S5 إلغاء تاني مرفوض: '||sqlerrm);
    end;

    -- فاتورة عليها تحصيل
    declare v_sale2 uuid; v_inv2 uuid; v_res2 jsonb;
    begin
      v_res2 := public.post_sale_and_invoice_v2(v_doc||'-S2', current_date,
        jsonb_build_array(jsonb_build_object('model_id', v_model, 'quantity', 1, 'unit_price', 100)),
        v_cust, null, null);
      v_sale2 := (v_res2->>'sale_id')::uuid;
      v_inv2 := (v_res2->>'invoice_id')::uuid;
      v_col := public.post_customer_collection_account(v_cust, 10, current_date,
        (select id from public.money_accounts where active limit 1), v_doc||'-COL', 'اختبار');
      if exists (select 1 from public.collection_allocations where invoice_id = v_inv2 and amount > 0) then
        begin
          perform public.cancel_sale_invoice(v_inv2, v_doc||'-CAN3', 'محاولة مع تحصيل');
          insert into t_log values ('FAIL S6 إلغاء فاتورة عليها تحصيل اتنفذ');
        exception when others then
          insert into t_log values ('PASS S6 إلغاء فاتورة عليها تحصيل مرفوض: '||sqlerrm);
        end;
      else
        insert into t_log values ('SKIP S6 التحصيل ماتخصّصش على الفاتورة، الاختبار مش مطبق');
      end if;
    end;
  end if;
end $$;

do $$
declare s text;
begin
  select string_agg(line, E'\n' order by line) into s from t_log;
  raise exception 'TESTRESULTS%', E'\n'||s;
end $$;

rollback;
