-- تخصيص التحصيلات FIFO + إعادة التوزيع اليدوي. كله جوه معاملة وترجع rollback.
begin;

create temp table t_log(line text) on commit drop;

do $$
declare
  v_user uuid; v_model uuid; v_cust uuid; v_acc uuid; v_doc text;
  v_res jsonb; v_sale uuid; v_inv uuid; v_col uuid; v_n int; v_amt numeric; v_out numeric;
  v_inv_a uuid; v_inv_b uuid; v_inv_c uuid; v_res2 jsonb;
begin
  select fm.user_id into v_user from public.factory_memberships fm where fm.active order by fm.created_at limit 1;
  perform set_config('request.jwt.claims', json_build_object('sub', v_user::text)::text, true);
  v_doc := 'QA-FIFO-' || substr(md5(random()::text),1,6);
  select id into v_acc from public.money_accounts where active order by id limit 1;
  select id into v_cust from public.customers order by created_at limit 1;
  select model_id into v_model from public.v_ready_balances where ready_pieces >= 1 order by model_id limit 1;

  update public.ready_lots set original_pieces = original_pieces + 60, remaining_pieces = remaining_pieces + 60
  where id = (select id from public.ready_lots where model_id = v_model order by created_at, id limit 1);

  -- 3 فواتير للعميل: 100 (أقدم)، 150، 200
  v_res := public.post_sale_and_invoice_v2(v_doc||'-1', current_date - 10,
    jsonb_build_array(jsonb_build_object('model_id', v_model, 'quantity', 1, 'unit_price', 100)), v_cust, null, null);
  v_inv_a := (v_res->>'invoice_id')::uuid;
  v_res := public.post_sale_and_invoice_v2(v_doc||'-2', current_date - 5,
    jsonb_build_array(jsonb_build_object('model_id', v_model, 'quantity', 1, 'unit_price', 150)), v_cust, null, null);
  v_inv_b := (v_res->>'invoice_id')::uuid;
  v_res := public.post_sale_and_invoice_v2(v_doc||'-3', current_date - 1,
    jsonb_build_array(jsonb_build_object('model_id', v_model, 'quantity', 1, 'unit_price', 200)), v_cust, null, null);
  v_inv_c := (v_res->>'invoice_id')::uuid;

  -- T1 تحصيل أقل من أقدم فاتورة (40)
  v_col := public.post_customer_collection_account(v_cust, 40, current_date, v_acc, v_doc||'-C1', 'اختبار');
  select coalesce(sum(amount),0) into v_amt from public.collection_allocations where collection_id = v_col;
  select outstanding_total into v_out from public.v_invoice_balances where invoice_id = v_inv_a;
  if v_amt = 40 and v_out = 60 then
    insert into t_log values ('PASS T1 تحصيل 40 على فاتورة 100 ← التخصيص 40 والباقي 60');
  else
    insert into t_log values ('FAIL T1 التخصيص='||coalesce(v_amt::text,'-')||' والباقي='||coalesce(v_out::text,'-'));
  end if;

  -- T2 تحصيل = الباقي بالظبط (60) يقفل الفاتورة
  v_col := public.post_customer_collection_account(v_cust, 60, current_date, v_acc, v_doc||'-C2', 'اختبار');
  select outstanding_total into v_out from public.v_invoice_balances where invoice_id = v_inv_a;
  if v_out = 0 then
    insert into t_log values ('PASS T2 تحصيل = الباقي بالظبط ← الفاتورة بقت مدفوعة');
  else
    insert into t_log values ('FAIL T2 الباقي بعد السداد الكامل = '||coalesce(v_out::text,'-'));
  end if;

  -- T3 تحصيل أكبر من فاتورة ← يكمّل على اللي بعدها
  v_col := public.post_customer_collection_account(v_cust, 180, current_date, v_acc, v_doc||'-C3', 'اختبار');
  select coalesce(sum(amount),0) into v_amt from public.collection_allocations where collection_id = v_col and invoice_id = v_inv_b;
  select coalesce(sum(amount),0) into v_out from public.collection_allocations where collection_id = v_col and invoice_id = v_inv_c;
  if v_amt = 150 and v_out = 30 then
    insert into t_log values ('PASS T3 تحصيل 180 ← 150 على الفاتورة التانية و30 على التالتة (FIFO)');
  else
    insert into t_log values ('FAIL T3 التوزيع: '||coalesce(v_amt::text,'-')||' و'||coalesce(v_out::text,'-'));
  end if;

  -- T4 تحصيل أكبر من كل المديونية مرفوض (المنطق الموجود)
  begin
    perform public.post_customer_collection_account(v_cust, 100000, current_date, v_acc, v_doc||'-C4', 'اختبار');
    insert into t_log values ('FAIL T4 تحصيل أكبر من المديونية اتقبل');
  exception when others then
    insert into t_log values ('PASS T4 تحصيل أكبر من المديونية مرفوض (منطق موجود زي ما هو): '||sqlerrm);
  end;

  -- T5 إعادة توزيع يدوي: نقل 30 من التالتة للتانية، الإجمالي ما بيتغيرش
  declare v_alloc jsonb;
  begin
    select jsonb_agg(jsonb_build_object('invoice_id', invoice_id, 'amount', amount)) into v_alloc
    from public.collection_allocations where collection_id = v_col;
    -- نخلي التوزيع: 150 + 30 زي ما هو (اختبار إن الإجمالي ثابت) ثم نغيّره لـ 180 + 0
    perform public.reallocate_collection(v_col, jsonb_build_array(
      jsonb_build_object('invoice_id', v_inv_b, 'amount', 180)
    ), 'إعادة توزيع اختبار');
    select coalesce(sum(amount),0) into v_amt from public.collection_allocations where collection_id = v_col;
    select count(*) into v_n from public.collection_allocation_changes where collection_id = v_col;
    if v_amt = 180 and v_n = 1 then
      insert into t_log values ('PASS T5 إعادة التوزيع نفذت والإجمالي ثابت 180 والتعديل اتسجل');
    else
      insert into t_log values ('FAIL T5 الإجمالي='||coalesce(v_amt::text,'-')||' وسجلات='||v_n);
    end if;

    -- T6 إعادة توزيع بإجمالي مختلف مرفوضة
    begin
      perform public.reallocate_collection(v_col, jsonb_build_array(
        jsonb_build_object('invoice_id', v_inv_b, 'amount', 100)
      ), 'إجمالي غلط');
      insert into t_log values ('FAIL T6 إعادة توزيع بإجمالي مختلف اتقبلت');
    exception when others then
      insert into t_log values ('PASS T6 إعادة توزيع بإجمالي مختلف مرفوضة');
    end;
  end;

  -- T7 إلغاء فاتورة عليها تخصيص: مرفوض (حماية التاريخ شغالة لسه)
  begin
    perform public.cancel_sale_invoice(v_inv_b, v_doc||'-CAN', 'محاولة إلغاء فاتورة مدفوعة');
    insert into t_log values ('FAIL T7 إلغاء فاتورة عليها تحصيل اتنفذ');
  exception when others then
    insert into t_log values ('PASS T7 إلغاء فاتورة عليها تحصيل مرفوض: '||sqlerrm);
  end;

  -- T8 إلغاء التحصيل بيعكس التخصيصات
  declare v_rev uuid;
  begin
    v_rev := public.post_collection_reversal(v_col, v_doc||'-C3-CAN', 'اختبار عكس');
    select coalesce(sum(amount),0) into v_amt from public.collection_allocations where collection_id = v_rev;
    if v_amt = -180 then
      insert into t_log values ('PASS T8 إلغاء التحصيل عكس التخصيصات (-180)');
    else
      insert into t_log values ('FAIL T8 عكس التخصيصات = '||coalesce(v_amt::text,'-'));
    end if;
  end;
end $$;

do $$
declare s text;
begin
  select string_agg(line, E'\n' order by line) into s from t_log;
  raise exception 'TESTRESULTS%', E'\n'||s;
end $$;

rollback;
