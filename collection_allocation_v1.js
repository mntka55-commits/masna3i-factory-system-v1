(() => {
  // إعادة توزيع تحصيل على الفواتير. الإجمالي ما بيتغيّرش أبدًا.
  const db = () => window.__masna3iClient || client;

  window.openCollectionAllocation = async function (collectionId) {
    const c = db();
    if (!c || !collectionId) return;

    const col = await c.from('collections')
      .select('id,customer_id,collection_date,amount,reference,reversal_of_id')
      .eq('id', collectionId).single();
    if (col.error) return alert('تعذر تحميل التحصيل: ' + col.error.message);
    if (col.data.reversal_of_id) return alert('ده مستند إلغاء، مينفعش يتوزع.');

    const [invs, allocs, cust] = await Promise.all([
      c.from('v_invoice_balances').select('invoice_id,invoice_number,invoice_date,invoice_total,outstanding_total,collected_total').eq('customer_id', col.data.customer_id).order('invoice_date'),
      c.from('collection_allocations').select('invoice_id,amount').eq('collection_id', collectionId),
      c.from('customers').select('name,code').eq('id', col.data.customer_id).single(),
    ]);
    if (invs.error) return alert('تعذر تحميل فواتير العميل: ' + invs.error.message);

    const allocatedBy = new Map((allocs.data || []).map((a) => [a.invoice_id, Number(a.amount || 0)]));
    const invoiceList = (invs.data || []).filter((i) => Number(i.outstanding_total || 0) > 0 || allocatedBy.has(i.invoice_id));
    const total = Number(col.data.amount || 0);

    const rows = invoiceList.map((i) => {
      const allocated = allocatedBy.get(i.invoice_id) || 0;
      const max = Number(i.outstanding_total || 0) + allocated;
      return `<tr>
        <td><b>${escapeHtml(i.invoice_number)}</b></td>
        <td>${escapeHtml(i.invoice_date || '—')}</td>
        <td>${money(i.invoice_total)}</td>
        <td>${money(allocated)}</td>
        <td><input type="number" min="0" step="0.01" max="${max}" value="${allocated}" data-alloc-invoice="${escapeHtml(i.invoice_id)}" data-alloc-max="${max}" style="width:110px" /></td>
      </tr>`;
    }).join('');

    const el = document.createElement('div');
    el.className = 'modal-backdrop';
    el.innerHTML = `<div class="modal-card" role="dialog" aria-modal="true">
      <div class="modal-head"><div><span class="eyebrow">توزيع التحصيل</span><h3>توزيع ${money(total)} — ${escapeHtml(cust.data?.name || 'عميل')}</h3><span>${escapeHtml(col.data.reference || '')} — ${escapeHtml(col.data.collection_date || '')}</span></div><button type="button" class="modal-close" data-alloc-close>×</button></div>
      <div class="modal-form">
        <div class="panel note-panel">إجمالي التحصيل: <b>${money(total)}</b> — المجموع الموزّع الآن: <b id="allocSum">0</b></div>
        <div class="table-wrap"><table>
          <thead><tr><th>الفاتورة</th><th>التاريخ</th><th>الإجمالي</th><th>المخصّص حاليًا</th><th>التوزيع الجديد</th></tr></thead>
          <tbody>${rows || '<tr><td colspan="5">مفيش فواتير مفتوحة للعميل ده.</td></tr>'}</tbody>
        </table></div>
        <label>سبب التعديل<input id="allocReason" maxlength="300" placeholder="مثال: العميل حدد فاتورة معينة" /></label>
        <div class="modal-status" id="allocStatus"></div>
        <div class="modal-actions"><button type="button" class="button secondary" data-alloc-close>إلغاء</button><button type="button" class="button" id="allocSave">حفظ التوزيع</button></div>
      </div></div>`;
    document.body.appendChild(el);
    el.addEventListener('click', (e) => { if (e.target === el || e.target.closest('[data-alloc-close]')) el.remove(); });

    const inputs = [...el.querySelectorAll('[data-alloc-invoice]')];
    const sumNode = el.querySelector('#allocSum');
    const status = el.querySelector('#allocStatus');
    const recompute = () => {
      const sum = inputs.reduce((s, i) => s + Number(i.value || 0), 0);
      sumNode.textContent = money(sum);
      sumNode.style.color = Math.abs(sum - total) < 0.005 ? '' : 'crimson';
    };
    inputs.forEach((i) => i.addEventListener('input', recompute));
    recompute();

    el.querySelector('#allocSave').onclick = async () => {
      const allocations = inputs
        .map((i) => ({ invoice_id: i.getAttribute('data-alloc-invoice'), amount: Number(i.value || 0) }))
        .filter((x) => x.amount > 0);
      const sum = allocations.reduce((s, x) => s + x.amount, 0);
      if (Math.abs(sum - total) > 0.005) {
        status.textContent = `مجموع التوزيع ${money(sum)} لازم يساوي إجمالي التحصيل ${money(total)}.`;
        status.className = 'modal-status error';
        return;
      }
      status.textContent = 'جارٍ الحفظ…';
      status.className = 'modal-status info';
      const { error } = await c.rpc('reallocate_collection', {
        p_collection_id: collectionId,
        p_allocations: allocations,
        p_reason: String(el.querySelector('#allocReason').value || '').trim() || null,
      });
      if (error) {
        status.textContent = 'تعذر الحفظ: ' + error.message;
        status.className = 'modal-status error';
        return;
      }
      el.remove();
      if (typeof clearReadCache === 'function') clearReadCache();
      if (typeof renderRoute === 'function') renderRoute(true);
    };
  };

  document.addEventListener('click', (event) => {
    const btn = event.target.closest('[data-alloc-collection]');
    if (!btn) return;
    event.preventDefault();
    window.openCollectionAllocation(btn.getAttribute('data-alloc-collection'));
  }, true);
})();
