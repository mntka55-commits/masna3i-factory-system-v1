-- الاختبار الكامل قبل قفل التعديل: كل العمليات الحقيقية تحت قفل UPDATE/DELETE
-- على جداول المستندات. كله جوه معاملة وترجع rollback.
begin;

create temp table t_log(line text) on commit drop;

-- القفل (نفس اللي هيتنشر) جوه المعاملة
create or replace function private.block_committed_document_change()
returns trigger language plpgsql set search_path to 'public' as $function$
begin
  if old.xmin = pg_current_xact_id()::xid then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;
  raise exception 'المستند ده متسجل: التعديل أو الحذف المباشر ممنوع. استخدم مستند إلغاء أو مستند عكس';
end;
$function$;

do $$
declare t text;
begin
  foreach t in array array[
    'invoices','invoice_lines','sales','sale_lines','sale_ready_allocations',
    'returns','return_lines','return_line_sale_ready_allocations',
    'purchase_invoices','purchase_lines','expenses','collections','collection_allocations',
    'supplier_payments','supplier_payment_allocations'
  ]
  loop
    execute format('drop trigger if exists lock_document_mutation on public.%I', t);
    execute format('create trigger lock_document_mutation before update or delete on public.%I for each row execute function private.block_committed_document_change()', t);
  end loop;
end $$;

do $$
declare
  v_user uuid; v_model uuid; v_cust uuid; v_sup uuid; v_acc uuid; v_cat uuid; v_fab uuid;
  v_doc text; v_res jsonb; v_sale uuid; v_inv uuid; v_n int; v_num numeric; v_txt text;
begin
  select fm.user_id into v_user from public.factory_memberships fm where fm.active order by fm.created_at limit 1;
  perform set_config('request.jwt.claims', json_build_object('sub', v_user::text)::text, true);
  v_doc := 'QA-REG-' || substr(md5(random()::text),1,6);
  select id into v_acc from public.money_accounts where active order by id limit 1;
  select id into v_cat from public.expense_categories where active order by id limit 1;
  select id into v_cust from public.customers order by created_at limit 1;
  select id into v_sup from public.suppliers order by created_at limit 1;
  select id into v_fab from public.materials where kind='fabric' order by code limit 1;
  select model_id into v_model from public.v_ready_balances where ready_pieces >= 3 order by model_id limit 1;

  -- A) بيع عادي
  begin
    v_res := public.post_sale_and_invoice_v2(v_doc||'-A', current_date,
      jsonb_build_array(jsonb_build_object('model_id', v_model, 'quantity', 1, 'unit_price', 100)), v_cust, null, null);
    v_sale := (v_res->>'sale_id')::uuid; v_inv := (v_res->>'invoice_id')::uuid;
    select count(*) into v_n from public.invoice_lines where invoice_id = v_inv;
    select count(*) into v_n from public.sale_ready_allocations a join public.sale_lines sl on sl.id=a.sale_line_id where sl.sale_id = v_sale;
    insert into t_log values (case when v_n > 0 then 'PASS A بيع عادي كامل (فاتورة + بنود + تخصيصات)' else 'FAIL A البيع مطلعش تخصيصات' end);
  exception when others then
    insert into t_log values ('FAIL A البيع العادي: '||sqlerrm);
  end;

  -- A2) بيع بعميل خارجي (بيعمل update على صف البيع في نفس المعاملة)
  begin
    v_res := public.post_sale_and_invoice_v2(v_doc||'-A2', current_date,
      jsonb_build_array(jsonb_build_object('model_id', v_model, 'quantity', 1, 'unit_price', 100)), null, 'عميل خارجي اختبار', null);
    select external_customer_name into v_txt from public.sales where id = (v_res->>'sale_id')::uuid;
    insert into t_log values (case when v_txt = 'عميل خارجي اختبار' then 'PASS A2 بيع بعميل خارجي والاسم اتكتب' else 'FAIL A2 اسم العميل الخارجي مش مكتوب' end);
  exception when others then
    insert into t_log values ('FAIL A2 العميل الخارجي تحت القفل: '||sqlerrm);
  end;

  -- B) بيع تصفية بإجمالي متفق عليه
  begin
    v_res := public.post_clearance_sale_and_invoice_v3(v_doc||'-B', current_date,
      jsonb_build_array(
        jsonb_build_object('model_id', v_model, 'quantity', 1, 'unit_price', 150),
        jsonb_build_object('model_id', v_model, 'quantity', 1, 'unit_price', 100)),
      v_cust, null, null, 250);
    v_inv := (v_res->>'invoice_id')::uuid;
    select sum(agreed_line_total) into v_num from public.invoice_lines where invoice_id = v_inv;
    select agreed_total into v_n from public.invoices where id = v_inv;
    if v_num = 250 and v_n = 250 then
      insert into t_log values ('PASS B تصفية بإجمالي متفق عليه 250 والتوزيع مضبوط');
    else
      insert into t_log values ('FAIL B التصفية بالإجمالي: مجموع البنود '||coalesce(v_num::text,'null')||' والإجمالي '||coalesce(v_n::text,'null'));
    end if;
  exception when others then
    insert into t_log values ('FAIL B التصفية بالإجمالي: '||sqlerrm);
  end;

  -- C) بيع تصفية من غير إجمالي
  begin
    v_res := public.post_clearance_sale_and_invoice_v3(v_doc||'-C', current_date,
      jsonb_build_array(jsonb_build_object('model_id', v_model, 'quantity', 1, 'unit_price', 90)), v_cust, null, null, null);
    insert into t_log values ('PASS C تصفية من غير إجمالي متفق عليه');
  exception when others then
    insert into t_log values ('FAIL C تصفية من غير إجمالي: '||sqlerrm);
  end;

  -- D) مرتجع جزئي ثم كامل
  begin
    -- مخزون إضافي جوه المعاملة المرتجعة عشان البنود تلاقي قطع
    update public.ready_lots set original_pieces = original_pieces + 20, remaining_pieces = remaining_pieces + 20
    where id = (select id from public.ready_lots where model_id = v_model order by created_at, id limit 1);
    v_res := public.post_sale_and_invoice_v2(v_doc||'-D', current_date,
      jsonb_build_array(jsonb_build_object('model_id', v_model, 'quantity', 2, 'unit_price', 100)), v_cust, null, null);
    v_sale := (v_res->>'sale_id')::uuid;
    declare v_line uuid;
    begin
      select id into v_line from public.sale_lines where sale_id = v_sale limit 1;
      perform public.post_sale_discount_return(v_doc||'-D1', v_sale, current_date,
        jsonb_build_array(jsonb_build_object('sale_line_id', v_line, 'quantity', 1, 'condition', 'good_ready')), 'مرتجع جزئي');
      perform public.post_sale_discount_return(v_doc||'-D2', v_sale, current_date,
        jsonb_build_array(jsonb_build_object('sale_line_id', v_line, 'quantity', 1, 'condition', 'good_ready')), 'باقي الكمية');
      select count(*) into v_n from public.returns where sale_id = v_sale;
      insert into t_log values (case when v_n = 2 then 'PASS D مرتجع جزئي ثم كامل (مستندين)' else 'FAIL D عدد مستندات المرتجع '||v_n end);
    end;
  exception when others then
    insert into t_log values ('FAIL D المرتجع: '||sqlerrm);
  end;

  -- E) تحصيل + إلغاء تحصيل
  begin
    declare v_col uuid;
    begin
      v_col := public.post_customer_collection_account(v_cust, 1, current_date, v_acc, v_doc||'-E', 'اختبار');
      perform public.post_collection_reversal(v_col, v_doc||'-E-CAN', 'اختبار إلغاء');
      insert into t_log values ('PASS E تحصيل ثم إلغاء تحصيل');
    end;
  exception when others then
    insert into t_log values ('FAIL E التحصيل: '||sqlerrm);
  end;

  -- F) شراء + دفع مورد + إلغاء دفع
  begin
    declare v_pay uuid; v_pi uuid;
    begin
      v_pi := public.post_purchase(v_doc||'-F', v_sup, current_date,
        jsonb_build_array(jsonb_build_object('material_id', v_fab, 'quantity', 5, 'unit_price', 10)), 'اختبار');
      v_pay := public.post_supplier_payment_account(v_sup, 5, current_date, v_acc, v_doc||'-F-PAY', 'اختبار');
      perform public.post_supplier_payment_reversal(v_pay, v_doc||'-F-CAN', 'اختبار إلغاء');
      insert into t_log values ('PASS F شراء ثم دفع مورد ثم إلغاء الدفع');
    end;
  exception when others then
    insert into t_log values ('FAIL F الشراء/الدفع: '||sqlerrm);
  end;

  -- G) مصروف + إلغاء مصروف
  begin
    declare v_exp uuid;
    begin
      v_exp := public.post_expense(v_doc||'-G', v_cat, current_date, 20, 'variable', v_acc, 'اختبار', 'اختبار');
      perform public.post_expense_reversal(v_exp, v_doc||'-G-CAN', 'اختبار إلغاء');
      insert into t_log values ('PASS G مصروف ثم إلغاء مصروف');
    end;
  exception when others then
    insert into t_log values ('FAIL G المصروف: '||sqlerrm);
  end;

  -- H) قص + WIP→READY
  begin
    declare v_cut uuid; v_lot uuid; v_ready uuid;
    begin
      v_cut := public.post_cutting(v_model, current_date, 2,
        jsonb_build_array(jsonb_build_object('material_id', v_fab, 'quantity', 2)), v_doc||'-H', 'اختبار');
      select id into v_lot from public.wip_lots where cutting_operation_id = v_cut;
      v_ready := public.post_wip_to_ready(v_lot, 1, v_doc||'-H-R');
      insert into t_log values ('PASS H قص ثم نقل قطعة للجاهز');
    end;
  exception when others then
    insert into t_log values ('FAIL H القص: '||sqlerrm);
  end;

  -- I) إلغاء فاتورة + الحماية المؤقتة
  begin
    declare v_res2 jsonb; v_inv2 uuid; v_sale2 uuid; v_col2 uuid; v_blocked boolean := false;
    begin
      v_res2 := public.post_sale_and_invoice_v2(v_doc||'-I', current_date,
        jsonb_build_array(jsonb_build_object('model_id', v_model, 'quantity', 1, 'unit_price', 100)), v_cust, null, null);
      v_sale2 := (v_res2->>'sale_id')::uuid; v_inv2 := (v_res2->>'invoice_id')::uuid;
      v_col2 := public.post_customer_collection_account(v_cust, 1, current_date, v_acc, v_doc||'-I-COL', 'اختبار');
      begin
        perform public.cancel_sale_invoice(v_inv2, v_doc||'-I-CAN', 'محاولة');
      exception when others then
        v_blocked := sqlerrm like '%حالة الدفع مش مؤكدة%';
      end;
      perform public.post_collection_reversal(v_col2, v_doc||'-I-COLCAN', 'إلغاء التحصيل');
      perform public.cancel_sale_invoice(v_inv2, v_doc||'-I-CAN2', 'إلغاء بعد إلغاء التحصيل');
      insert into t_log values (case when v_blocked then 'PASS I الحماية المؤقتة رفضت الأول وبعدين الإلغاء عدّى' else 'FAIL I الحماية المؤقتة مرفضتش' end);
    end;
  exception when others then
    insert into t_log values ('FAIL I إلغاء الفاتورة: '||sqlerrm);
  end;

  -- J) القفل نفسه: تعديل مستند متسجل مرفوض
  begin
    declare v_old uuid; v_num2 text;
    begin
      select id, invoice_number into v_old, v_num2 from public.invoices order by created_at limit 1;
      begin
        update public.invoices set invoice_number = v_num2 where id = v_old;
        insert into t_log values ('FAIL J تعديل فاتورة متسجلة اتنفذ');
      exception when others then
        insert into t_log values (case when sqlerrm like '%متسجل%' then 'PASS J تعديل مستند متسجل مرفوض' else 'FAIL J رسالة غير متوقعة: '||sqlerrm end);
      end;
    end;
  end;
end $$;

do $$
declare s text;
begin
  select string_agg(line, E'\n' order by line) into s from t_log;
  raise exception 'TESTRESULTS%', E'\n'||s;
end $$;

rollback;
