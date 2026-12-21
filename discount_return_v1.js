(() => {
  if (!document.getElementById('app')) return;
  const client = window.__masna3iClient || window.supabase?.createClient?.(
    'https://favitcmfzdlvgtwicxmb.supabase.co',
    'sb_publishable_to-VILINGqpWLu7Sod8ULQ_YBGMP7MZ'
  );
  if (!client) return;
  window.__masna3iClient = client;

  const esc = (v) => String(v ?? '').replace(/[&<>'"]/g, (c) => ({ '&':'&amp;','<':'&lt;','>':'&gt;',"'":'&#039;','"':'&quot;' }[c]));
  const money = (v) => new Intl.NumberFormat('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }).format(Number(v || 0)) + ' ج';
  const num = (v, d = 3) => new Intl.NumberFormat('en-US', { maximumFractionDigits: d }).format(Number(v || 0));
  const stamp = () => new Date().toISOString().replace(/[-:TZ.]/g, '').slice(0, 14);

  function modalShell(title, subtitle, bodyHtml, eyebrow) {
    document.getElementById('discountReturnModal')?.remove();
    const wrap = document.createElement('div');
    wrap.id = 'discountReturnModal';
    wrap.className = 'modal-backdrop';
    wrap.innerHTML = `<div class="modal-card" role="dialog" aria-modal="true">
      <div class="modal-head"><div><span class="eyebrow">${esc(eyebrow||'خصم ومرتجع')}</span><h3>${esc(title)}</h3><span>${esc(subtitle)}</span></div><button type="button" class="modal-close" data-dr-close>×</button></div>
      <form class="modal-form" id="discountReturnForm">${bodyHtml}
        <div class="modal-actions"><button type="button" class="button secondary" data-dr-close>إلغاء</button><button type="submit" class="button" id="discountReturnSave">تسجيل الخصم</button></div>
        <div class="modal-status" id="discountReturnStatus"></div>
      </form></div>`;
    document.body.appendChild(wrap);
    wrap.querySelectorAll('[data-dr-close]').forEach((b) => b.onclick = () => wrap.remove());
    wrap.addEventListener('click', (e) => { if (e.target === wrap) wrap.remove(); });
    return wrap;
  }

  // ---------- فاتورة بيع ----------
  async function openSaleDiscountReturn(opts) {
    const invoiceId = typeof opts === 'string' ? opts : opts?.invoiceId;
    const onDone = typeof opts === 'object' ? opts?.onDone : null;
    if (!invoiceId) return;

    const inv = await client.from('invoices').select('id,sale_id,invoice_number,invoice_date').eq('id', invoiceId).single();
    if (inv.error) return alert('تعذر تحميل الفاتورة: ' + inv.error.message);
    const saleId = inv.data.sale_id;

    const [lines, models, rets] = await Promise.all([
      client.from('sale_lines').select('id,model_id,quantity,unit_price').eq('sale_id', saleId),
      client.from('models').select('id,code,name').eq('active', true),
      client.from('returns').select('id').eq('sale_id', saleId),
    ]);
    if (lines.error) return alert('تعذر تحميل بنود الفاتورة: ' + lines.error.message);
    const saleLines = lines.data || [];
    if (!saleLines.length) return alert('الفاتورة ملهاش بنود.');

    const returnIds = (rets.data || []).map((r) => r.id);
    let returnedRows = [];
    if (returnIds.length) {
      const rl = await client.from('return_lines').select('sale_line_id,quantity').in('return_id', returnIds);
      returnedRows = rl.data || [];
    }
    const allocs = await client.from('sale_ready_allocations').select('sale_line_id,quantity,unit_cost_snapshot').in('sale_line_id', saleLines.map((x) => x.id));
    const allocRows = allocs.data || [];

    const info = saleLines.map((line) => {
      const returned = returnedRows.filter((r) => r.sale_line_id === line.id).reduce((s, r) => s + Number(r.quantity || 0), 0);
      const rows = allocRows.filter((a) => a.sale_line_id === line.id);
      const pieces = rows.reduce((s, a) => s + Number(a.quantity || 0), 0);
      const cost = pieces ? rows.reduce((s, a) => s + Number(a.quantity || 0) * Number(a.unit_cost_snapshot || 0), 0) / pieces : null;
      const model = models.data?.find((m) => m.id === line.model_id);
      return {
        id: line.id,
        label: `${model?.code || ''} — ${model?.name || 'موديل'} (متباع ${num(line.quantity, 0)}، رجع ${num(returned, 0)}، متبقي ${num(Number(line.quantity) - returned, 0)})`,
        sold: Number(line.quantity || 0),
        returned,
        remaining: Number(line.quantity || 0) - returned,
        price: Number(line.unit_price || 0),
        cost,
      };
    }).filter((x) => x.remaining > 0);

    if (!info.length) return alert('كل كميات الفاتورة دي رجعت بالفعل.');

    const lineOptions = info.map((x, i) => `<option value="${x.id}" data-index="${i}">${esc(x.label)}</option>`).join('');
    const wrap = modalShell(
      'مرتجع — فاتورة ' + inv.data.invoice_number,
      'ينشئ مستند جديد بيرجع للفاتورة دي. الفاتورة الأصلية مش بتتعدل.',
      `<label>البند<select id="drLine" required>${lineOptions}</select></label>
       <div class="form-grid">
         <label>الكمية<input id="drQty" type="number" min="1" step="1" required value="1" /></label>
         <label>حالة القطعة<select id="drCondition"><option value="good_ready">سليمة — ترجع للبيع</option><option value="repair">تالفة — تخرج من البيع</option></select></label>
       </div>
       <label>السبب (مطلوب)<input id="drReason" maxlength="300" required placeholder="مثال: مقاس غلط / عيب خياطة" /></label>
       <label>رقم المستند<input id="drNumber" maxlength="120" required value="RET-${stamp()}" /></label>
       <div class="panel balance-warning" id="drPreview"></div>`
    );

    const lineSelect = wrap.querySelector('#drLine');
    const qtyInput = wrap.querySelector('#drQty');
    const preview = wrap.querySelector('#drPreview');
    const status = wrap.querySelector('#discountReturnStatus');

    const current = () => info[Number(lineSelect.selectedOptions[0]?.dataset.index || 0)];
    const refresh = () => {
      const line = current();
      if (!line) return;
      qtyInput.max = String(line.remaining);
      const qty = Number(qtyInput.value || 0);
      const credit = qty * line.price;
      const costText = line.cost == null ? 'غير معروفة' : money(line.cost);
      preview.innerHTML = `قيمة الخصم: <b>${money(credit)}</b> — التكلفة الأصلية للقطعة: <b>${costText}</b> — المتاح للرجوع من البند: <b>${num(line.remaining, 0)}</b>`;
      if (qty > line.remaining) {
        preview.innerHTML += `<br><b>الكمية أكبر من المتاح (${num(line.remaining, 0)}).</b>`;
      }
    };
    lineSelect.addEventListener('change', refresh);
    qtyInput.addEventListener('input', refresh);
    refresh();

    wrap.querySelector('#discountReturnForm').addEventListener('submit', async (event) => {
      event.preventDefault();
      const line = current();
      const qty = Number(qtyInput.value || 0);
      const reason = wrap.querySelector('#drReason').value.trim();
      const number = wrap.querySelector('#drNumber').value.trim();
      const condition = wrap.querySelector('#drCondition').value;
      const save = wrap.querySelector('#discountReturnSave');
      if (!line) return;
      if (!(qty > 0)) { status.className = 'modal-status error'; status.textContent = 'الكمية لازم تكون أكبر من صفر.'; return; }
      if (qty > line.remaining) { status.className = 'modal-status error'; status.textContent = `الكمية أكبر من المتاح (${num(line.remaining, 0)}).`; return; }
      if (reason.length < 3) { status.className = 'modal-status error'; status.textContent = 'اكتب سبب الخصم.'; return; }
      if (!number) { status.className = 'modal-status error'; status.textContent = 'رقم المستند مطلوب.'; return; }

      save.disabled = true; save.textContent = 'جارٍ التسجيل…'; status.className = 'modal-status info'; status.textContent = 'جارٍ تسجيل مستند الخصم…';
      const { data, error } = await client.rpc('post_sale_discount_return', {
        p_document_number: number,
        p_sale_id: saleId,
        p_return_date: new Date().toISOString().slice(0, 10),
        p_lines: [{ sale_line_id: line.id, quantity: qty, condition }],
        p_reason: reason,
      });
      if (error) {
        status.className = 'modal-status error';
        status.textContent = 'تعذر تسجيل الخصم: ' + error.message;
        save.disabled = false; save.textContent = 'تسجيل الخصم';
        return;
      }
      wrap.remove();
      setStatus(`تم تسجيل مستند خصم ومرتجع رقم ${data?.document_number || number} بقيمة ${money(data?.total_credit)}.`, 'info');
      if (typeof onDone === 'function') onDone(); else renderRoute(true);
    });
  }

  // ---------- فاتورة شراء ----------
  async function openPurchaseDiscountReturn(purchaseInvoiceId) {
    if (!purchaseInvoiceId) return;
    const inv = await client.from('purchase_invoices').select('id,invoice_number,supplier_id,purchase_date').eq('id', purchaseInvoiceId).single();
    if (inv.error) return alert('تعذر تحميل فاتورة الشراء: ' + inv.error.message);

    const [lines, materials, srl] = await Promise.all([
      client.from('purchase_lines').select('id,material_id,quantity,unit_price,color').eq('purchase_invoice_id', purchaseInvoiceId),
      client.from('materials').select('id,code,name,unit').eq('active', true),
      client.from('supplier_return_lines').select('purchase_line_id,quantity'),
    ]);
    if (lines.error) return alert('تعذر تحميل بنود الشراء: ' + lines.error.message);
    const purchaseLines = lines.data || [];
    if (!purchaseLines.length) return alert('فاتورة الشراء ملهاش بنود.');

    const returnedRows = srl.data || [];
    const layers = await client.from('inventory_layers').select('source_purchase_line_id,remaining_quantity').in('source_purchase_line_id', purchaseLines.map((x) => x.id));
    const layerRows = layers.data || [];

    const info = purchaseLines.map((line) => {
      const returned = returnedRows.filter((r) => r.purchase_line_id === line.id).reduce((s, r) => s + Number(r.quantity || 0), 0);
      const available = layerRows.filter((l) => l.source_purchase_line_id === line.id).reduce((s, l) => s + Number(l.remaining_quantity || 0), 0);
      const material = materials.data?.find((m) => m.id === line.material_id);
      const maxReturn = Math.min(Number(line.quantity || 0) - returned, available);
      return {
        id: line.id,
        label: `${material?.code || ''} — ${material?.name || 'خامة'}${line.color ? ' / ' + line.color : ''} (مشتري ${num(line.quantity)}، رجع ${num(returned)}، متاح في المخزن ${num(available)})`,
        remaining: Math.max(maxReturn, 0),
        price: Number(line.unit_price || 0),
      };
    }).filter((x) => x.remaining > 0);

    if (!info.length) return alert('مفيش كمية متاحة للرجوع من فاتورة الشراء دي.');

    const lineOptions = info.map((x, i) => `<option value="${x.id}" data-index="${i}">${esc(x.label)}</option>`).join('');
    const wrap = modalShell(
      'خصم ومرتجع — شراء ' + inv.data.invoice_number,
      'المستند بيرجع لفاتورة الشراء دي ويخصم من المخزون ومن حساب المورد.',
      `<label>البند<select id="drLine" required>${lineOptions}</select></label>
       <label>الكمية<input id="drQty" type="number" min="0.001" step="0.001" required value="1" /></label>
       <label>السبب (مطلوب)<input id="drReason" maxlength="300" required placeholder="مثال: خامة بايظة / مقاس غلط" /></label>
       <label>رقم المستند<input id="drNumber" maxlength="120" required value="PRET-${stamp()}" /></label>
       <div class="panel balance-warning" id="drPreview"></div>`
    );

    const lineSelect = wrap.querySelector('#drLine');
    const qtyInput = wrap.querySelector('#drQty');
    const preview = wrap.querySelector('#drPreview');
    const status = wrap.querySelector('#discountReturnStatus');
    const current = () => info[Number(lineSelect.selectedOptions[0]?.dataset.index || 0)];

    const refresh = () => {
      const line = current();
      if (!line) return;
      qtyInput.max = String(line.remaining);
      const qty = Number(qtyInput.value || 0);
      preview.innerHTML = `قيمة الخصم من المورد: <b>${money(qty * line.price)}</b> — المتاح للرجوع من البند: <b>${num(line.remaining)}</b>`;
      if (qty > line.remaining) preview.innerHTML += `<br><b>الكمية أكبر من المتاح (${num(line.remaining)}).</b>`;
    };
    lineSelect.addEventListener('change', refresh);
    qtyInput.addEventListener('input', refresh);
    refresh();

    wrap.querySelector('#discountReturnForm').addEventListener('submit', async (event) => {
      event.preventDefault();
      const line = current();
      const qty = Number(qtyInput.value || 0);
      const reason = wrap.querySelector('#drReason').value.trim();
      const number = wrap.querySelector('#drNumber').value.trim();
      const save = wrap.querySelector('#discountReturnSave');
      if (!line) return;
      if (!(qty > 0)) { status.className = 'modal-status error'; status.textContent = 'الكمية لازم تكون أكبر من صفر.'; return; }
      if (qty > line.remaining) { status.className = 'modal-status error'; status.textContent = `الكمية أكبر من المتاح (${num(line.remaining)}).`; return; }
      if (reason.length < 3) { status.className = 'modal-status error'; status.textContent = 'اكتب سبب الخصم.'; return; }
      if (!number) { status.className = 'modal-status error'; status.textContent = 'رقم المستند مطلوب.'; return; }

      save.disabled = true; save.textContent = 'جارٍ التسجيل…'; status.className = 'modal-status info'; status.textContent = 'جارٍ تسجيل مستند الخصم…';
      const { data, error } = await client.rpc('post_purchase_discount_return', {
        p_document_number: number,
        p_supplier_id: inv.data.supplier_id,
        p_return_date: new Date().toISOString().slice(0, 10),
        p_lines: [{ purchase_line_id: line.id, quantity: qty }],
        p_reason: reason,
      });
      if (error) {
        status.className = 'modal-status error';
        status.textContent = 'تعذر تسجيل الخصم: ' + error.message;
        save.disabled = false; save.textContent = 'تسجيل الخصم';
        return;
      }
      wrap.remove();
      setStatus(`تم تسجيل مستند خصم ومرتجع رقم ${data?.document_number || number} بقيمة ${money(data?.total)}.`, 'info');
      document.getElementById('purchaseDetailsModal')?.remove();
      renderRoute(true);
    });
  }


  // مستند خصم على الفاتورة: مبلغ، من غير أي حركة مخزون. منفصل عن المرتجع.
  async function openSaleDiscount(opts) {
    const invoiceId = typeof opts === 'string' ? opts : opts?.invoiceId;
    const onDone = typeof opts === 'object' ? opts?.onDone : null;
    if (!invoiceId) return;

    const inv = await client.from('invoices').select('id,sale_id,invoice_number,invoice_date').eq('id', invoiceId).single();
    if (inv.error) return alert('تعذر تحميل الفاتورة: ' + inv.error.message);
    const saleId = inv.data.sale_id;

    const [lines, rets, discs] = await Promise.all([
      client.from('sale_lines').select('id,quantity,unit_price').eq('sale_id', saleId),
      client.from('returns').select('id').eq('sale_id', saleId),
      client.from('sale_discounts').select('id,amount').eq('sale_id', saleId),
    ]);
    if (lines.error) return alert('تعذر تحميل بنود الفاتورة: ' + lines.error.message);
    const saleLines = lines.data || [];
    const invoiceTotal = saleLines.reduce((s, l) => s + Number(l.quantity || 0) * Number(l.unit_price || 0), 0);

    const returnIds = (rets.data || []).map((r) => r.id);
    let returnedCredit = 0;
    if (returnIds.length) {
      const rl = await client.from('return_lines').select('financial_credit_amount').in('return_id', returnIds);
      returnedCredit = (rl.data || []).reduce((s, r) => s + Number(r.financial_credit_amount || 0), 0);
    }
    const discounted = (discs.data || []).reduce((s, d) => s + Number(d.amount || 0), 0);
    const leftForDiscount = Math.max(invoiceTotal - returnedCredit - discounted, 0);

    const wrap = modalShell(
      'خصم — فاتورة ' + inv.data.invoice_number,
      'خصم بمبلغ على الفاتورة. مفيش أي حركة مخزون: القطع مش بترجع.',
      `<div class="panel note-panel">
         إجمالي الفاتورة: <b>${money(invoiceTotal)}</b> — مرتجع مسجل: <b>${money(returnedCredit)}</b> — خصومات مسجلة: <b>${money(discounted)}</b> — المتاح للخصم: <b>${money(leftForDiscount)}</b>
       </div>
       <div class="form-grid">
         <label>مبلغ الخصم (مطلوب)<input id="sdAmount" type="number" min="0.01" step="0.01" required /></label>
         <label>تاريخ الخصم<input id="sdDate" type="date" value="${new Date().toISOString().slice(0, 10)}" /></label>
       </div>
       <label>السبب (مطلوب)<input id="sdReason" maxlength="300" required placeholder="مثال: خصم على السعر / تعويض تأخير" /></label>
       <label>رقم المستند<input id="sdNumber" maxlength="120" required value="DSC-${stamp()}" /></label>
       <div class="modal-status" id="saleDiscountStatus"></div>`,
      'خصم'
    );

    const status = wrap.querySelector('#saleDiscountStatus');
    const saveBtn = wrap.querySelector('#discountReturnSave');
    if (saveBtn) saveBtn.textContent = 'حفظ الخصم';
    const form = wrap.querySelector('form') || wrap;
    form.addEventListener('submit', async (e) => {
      e.preventDefault();
      const amount = Number(wrap.querySelector('#sdAmount').value || 0);
      const reason = String(wrap.querySelector('#sdReason').value || '').trim();
      const number = String(wrap.querySelector('#sdNumber').value || '').trim();
      const date = String(wrap.querySelector('#sdDate').value || '');
      if (amount <= 0) { status.textContent = 'اكتب مبلغ الخصم.'; status.className = 'modal-status error'; return; }
      if (reason.length < 3) { status.textContent = 'اكتب سبب الخصم (٣ حروف على الأقل).'; status.className = 'modal-status error'; return; }
      status.textContent = 'جارٍ الحفظ…';
      status.className = 'modal-status info';
      const { error } = await client.rpc('post_sale_discount', {
        p_sale_id: saleId,
        p_document_number: number,
        p_amount: amount,
        p_reason: reason,
        p_discount_date: date || null,
      });
      if (error) {
        status.textContent = 'تعذر الحفظ: ' + error.message;
        status.className = 'modal-status error';
        return;
      }
      wrap.remove();
      if (typeof clearReadCache === 'function') clearReadCache();
      if (typeof onDone === 'function') onDone();
      else if (typeof renderRoute === 'function') renderRoute(true);
    });
  }

  window.openSaleDiscount = openSaleDiscount;

  window.openSaleDiscountReturn = openSaleDiscountReturn;
  window.openPurchaseDiscountReturn = openPurchaseDiscountReturn;
})();
