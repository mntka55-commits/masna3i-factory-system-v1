(() => {
  // إلغاء مستند مالي: مصروف، تحصيل عميل، دفع مورد.
  // المستند الأصلي ما بيتعدلش؛ الإلغاء مستند جديد برقم وسبب.
  const CONFIG = {
    expense: {
      title: 'إلغاء مصروف',
      rpc: 'post_expense_reversal',
      idParam: 'p_expense_id',
      prefix: 'CAN-EXP-',
    },
    collection: {
      title: 'إلغاء تحصيل',
      rpc: 'post_collection_reversal',
      idParam: 'p_collection_id',
      prefix: 'CAN-COL-',
    },
    supplier_payment: {
      title: 'إلغاء دفعة مورد',
      rpc: 'post_supplier_payment_reversal',
      idParam: 'p_supplier_payment_id',
      prefix: 'CAN-PAY-',
    },
    sale_invoice: {
      title: 'إلغاء فاتورة بيع',
      rpc: 'cancel_sale_invoice',
      idParam: 'p_invoice_id',
      prefix: 'CAN-INV-',
      note: 'الإلغاء بيرجّع كل القطع للمخزون ويعكس إيراد الفاتورة وتكلفتها. لو الفاتورة عليها تحصيلات، الغي التحصيل الأول.',
    },
  };

  const today = () => new Date().toISOString().slice(0, 10);
  const suggestion = (prefix) => prefix + String(Date.now()).slice(-6);

  window.cancelFinancialDocument = function ({ kind, id, label, onDone }) {
    const cfg = CONFIG[kind];
    if (!cfg || !id) return;
    const existing = document.getElementById('cancelDocumentModal');
    if (existing) existing.remove();

    const el = document.createElement('div');
    el.id = 'cancelDocumentModal';
    el.className = 'modal-backdrop';
    el.innerHTML = `<div class="modal-card" role="dialog" aria-modal="true" aria-labelledby="cancelDocTitle">
      <div class="modal-head"><div><span class="eyebrow">مستند إلغاء</span><h3 id="cancelDocTitle">${escapeHtml(cfg.title)}</h3><span>${escapeHtml(label || '')}</span></div><button type="button" class="modal-close" data-close-cancel>×</button></div>
      <form id="cancelDocForm" class="modal-form">
        <label>رقم مستند الإلغاء*<input name="doc" required maxlength="60" value="${suggestion(cfg.prefix)}" /></label>
        <label>تاريخ الإلغاء*<input name="date" type="date" required value="${today()}" /></label>
        <label>سبب الإلغاء*<textarea name="reason" rows="3" required minlength="3" maxlength="300" placeholder="مثال: المبلغ غلط / العميل دفع بالغلط / دفعة على مورد غلط"></textarea></label>
        <p class="subtext">${escapeHtml(cfg.note || 'المستند الأصلي مش هيتغير ومش هيتمسح. الإلغاء مستند جديد بيعكس أثره في الخزنة والأرصدة، وبيظهر في التقارير.')}</p>
        <div id="cancelDocStatus" class="modal-status"></div>
        <div class="modal-actions"><button type="button" class="button secondary" data-close-cancel>رجوع</button><button type="submit" class="button">حفظ الإلغاء</button></div>
      </form>
    </div>`;
    document.body.appendChild(el);
    el.addEventListener('click', (e) => {
      if (e.target === el || e.target.closest('[data-close-cancel]')) el.remove();
    });

    el.querySelector('#cancelDocForm').addEventListener('submit', async (e) => {
      e.preventDefault();
      const form = e.currentTarget;
      const status = el.querySelector('#cancelDocStatus');
      const submit = form.querySelector('button[type="submit"]');
      const fd = new FormData(form);
      const reason = String(fd.get('reason') || '').trim();
      const doc = String(fd.get('doc') || '').trim();
      if (reason.length < 3) {
        status.textContent = 'اكتب سبب الإلغاء (٣ حروف على الأقل).';
        status.className = 'modal-status error';
        return;
      }
      submit.disabled = true;
      status.textContent = 'جارٍ حفظ الإلغاء…';
      status.className = 'modal-status info';

      const params = {
        [cfg.idParam]: id,
        p_document_number: doc,
        p_reason: reason,
        p_reversal_date: String(fd.get('date') || today()),
      };
      const db = window.__masna3iClient || client;
      if (!db) {
        status.textContent = 'جلسة النظام غير جاهزة.';
        status.className = 'modal-status error';
        submit.disabled = false;
        return;
      }
      const { error } = await db.rpc(cfg.rpc, params);
      if (error) {
        status.textContent = 'تعذر الإلغاء: ' + error.message;
        status.className = 'modal-status error';
        submit.disabled = false;
        return;
      }
      status.textContent = 'تم تسجيل مستند الإلغاء.';
      status.className = 'modal-status success';
      el.remove();
      if (typeof clearReadCache === 'function') clearReadCache();
      if (typeof onDone === 'function') onDone();
      else if (typeof renderRoute === 'function') renderRoute(true);
    });
  };

  // تفويض عام: أي زرار إلغاء في أي شاشة يفتح نفس المستند.
  document.addEventListener('click', (event) => {
    const map = [
      ['[data-cancel-expense]', 'expense', 'data-cancel-expense'],
      ['[data-cancel-collection]', 'collection', 'data-cancel-collection'],
      ['[data-cancel-payment]', 'supplier_payment', 'data-cancel-payment'],
      ['[data-cancel-invoice]', 'sale_invoice', 'data-cancel-invoice'],
    ];
    for (const [selector, kind, attr] of map) {
      const btn = event.target.closest(selector);
      if (!btn) continue;
      event.preventDefault();
      window.cancelFinancialDocument({ kind, id: btn.getAttribute(attr), label: btn.getAttribute('data-cancel-label') || '' });
      return;
    }
  }, true);
})();
