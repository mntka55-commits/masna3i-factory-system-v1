-- قفل حذف المستندات المسجلة (المرحلة الأولى من القفل).
-- المستندات سجل ثابت: أي مستند اتحفظ مينفعش يتمسح من الـAPI.
-- التصحيح بيبقى بمستند إلغاء أو عكس.
--
-- ملاحظة: قفل التعديل (UPDATE) لسه مش متطبق. السبب إن دوال موجودة
-- (إنشاء فاتورة بيع، وبيع التصفية بالإجمالي المتفق عليه) بتعمل الصف وبتكمل
-- عليه في نفس المعاملة، فقفل التعديل من غير تعديل الدوال دي هيكسر البيع.
-- ده متسجل كخطوة تالية، مش منسي.
create or replace function private.block_committed_document_delete()
returns trigger language plpgsql set search_path to 'public' as $function$
begin
  if old.xmin = pg_current_xact_id()::xid then
    return old;
  end if;
  raise exception 'المستند ده متسجل: الحذف المباشر ممنوع. استخدم مستند إلغاء أو مستند عكس';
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
    execute format('create trigger lock_document_delete before delete on public.%I for each row execute function private.block_committed_document_delete()', t);
  end loop;
end $$;
