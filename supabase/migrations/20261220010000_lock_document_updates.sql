-- قفل تعديل المستندات المسجلة (المرحلة التانية من القفل).
-- أي مستند اتحفظ مينفعش يتعدل من الـAPI. التصحيح بمستند إلغاء أو عكس.
--
-- استثناءان مقصودان ومحدودان جدًا:
-- 1) الصف اللي اتعمل في نفس المعاملة الحالية (لسه مش متسجل).
-- 2) الكتابة اللي جوه دالتَي إنشاء البيع، وبيتم فتحها بمفتاح معاملة
--    (masna3i.doc_write) بيتقفل فورًا بعد الكتابة. الدالتان دول بيكتبوا
--    اسم العميل الخارجي والإجمالي المتفق عليه بعد إنشاء المستند، وتغيير
--    ترتيب الكتابة كان هيعني إعادة كتابة منطق الحساب — وده ممنوع.
--    المفتاح بيتفتح جوه الدالة بس، ومش متاح من الـAPI.

create or replace function public.post_sale_and_invoice_v2(
  p_invoice_number text,
  p_sale_date date,
  p_items jsonb,
  p_customer_id uuid default null,
  p_external_customer_name text default null,
  p_notes text default null
) returns jsonb language plpgsql set search_path to 'public' as $function$
declare
  v_result jsonb;
  v_sale_id uuid;
  v_external_name text;
begin
  v_external_name := nullif(trim(p_external_customer_name), '');
  if p_customer_id is not null and v_external_name is not null then
    raise exception 'choose a registered customer or an external customer, not both';
  end if;
  if p_customer_id is null and v_external_name is null then
    -- anonymous/external sale is still allowed without a saved account name
    null;
  end if;
  v_result := private.sale_and_invoice_core(p_invoice_number, p_sale_date, p_items, p_customer_id, p_notes);
  v_sale_id := (v_result->>'sale_id')::uuid;
  if v_external_name is not null then
    perform set_config('masna3i.doc_write', 'on', true);
    update public.sales set external_customer_name = v_external_name where id = v_sale_id;
    perform set_config('masna3i.doc_write', 'off', true);
  end if;
  return v_result;
end;
$function$;

create or replace function public.post_clearance_sale_and_invoice_v3(
  p_invoice_number text,
  p_sale_date date,
  p_items jsonb,
  p_customer_id uuid default null,
  p_external_customer_name text default null,
  p_notes text default null,
  p_agreed_total numeric default null
) returns jsonb language plpgsql set search_path to 'public' as $function$
declare
  v_res jsonb;
  v_sale_id uuid;
  v_invoice_id uuid;
  v_items jsonb;
  v_item jsonb;
  v_i int;
  v_n int;
  v_model uuid;
  v_qty int;
  v_left int;
  v_take int;
  v_lot record;
  v_line_cost numeric;
  v_cost_total numeric := 0;
  v_qty_total int := 0;
  v_costs numeric[] := '{}';
  v_shares numeric[] := '{}';
  v_remaining numeric;
  v_share numeric;
  v_price numeric;
  v_ext text;
  v_dist jsonb := '[]'::jsonb;
begin
  v_ext := nullif(btrim(coalesce(p_external_customer_name,'')), '');
  if p_customer_id is not null and v_ext is not null then
    raise exception 'اختار عميل مسجل أو عميل خارجي، مش الاتنين';
  end if;

  if p_agreed_total is null then
    v_res := private.clearance_sale_and_invoice_core(p_invoice_number, p_sale_date, p_items, p_customer_id, p_notes);
    v_sale_id := (v_res->>'sale_id')::uuid;
    if v_ext is not null then
      perform set_config('masna3i.doc_write', 'on', true);
      update public.sales set external_customer_name = v_ext where id = v_sale_id;
      perform set_config('masna3i.doc_write', 'off', true);
    end if;
    return v_res || jsonb_build_object('agreed_total', null);
  end if;

  if p_agreed_total < 0 then
    raise exception 'الإجمالي المتفق عليه مينفعش يكون بالسالب';
  end if;
  if p_items is null or jsonb_array_length(p_items) = 0 then
    raise exception 'بيع التصفية لازم يكون فيه بند واحد على الأقل';
  end if;
  v_n := jsonb_array_length(p_items);

  -- تكلفة كل بند من الدفعات الأصلية بنفس ترتيب الدالة الأساسية
  for v_i in 0 .. v_n - 1 loop
    v_item := p_items->v_i;
    v_model := nullif(btrim(coalesce(v_item->>'model_id','')), '')::uuid;
    v_qty := nullif(v_item->>'quantity','')::int;
    if v_model is null then raise exception 'كل بند لازم يكون له موديل'; end if;
    if v_qty is null or v_qty <= 0 then raise exception 'كمية كل بند لازم تكون أكبر من صفر'; end if;
    v_left := v_qty;
    v_line_cost := 0;
    for v_lot in
      select id, remaining_pieces, unit_cost_snapshot
      from public.ready_lots
      where model_id = v_model and remaining_pieces > 0
      order by created_at, id
    loop
      exit when v_left <= 0;
      v_take := least(v_left, v_lot.remaining_pieces);
      v_line_cost := v_line_cost + v_take * coalesce(v_lot.unit_cost_snapshot, 0);
      v_left := v_left - v_take;
    end loop;
    if v_left > 0 then raise exception 'المخزون الجاهز مش كافي للموديل المطلوب'; end if;
    v_costs := v_costs || v_line_cost;
    v_cost_total := v_cost_total + v_line_cost;
    v_qty_total := v_qty_total + v_qty;
  end loop;

  -- التوزيع بنسبة التكلفة، والبند الأخير يظبط الكسر
  v_remaining := p_agreed_total;
  for v_i in 1 .. v_n loop
    if v_i = v_n then
      v_share := v_remaining;
    elsif v_cost_total > 0 then
      v_share := round(p_agreed_total * v_costs[v_i] / v_cost_total, 2);
    else
      v_share := round(p_agreed_total * ((p_items->(v_i-1)->>'quantity')::numeric) / v_qty_total, 2);
    end if;
    if v_share < 0 then raise exception 'الإجمالي المتفق عليه صغير جدًا على عدد البنود'; end if;
    v_shares := v_shares || v_share;
    v_remaining := v_remaining - v_share;
  end loop;

  -- سعر القطعة لكل بند بعد التوزيع
  v_items := '[]'::jsonb;
  for v_i in 1 .. v_n loop
    v_item := p_items->(v_i-1);
    v_qty := (v_item->>'quantity')::int;
    v_price := round(v_shares[v_i] / v_qty, 2);
    v_items := v_items || jsonb_build_object(
      'model_id', v_item->>'model_id',
      'quantity', v_qty,
      'unit_price', v_price
    );
    v_dist := v_dist || jsonb_build_object(
      'model_id', v_item->>'model_id',
      'quantity', v_qty,
      'cost', round(v_costs[v_i], 2),
      'share', v_shares[v_i],
      'unit_price', v_price
    );
  end loop;

  v_res := private.clearance_sale_and_invoice_core(p_invoice_number, p_sale_date, v_items, p_customer_id, p_notes);
  v_sale_id := (v_res->>'sale_id')::uuid;
  v_invoice_id := (v_res->>'invoice_id')::uuid;

  perform set_config('masna3i.doc_write', 'on', true);
  if v_ext is not null then
    update public.sales set external_customer_name = v_ext where id = v_sale_id;
  end if;
  update public.invoices set agreed_total = p_agreed_total where id = v_invoice_id;
  for v_i in 1 .. v_n loop
    update public.invoice_lines
    set agreed_line_total = v_shares[v_i]
    where invoice_id = v_invoice_id
      and model_id = (v_items->(v_i-1)->>'model_id')::uuid
      and quantity = (v_items->(v_i-1)->>'quantity')::int
      and unit_price = (v_items->(v_i-1)->>'unit_price')::numeric;
  end loop;
  perform set_config('masna3i.doc_write', 'off', true);

  return v_res || jsonb_build_object(
    'agreed_total', p_agreed_total,
    'total_cost', round(v_cost_total, 2),
    'distribution', v_dist
  );
end;
$function$;

-- القفل
create or replace function private.block_committed_document_change()
returns trigger language plpgsql set search_path to 'public' as $function$
begin
  if coalesce(current_setting('masna3i.doc_write', true), 'off') = 'on' then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;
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
    execute format('drop trigger if exists lock_document_delete on public.%I', t);
    execute format('drop trigger if exists lock_document_mutation on public.%I', t);
    execute format('create trigger lock_document_mutation before update or delete on public.%I for each row execute function private.block_committed_document_change()', t);
  end loop;
end $$;
