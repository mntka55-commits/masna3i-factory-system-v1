(() => {
  const client = window.__masna3iClient || window.supabase?.createClient?.(
    'https://favitcmfzdlvgtwicxmb.supabase.co',
    'sb_publishable_to-VILINGqpWLu7Sod8ULQ_YBGMP7MZ'
  );
  if (!client) return;
  window.__masna3iClient = client;
  const esc = (v) => String(v ?? '').replace(/[&<>'"]/g, (c) => ({ '&':'&amp;','<':'&lt;','>':'&gt;',"'":'&#039;','"':'&quot;' }[c]));
  const money = (v) => new Intl.NumberFormat('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }).format(Number(v || 0)) + ' ج';

  async function printInvoice(id) {
    const { data: inv, error: invError } = await client.from('invoices').select('id,sale_id,invoice_number,invoice_date,agreed_total').eq('id', id).single();
    if (invError) throw invError;
    if (!inv) throw new Error('الفاتورة غير موجودة');
    const [b,l,s,m,c] = await Promise.all([
      client.from('v_invoice_balances').select('*').eq('invoice_id', id).single(),
      client.from('invoice_lines').select('model_id,quantity,unit_price,line_total,agreed_line_total').eq('invoice_id', id),
      client.from('sales').select('customer_id,external_customer_name,notes').eq('id', inv.sale_id).single(),
      client.from('models').select('id,code,name'),
      client.from('customers').select('id,name,phone'),
    ]);
    if (b.error) throw b.error; if (l.error) throw l.error; if (s.error) throw s.error;
    const bal=b.data, sale=s.data, models=m.data||[], customers=c.data||[];
    const customer=sale?.external_customer_name || customers.find(x=>x.id===sale?.customer_id)?.name || 'عميل غير محدد';
    const kind=bal.sale_kind==='clearance_sale'?'بيع تصفية / خصم':bal.sale_kind==='return_redelivery'?'إعادة تسليم مرتجع':'بيع عادي';
    const hasAgreed = (l.data||[]).some((x)=>x.agreed_line_total!=null) || inv.agreed_total!=null;
    const rows=(l.data||[]).map((x,i)=>{const md=models.find(z=>z.id===x.model_id);const lineAmt=hasAgreed&&x.agreed_line_total!=null?'<b>'+money(x.agreed_line_total)+'</b>':money(x.line_total);return '<tr><td>'+String(i+1)+'</td><td>'+esc(md?.code)+' — '+esc(md?.name)+'</td><td>'+String(x.quantity)+'</td><td>'+money(x.unit_price)+'</td><td>'+lineAmt+'</td></tr>';}).join('');
    const agreedBlock = inv.agreed_total!=null
      ? '<section class="invoice-total" style="margin-top:14px"><p><b>الإجمالي المتفق عليه:</b> <b>'+money(inv.agreed_total)+'</b></p><p>موزع على البنود بنسبة التكلفة الأصلية لكل بند.</p></section>'
      : '';

    // كل مستندات «خصم ومرتجع» المرتبطة بالفاتورة دي
    let discountTotal = 0, discountBlock = '';
    try {
      const rets = await client.from('returns').select('id,return_number,return_date,notes').eq('sale_id', inv.sale_id).order('return_date');
      const docs = rets.data || [];
      if (docs.length) {
        const lines = await client.from('return_lines').select('return_id,quantity,financial_credit_amount').in('return_id', docs.map((d) => d.id));
        const byDoc = new Map();
        (lines.data || []).forEach((row) => {
          const acc = byDoc.get(row.return_id) || { pieces: 0, credit: 0 };
          acc.pieces += Number(row.quantity || 0);
          acc.credit += Number(row.financial_credit_amount || 0);
          byDoc.set(row.return_id, acc);
        });
        discountTotal = docs.reduce((sum, d) => sum + Number(byDoc.get(d.id)?.credit || 0), 0);
        const docRows = docs.map((d) => '<tr><td><b>' + esc(d.return_number) + '</b></td><td>' + esc(d.return_date || '—') + '</td><td>' + String(byDoc.get(d.id)?.pieces || 0) + '</td><td>' + money(byDoc.get(d.id)?.credit || 0) + '</td><td>' + esc(d.notes || '—') + '</td></tr>').join('');
        discountBlock = '<section class="invoice-total" style="margin-top:14px"><p><b>خصم ومرتجع</b> على هذه الفاتورة</p></section><table><thead><tr><th>رقم المستند</th><th>التاريخ</th><th>القطع</th><th>القيمة</th><th>السبب</th></tr></thead><tbody>' + docRows + '</tbody></table>';
      }
    } catch (e) { /* العرض الأساسي للفاتورة يكمل حتى لو تعذر جلب الخصومات */ }

    document.getElementById('invoicePrintRoot')?.remove();
    document.body.insertAdjacentHTML('beforeend','<div id="invoicePrintRoot" class="invoice-print-overlay"><div class="invoice-print-tools"><button id="closePrint">إغلاق</button><button id="invoiceSaleReturn">مرتجع</button><button id="invoiceSaleDiscount">خصم</button><button id="doPrint">طباعة A4</button></div><article class="invoice-sheet" dir="rtl"><header><div><strong>مصنعي</strong><small>إدارة المصنع</small></div><div><h1>فاتورة بيع</h1><p>رقم: <b>'+esc(inv.invoice_number)+'</b></p><p>التاريخ: '+esc(inv.invoice_date)+'</p><p>النوع: '+kind+'</p></div></header><section class="invoice-info"><div><small>العميل</small><b>'+esc(customer)+'</b></div><div><small>الإجمالي</small><b>'+money(bal.invoice_total)+'</b></div></section><table><thead><tr><th>#</th><th>الموديل</th><th>الكمية</th><th>سعر القطعة</th><th>الإجمالي</th></tr></thead><tbody>'+rows+'</tbody></table>'+agreedBlock+'<section class="invoice-total"><p>الإجمالي: <b>'+money(bal.invoice_total)+'</b></p>'+(discountTotal>0?'<p>خصم ومرتجع: <b>'+money(discountTotal)+'</b></p><p>الصافي بعد الخصم: <b>'+money(Number(bal.invoice_total||0)-discountTotal)+'</b></p>':'')+'</section>'+discountBlock+(sale?.notes?'<div class="invoice-note"><b>ملاحظات:</b> '+esc(sale.notes)+'</div>':'')+'<footer>مصنعي — إعادة الطباعة لا تنشئ حركة جديدة. مستند الخصم مستند منفصل ومستقل عن هذه الفاتورة.</footer></article></div>');
    document.getElementById('closePrint').onclick=()=>document.getElementById('invoicePrintRoot')?.remove();
    document.getElementById('invoiceSaleReturn').onclick=()=>{
      if (typeof window.openSaleDiscountReturn !== 'function') { alert('شاشة المرتجع غير جاهزة.'); return; }
      document.getElementById('invoicePrintRoot')?.remove();
      window.openSaleDiscountReturn({ invoiceId: inv.id, onDone: () => printInvoice(id) });
    };
    document.getElementById('invoiceSaleDiscount').onclick=()=>{
      if (typeof window.openSaleDiscount !== 'function') { alert('شاشة الخصم غير جاهزة.'); return; }
      document.getElementById('invoicePrintRoot')?.remove();
      window.openSaleDiscount({ invoiceId: inv.id, onDone: () => printInvoice(id) });
    };
    document.getElementById('doPrint').onclick=()=>{document.body.classList.add('printing-invoice');window.print();setTimeout(()=>document.body.classList.remove('printing-invoice'),300);};
  }
  window.__printMasna3iInvoice=printInvoice;
})();
