-- Runs entirely inside a rolled-back transaction. Nothing is kept.
-- Expected final result: every line starts with PASS.
begin;

create temp table t_log(line text) on commit drop;

do $$
declare
  v_model uuid; v_material uuid; v_customer uuid; v_supplier uuid; v_account uuid;
  v_ob uuid; v_wip record; v_ready record; v_other int; v_n int;
  v_user uuid;
begin
  select fm.user_id into v_user from public.factory_memberships fm
  where fm.active order by fm.created_at, fm.user_id limit 1;
  perform set_config('request.jwt.claims', json_build_object('sub', v_user::text)::text, true);

  select id into v_model from public.models limit 1;
  select id into v_material from public.materials limit 1;
  select id into v_customer from public.customers limit 1;
  select id into v_supplier from public.suppliers limit 1;
  select id into v_account from public.money_accounts where active limit 1;

  -- T1 WIP opening creates a real WIP lot
  v_ob := public.post_opening_balance('wip', current_date, p_model_id=>v_model, p_quantity=>10, p_unit_cost=>25);
  select * into v_wip from public.wip_lots where source_opening_balance_id = v_ob;
  if v_wip.id is null then
    insert into t_log values ('FAIL T1 no wip lot created');
  elsif v_wip.cutting_operation_id is not null or v_wip.remaining_pieces <> 10
        or v_wip.original_pieces <> 10 or v_wip.unit_cost_snapshot <> 25 or v_wip.model_id <> v_model then
    insert into t_log values ('FAIL T1 wip lot has wrong shape');
  else
    insert into t_log values ('PASS T1 wip opening creates one wip lot, 10 pieces @25, no cutting operation');
  end if;

  -- T1b it shows up in the WIP view
  select coalesce(sum(wip_pieces),0) into v_n from public.v_wip_balances where model_id = v_model;
  insert into t_log values (case when v_n >= 10 then 'PASS T1b wip view counts the opening lot'
                                 else 'FAIL T1b wip view does not count the opening lot' end);

  -- T2 duplicate WIP opening for the same model refused
  begin
    perform public.post_opening_balance('wip', current_date, p_model_id=>v_model, p_quantity=>5, p_unit_cost=>20);
    insert into t_log values ('FAIL T2 second wip opening accepted');
  exception when others then
    insert into t_log values ('PASS T2 second wip opening refused: '||sqlerrm);
  end;

  -- T3 fractional pieces refused
  begin
    perform public.post_opening_balance('wip', current_date, p_model_id=>v_model, p_quantity=>2.5, p_unit_cost=>20);
    insert into t_log values ('FAIL T3 fractional wip quantity accepted');
  exception when others then
    insert into t_log values ('PASS T3 fractional wip quantity refused: '||sqlerrm);
  end;

  -- T4 delete an untouched WIP opening
  begin
    perform public.delete_opening_balance(v_ob);
    select count(*) into v_n from public.wip_lots where source_opening_balance_id = v_ob;
    select count(*) into v_other from public.opening_balances where id = v_ob;
    if v_n = 0 and v_other = 0 then
      insert into t_log values ('PASS T4 untouched wip opening deleted, lot and row gone');
    else
      insert into t_log values ('FAIL T4 delete left rows behind');
    end if;
  exception when others then
    insert into t_log values ('FAIL T4 delete of untouched wip opening refused: '||sqlerrm);
  end;

  -- T5 WIP opening -> READY carries the opening cost
  v_ob := public.post_opening_balance('wip', current_date, p_model_id=>v_model, p_quantity=>10, p_unit_cost=>25);
  perform public.post_wip_to_ready(
    (select id from public.wip_lots where source_opening_balance_id = v_ob), 4, 'TEST-OPEN-WIP-READY');
  select r.*, w.remaining_pieces as wip_left into v_ready
  from public.ready_lots r
  join public.wip_lots w on w.id = r.source_wip_lot_id
  where w.source_opening_balance_id = v_ob;
  if v_ready.unit_cost_snapshot = 25 and v_ready.original_pieces = 4 and v_ready.wip_left = 6 then
    insert into t_log values ('PASS T5 opening wip moves to READY at 25/piece, 6 left in wip');
  else
    insert into t_log values ('FAIL T5 opening wip to READY wrong: cost='||coalesce(v_ready.unit_cost_snapshot::text,'null')
      ||' pieces='||coalesce(v_ready.original_pieces::text,'null')||' left='||coalesce(v_ready.wip_left::text,'null'));
  end if;

  -- T6 delete refused after pieces moved
  begin
    perform public.delete_opening_balance(v_ob);
    insert into t_log values ('FAIL T6 delete accepted after pieces moved to READY');
  exception when others then
    insert into t_log values ('PASS T6 delete refused after use: '||sqlerrm);
  end;

  -- T7 edit refused after pieces moved
  begin
    perform public.update_opening_balance(v_ob, 'wip', current_date, p_model_id=>v_model, p_quantity=>12, p_unit_cost=>25);
    insert into t_log values ('FAIL T7 edit accepted after pieces moved to READY');
  exception when others then
    insert into t_log values ('PASS T7 edit refused after use: '||sqlerrm);
  end;

  -- T8 edit works on an untouched balance (delete + re-record)
  declare v_ob2 uuid; v_after record;
  begin
    select id into v_ob2 from public.opening_balances where kind='inventory' and material_id=v_material;
    if v_ob2 is not null then
      perform public.delete_opening_balance(v_ob2);
    end if;
    v_ob2 := public.post_opening_balance('inventory', current_date, p_material_id=>v_material, p_quantity=>100, p_unit_cost=>7);
    perform public.update_opening_balance(v_ob2, 'inventory', current_date, p_material_id=>v_material, p_quantity=>150, p_unit_cost=>9);
    select * into v_after from public.opening_balances where kind='inventory' and material_id=v_material;
    if v_after.quantity = 150 and v_after.unit_cost = 9 then
      insert into t_log values ('PASS T8 edit replaced the inventory opening (150 @9)');
    else
      insert into t_log values ('FAIL T8 edit did not replace values: '||coalesce(v_after.quantity::text,'null'));
    end if;

    -- T9 inventory delete refused once part of the layer is used
    update public.inventory_layers set remaining_quantity = remaining_quantity - 10
    where source_opening_balance_id = v_after.id;
    begin
      perform public.delete_opening_balance(v_after.id);
      insert into t_log values ('FAIL T9 used inventory opening deleted');
    exception when others then
      insert into t_log values ('PASS T9 used inventory opening refused: '||sqlerrm);
    end;
    -- and it deletes cleanly when untouched
    update public.inventory_layers set remaining_quantity = original_quantity
    where source_opening_balance_id = v_after.id;
    perform public.delete_opening_balance(v_after.id);
    insert into t_log values ('PASS T9b untouched inventory opening deleted after restoring the layer');
  end;

  -- T10 cash opening: delete works when the account is untouched, refused when it is not
  declare v_ob3 uuid;
  begin
    select id into v_ob3 from public.opening_balances where kind='cash' and account_id=v_account;
    if v_ob3 is not null then delete from public.opening_balances where id=v_ob3; end if;
    delete from public.money_movements where account_id=v_account and source_type='opening_balance';
    v_ob3 := public.post_opening_balance('cash', current_date, p_account_id=>v_account, p_amount=>500);
    select count(*) into v_other from public.money_movements where account_id=v_account and source_type <> 'opening_balance';
    if v_other = 0 then
      perform public.delete_opening_balance(v_ob3);
      insert into t_log values ('PASS T10 cash opening deleted on an untouched account');
      v_ob3 := public.post_opening_balance('cash', current_date, p_account_id=>v_account, p_amount=>500);
    else
      insert into t_log values ('SKIP T10 account already had '||v_other||' other movements; testing the refusal path');
    end if;
    insert into public.money_movements(account_id,direction,amount,source_type,movement_date,reference,notes)
    values (v_account,'out',1,'expense',current_date,'TESTBLOCK','test');
    begin
      perform public.delete_opening_balance(v_ob3);
      insert into t_log values ('FAIL T10b cash opening deleted while the account had other movements');
    exception when others then
      insert into t_log values ('PASS T10b cash opening refused while account moved: '||sqlerrm);
    end;
  end;

  -- T11 customer receivable: refused when the customer moved after the date, allowed when not
  declare v_ob4 uuid;
  begin
    select id into v_ob4 from public.opening_balances where kind='customer_receivable' and customer_id=v_customer;
    if v_ob4 is not null then delete from public.opening_balances where id=v_ob4; end if;
    v_ob4 := public.post_opening_balance('customer_receivable', '2020-01-01', p_customer_id=>v_customer, p_amount=>300);
    if exists (select 1 from public.sales where customer_id=v_customer and sale_date >= '2020-01-01') then
      begin
        perform public.delete_opening_balance(v_ob4);
        insert into t_log values ('FAIL T11 customer opening deleted although the customer had sales after it');
      exception when others then
        insert into t_log values ('PASS T11 customer opening refused after later sales: '||sqlerrm);
      end;
    else
      insert into t_log values ('SKIP T11 no sales for this customer after 2020-01-01');
    end if;
    delete from public.opening_balances where id=v_ob4;
    v_ob4 := public.post_opening_balance('customer_receivable', '2099-01-01', p_customer_id=>v_customer, p_amount=>300);
    perform public.delete_opening_balance(v_ob4);
    insert into t_log values ('PASS T11b customer opening with no later movements deleted');
  end;

  -- T12 supplier payable same shape
  declare v_ob5 uuid;
  begin
    select id into v_ob5 from public.opening_balances where kind='supplier_payable' and supplier_id=v_supplier;
    if v_ob5 is not null then delete from public.opening_balances where id=v_ob5; end if;
    v_ob5 := public.post_opening_balance('supplier_payable', '2099-01-01', p_supplier_id=>v_supplier, p_amount=>400);
    perform public.delete_opening_balance(v_ob5);
    insert into t_log values ('PASS T12 supplier opening with no later movements deleted');
  end;

  -- T13 ready opening still works and deletes when untouched
  declare v_ob6 uuid;
  begin
    select id into v_ob6 from public.opening_balances where kind='ready' and model_id=v_model;
    if v_ob6 is not null then delete from public.opening_balances where id=v_ob6; end if;
    delete from public.ready_lots where source_opening_balance_id is not null and model_id=v_model;
    v_ob6 := public.post_opening_balance('ready', current_date, p_model_id=>v_model, p_quantity=>5, p_unit_cost=>30);
    perform public.delete_opening_balance(v_ob6);
    insert into t_log values ('PASS T13 ready opening unchanged: creates and deletes');
  end;

  -- T14 a wip lot with no source at all is refused
  begin
    insert into public.wip_lots(model_id, original_pieces, remaining_pieces)
    values (v_model, 1, 1);
    insert into t_log values ('FAIL T14 wip lot with no source accepted');
  exception when others then
    insert into t_log values ('PASS T14 wip lot with no source refused: '||sqlerrm);
  end;

  -- T15 old behaviour: a cutting-sourced wip lot still moves to READY with its own cost
  declare v_cut_lot uuid;
  begin
    select id into v_cut_lot from public.wip_lots
    where cutting_operation_id is not null and remaining_pieces > 0 limit 1;
    if v_cut_lot is null then
      insert into t_log values ('SKIP T15 no cutting-sourced wip lot with pieces left');
    else
      begin
        perform public.post_wip_to_ready(v_cut_lot, 1, 'TEST-CUT-READY');
        insert into t_log values ('PASS T15 cutting-sourced wip still moves to READY');
      exception when others then
        insert into t_log values ('FAIL T15 cutting-sourced wip move broke: '||sqlerrm);
      end;
    end if;
  end;
end $$;

select string_agg(line, E'\n' order by line) as test_results from t_log;

rollback;
