-- 1) WIP opening balances.
-- 2) Delete / edit an opening balance (edit = delete + re-record).
-- Additive only: no existing function behaviour changes except post_wip_to_ready,
-- which needs one extra branch to price a WIP lot that has no cutting operation.

-- ---------- wip_lots: allow an opening-balance source ----------
alter table public.wip_lots alter column cutting_operation_id drop not null;
alter table public.wip_lots
  add column if not exists source_opening_balance_id uuid references public.opening_balances(id);
alter table public.wip_lots
  add column if not exists unit_cost_snapshot numeric;

alter table public.wip_lots drop constraint if exists wip_lots_exactly_one_source;
alter table public.wip_lots add constraint wip_lots_exactly_one_source check (
  ((cutting_operation_id is not null)::int + (source_opening_balance_id is not null)::int) = 1
);

create unique index if not exists wip_lots_source_opening_balance_uq
  on public.wip_lots(source_opening_balance_id)
  where source_opening_balance_id is not null;

-- ---------- inventory_layers: link the opening layer back to its balance ----------
alter table public.inventory_layers
  add column if not exists source_opening_balance_id uuid references public.opening_balances(id);
create index if not exists idx_inventory_layers_source_opening
  on public.inventory_layers(source_opening_balance_id)
  where source_opening_balance_id is not null;

-- ---------- opening_balances: accept the wip shape ----------
alter table public.opening_balances drop constraint if exists opening_balances_exact_target;
alter table public.opening_balances add constraint opening_balances_exact_target check (
  (
    kind = any (array['cash'::opening_balance_kind, 'bank'::opening_balance_kind])
    and account_id is not null and customer_id is null and supplier_id is null
    and material_id is null and model_id is null
    and amount is not null and amount > 0 and quantity is null and unit_cost is null
  ) or (
    kind = 'inventory'::opening_balance_kind
    and material_id is not null and account_id is null and customer_id is null
    and supplier_id is null and model_id is null
    and quantity is not null and quantity > 0
    and unit_cost is not null and unit_cost >= 0 and amount is null
  ) or (
    kind = 'customer_receivable'::opening_balance_kind
    and customer_id is not null and account_id is null and supplier_id is null
    and material_id is null and model_id is null
    and amount is not null and amount > 0 and quantity is null and unit_cost is null
  ) or (
    kind = 'supplier_payable'::opening_balance_kind
    and supplier_id is not null and account_id is null and customer_id is null
    and material_id is null and model_id is null
    and amount is not null and amount > 0 and quantity is null and unit_cost is null
  ) or (
    kind = 'ready'::opening_balance_kind
    and model_id is not null and account_id is null and customer_id is null
    and supplier_id is null and material_id is null
    and quantity is not null and quantity > 0 and quantity = trunc(quantity)
    and unit_cost is not null and unit_cost >= 0 and amount is null
  ) or (
    kind = 'wip'::opening_balance_kind
    and model_id is not null and account_id is null and customer_id is null
    and supplier_id is null and material_id is null
    and quantity is not null and quantity > 0 and quantity = trunc(quantity)
    and unit_cost is not null and unit_cost >= 0 and amount is null
  )
);

-- ---------- post_opening_balance: add the wip branch ----------
create or replace function public.post_opening_balance(
  p_kind opening_balance_kind,
  p_effective_date date,
  p_account_id uuid default null,
  p_customer_id uuid default null,
  p_supplier_id uuid default null,
  p_material_id uuid default null,
  p_quantity numeric default null,
  p_unit_cost numeric default null,
  p_amount numeric default null,
  p_notes text default null,
  p_model_id uuid default null
) returns uuid language plpgsql set search_path to 'public' as $function$
declare
  v_id uuid;
  v_movement_id uuid;
begin
  if p_kind is null then raise exception 'opening balance kind is required'; end if;
  if p_effective_date is null then raise exception 'effective date is required'; end if;

  if p_kind in ('cash','bank') then
    if not exists (select 1 from public.money_accounts where id=p_account_id and active) then
      raise exception 'active money account is required';
    end if;
    if p_amount is null or p_amount <= 0 then
      raise exception 'opening cash/bank amount must be greater than zero';
    end if;
    if exists (select 1 from public.opening_balances where kind=p_kind and account_id=p_account_id) then
      raise exception 'opening balance already exists for this account';
    end if;

  elsif p_kind='inventory' then
    if not exists(select 1 from public.materials where id=p_material_id) then
      raise exception 'material not found';
    end if;
    if p_quantity is null or p_quantity <= 0 then
      raise exception 'opening inventory quantity must be greater than zero';
    end if;
    if p_unit_cost is null or p_unit_cost < 0 then
      raise exception 'opening inventory unit cost must be zero or greater';
    end if;
    if exists(select 1 from public.opening_balances where kind='inventory' and material_id=p_material_id) then
      raise exception 'opening balance already exists for this material';
    end if;

  elsif p_kind='customer_receivable' then
    if not exists(select 1 from public.customers where id=p_customer_id) then
      raise exception 'customer not found';
    end if;
    if p_amount is null or p_amount <= 0 then
      raise exception 'opening receivable must be greater than zero';
    end if;
    if exists(select 1 from public.opening_balances where kind=p_kind and customer_id=p_customer_id) then
      raise exception 'opening customer balance already exists';
    end if;

  elsif p_kind='supplier_payable' then
    if not exists(select 1 from public.suppliers where id=p_supplier_id) then
      raise exception 'supplier not found';
    end if;
    if p_amount is null or p_amount <= 0 then
      raise exception 'opening payable must be greater than zero';
    end if;
    if exists(select 1 from public.opening_balances where kind=p_kind and supplier_id=p_supplier_id) then
      raise exception 'opening supplier balance already exists';
    end if;

  elsif p_kind='ready' then
    if not exists(select 1 from public.models where id=p_model_id) then
      raise exception 'model not found';
    end if;
    if p_quantity is null or p_quantity <= 0 then
      raise exception 'opening READY quantity must be greater than zero';
    end if;
    if p_quantity <> trunc(p_quantity) then
      raise exception 'opening READY quantity must be a whole number';
    end if;
    if p_unit_cost is null or p_unit_cost < 0 then
      raise exception 'opening READY unit cost must be zero or greater';
    end if;
    if exists(select 1 from public.opening_balances where kind='ready' and model_id=p_model_id) then
      raise exception 'opening READY balance already exists for this model';
    end if;

  elsif p_kind='wip' then
    if not exists(select 1 from public.models where id=p_model_id) then
      raise exception 'model not found';
    end if;
    if p_quantity is null or p_quantity <= 0 then
      raise exception 'opening WIP quantity must be greater than zero';
    end if;
    if p_quantity <> trunc(p_quantity) then
      raise exception 'opening WIP quantity must be a whole number';
    end if;
    if p_unit_cost is null or p_unit_cost < 0 then
      raise exception 'opening WIP unit cost must be zero or greater';
    end if;
    if exists(select 1 from public.opening_balances where kind='wip' and model_id=p_model_id) then
      raise exception 'opening WIP balance already exists for this model';
    end if;
  end if;

  insert into public.opening_balances(
    kind,effective_date,account_id,customer_id,supplier_id,material_id,model_id,quantity,unit_cost,amount,notes
  ) values (
    p_kind,p_effective_date,p_account_id,p_customer_id,p_supplier_id,p_material_id,p_model_id,p_quantity,p_unit_cost,p_amount,p_notes
  ) returning id into v_id;

  if p_kind in ('cash','bank') then
    insert into public.money_movements(
      account_id,direction,amount,source_type,source_id,movement_date,reference,notes
    ) values (
      p_account_id,'in',p_amount,'opening_balance',v_id,p_effective_date,'OPENING',p_notes
    );

  elsif p_kind='inventory' then
    insert into public.inventory_movements(
      movement_kind,material_id,quantity,unit_cost,reference,reason
    ) values (
      'opening_in',p_material_id,p_quantity,p_unit_cost,'OPENING','opening balance'
    ) returning id into v_movement_id;
    insert into public.inventory_layers(
      material_id,source_movement_id,received_at,original_quantity,remaining_quantity,unit_cost,source_opening_balance_id
    ) values (
      p_material_id,v_movement_id,p_effective_date,p_quantity,p_quantity,p_unit_cost,v_id
    );

  elsif p_kind='ready' then
    insert into public.ready_lots(
      source_wip_lot_id,source_return_line_id,source_opening_balance_id,
      model_id,original_pieces,remaining_pieces,unit_cost_snapshot
    ) values (
      null,null,v_id,p_model_id,p_quantity::integer,p_quantity::integer,p_unit_cost
    );

  elsif p_kind='wip' then
    insert into public.wip_lots(
      cutting_operation_id,source_opening_balance_id,
      model_id,original_pieces,remaining_pieces,unit_cost_snapshot
    ) values (
      null,v_id,p_model_id,p_quantity::integer,p_quantity::integer,p_unit_cost
    );
  end if;

  return v_id;
end;
$function$;

-- ---------- post_wip_to_ready: price an opening WIP lot from its own cost ----------
create or replace function public.post_wip_to_ready(
  p_wip_lot_id uuid,
  p_pieces integer,
  p_document_number text default (gen_random_uuid())::text
) returns uuid language plpgsql set search_path to 'public' as $function$
declare
  v_wip record;
  v_ready_id uuid;
  v_unit_cost numeric(14,4);
  v_document_number text;
  v_existing_id uuid;
begin
  v_document_number := nullif(trim(p_document_number), '');
  if v_document_number is null then
    raise exception 'READY document number is required';
  end if;
  select id into v_existing_id from public.ready_lots where document_number = v_document_number;
  if v_existing_id is not null then
    raise exception 'READY document number already exists: %', v_document_number using errcode = '23505';
  end if;
  if p_pieces is null or p_pieces <= 0 then
    raise exception 'READY quantity must be greater than zero';
  end if;

  select id, model_id, cutting_operation_id, remaining_pieces, unit_cost_snapshot
  into v_wip
  from public.wip_lots
  where id = p_wip_lot_id
  for update;

  if not found then raise exception 'WIP lot not found'; end if;
  if p_pieces > v_wip.remaining_pieces then
    raise exception 'cannot move % pieces to READY; WIP has only % remaining',
      p_pieces, v_wip.remaining_pieces;
  end if;

  if v_wip.cutting_operation_id is null then
    -- opening-balance WIP: cost comes from the opening balance itself
    v_unit_cost := round(v_wip.unit_cost_snapshot::numeric, 4);
  else
    select round((
      coalesce((
        select sum(cia.quantity * cia.unit_cost) / nullif(co.actual_pieces,0)
        from public.cutting_inputs ci
        join public.cutting_input_allocations cia
          on cia.cutting_input_id = ci.id
        where ci.cutting_operation_id = v_wip.cutting_operation_id
      ),0)
      + coalesce((
        select sum(im.quantity * im.unit_cost) / nullif(co.actual_pieces,0)
        from public.inventory_movements im
        join public.materials m on m.id = im.material_id
        where im.cutting_operation_id = v_wip.cutting_operation_id
          and im.movement_kind = 'cutting_out'
          and m.kind = 'accessory'
      ),0)
      + coalesce(co.variable_cost_per_piece_snapshot,0)
    )::numeric,4)
    into v_unit_cost
    from public.cutting_operations co
    where co.id = v_wip.cutting_operation_id;
  end if;

  if v_unit_cost is null then
    raise exception 'historical cost snapshot is unavailable for this WIP lot';
  end if;

  update public.wip_lots
  set remaining_pieces = remaining_pieces - p_pieces
  where id = p_wip_lot_id;

  insert into public.ready_lots(
    document_number, source_wip_lot_id, model_id, original_pieces, remaining_pieces, unit_cost_snapshot
  ) values (
    v_document_number, p_wip_lot_id, v_wip.model_id, p_pieces, p_pieces, v_unit_cost
  ) returning id into v_ready_id;

  return v_ready_id;
exception when unique_violation then
  raise exception 'READY document number already exists: %', v_document_number using errcode = '23505';
end;
$function$;

-- ---------- delete_opening_balance ----------
create or replace function public.delete_opening_balance(p_opening_balance_id uuid)
returns void language plpgsql set search_path to 'public' as $function$
declare
  v record;
  v_movement_id uuid;
  v_layer record;
  v_lot record;
begin
  select * into v from public.opening_balances where id = p_opening_balance_id for update;
  if not found then
    raise exception 'opening balance not found';
  end if;

  if v.kind in ('cash','bank') then
    select id into v_movement_id
    from public.money_movements
    where source_type = 'opening_balance' and source_id = v.id
    limit 1;
    if v_movement_id is null then
      raise exception 'opening money movement not found';
    end if;
    if exists (
      select 1 from public.money_movements
      where account_id = v.account_id and id <> v_movement_id
    ) then
      raise exception 'this opening balance cannot be deleted: the account already has movements on it';
    end if;
    delete from public.money_movements where id = v_movement_id;

  elsif v.kind = 'inventory' then
    select l.id, l.original_quantity, l.remaining_quantity, l.source_movement_id
    into v_layer
    from public.inventory_layers l
    where l.source_opening_balance_id = v.id
    limit 1;
    if v_layer.id is null then
      raise exception 'opening inventory layer not found';
    end if;
    if v_layer.remaining_quantity <> v_layer.original_quantity then
      raise exception 'this opening inventory cannot be deleted: part of it has already been used';
    end if;
    delete from public.inventory_layers where id = v_layer.id;
    if v_layer.source_movement_id is not null then
      delete from public.inventory_movements where id = v_layer.source_movement_id;
    end if;

  elsif v.kind = 'ready' then
    select id, original_pieces, remaining_pieces into v_lot
    from public.ready_lots where source_opening_balance_id = v.id;
    if v_lot.id is null then
      raise exception 'opening READY lot not found';
    end if;
    if v_lot.remaining_pieces <> v_lot.original_pieces then
      raise exception 'this opening READY balance cannot be deleted: some pieces have already been sold or moved';
    end if;
    if exists (select 1 from public.sale_ready_allocations where ready_lot_id = v_lot.id) then
      raise exception 'this opening READY balance cannot be deleted: some pieces have already been sold';
    end if;
    delete from public.ready_lots where id = v_lot.id;

  elsif v.kind = 'wip' then
    select id, original_pieces, remaining_pieces into v_lot
    from public.wip_lots where source_opening_balance_id = v.id;
    if v_lot.id is null then
      raise exception 'opening WIP lot not found';
    end if;
    if v_lot.remaining_pieces <> v_lot.original_pieces then
      raise exception 'this opening WIP cannot be deleted: some pieces have already moved to READY';
    end if;
    if exists (select 1 from public.ready_lots where source_wip_lot_id = v_lot.id) then
      raise exception 'this opening WIP cannot be deleted: some pieces have already moved to READY';
    end if;
    delete from public.wip_lots where id = v_lot.id;

  elsif v.kind = 'customer_receivable' then
    if exists (
      select 1 from public.sales
      where customer_id = v.customer_id and sale_date >= v.effective_date
    ) or exists (
      select 1 from public.collections
      where customer_id = v.customer_id and collection_date >= v.effective_date
    ) then
      raise exception 'this opening customer balance cannot be deleted: the customer already has movements after it';
    end if;

  elsif v.kind = 'supplier_payable' then
    if exists (
      select 1 from public.purchase_invoices
      where supplier_id = v.supplier_id and purchase_date >= v.effective_date
    ) or exists (
      select 1 from public.supplier_payments
      where supplier_id = v.supplier_id and payment_date >= v.effective_date
    ) then
      raise exception 'this opening supplier balance cannot be deleted: the supplier already has movements after it';
    end if;
  end if;

  delete from public.opening_balances where id = v.id;
end;
$function$;

-- ---------- update_opening_balance = delete + re-record ----------
create or replace function public.update_opening_balance(
  p_opening_balance_id uuid,
  p_kind opening_balance_kind,
  p_effective_date date,
  p_account_id uuid default null,
  p_customer_id uuid default null,
  p_supplier_id uuid default null,
  p_material_id uuid default null,
  p_quantity numeric default null,
  p_unit_cost numeric default null,
  p_amount numeric default null,
  p_notes text default null,
  p_model_id uuid default null
) returns uuid language plpgsql set search_path to 'public' as $function$
declare
  v_new_id uuid;
begin
  if not exists (select 1 from public.opening_balances where id = p_opening_balance_id) then
    raise exception 'opening balance not found';
  end if;
  perform public.delete_opening_balance(p_opening_balance_id);
  v_new_id := public.post_opening_balance(
    p_kind, p_effective_date, p_account_id, p_customer_id, p_supplier_id,
    p_material_id, p_quantity, p_unit_cost, p_amount, p_notes, p_model_id
  );
  return v_new_id;
end;
$function$;

-- ---------- grants ----------
revoke all on function public.delete_opening_balance(uuid) from public;
revoke all on function public.update_opening_balance(uuid,opening_balance_kind,date,uuid,uuid,uuid,uuid,numeric,numeric,numeric,text,uuid) from public;
grant execute on function public.delete_opening_balance(uuid) to authenticated;
grant execute on function public.update_opening_balance(uuid,opening_balance_kind,date,uuid,uuid,uuid,uuid,numeric,numeric,numeric,text,uuid) to authenticated;
