-- Cutting and WIP -> READY document idempotency.
-- Owner decision 2026-12-18: no stock movement without a document number.
-- Pattern follows post_purchase / post_expense: required document number,
-- uniqueness enforced by a unique index, unique_violation mapped to a stable
-- errcode 23505 so the client can treat a retry of the same document as success.
--
-- Scope: post_cutting and post_wip_to_ready only. Returns, sales, collections
-- and money paths are untouched.
--
-- Both functions are SECURITY INVOKER with search_path=public, exactly as they
-- were before this migration; only the document number is added.
--
-- Backward compatibility: the document number defaults to gen_random_uuid()::text,
-- so the currently deployed screens, which call post_cutting with five named
-- arguments and post_wip_to_ready with two, keep working unchanged. A caller that
-- sends no number gets a generated one and therefore no duplicate protection;
-- a caller that sends a number gets the protection. The default is what removes
-- any deploy-ordering constraint between this migration and the front end.
--
-- Note for positional callers: the document number sits before p_notes, so a
-- five-argument POSITIONAL call would bind its fifth argument to the document
-- number. The application calls with named arguments (PostgREST RPC), which is
-- unaffected. Every other caller in this repository uses named arguments.

-- 1) document numbers ------------------------------------------------------

alter table public.cutting_operations add column if not exists document_number text;
alter table public.ready_lots        add column if not exists document_number text;

-- Existing cutting operations predate the rule; give them a deterministic
-- legacy document number so the column can become NOT NULL.
update public.cutting_operations
   set document_number = 'CUT-LEGACY-' || replace(id::text, '-', '')
 where document_number is null;

alter table public.cutting_operations alter column document_number set not null;

create unique index if not exists cutting_operations_document_number_key
  on public.cutting_operations(document_number);

-- ready_lots is also written by post_return and post_opening_balance, which do
-- not carry a document number yet. Those rows stay NULL and are excluded from
-- the uniqueness rule; only WIP -> READY transfers are keyed by a document.
create unique index if not exists ready_lots_document_number_key
  on public.ready_lots(document_number)
  where document_number is not null;

-- 2) post_cutting ----------------------------------------------------------

drop function if exists public.post_cutting(uuid, date, integer, jsonb, text);

create or replace function public.post_cutting(
  p_model_id uuid,
  p_cutting_date date,
  p_actual_pieces integer,
  p_inputs jsonb,
  p_document_number text default gen_random_uuid()::text,
  p_notes text default null
)
returns uuid
language plpgsql
set search_path to 'public'
as $function$
declare
  v_cutting_id uuid;
  v_input_id uuid;
  v_movement_id uuid;
  v_material_id uuid;
  v_needed numeric(14,3);
  v_take numeric(14,3);
  v_item jsonb;
  v_layer record;
  v_accessory record;
  v_variable_snapshot numeric(14,4) := 0;
  v_document_number text;
  v_existing_id uuid;
begin
  v_document_number := nullif(trim(p_document_number), '');
  if v_document_number is null then
    raise exception 'cutting document number is required';
  end if;

  select id into v_existing_id
  from public.cutting_operations
  where document_number = v_document_number;
  if v_existing_id is not null then
    raise exception 'cutting document number already exists: %', v_document_number using errcode = '23505';
  end if;

  if p_model_id is null then raise exception 'model is required'; end if;
  if p_cutting_date is null then raise exception 'cutting date is required'; end if;
  if p_actual_pieces is null or p_actual_pieces <= 0 then raise exception 'actual pieces must be greater than zero'; end if;
  if p_inputs is null or jsonb_array_length(p_inputs) = 0 then raise exception 'cutting must contain at least one fabric input'; end if;
  if not exists(select 1 from public.models where id = p_model_id) then raise exception 'model not found'; end if;

  select coalesce(sum(amount_per_piece), 0)
  into v_variable_snapshot
  from public.model_variable_costs
  where model_id = p_model_id;

  insert into public.cutting_operations(
    document_number, model_id, cutting_date, actual_pieces, status, notes, variable_cost_per_piece_snapshot
  )
  values (
    v_document_number, p_model_id, p_cutting_date, p_actual_pieces, 'posted', p_notes, v_variable_snapshot
  )
  returning id into v_cutting_id;

  for v_item in
    select jsonb_build_object('material_id', material_id, 'quantity', sum(quantity))
    from (
      select
        (value->>'material_id')::uuid as material_id,
        (value->>'quantity')::numeric(14,3) as quantity
      from jsonb_array_elements(p_inputs)
    ) s
    group by material_id
  loop
    v_material_id := (v_item->>'material_id')::uuid;
    v_needed := (v_item->>'quantity')::numeric;

    if v_material_id is null or v_needed is null or v_needed <= 0 then
      raise exception 'each cutting input needs a positive material_id and quantity';
    end if;

    if not exists (
      select 1
      from public.materials
      where id = v_material_id
        and kind = 'fabric'
    ) then
      raise exception 'cutting input must reference an existing fabric material: %', v_material_id;
    end if;

    insert into public.cutting_inputs(cutting_operation_id, material_id, actual_quantity)
    values (v_cutting_id, v_material_id, v_needed)
    returning id into v_input_id;

    for v_layer in
      select id, remaining_quantity, unit_cost
      from public.inventory_layers
      where material_id = v_material_id
        and remaining_quantity > 0
      order by received_at, id
      for update
    loop
      exit when v_needed <= 0;
      v_take := least(v_needed, v_layer.remaining_quantity);

      update public.inventory_layers
      set remaining_quantity = remaining_quantity - v_take
      where id = v_layer.id;

      insert into public.cutting_input_allocations(
        cutting_input_id, inventory_layer_id, quantity, unit_cost
      )
      values (v_input_id, v_layer.id, v_take, v_layer.unit_cost);

      insert into public.inventory_movements(
        movement_kind, material_id, quantity, unit_cost,
        cutting_operation_id, cutting_input_id, reference
      )
      values (
        'cutting_out', v_material_id, v_take, v_layer.unit_cost,
        v_cutting_id, v_input_id, 'CUTTING'
      )
      returning id into v_movement_id;

      v_needed := v_needed - v_take;
    end loop;

    if v_needed > 0 then
      raise exception 'insufficient fabric stock for material %, missing %', v_material_id, v_needed;
    end if;
  end loop;

  for v_accessory in
    select
      mm.material_id,
      mm.quantity_per_piece
    from public.model_materials mm
    join public.materials m on m.id = mm.material_id
    where mm.model_id = p_model_id
      and m.kind = 'accessory'
      and coalesce(mm.quantity_per_piece, 0) > 0
  loop
    v_needed := round(v_accessory.quantity_per_piece * p_actual_pieces, 3);

    for v_layer in
      select id, remaining_quantity, unit_cost
      from public.inventory_layers
      where material_id = v_accessory.material_id
        and remaining_quantity > 0
      order by received_at, id
      for update
    loop
      exit when v_needed <= 0;
      v_take := least(v_needed, v_layer.remaining_quantity);

      update public.inventory_layers
      set remaining_quantity = remaining_quantity - v_take
      where id = v_layer.id;

      insert into public.inventory_movements(
        movement_kind, material_id, quantity, unit_cost,
        cutting_operation_id, reference, reason
      )
      values (
        'cutting_out',
        v_accessory.material_id,
        v_take,
        v_layer.unit_cost,
        v_cutting_id,
        'ACCESSORY',
        'model recipe consumption'
      );

      v_needed := v_needed - v_take;
    end loop;

    if v_needed > 0 then
      raise exception 'insufficient accessory stock for material %, missing %', v_accessory.material_id, v_needed;
    end if;
  end loop;

  insert into public.wip_lots(cutting_operation_id, model_id, original_pieces, remaining_pieces)
  values (v_cutting_id, p_model_id, p_actual_pieces, p_actual_pieces);

  return v_cutting_id;
exception
  when unique_violation then
    raise exception 'cutting document number already exists: %', v_document_number using errcode = '23505';
end;
$function$;

revoke all on function public.post_cutting(uuid, date, integer, jsonb, text, text) from public;
revoke all on function public.post_cutting(uuid, date, integer, jsonb, text, text) from anon;
grant execute on function public.post_cutting(uuid, date, integer, jsonb, text, text) to authenticated;

-- 3) post_wip_to_ready -----------------------------------------------------

drop function if exists public.post_wip_to_ready(uuid, integer);

create or replace function public.post_wip_to_ready(
  p_wip_lot_id uuid,
  p_pieces integer,
  p_document_number text default gen_random_uuid()::text
)
returns uuid
language plpgsql
set search_path to 'public'
as $function$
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

  select id into v_existing_id
  from public.ready_lots
  where document_number = v_document_number;
  if v_existing_id is not null then
    raise exception 'READY document number already exists: %', v_document_number using errcode = '23505';
  end if;

  if p_pieces is null or p_pieces <= 0 then
    raise exception 'READY quantity must be greater than zero';
  end if;

  select id, model_id, cutting_operation_id, remaining_pieces
  into v_wip
  from public.wip_lots
  where id = p_wip_lot_id
  for update;

  if not found then raise exception 'WIP lot not found'; end if;
  if p_pieces > v_wip.remaining_pieces then
    raise exception 'cannot move % pieces to READY; WIP has only % remaining',
      p_pieces, v_wip.remaining_pieces;
  end if;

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

  if v_unit_cost is null then
    raise exception 'historical cost snapshot is unavailable for this WIP lot';
  end if;

  update public.wip_lots
  set remaining_pieces = remaining_pieces - p_pieces
  where id = p_wip_lot_id;

  insert into public.ready_lots(
    document_number, source_wip_lot_id, model_id, original_pieces, remaining_pieces, unit_cost_snapshot
  )
  values (
    v_document_number, p_wip_lot_id, v_wip.model_id, p_pieces, p_pieces, v_unit_cost
  )
  returning id into v_ready_id;

  return v_ready_id;
exception
  when unique_violation then
    raise exception 'READY document number already exists: %', v_document_number using errcode = '23505';
end;
$function$;

revoke all on function public.post_wip_to_ready(uuid, integer, text) from public;
revoke all on function public.post_wip_to_ready(uuid, integer, text) from anon;
grant execute on function public.post_wip_to_ready(uuid, integer, text) to authenticated;
