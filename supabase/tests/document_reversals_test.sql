-- إلغاء المصروف والتحصيل ودفع المورد: المستند الأصلي ما بيتغيرش، والإلغاء مستند
-- جديد بيعكس كل الأثر (خزنة، أرصدة، تخصيصات فواتير). كله جوه معاملة وترجع rollback.
begin;

create temp table t_log(line text) on commit drop;

do $$
declare
  v_user uuid; v_cat uuid; v_acc uuid; v_cust uuid; v_sup uuid; v_inv uuid;
  v_exp uuid; v_rev uuid; v_col uuid; v_crev uuid; v_pay uuid; v_prev uuid;
  v_bal0 numeric; v_bal1 numeric; v_bal2 numeric;
  v_due0 numeric; v_due1 numeric; v_due2 numeric;
  v_pay0 numeric; v_pay1 numeric; v_pay2 numeric;
  v_sum numeric; v_n int; v_doc text;
begin
  select fm.user_id into v_user from public.factory_memberships fm where fm.active order by fm.created_at, fm.user_id limit 1;
  perform set_config('request.jwt.claims', json_build_object('sub', v_user::text)::text, true);

  select id into v_cat from public.expense_categories where active order by id limit 1;
  select id into v_acc from public.money_accounts where active order by id limit 1;
  v_doc := 'QA-' || substr(md5(random()::text),1,8);

  -- ===== مصروف =====
  select coalesce(sum(balance),0) into v_bal0 from public.v_money_balances where account_id = v_acc;
  v_exp := public.post_expense(v_doc||'-EXP', v_cat, current_date, 50, 'variable', v_acc, 'اختبار إلغاء مصروف', 'test');
  select coalesce(sum(balance),0) into v_bal1 from public.v_money_balances where account_id = v_acc;
  if v_bal1 <> v_bal0 - 50 then
    insert into t_log values ('FAIL E1 المصروف مالقلش الخزنة زي المتوقع ('||v_bal1||')');
  else
    insert into t_log values ('PASS E1 المصروف نقص الخزنة 50');
  end if;

  v_rev := public.post_expense_reversal(v_exp, v_doc||'-EXP-CAN', 'غلط في المبلغ');
  select coalesce(sum(balance),0) into v_bal2 from public.v_money_balances where account_id = v_acc;
  if v_bal2 <> v_bal0 then
    insert into t_log values ('FAIL E2 إلغاء المصروف مرجّعش الخزنة ('||v_bal2||' بدل '||v_bal0||')');
  else
    insert into t_log values ('PASS E2 إلغاء المصروف رجّع الخزنة بالظبط');
  end if;

  select amount into v_sum from public.expenses where id = v_rev;
  if v_sum <> -50 then
    insert into t_log values ('FAIL E3 مستند الإلغاء مش بالسالب ('||v_sum||')');
  else
    insert into t_log values ('PASS E3 مستند الإلغاء سالب -50 والأصل 50 ما اتغيرش');
  end if;

  if (select amount from public.expenses where id = v_exp) <> 50 then
    insert into t_log values ('FAIL E4 الأصل اتعدل');
  else
    insert into t_log values ('PASS E4 الأصل زي ما هو');
  end if;

  begin
    perform public.post_expense_reversal(v_exp, v_doc||'-EXP-CAN2', 'محاولة تانية');
    insert into t_log values ('FAIL E5 إلغاء تاني اتنفذ');
  exception when others then
    insert into t_log values ('PASS E5 إلغاء تاني مرفوض: '||sqlerrm);
  end;

  begin
    perform public.post_expense_reversal(v_rev, v_doc||'-EXP-CAN3', 'إلغاء الإلغاء');
    insert into t_log values ('FAIL E6 إلغاء مستند إلغاء اتنفذ');
  exception when others then
    insert into t_log values ('PASS E6 إلغاء مستند الإلغاء مرفوض: '||sqlerrm);
  end;

  begin
    perform public.post_expense(v_doc||'-EXP2', v_cat, current_date, 10, 'variable', v_acc, 'اختبار سبب', 'x');
    perform public.post_expense_reversal((select id from public.expenses where expense_number = v_doc||'-EXP2'), v_doc||'-EXP2-CAN', 'ab');
    insert into t_log values ('FAIL E7 سبب قصير اتقبل');
  exception when others then
    insert into t_log values ('PASS E7 سبب قصير مرفوض: '||sqlerrm);
  end;

  -- ===== تحصيل عميل =====
  -- فاتورة جديدة جوه المعاملة عشان مسار التحصيل يتجرب على الحقيقي
  declare v_model uuid; v_res jsonb;
  begin
    select model_id into v_model from public.v_ready_balances where ready_pieces >= 1 order by model_id limit 1;
    select id into v_cust from public.customers order by created_at limit 1;
    if v_model is not null and v_cust is not null then
      v_res := public.post_sale_and_invoice_v2(v_doc||'-SALE', current_date,
        jsonb_build_array(jsonb_build_object('model_id', v_model, 'quantity', 1, 'unit_price', 100)),
        v_cust, null, null);
      v_inv := (v_res->>'invoice_id')::uuid;
    end if;
  end;

  if v_cust is null then
    insert into t_log values ('SKIP C0 مفيش فاتورة عليها متأخرات لاختبار التحصيل');
  else
    select outstanding_total into v_due0 from public.v_invoice_balances where invoice_id = v_inv;
    v_col := public.post_customer_collection_account(v_cust, 5, current_date, v_acc, v_doc||'-COL', 'اختبار');
    select outstanding_total into v_due1 from public.v_invoice_balances where invoice_id = v_inv;
    select coalesce(sum(amount),0) into v_sum from public.collection_allocations where collection_id = v_col;
    if v_due1 <> v_due0 - v_sum then
      insert into t_log values ('FAIL C1 متأخرات الفاتورة مش متسقة مع التخصيص ('||v_sum||')');
    else
      insert into t_log values ('PASS C1 التحصيل اتخصّص صح على الفاتورة ('||v_sum||')');
    end if;

    v_crev := public.post_collection_reversal(v_col, v_doc||'-COL-CAN', 'العميل دفع بالغلط على الفاتورة');
    select outstanding_total into v_due2 from public.v_invoice_balances where invoice_id = v_inv;
    if v_due2 <> v_due0 then
      insert into t_log values ('FAIL C2 إلغاء التحصيل مرجّعش متأخرات الفاتورة ('||v_due2||' بدل '||v_due0||')');
    else
      insert into t_log values ('PASS C2 إلغاء التحصيل رجّع متأخرات الفاتورة بالظبط');
    end if;

    declare v_orig numeric;
    begin
      select coalesce(sum(amount),0) into v_orig from public.collection_allocations where collection_id = v_col;
      select coalesce(sum(amount),0) into v_sum from public.collection_allocations where collection_id = v_crev;
      if v_sum <> -v_orig then
        insert into t_log values ('FAIL C3 تخصيصات الإلغاء مش معكوسة ('||v_sum||' مقابل '||v_orig||')');
      else
        insert into t_log values ('PASS C3 تخصيصات الفاتورة اتعكست ('||v_sum||' مقابل '||v_orig||')');
      end if;
    end;

    begin
      perform public.post_collection_reversal(v_col, v_doc||'-COL-CAN2', 'محاولة تانية');
      insert into t_log values ('FAIL C4 إلغاء تحصيل تاني اتنفذ');
    exception when others then
      insert into t_log values ('PASS C4 إلغاء تحصيل تاني مرفوض: '||sqlerrm);
    end;
  end if;

  -- ===== دفع مورد =====
  select supplier_id into v_sup from public.v_supplier_account_balances where payable_balance >= 5 order by supplier_id limit 1;
  if v_sup is null then
    insert into t_log values ('SKIP P0 مفيش مورد عليه رصيد لاختبار الدفع');
  else
    select payable_balance into v_pay0 from public.v_supplier_account_balances where supplier_id = v_sup;
    v_pay := public.post_supplier_payment_account(v_sup, 5, current_date, v_acc, v_doc||'-PAY', 'اختبار');
    select payable_balance into v_pay1 from public.v_supplier_account_balances where supplier_id = v_sup;
    if v_pay1 <> v_pay0 - 5 then
      insert into t_log values ('FAIL P1 الدفعة مانقّصتش رصيد المورد');
    else
      insert into t_log values ('PASS P1 الدفعة نقّصت رصيد المورد 5');
    end if;

    v_prev := public.post_supplier_payment_reversal(v_pay, v_doc||'-PAY-CAN', 'دفعة على مورد غلط');
    select payable_balance into v_pay2 from public.v_supplier_account_balances where supplier_id = v_sup;
    if v_pay2 <> v_pay0 then
      insert into t_log values ('FAIL P2 إلغاء الدفعة مرجّعش رصيد المورد ('||v_pay2||' بدل '||v_pay0||')');
    else
      insert into t_log values ('PASS P2 إلغاء الدفعة رجّع رصيد المورد بالظبط');
    end if;

    select coalesce(sum(amount),0) into v_sum from public.supplier_payment_allocations where supplier_payment_id = v_prev;
    select coalesce(sum(amount),0) into v_pay1 from public.supplier_payment_allocations where supplier_payment_id = v_pay;
    if v_sum <> -v_pay1 then
      insert into t_log values ('FAIL P3 تخصيصات الإلغاء مش معكوسة ('||v_sum||' مقابل '||v_pay1||')');
    else
      insert into t_log values ('PASS P3 تخصيصات أمر الشراء اتعكست ('||v_sum||')');
    end if;
  end if;

  -- ===== المستندات في مكان واحد =====
  select count(*) into v_n from public.v_reversal_documents where document_number like 'QA-%';
  if v_n >= 3 then
    insert into t_log values ('PASS V1 كل مستندات الإلغاء ظاهرة في v_reversal_documents ('||v_n||')');
  else
    insert into t_log values ('FAIL V1 مستندات الإلغاء ناقصة في العرض ('||v_n||')');
  end if;
end $$;

do $$
declare s text;
begin
  select string_agg(line, E'\n' order by line) into s from t_log;
  raise exception 'TESTRESULTS%', E'\n'||s;
end $$;

rollback;
