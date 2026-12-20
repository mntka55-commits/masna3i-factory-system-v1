(() => {
  // تعديل البيانات الأساسية: الخامة، العميل، المورد، الموديل.
  // بيعدل الحقول الآمنة فقط — الكود والنوع والوحدة مش بتتغير من هنا.
  const KINDS = {
    material: {
      table: 'materials',
      title: 'تعديل الخامة',
      fields: [
        { name: 'name', label: 'اسم الخامة', required: true },
        { name: 'minimum_stock', label: 'الحد الأدنى', type: 'number' },
        { name: 'notes', label: 'ملاحظات' },
      ],
    },
    customer: {
      table: 'customers',
      title: 'تعديل العميل',
      fields: [
        { name: 'name', label: 'اسم العميل', required: true },
        { name: 'phone', label: 'الهاتف' },
        { name: 'notes', label: 'ملاحظات' },
      ],
    },
    supplier: {
      table: 'suppliers',
      title: 'تعديل المورد',
      fields: [
        { name: 'name', label: 'اسم المورد', required: true },
        { name: 'phone', label: 'الهاتف' },
        { name: 'notes', label: 'ملاحظات' },
      ],
    },
    model: {
      table: 'models',
      title: 'تعديل الموديل',
      fields: [
        { name: 'name', label: 'اسم الموديل', required: true },
        { name: 'selling_price', label: 'سعر البيع للقطعة', type: 'number' },
        { name: 'sizes', label: 'المقاسات (بينها فاصلة)', csv: true },
        { name: 'colors', label: 'الألوان (بينها فاصلة)', csv: true },
        { name: 'notes', label: 'ملاحظات' },
      ],
    },
  };

  const db = () => window.__masna3iClient || (typeof client !== 'undefined' ? client : null);
  const esc = (v) => String(v ?? '').replace(/[&<>'"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', "'": '&#039;', '"': '&quot;' }[c]));
  const asText = (v) => (Array.isArray(v) ? v.join(', ') : (v == null ? '' : String(v)));

  async function openBasicEdit(kind, id) {
    const cfg = KINDS[kind];
    const c = db();
    if (!cfg || !id || !c) return;
    document.getElementById('basicEditModal')?.remove();

    const { data: row, error } = await c.from(cfg.table).select('*').eq('id', id).maybeSingle();
    if (error || !row) { alert('تعذر تحميل البيانات: ' + (error?.message || 'الصف غير موجود')); return; }

    const inputs = cfg.fields.map((f) => {
      const value = f.csv ? asText(row[f.name]) : (row[f.name] == null ? '' : row[f.name]);
      const type = f.type === 'number' ? 'number' : 'text';
      const step = f.type === 'number' ? ' step="0.001" min="0"' : '';
      return `<label>${esc(f.label)}${f.required ? ' *' : ''}<input name="${f.name}" type="${type}"${step} value="${esc(value)}" maxlength="200" /></label>`;
    }).join('');

    const el = document.createElement('div');
    el.id = 'basicEditModal';
    el.className = 'modal-backdrop';
    el.innerHTML = `<div class="modal-card" role="dialog" aria-modal="true">
      <div class="modal-head"><div><span class="eyebrow">تعديل بيانات</span><h3>${esc(cfg.title)}</h3><span>${esc(row.code || row.name || '')}</span></div><button type="button" class="modal-close" data-close-edit>×</button></div>
      <form class="modal-form" id="basicEditForm">
        ${inputs}
        <div class="rule-box">الكود والنوع والوحدة مش بيتغيروش من هنا — عشان الحسابات والحركات القديمة تفضل سليمة.</div>
        <div id="basicEditStatus" class="modal-status"></div>
        <div class="modal-actions"><button type="button" class="button secondary" data-close-edit>إلغاء</button><button type="submit" class="button">حفظ التعديل</button></div>
      </form>
    </div>`;
    document.body.appendChild(el);
    el.addEventListener('click', (e) => { if (e.target === el || e.target.closest('[data-close-edit]')) el.remove(); });

    el.querySelector('#basicEditForm').addEventListener('submit', async (e) => {
      e.preventDefault();
      const form = e.currentTarget;
      const status = el.querySelector('#basicEditStatus');
      const submit = form.querySelector('button[type="submit"]');
      const patch = {};
      for (const f of cfg.fields) {
        const raw = form.querySelector(`[name="${f.name}"]`).value.trim();
        if (f.required && !raw) { status.className = 'modal-status error'; status.textContent = `${f.label} مطلوب.`; return; }
        if (f.csv) patch[f.name] = raw ? raw.split(',').map((x) => x.trim()).filter(Boolean) : [];
        else if (f.type === 'number') patch[f.name] = raw === '' ? null : Number(raw);
        else patch[f.name] = raw === '' ? null : raw;
      }
      if (patch.name) {
        const { data: dup, error: dupErr } = await c.from(cfg.table).select('id').ilike('name', patch.name).neq('id', id).limit(1);
        if (dupErr) { status.className = 'modal-status error'; status.textContent = 'تعذر التحقق من الاسم: ' + dupErr.message; return; }
        if (dup && dup.length) { status.className = 'modal-status error'; status.textContent = 'الاسم ده مستخدم بالفعل في سجل تاني. اختار اسم مختلف.'; return; }
      }
      submit.disabled = true;
      status.className = 'modal-status info';
      status.textContent = 'جارٍ الحفظ…';
      const { error: upErr } = await c.from(cfg.table).update(patch).eq('id', id);
      if (upErr) { submit.disabled = false; status.className = 'modal-status error'; status.textContent = 'تعذر الحفظ: ' + upErr.message; return; }
      el.remove();
      try { if (typeof clearReadCache === 'function') clearReadCache(); } catch (err) { /* ignore */ }
      try { if (typeof setStatus === 'function') setStatus('تم حفظ التعديل.', 'info'); } catch (err) { /* ignore */ }
      try { if (typeof renderRoute === 'function') renderRoute(true); } catch (err) { /* ignore */ }
    });
  }

  window.openBasicEdit = openBasicEdit;

  document.addEventListener('click', (event) => {
    const btn = event.target.closest?.('[data-basic-edit]');
    if (!btn) return;
    event.preventDefault();
    event.stopPropagation();
    openBasicEdit(btn.dataset.basicEdit, btn.dataset.editId);
  }, true);
})();
