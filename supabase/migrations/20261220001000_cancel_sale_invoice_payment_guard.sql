-- حماية مؤقتة (fail-closed) على إلغاء الفاتورة:
-- لو العميل عنده أي تحصيل مسجل في نفس فترة الفاتورة أو بعدها، الإلغاء بيترفض
-- برسالة واضحة. السبب إن التحصيلات مش بتتخصّص على الفواتير حاليًا، فمش ممكن
-- نعرف بأمان لو الفاتورة دي اتدفعت ولا لأ. الحل المؤقت: نرفض الحالة الغامضة.
-- التحصيلات الملغاة (بمستند عكس) بترجع الإجمالي صفر، فالإلغاء بيبقى مسموح بعدها.

-- إلغاء فاتورة بيع كامل.
-- المستند اللي بيتسجل هو مستند «خصم ومرتجع» بكامل الكمية المتبقية من كل بند،
-- لأنه بيرجّع القطع للمخزون بتكلفتها الأصلية وبيعكس الإيراد والتكلفة مع بعض.
-- الفاتورة الأصلية ما بتتعدلش وما بتتمسحش، وأثرها بيتسوّى بالكامل.
create or replace function public.cancel_sale_invoice(
  p_invoice_id uuid,
  p_document_number text,
  p_reason text,
  p_cancel_date date default null
) returns jsonb language plpgsql set search_path to 'public' as $function$
declare
  v_inv record;
  v_sale_id uuid;
  v_sale_kind text;
  v_customer_id uuid;
  v_reason text;
  v_date date;
  v_lines jsonb := '[]'::jsonb;
  v_line record;
  v_remaining integer;
  v_total integer := 0;
  v_paid numeric;
  v_res jsonb;
begin
  v_reason := nullif(btrim(coalesce(p_reason, '')), '');
  if v_reason is null or length(v_reason) < 3 then
    raise exception 'سبب الإلغاء مطلوب (٣ حروف على الأقل)';
  end if;
  if nullif(btrim(coalesce(p_document_number, '')), '') is null then
    raise exception 'رقم مستند الإلغاء مطلوب';
  end if;
  v_date := coalesce(p_cancel_date, current_date);

  select * into v_inv from public.invoices where id = p_invoice_id for update;
  if not found then raise exception 'الفاتورة غير موجودة'; end if;
  v_sale_id := v_inv.sale_id;

  select s.sale_kind, s.customer_id into v_sale_kind, v_customer_id
  from public.sales s where s.id = v_sale_id;
  if v_sale_kind = 'clearance_sale' then
    raise exception 'فاتورة التصفية مالهاش إلغاء كامل: استخدم «خصم ومرتجع» بالبنود عشان الإجمالي المتفق عليه يتحسب صح';
  end if;

  -- حماية مؤقتة fail-closed: التحصيلات في البرنامج مش بتتخصّص على الفواتير،
  -- فبنعتبر حالة الدفع غير مؤكدة لو العميل عنده أي تحصيل مسجل في نفس فترة
  -- الفاتورة أو بعدها. الحالة الغامضة ما بتعديش كأنها «غير مدفوعة».
  select coalesce(sum(c.amount), 0) into v_paid
  from public.collections c
  where c.customer_id = v_customer_id
    and c.collection_date >= v_inv.invoice_date;

  if v_paid > 0 then
    raise exception 'حالة الدفع مش مؤكدة: العميل عنده تحصيلات مسجلة بعد تاريخ الفاتورة بإجمالي %. راجع التحصيلات وألغي اللي يخصها الأول، وبعدها الغي الفاتورة', v_paid;
  end if;

  select coalesce(sum(a.amount), 0) into v_paid
  from public.collection_allocations a
  where a.invoice_id = p_invoice_id and a.amount > 0;
  if v_paid > 0 then
    raise exception 'الفاتورة عليها تحصيلات بقيمة %. الغي التحصيل الأول من شاشة التحصيلات وبعدين الغي الفاتورة', v_paid;
  end if;

  for v_line in
    select sl.id, sl.quantity,
           coalesce((
             select sum(rl.quantity)
             from public.return_lines rl
             join public.returns r on r.id = rl.return_id
             where rl.sale_line_id = sl.id
           ), 0) as returned
    from public.sale_lines sl
    where sl.sale_id = v_sale_id
  loop
    v_remaining := v_line.quantity - v_line.returned;
    if v_remaining > 0 then
      v_lines := v_lines || jsonb_build_object(
        'sale_line_id', v_line.id,
        'quantity', v_remaining,
        'condition', 'good_ready'
      );
      v_total := v_total + v_remaining;
    end if;
  end loop;

  if v_total = 0 then
    raise exception 'الفاتورة دي ملغاة بالكامل قبل كده';
  end if;

  v_res := public.post_sale_discount_return(p_document_number, v_sale_id, v_date, v_lines, v_reason);

  return jsonb_build_object(
    'invoice_id', p_invoice_id,
    'sale_id', v_sale_id,
    'pieces', v_total,
    'result', v_res
  );
end;
$function$;

revoke all on function public.cancel_sale_invoice(uuid,text,text,date) from public;
grant execute on function public.cancel_sale_invoice(uuid,text,text,date) to authenticated;
