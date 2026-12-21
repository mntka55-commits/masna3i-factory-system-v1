(() => {
  // تعديل فاتورة بيع في مكانها: نفس الفاتورة ونفس الرقم، السطور بتتغير.
  const db = () => window.__masna3iClient || (typeof client !== 'undefined' ? client : null);
  const esc = (v) => String(v ?? '').replace(/[&<>'"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', "'": '&#039;', '"': '&quot;' }[c]));

  async function openInvoiceEdit(invoiceId) {
    const c = db();
    if (!c || !invoiceId) return;
    document.getElementById('invoiceEditModal')?.remove();

    const [invRes, linesRes, modelsRes, readyRes] = await Promise.all([
      c.from('invoices').select('id,invoice_number,sale_id').eq('id', invoiceId).maybeSingle(),
      c.from('invoice_lines').select('id,model_id,quantity,unit_price').eq('invoice_id', invoiceId),
      c.from('models').select('id,code,name').eq('active', true).order('name'),
      c.from('v_ready_balances').select('model_id,ready_pieces'),
    ]);
    if (invRes.error || !invRes.data) { alert('تعذر تحميل الفاتورة: ' + (invRes.error?.message || 'غير موجودة')); return; }
    if (linesRes.error) { alert('تعذر تحميل سطور الفاتورة: ' + linesRes.error.message); return; }
    const models = modelsRes.data || [];
    const readyBy = new Map((readyRes.data || []).map((r) => [r.model_id, Number(r.ready_pieces || 0)]));
    const inv = invRes.data;
    const lines = (linesRes.data || []).map((l) => ({ model_id: l.model_id, quantity: Number(l.quantity), unit_price: Number(l.unit_price) }));

    const modelOptions = (selected) => models.map((m) => `<option value="${m.id}" ${m.id === selected ? 'selected' : ''}>${esc(m.code)} — ${esc(m.name)} (جاهز ${readyBy.get(m.id) || 0})</option>`).join('');

    const rowHtml = (line, idx) => `<div class="purchase-line" data-edit-line="${idx}">
        <label>الموديل<select data-edit-model required><option value="">اختر الموديل</option>${modelOptions(line.model_id)}</select></label>
        <label>الكمية<input data-edit-qty type="number" min="1" step="1" value="${line.quantity || ''}" required /></label>
        <label>سعر الوحدة<input data-edit-price type="number" min="0" step="0.01" value="${line.unit_price ?? ''}" required /></label>
        <button type="button" class="button secondary" data-remove-edit-line ${idx === 0 && lines.length === 1 ? 'disabled' : ''}>حذف</button>
      </div>`;

    const el = document.createElement('div');
    el.id = 'invoiceEditModal';
    el.className = 'modal-backdrop';
    el.innerHTML = `<div class="modal-card" role="dialog" aria-modal="true">
      <div class="modal-head"><div><span class="eyebrow">تعديل في مكانه</span><h3>تعديل الفاتورة ${esc(inv.invoice_number)}</h3><span>نفس الرقم ونفس المستند — السطور بس هي اللي بتتغير.</span></div><button type="button" class="modal-close" data-close-edit-invoice>×</button></div>
      <form class="modal-form" id="invoiceEditForm">
        <div class="panel-subhead"><div><h4>سطور الفاتورة</h4><span>القطع القديمة بترجع للمخزون، والجديدة بتتخصم منه.</span></div><button type="button" class="button secondary" id="addInvoiceEditLine">＋ إضافة سطر</button></div>
        <div id="invoiceEditLines">${lines.map(rowHtml).join('')}</div>
        <label>سبب التعديل *<textarea name="reason" rows="2" required minlength="3" maxlength="300" placeholder="مثال: العميل عايز كتان بدل الحرير"></textarea></label>
        <div class="rule-box">ممنوع التعديل لو الفاتورة عليها تحصيل أو مرتجع أو خصم — سيبه لمسار المستندات.</div>
        <div id="invoiceEditStatus" class="modal-status"></div>
        <div class="modal-actions"><button type="button" class="button secondary" data-close-edit-invoice>إلغاء</button><button type="submit" class="button">حفظ التعديل</button></div>
      </form>
    </div>`;
    document.body.appendChild(el);
    el.addEventListener('click', (e) => { if (e.target === el || e.target.closest('[data-close-edit-invoice]')) el.remove(); });

    const linesBox = el.querySelector('#invoiceEditLines');
    let idx = lines.length;
    const bindRemove = () => {
      linesBox.querySelectorAll('[data-remove-edit-line]').forEach((b) => {
        b.onclick = () => {
          const row = b.closest('[data-edit-line]');
          if (!row || linesBox.querySelectorAll('[data-edit-line]').length <= 1) return;
          row.remove();
        };
      });
    };
    bindRemove();
    el.querySelector('#addInvoiceEditLine').onclick = () => {
      linesBox.insertAdjacentHTML('beforeend', rowHtml({ model_id: '', quantity: '', unit_price: '' }, idx++));
      bindRemove();
    };

    el.querySelector('#invoiceEditForm').addEventListener('submit', async (e) => {
      e.preventDefault();
      const status = el.querySelector('#invoiceEditStatus');
      const submit = el.querySelector('button[type="submit"]');
      const reason = el.querySelector('[name=reason]').value.trim();
      const rows = [...linesBox.querySelectorAll('[data-edit-line]')];
      const items = rows.map((row) => ({
        model_id: row.querySelector('[data-edit-model]').value,
        quantity: Number(row.querySelector('[data-edit-qty]').value),
        unit_price: Number(row.querySelector('[data-edit-price]').value),
      }));
      if (!items.length) { status.className = 'modal-status error'; status.textContent = 'الفاتورة لازم يكون فيها سطر واحد على الأقل.'; return; }
      if (items.some((x) => !x.model_id || !Number.isInteger(x.quantity) || x.quantity <= 0 || !Number.isFinite(x.unit_price) || x.unit_price < 0)) {
        status.className = 'modal-status error'; status.textContent = 'راجع الموديل والكمية والسعر في كل سطر.'; return;
      }
      if (reason.length < 3) { status.className = 'modal-status error'; status.textContent = 'اكتب سبب التعديل (٣ حروف على الأقل).'; return; }
      submit.disabled = true;
      status.className = 'modal-status info';
      status.textContent = 'جارٍ حفظ التعديل…';
      const { data, error } = await c.rpc('edit_sale_invoice', { p_invoice_id: invoiceId, p_items: items, p_reason: reason });
      if (error) { submit.disabled = false; status.className = 'modal-status error'; status.textContent = 'تعذر التعديل: ' + error.message; return; }
      el.remove();
      try { if (typeof clearReadCache === 'function') clearReadCache(); } catch (err) { /* ignore */ }
      try { if (typeof setStatus === 'function') setStatus(`تم تعديل الفاتورة — الإجمالي ${data?.total_after ?? ''}.`, 'info'); } catch (err) { /* ignore */ }
      try { if (typeof renderRoute === 'function') renderRoute(true); } catch (err) { /* ignore */ }
    });
  }

  window.openInvoiceEdit = openInvoiceEdit;

  document.addEventListener('click', (event) => {
    const btn = event.target.closest?.('[data-edit-invoice]');
    if (!btn) return;
    event.preventDefault();
    event.stopPropagation();
    openInvoiceEdit(btn.dataset.editInvoice);
  }, true);
})();
