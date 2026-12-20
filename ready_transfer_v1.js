(() => {
  // تحويل قطع جاهزة بين موديلين — تصحيح تصنيف، مش إنتاج جديد.
  // التكلفة بتتنقل زي ما هي، والحركة بتتسجل بمستند وسبب.
  const db = () => window.__masna3iClient || (typeof client !== 'undefined' ? client : null);
  const esc = (v) => String(v ?? '').replace(/[&<>'"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', "'": '&#039;', '"': '&quot;' }[c]));
  const today = () => new Date().toISOString().slice(0, 10);
  const newDoc = () => 'TRF-' + Date.now().toString(36).toUpperCase().slice(-6);

  async function openReadyTransfer() {
    const c = db();
    if (!c) return;
    document.getElementById('readyTransferModal')?.remove();

    const [modelsRes, readyRes] = await Promise.all([
      c.from('models').select('id,code,name').order('name'),
      c.from('v_ready_balances').select('model_id,ready_pieces'),
    ]);
    if (modelsRes.error) { alert('تعذر تحميل الموديلات: ' + modelsRes.error.message); return; }
    const models = modelsRes.data || [];
    const readyBy = new Map((readyRes.data || []).map((r) => [r.model_id, Number(r.ready_pieces || 0)]));
    if (!models.length) { alert('مفيش موديلات مسجلة لسه.'); return; }
    const withStock = models.filter((m) => (readyBy.get(m.id) || 0) > 0);
    if (!withStock.length) { alert('مفيش قطع جاهزة (READY) في أي موديل عشان تتحول.'); return; }

    const fromOptions = withStock.map((m) => `<option value="${m.id}">${esc(m.code)} — ${esc(m.name)} (جاهز ${readyBy.get(m.id)})</option>`).join('');
    const toOptions = models.map((m) => `<option value="${m.id}">${esc(m.code)} — ${esc(m.name)}</option>`).join('');

    const el = document.createElement('div');
    el.id = 'readyTransferModal';
    el.className = 'modal-backdrop';
    el.innerHTML = `<div class="modal-card" role="dialog" aria-modal="true">
      <div class="modal-head"><div><span class="eyebrow">تصحيح تصنيف</span><h3>تحويل قطع جاهزة بين موديلين</h3><span>القطع بتتنقل من READY موديل لـREADY موديل تاني بنفس التكلفة.</span></div><button type="button" class="modal-close" data-close-transfer>×</button></div>
      <form class="modal-form" id="readyTransferForm">
        <label>من موديل<select name="from" required>${fromOptions}</select></label>
        <div class="rule-box" id="readyTransferAvail">الكمية المتاحة: —</div>
        <label>إلى موديل<select name="to" required>${toOptions}</select></label>
        <label>عدد القطع<input name="pieces" type="number" min="1" step="1" required placeholder="مثال: 5" /></label>
        <label>سبب التحويل *<textarea name="reason" rows="2" required minlength="3" maxlength="300" placeholder="مثال: الموديل اتكتب غلط في الفاتورة"></textarea></label>
        <label>رقم مستند التحويل<input name="doc" maxlength="60" value="${newDoc()}" /></label>
        <div class="rule-box">التكلفة بتتنقل زي ما هي — التحويل مش بيع ومش مصروف، ومش بيلمس الفواتير ولا الخزنة.</div>
        <div id="readyTransferStatus" class="modal-status"></div>
        <div class="modal-actions"><button type="button" class="button secondary" data-close-transfer>إلغاء</button><button type="submit" class="button">تحويل القطع</button></div>
      </form>
    </div>`;
    document.body.appendChild(el);
    el.addEventListener('click', (e) => { if (e.target === el || e.target.closest('[data-close-transfer]')) el.remove(); });

    const form = el.querySelector('#readyTransferForm');
    const availBox = el.querySelector('#readyTransferAvail');
    const syncAvail = () => {
      const avail = readyBy.get(form.from.value) || 0;
      availBox.textContent = `الكمية المتاحة في الموديل المصدر: ${avail} قطعة`;
      availBox.style.color = avail > 0 ? '' : '#b42318';
      const pieces = form.querySelector('[name=pieces]');
      pieces.max = String(avail);
    };
    form.from.onchange = () => {
      // الهدف لازم يبقى موديل تاني — نختار أول موديل مختلف تلقائيًا.
      if (form.to.value === form.from.value) {
        const alt = models.find((m) => m.id !== form.from.value);
        if (alt) form.to.value = alt.id;
      }
      syncAvail();
    };
    if (form.to.value === form.from.value) {
      const alt = models.find((m) => m.id !== form.from.value);
      if (alt) form.to.value = alt.id;
    }
    syncAvail();

    form.addEventListener('submit', async (e) => {
      e.preventDefault();
      const status = el.querySelector('#readyTransferStatus');
      const submit = form.querySelector('button[type="submit"]');
      const pieces = Number(form.querySelector('[name=pieces]').value);
      const reason = form.querySelector('[name=reason]').value.trim();
      const doc = form.querySelector('[name=doc]').value.trim();
      const avail = readyBy.get(form.from.value) || 0;
      if (form.from.value === form.to.value) { status.className = 'modal-status error'; status.textContent = 'اختار موديلين مختلفين.'; return; }
      if (!Number.isInteger(pieces) || pieces <= 0) { status.className = 'modal-status error'; status.textContent = 'عدد القطع لازم يكون رقم صحيح أكبر من صفر.'; return; }
      if (pieces > avail) { status.className = 'modal-status error'; status.textContent = `المتاح في الموديل المصدر ${avail} قطعة بس.`; return; }
      if (reason.length < 3) { status.className = 'modal-status error'; status.textContent = 'اكتب سبب التحويل (٣ حروف على الأقل).'; return; }
      submit.disabled = true;
      status.className = 'modal-status info';
      status.textContent = 'جارٍ التحويل…';
      const { data, error } = await c.rpc('post_ready_transfer', {
        p_from_model_id: form.from.value,
        p_to_model_id: form.to.value,
        p_pieces: pieces,
        p_document_number: doc || null,
        p_reason: reason,
        p_transfer_date: today(),
      });
      if (error) { submit.disabled = false; status.className = 'modal-status error'; status.textContent = 'تعذر التحويل: ' + error.message; return; }
      el.remove();
      try { if (typeof clearReadCache === 'function') clearReadCache(); } catch (err) { /* ignore */ }
      try { if (typeof setStatus === 'function') setStatus(`تم تحويل ${data?.pieces ?? pieces} قطعة — مستند ${data?.document_number ?? doc}.`, 'info'); } catch (err) { /* ignore */ }
      try { if (typeof renderRoute === 'function') renderRoute(true); } catch (err) { /* ignore */ }
    });
  }

  window.openReadyTransfer = openReadyTransfer;

  document.addEventListener('click', (event) => {
    const btn = event.target.closest?.('#openReadyTransfer');
    if (!btn) return;
    event.preventDefault();
    event.stopPropagation();
    openReadyTransfer();
  }, true);
})();
