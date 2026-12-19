-- «خصم ومرتجع»: one numbered document that points at the original sale invoice
-- or purchase invoice and never edits it.
--
-- Sale side: the credit is the sold quantity times the original unit price, the
-- cost comes from the sale's own ready-lot allocations (never today's cost), and
-- the pieces go back to stock at that original cost. Good pieces return to READY
-- as a new lot that carries the original cost; damaged pieces go to the damage
-- lots and stay out of sellable stock.
--
-- Purchase side: the pieces leave the exact inventory layers that came from the
-- purchase line, and the supplier payable drops by the original price.
--
-- Both writers are the only callable path; the older return writers stay revoked.

create or replace function public.post_sale_discount_return(
  p_document_number text,
  p_sale_id uuid,
  p_return_date date,
  p_lines jsonb,
  p_reason text
)
returns jsonb
language plpgsql
security invoker
set search_path to 'public'
as $function$
declare
  v_factory_id uuid;
  v_return_id uuid;
  v_line_id uuid;
  v_item jsonb;
  v_sale_line_id uuid;
  v_qty integer;
  v_condition public.return_line_outcome;
  v_sold integer;
  v_model_id uuid;
  v_unit_price numeric(14,4);
  v_already integer;
  v_alloc record;
  v_used integer;
  v_alloc_left integer;
  v_take integer;
  v_remaining integer;
  v_cost_total numeric(18,4) := 0;
  v_cost_qty integer := 0;
  v_unit_cost numeric(14,4);
  v_credit numeric(16,2);
  v_total_credit numeric(16,2) := 0;
  v_total_cost numeric(18,4) := 0;
  v_reason text;
  v_lines_out jsonb := '[]'::jsonb;
begin
  v_reason := nullif(btrim(coalesce(p_reason, '')), '');
  if nullif(btrim(coalesce(p_document_number, '')), '') is null then
    raise exception 'رقم مستند الخصم مطلوب';
  end if;
  if v_reason is null or length(v_reason) < 3 then
    raise exception 'سبب الخصم مطلوب (٣ حروف على الأقل)';
  end if;
  if p_sale_id is null then raise exception 'الفاتورة مطلوبة'; end if;
  if p_return_date is null then raise exception 'تاريخ الخصم مطلوب'; end if;
  if p_lines is null or jsonb_array_length(p_lines) = 0 then
    raise exception 'الخصم لازم يكون فيه بند واحد على الأقل';
  end if;

  select s.factory_id into v_factory_id from public.sales s where s.id = p_sale_id for update;
  if not found then raise exception 'الفاتورة غير موجودة'; end if;

  insert into public.returns(return_number, sale_id, return_date, customer_note, notes)
  values (btrim(p_document_number), p_sale_id, p_return_date, v_reason, v_reason)
  returning id into v_return_id;

  for v_item in select value from jsonb_array_elements(p_lines)
  loop
    v_sale_line_id := nullif(btrim(coalesce(v_item->>'sale_line_id', '')), '')::uuid;
    v_qty := nullif(v_item->>'quantity', '')::integer;
    v_condition := coalesce(nullif(btrim(coalesce(v_item->>'condition', '')), '')::public.return_line_outcome, 'good_ready');

    if v_sale_line_id is null then raise exception 'اختر البند اللي هيرجع'; end if;
    if v_qty is null or v_qty <= 0 then raise exception 'الكمية الراجعة لازم تكون أكبر من صفر'; end if;

    select sl.quantity, sl.model_id, sl.unit_price
      into v_sold, v_model_id, v_unit_price
    from public.sale_lines sl
    where sl.id = v_sale_line_id and sl.sale_id = p_sale_id
    for update;
    if not found then raise exception 'البند مش تابع للفاتورة دي'; end if;

    select coalesce(sum(rl.quantity), 0) into v_already
    from public.return_lines rl
    join public.returns r on r.id = rl.return_id
    where rl.sale_line_id = v_sale_line_id;

    if v_qty + v_already > v_sold then
      raise exception 'الكمية الراجعة % أكبر من الباقي: متباع % ورجع % قبل كده', v_qty, v_sold, v_already;
    end if;

    v_credit := round(v_qty::numeric * v_unit_price, 2);

    insert into public.return_lines(return_id, sale_line_id, quantity, outcome, notes, financial_credit_amount, factory_id)
    values (v_return_id, v_sale_line_id, v_qty, v_condition, v_reason, v_credit, v_factory_id)
    returning id into v_line_id;

    v_remaining := v_qty;
    v_cost_total := 0;
    v_cost_qty := 0;

    for v_alloc in
      select a.id, a.quantity, a.unit_cost_snapshot
      from public.sale_ready_allocations a
      where a.sale_line_id = v_sale_line_id
      order by a.created_at, a.id
      for update
    loop
      exit when v_remaining <= 0;
      select coalesce(sum(x.quantity), 0) into v_used
      from public.return_line_sale_ready_allocations x
      where x.sale_ready_allocation_id = v_alloc.id;
      v_alloc_left := v_alloc.quantity - v_used;
      if v_alloc_left <= 0 then continue; end if;
      v_take := least(v_remaining, v_alloc_left);

      insert into public.return_line_sale_ready_allocations(
        return_line_id, sale_ready_allocation_id, quantity, unit_cost_snapshot, factory_id
      ) values (
        v_line_id, v_alloc.id, v_take, v_alloc.unit_cost_snapshot, v_factory_id
      );

      v_cost_total := v_cost_total + (v_take * coalesce(v_alloc.unit_cost_snapshot, 0));
      v_cost_qty := v_cost_qty + v_take;
      v_remaining := v_remaining - v_take;
    end loop;

    if v_remaining > 0 then
      raise exception 'مش قادر أحدد التكلفة الأصلية لـ % قطعة من البند ده (الدفعات الأصلية اتستهلكت)', v_remaining;
    end if;

    v_unit_cost := round(v_cost_total / nullif(v_cost_qty, 0), 4);

    if v_condition = 'good_ready' then
      insert into public.ready_lots(
        source_return_line_id, model_id, original_pieces, remaining_pieces, unit_cost_snapshot, factory_id, document_number
      ) values (
        v_line_id, v_model_id, v_qty, v_qty, v_unit_cost, v_factory_id, btrim(p_document_number)
      );
    else
      insert into public.return_damage_lots(
        return_line_id, model_id, original_pieces, remaining_pieces, status, unit_cost_snapshot, factory_id
      ) values (
        v_line_id, v_model_id, v_qty, v_qty, 'damaged', v_unit_cost, v_factory_id
      );
    end if;

    v_total_credit := v_total_credit + v_credit;
    v_total_cost := v_total_cost + v_cost_total;

    v_lines_out := v_lines_out || jsonb_build_object(
      'return_line_id', v_line_id,
      'sale_line_id', v_sale_line_id,
      'quantity', v_qty,
      'condition', v_condition,
      'credit', v_credit,
      'unit_cost', v_unit_cost
    );
  end loop;

  return jsonb_build_object(
    'return_id', v_return_id,
    'document_number', btrim(p_document_number),
    'total_credit', v_total_credit,
    'total_cost', round(v_total_cost, 2),
    'lines', v_lines_out
  );
exception
  when unique_violation then
    raise exception 'رقم المستند % مستخدم قبل كده', p_document_number;
end;
$function$;

create or replace function public.post_purchase_discount_return(
  p_document_number text,
  p_supplier_id uuid,
  p_return_date date,
  p_lines jsonb,
  p_reason text
)
returns jsonb
language plpgsql
security invoker
set search_path to 'public'
as $function$
declare
  v_return_id uuid;
  v_line_id uuid;
  v_item jsonb;
  v_purchase_line_id uuid;
  v_qty numeric(14,3);
  v_supplier_id uuid;
  v_factory_id uuid;
  v_material_id uuid;
  v_purchase_qty numeric(14,3);
  v_original_price numeric(14,4);
  v_existing_returned numeric(14,3);
  v_available numeric(14,3);
  v_remaining numeric(14,3);
  v_take numeric(14,3);
  v_layer record;
  v_cost_total numeric(18,6) := 0;
  v_weighted numeric(14,4);
  v_total numeric(16,2) := 0;
  v_reason text;
  v_lines_out jsonb := '[]'::jsonb;
begin
  v_reason := nullif(btrim(coalesce(p_reason, '')), '');
  if nullif(btrim(coalesce(p_document_number, '')), '') is null then
    raise exception 'رقم مستند الخصم مطلوب';
  end if;
  if v_reason is null or length(v_reason) < 3 then
    raise exception 'سبب الخصم مطلوب (٣ حروف على الأقل)';
  end if;
  if p_supplier_id is null then raise exception 'المورد مطلوب'; end if;
  if p_return_date is null then raise exception 'تاريخ الخصم مطلوب'; end if;
  if p_lines is null or jsonb_array_length(p_lines) = 0 then
    raise exception 'الخصم لازم يكون فيه بند واحد على الأقل';
  end if;

  select s.factory_id into v_factory_id from public.suppliers s where s.id = p_supplier_id for update;
  if not found then raise exception 'المورد غير موجود'; end if;

  insert into public.supplier_returns(return_number, supplier_id, return_date, approved_total, notes, factory_id)
  values (btrim(p_document_number), p_supplier_id, p_return_date, 0, v_reason, v_factory_id)
  returning id into v_return_id;

  for v_item in select value from jsonb_array_elements(p_lines)
  loop
    v_purchase_line_id := nullif(btrim(coalesce(v_item->>'purchase_line_id', '')), '')::uuid;
    v_qty := nullif(v_item->>'quantity', '')::numeric;
    if v_purchase_line_id is null then raise exception 'اختر بند الشراء اللي هيرجع'; end if;
    if v_qty is null or v_qty <= 0 then raise exception 'الكمية الراجعة لازم تكون أكبر من صفر'; end if;

    select pi.supplier_id, pi.factory_id, pl.material_id, pl.quantity, pl.unit_price
      into v_supplier_id, v_factory_id, v_material_id, v_purchase_qty, v_original_price
    from public.purchase_lines pl
    join public.purchase_invoices pi on pi.id = pl.purchase_invoice_id
    where pl.id = v_purchase_line_id
    for update of pl, pi;

    if not found then raise exception 'بند الشراء غير موجود'; end if;
    if v_supplier_id <> p_supplier_id then raise exception 'بند الشراء تابع لمورد تاني'; end if;

    select coalesce(sum(srl.quantity), 0) into v_existing_returned
    from public.supplier_return_lines srl
    join public.supplier_returns sr on sr.id = srl.supplier_return_id
    where srl.purchase_line_id = v_purchase_line_id and sr.supplier_id = p_supplier_id;

    if v_qty > (v_purchase_qty - v_existing_returned) then
      raise exception 'الكمية الراجعة % أكبر من الباقي من بند الشراء: متشترى % ورجع %', v_qty, v_purchase_qty, v_existing_returned;
    end if;

    select coalesce(sum(il.remaining_quantity), 0) into v_available
    from public.inventory_layers il
    where il.source_purchase_line_id = v_purchase_line_id and il.factory_id = v_factory_id;

    if v_qty > v_available then
      raise exception 'الكمية الراجعة % أكبر من المتاح فعليًا من بند الشراء ده (% في المخزن)', v_qty, v_available;
    end if;

    insert into public.supplier_return_lines(
      supplier_return_id, purchase_line_id, quantity, original_unit_price, approved_unit_price, factory_id
    ) values (
      v_return_id, v_purchase_line_id, v_qty, v_original_price, v_original_price, v_factory_id
    ) returning id into v_line_id;

    v_remaining := v_qty;
    v_cost_total := 0;

    for v_layer in
      select id, remaining_quantity, unit_cost
      from public.inventory_layers
      where source_purchase_line_id = v_purchase_line_id
        and factory_id = v_factory_id
        and remaining_quantity > 0
      order by received_at, id
      for update
    loop
      exit when v_remaining <= 0;
      v_take := least(v_remaining, v_layer.remaining_quantity);
      update public.inventory_layers
      set remaining_quantity = remaining_quantity - v_take
      where id = v_layer.id;
      v_cost_total := v_cost_total + (v_take * coalesce(v_layer.unit_cost, 0));
      v_remaining := v_remaining - v_take;
    end loop;

    if v_remaining > 0 then raise exception 'المخزون اتغير أثناء التسجيل، جرّب تاني'; end if;

    v_weighted := round(v_cost_total / nullif(v_qty, 0), 4);

    insert into public.inventory_movements(
      movement_kind, material_id, quantity, unit_cost, purchase_line_id, reference, reason, supplier_return_line_id, factory_id
    ) values (
      'supplier_return_out', v_material_id, v_qty, v_weighted, v_purchase_line_id, btrim(p_document_number), v_reason, v_line_id, v_factory_id
    );

    v_total := v_total + round(v_qty * v_original_price, 2);

    v_lines_out := v_lines_out || jsonb_build_object(
      'supplier_return_line_id', v_line_id,
      'purchase_line_id', v_purchase_line_id,
      'quantity', v_qty,
      'unit_price', v_original_price,
      'unit_cost', v_weighted
    );
  end loop;

  update public.supplier_returns set approved_total = v_total where id = v_return_id;

  return jsonb_build_object(
    'supplier_return_id', v_return_id,
    'document_number', btrim(p_document_number),
    'total', v_total,
    'lines', v_lines_out
  );
exception
  when unique_violation then
    raise exception 'رقم المستند % مستخدم قبل كده', p_document_number;
end;
$function$;

revoke all on function public.post_sale_discount_return(text, uuid, date, jsonb, text) from public, anon;
grant execute on function public.post_sale_discount_return(text, uuid, date, jsonb, text) to authenticated;

revoke all on function public.post_purchase_discount_return(text, uuid, date, jsonb, text) from public, anon;
grant execute on function public.post_purchase_discount_return(text, uuid, date, jsonb, text) to authenticated;
