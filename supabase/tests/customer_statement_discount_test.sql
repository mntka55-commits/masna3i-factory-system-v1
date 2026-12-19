-- كشف حساب العميل: الخصم سطر لوحده والمرتجع سطر لوحده بعدد القطع، والإجمالي مضبوط.
begin;

create temp table t_log(line text) on commit drop;

do $$
declare
  v_user uuid; v_model uuid; v_cust uuid; v_doc text; v_res jsonb; v_sale uuid;
  v_line uuid; v_n int; v_txt text; v_bal numeric; v_debit numeric; v_credit numeric;
begin
  select fm.user_id into v_user from public.factory_memberships fm where fm.active order by fm.created_at limit 1;
  perform set_config('request.jwt.claims', json_build_object('sub', v_user::text)::text, true);
  v_doc := 'QA-STM-' || substr(md5(random()::text),1,6);
  select model_id into v_model from public.v_ready_balances where ready_pieces >= 1 order by model_id limit 1;
  select id into v_cust from public.customers order by created_at limit 1;

  update public.ready_lots set original_pieces = original_pieces + 20, remaining_pieces = remaining_pieces + 20
  where id = (select id from public.ready_lots where model_id = v_model order by created_at, id limit 1);

  -- فاتورة 200
  v_res := public.post_sale_and_invoice_v2(v_doc||'-S', current_date,
    jsonb_build_array(jsonb_build_object('model_id', v_model, 'quantity', 2, 'unit_price', 100)), v_cust, null, null);
  v_sale := (v_res->>'sale_id')::uuid;
  select id into v_line from public.sale_lines where sale_id = v_sale limit 1;

  -- مرتجع قطعة (100) وخصم 40
  perform public.post_sale_discount_return(v_doc||'-R', v_sale, current_date,
    jsonb_build_array(jsonb_build_object('sale_line_id', v_line, 'quantity', 1, 'condition', 'good_ready')), 'مرتجع اختبار');
  perform public.post_sale_discount(v_sale, v_doc||'-D', 40, 'خصم اختبار');

  -- سطر المرتجع
  select count(*) into v_n from public.v_customer_account_statement
  where customer_id = v_cust and event_type = 'return' and reference = v_doc||'-R';
  select event_label into v_txt from public.v_customer_account_statement
  where customer_id = v_cust and event_type = 'return' and reference = v_doc||'-R';
  if v_n = 1 and v_txt like '%1 قطعة%' then
    insert into t_log values ('PASS S1 سطر المرتجع ظاهر بعدد القطع: '||v_txt);
  else
    insert into t_log values ('FAIL S1 سطر المرتجع: عدد='||v_n||' وصف='||coalesce(v_txt,'-'));
  end if;

  -- سطر الخصم
  select count(*) into v_n from public.v_customer_account_statement
  where customer_id = v_cust and event_type = 'discount' and reference = v_doc||'-D';
  select credit_amount into v_credit from public.v_customer_account_statement
  where customer_id = v_cust and event_type = 'discount' and reference = v_doc||'-D';
  if v_n = 1 and v_credit = 40 then
    insert into t_log values ('PASS S2 سطر الخصم ظاهر لوحده بقيمة 40 ومن غير قطع');
  else
    insert into t_log values ('FAIL S2 سطر الخصم: عدد='||v_n||' قيمة='||coalesce(v_credit::text,'-'));
  end if;

  -- الرصيد الجاري: 200 − 100 − 40 = 60
  select running_balance into v_bal from public.v_customer_account_statement
  where customer_id = v_cust
  order by event_date desc, event_rank desc, source_created_at desc, source_id desc
  limit 1;
  if v_bal = 60 then
    insert into t_log values ('PASS S3 الرصيد الجاري في آخر الكشف = 60 (200 − 100 − 40)');
  else
    insert into t_log values ('FAIL S3 الرصيد الجاري = '||coalesce(v_bal::text,'null'));
  end if;

  -- مفيش سطر خصم فيه ذكر قطع
  select count(*) into v_n from public.v_customer_account_statement
  where customer_id = v_cust and event_type = 'discount' and (event_label like '%قطعة%' or notes like '%قطعة%');
  insert into t_log values (case when v_n = 0 then 'PASS S4 سطر الخصم مافيهوش أي ذكر لقطع' else 'FAIL S4 سطر الخصم فيه ذكر قطع' end);
end $$;

do $$
declare s text;
begin
  select string_agg(line, E'\n' order by line) into s from t_log;
  raise exception 'TESTRESULTS%', E'\n'||s;
end $$;

rollback;
