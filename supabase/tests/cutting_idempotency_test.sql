-- Idempotency test for post_cutting and post_wip_to_ready.
--
-- Run it inside a transaction that ends in ROLLBACK. It reuses existing
-- catalogue rows (it never creates factories, models or materials), writes only
-- QA-prefixed documents, and leaves nothing behind.
--
--   begin;
--   <this file>
--   rollback;
--
-- It fails loudly with a TEST SETUP message when the project has no usable
-- model or no fabric stock to work with.

do $test$
declare
  v_user_id    uuid;
  v_model_id   uuid;
  v_material_id uuid;
  v_stock_before  numeric;
  v_stock_first   numeric;
  v_stock_retry   numeric;
  v_cut_doc    text := 'QA-CUT-' || substr(md5(random()::text), 1, 8);
  v_ready_doc  text := 'QA-READY-' || substr(md5(random()::text), 1, 8);
  v_cut_id     uuid;
  v_wip_id     uuid;
  v_wip_before integer;
  v_wip_after  integer;
  v_wip_retry  integer;
  v_qty        numeric(14,3);
  v_n          integer;
  v_raised     boolean;
begin
  -- Act as a real member of the factory, so the factory-scope trigger behaves
  -- exactly as it does for the application.
  select fm.user_id into v_user_id
  from public.factory_memberships fm
  where fm.active = true
  order by fm.created_at, fm.user_id
  limit 1;
  if v_user_id is null then
    raise exception 'TEST SETUP: no active factory membership';
  end if;
  perform set_config('request.jwt.claims', json_build_object('sub', v_user_id::text)::text, true);

  -- Fixtures: a model that consumes no accessories, and fabric with stock.
  select m.id into v_model_id
  from public.models m
  where not exists (
    select 1
    from public.model_materials mm
    join public.materials am on am.id = mm.material_id
    where mm.model_id = m.id and am.kind = 'accessory'
  )
  order by m.created_at, m.id
  limit 1;
  if v_model_id is null then
    raise exception 'TEST SETUP: no model without accessory rows';
  end if;

  select l.material_id into v_material_id
  from public.inventory_layers l
  join public.materials mt on mt.id = l.material_id
  where mt.kind = 'fabric' and l.remaining_quantity > 0
  order by l.received_at, l.id
  limit 1;
  if v_material_id is null then
    raise exception 'TEST SETUP: no fabric layer with stock';
  end if;

  select coalesce(sum(remaining_quantity), 0) into v_stock_before
  from public.inventory_layers where material_id = v_material_id;
  v_qty := least(v_stock_before, 0.5);
  if v_qty <= 0 then
    raise exception 'TEST SETUP: fabric stock is zero';
  end if;

  -- 1) first call creates the cutting operation and consumes fabric once
  v_cut_id := public.post_cutting(
    v_model_id, current_date, 1,
    jsonb_build_array(jsonb_build_object('material_id', v_material_id, 'quantity', v_qty)),
    v_cut_doc, 'QA idempotency test'
  );

  select coalesce(sum(remaining_quantity), 0) into v_stock_first
  from public.inventory_layers where material_id = v_material_id;
  if v_stock_first <> v_stock_before - v_qty then
    raise exception 'FAIL: first call deducted % instead of %',
      v_stock_before - v_stock_first, v_qty;
  end if;

  -- 2) the retry of the same document must be rejected
  v_raised := false;
  begin
    perform public.post_cutting(
      v_model_id, current_date, 1,
      jsonb_build_array(jsonb_build_object('material_id', v_material_id, 'quantity', v_qty)),
      v_cut_doc, 'QA idempotency test'
    );
  exception when unique_violation then
    v_raised := true;
  end;
  if not v_raised then
    raise exception 'FAIL: a retried post_cutting was accepted';
  end if;

  -- 3) and it must change nothing
  select coalesce(sum(remaining_quantity), 0) into v_stock_retry
  from public.inventory_layers where material_id = v_material_id;
  if v_stock_retry <> v_stock_first then
    raise exception 'FAIL: the retry moved stock (% then %)', v_stock_first, v_stock_retry;
  end if;

  select count(*) into v_n from public.cutting_operations where document_number = v_cut_doc;
  if v_n <> 1 then
    raise exception 'FAIL: % cutting operations exist for one document', v_n;
  end if;

  -- 4) same rule for WIP -> READY
  select id, remaining_pieces into v_wip_id, v_wip_before
  from public.wip_lots where cutting_operation_id = v_cut_id;
  if v_wip_id is null then
    raise exception 'FAIL: no WIP lot was created by post_cutting';
  end if;

  perform public.post_wip_to_ready(v_wip_id, 1, v_ready_doc);

  select remaining_pieces into v_wip_after from public.wip_lots where id = v_wip_id;
  if v_wip_after <> v_wip_before - 1 then
    raise exception 'FAIL: WIP moved % pieces instead of 1', v_wip_before - v_wip_after;
  end if;

  v_raised := false;
  begin
    perform public.post_wip_to_ready(v_wip_id, 1, v_ready_doc);
  exception when unique_violation then
    v_raised := true;
  end;
  if not v_raised then
    raise exception 'FAIL: a retried post_wip_to_ready was accepted';
  end if;

  select remaining_pieces into v_wip_retry from public.wip_lots where id = v_wip_id;
  if v_wip_retry <> v_wip_after then
    raise exception 'FAIL: the retry moved WIP (% then %)', v_wip_after, v_wip_retry;
  end if;

  select count(*) into v_n from public.ready_lots where document_number = v_ready_doc;
  if v_n <> 1 then
    raise exception 'FAIL: % READY lots exist for one document', v_n;
  end if;

  raise notice 'cutting idempotency: all checks passed';
end
$test$;

select 'cutting idempotency: ALL CHECKS PASSED' as result;
