-- مستند الخصم: مبلغ على الفاتورة من غير أي حركة مخزون، منفصل عن المرتجع.
begin;

create temp table t_log(line text) on commit drop;

do $$
declare
  v_user uuid; v_model uuid; v_cust uuid; v_doc text; v_res jsonb; v_sale uuid; v_inv uuid;
  v_ready0 int; v_ready1 int; v_id uuid; v_n int; v_amt numeric;
begin
  select fm.user_id into v_user from public.factory_memberships fm where fm.active order by fm.created_at limit 1;
  perform set_config('request.jwt.claims', json_build_object('sub', v_user::text)::text, true);
  v_doc := 'QA-DSC-' || substr(md5(random()::text),1,6);
  select model_id into v_model from public.v_ready_balances where ready_pieces >= 1 order by model_id limit 1;
  select id into v_cust from public.customers order by created_at limit 1;

  update public.ready_lots set original_pieces = original_pieces + 20, remaining_pieces = remaining_pieces + 20
  where id = (select id from public.ready_lots where model_id = v_model order by created_at, id limit 1);

  v_res := public.post_sale_and_invoice_v2(v_doc||'-S', current_date,
    jsonb_build_array(jsonb_build_object('model_id', v_model, 'quantity', 2, 'unit_price', 100)), v_cust, null, null);
  v_sale := (v_res->>'sale_id')::uuid; v_inv := (v_res->>'invoice_id')::uuid;

  select coalesce(sum(ready_pieces),0) into v_ready0 from public.v_ready_balances where model_id = v_model;

  v_id := public.post_sale_discount(v_sale, v_doc||'-D', 40, 'خصم على الفاتورة');

  select coalesce(sum(ready_pieces),0) into v_ready1 from public.v_ready_balances where model_id = v_model;
  insert into t_log values (case when v_ready1 = v_ready0 then 'PASS T1 الخصم ماعملش أي حركة مخزون' else 'FAIL T1 الخصم غيّر المخزون' end);

  select amount into v_amt from public.sale_discounts where id = v_id;
  insert into t_log values (case when v_amt = 40 then 'PASS T2 مبلغ الخصم متسجل 40' else 'FAIL T2 مبلغ الخصم غلط' end);

  select count(*) into v_n from public.returns where sale_id = v_sale;
  insert into t_log values (case when v_n = 0 then 'PASS T3 الخصم ماعملش مستند مرتجع' else 'FAIL T3 الخصم عمل مستند مرتجع' end);

  begin
    perform public.post_sale_discount(v_sale, v_doc||'-D2', 500, 'خصم أكبر من الباقي');
    insert into t_log values ('FAIL T4 خصم أكبر من الباقي اتقبل');
  exception when others then
    insert into t_log values ('PASS T4 خصم أكبر من الباقي مرفوض: '||sqlerrm);
  end;

  begin
    perform public.post_sale_discount(v_sale, v_doc||'-D3', 10, 'ab');
    insert into t_log values ('FAIL T5 سبب قصير اتقبل');
  exception when others then
    insert into t_log values ('PASS T5 سبب قصير مرفوض');
  end;

  begin
    perform public.post_sale_discount(v_sale, v_doc||'-D', 10, 'رقم مكرر');
    insert into t_log values ('FAIL T6 رقم مستند مكرر اتقبل');
  exception when others then
    insert into t_log values ('PASS T6 رقم مستند مكرر مرفوض');
  end;

  -- الخصم والمرتجع مع بعض على نفس الفاتورة
  begin
    declare v_line uuid;
    begin
      select id into v_line from public.sale_lines where sale_id = v_sale limit 1;
      perform public.post_sale_discount_return(v_doc||'-R', v_sale, current_date,
        jsonb_build_array(jsonb_build_object('sale_line_id', v_line, 'quantity', 1, 'condition', 'good_ready')), 'مرتجع قطعة');
      perform public.post_sale_discount(v_sale, v_doc||'-D4', 10, 'خصم بعد المرتجع');
      insert into t_log values ('PASS T7 خصم ومرتجع على نفس الفاتورة (منفصلين)');
    end;
  exception when others then
    insert into t_log values ('FAIL T7 خصم ومرتجع مع بعض: '||sqlerrm);
  end;
end $$;

do $$
declare s text;
begin
  select string_agg(line, E'\n' order by line) into s from t_log;
  raise exception 'TESTRESULTS%', E'\n'||s;
end $$;

rollback;
