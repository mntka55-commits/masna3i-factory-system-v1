-- قفل المستندات: ممنوع تعديل أو حذف مستند متسجل، ومسموح للصف اللي في نفس
-- المعاملة (زي إنشاء الفاتورة). والبرنامج نفسه لسه شغال. كله rollback.
begin;

create temp table t_log(line text) on commit drop;

do $$
declare
  v_user uuid; v_model uuid; v_cust uuid; v_doc text; v_res jsonb;
  v_inv uuid; v_sale uuid; v_num text; v_n int;
begin
  select fm.user_id into v_user from public.factory_memberships fm where fm.active order by fm.created_at limit 1;
  perform set_config('request.jwt.claims', json_build_object('sub', v_user::text)::text, true);
  v_doc := 'QA-LOCK-' || substr(md5(random()::text),1,6);

  -- T2 حذف مستند متسجل مرفوض
  select id, invoice_number into v_inv, v_num from public.invoices order by created_at limit 1;
  if v_inv is null then
    insert into t_log values ('SKIP L2 مفيش فاتورة متسجلة لاختبار الحذف');
  else
    begin
      delete from public.invoices where id = v_inv;
      insert into t_log values ('FAIL L2 حذف فاتورة متسجلة اتنفذ');
    exception when others then
      insert into t_log values ('PASS L2 حذف فاتورة متسجلة مرفوض');
    end;
  end if;

  -- T3 نفس المعاملة: صف جديد يتعدل عادي
  begin
    insert into public.expenses(expense_number, category_id, expense_date, amount, cost_type, account_id, description)
    values (v_doc||'-E', (select id from public.expense_categories where active limit 1), current_date, 10, 'variable',
            (select id from public.money_accounts where active limit 1), 'اختبار قفل');
    update public.expenses set description = 'اختبار قفل - تعديل' where expense_number = v_doc||'-E';
    delete from public.expenses where expense_number = v_doc||'-E';
    insert into t_log values ('PASS L3 الصف اللي في نفس المعاملة بيتمسح عادي');
  exception when others then
    insert into t_log values ('FAIL L3 الصف الجديد اتمنع: '||sqlerrm);
  end;

  -- T4 البيع لسه شغال (بيع بيعدل صف في نفس المعاملة)
  select model_id into v_model from public.v_ready_balances where ready_pieces >= 1 order by model_id limit 1;
  select id into v_cust from public.customers order by created_at limit 1;
  if v_model is null or v_cust is null then
    insert into t_log values ('SKIP L4 مفيش مخزون أو عميل');
  else
    begin
      v_res := public.post_sale_and_invoice_v2(v_doc||'-S', current_date,
        jsonb_build_array(jsonb_build_object('model_id', v_model, 'quantity', 1, 'unit_price', 100)),
        v_cust, null, null);
      insert into t_log values ('PASS L4 البيع لسه شغال بعد القفل');
    exception when others then
      insert into t_log values ('FAIL L4 البيع اتكسر بعد القفل: '||sqlerrm);
    end;
  end if;

  -- T5 التحصيل لسه شغال
  begin
    perform public.post_customer_collection_account(v_cust, 1, current_date,
      (select id from public.money_accounts where active limit 1), v_doc||'-COL', 'اختبار');
    insert into t_log values ('PASS L5 التحصيل لسه شغال بعد القفل');
  exception when others then
    insert into t_log values ('FAIL L5 التحصيل اتكسر: '||sqlerrm);
  end;

  -- T6 المصروف لسه شغال
  begin
    perform public.post_expense(v_doc||'-E2', (select id from public.expense_categories where active limit 1),
      current_date, 15, 'variable', (select id from public.money_accounts where active limit 1), 'اختبار', 'اختبار');
    insert into t_log values ('PASS L6 المصروف لسه شغال بعد القفل');
  exception when others then
    insert into t_log values ('FAIL L6 المصروف اتكسر: '||sqlerrm);
  end;
end $$;

do $$
declare s text;
begin
  select string_agg(line, E'\n' order by line) into s from t_log;
  raise exception 'TESTRESULTS%', E'\n'||s;
end $$;

rollback;
