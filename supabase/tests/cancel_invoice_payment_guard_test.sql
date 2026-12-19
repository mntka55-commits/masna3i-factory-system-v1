-- حماية fail-closed: إلغاء الفاتورة بيترفض لو العميل عنده تحصيل في نفس فترة
-- الفاتورة أو بعدها، وبيرجع مسموح بعد ما التحصيل يتلغي بمستند عكس. كله rollback.
begin;

create temp table t_log(line text) on commit drop;

do $$
declare
  v_user uuid; v_model uuid; v_cust uuid; v_acc uuid; v_doc text; v_res jsonb;
  v_sale uuid; v_inv uuid; v_col uuid; v_rev uuid; v_msg text;
begin
  select fm.user_id into v_user from public.factory_memberships fm where fm.active order by fm.created_at limit 1;
  perform set_config('request.jwt.claims', json_build_object('sub', v_user::text)::text, true);
  v_doc := 'QA-GRD-' || substr(md5(random()::text),1,6);
  select id into v_acc from public.money_accounts where active order by id limit 1;
  select model_id into v_model from public.v_ready_balances where ready_pieces >= 1 order by model_id limit 1;
  select id into v_cust from public.customers order by created_at limit 1;

  if v_model is null or v_cust is null or v_acc is null then
    insert into t_log values ('SKIP G0 بيانات ناقصة للاختبار');
  else
    -- فاتورة جديدة
    v_res := public.post_sale_and_invoice_v2(v_doc||'-S', current_date,
      jsonb_build_array(jsonb_build_object('model_id', v_model, 'quantity', 1, 'unit_price', 100)),
      v_cust, null, null);
    v_sale := (v_res->>'sale_id')::uuid;
    v_inv := (v_res->>'invoice_id')::uuid;

    -- تحصيل بعد تاريخ الفاتورة
    v_col := public.post_customer_collection_account(v_cust, 30, current_date, v_acc, v_doc||'-COL', 'اختبار حماية');

    begin
      perform public.cancel_sale_invoice(v_inv, v_doc||'-CAN', 'محاولة مع تحصيل');
      insert into t_log values ('FAIL G1 إلغاء فاتورة عليها تحصيل اتنفذ');
    exception when others then
      v_msg := sqlerrm;
      if v_msg like '%حالة الدفع مش مؤكدة%' then
        insert into t_log values ('PASS G1 الإلغاء مرفوض بسبب حالة الدفع: '||v_msg);
      else
        insert into t_log values ('FAIL G1 رسالة غير متوقعة: '||v_msg);
      end if;
    end;

    -- إلغاء التحصيل بمستند عكس
    v_rev := public.post_collection_reversal(v_col, v_doc||'-COL-CAN', 'التحصيل ده مش للفاتورة دي');
    begin
      v_res := public.cancel_sale_invoice(v_inv, v_doc||'-CAN2', 'بعد إلغاء التحصيل');
      if (v_res->>'pieces')::int = 1 then
        insert into t_log values ('PASS G2 بعد إلغاء التحصيل، إلغاء الفاتورة بقى مسموح');
      else
        insert into t_log values ('FAIL G2 عدد القطع غير متوقع');
      end if;
    exception when others then
      insert into t_log values ('FAIL G2 الإلغاء فضل مرفوض بعد إلغاء التحصيل: '||sqlerrm);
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
