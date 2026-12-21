(() => {
  // تعديل البيانات الأساسية: الخامة، العميل، المورد، الموديل.
  // الكود والنوع والوحدة بيتعدلوا من هنا بشرط إن مفيش استخدام بيمنع (القواعد في الداتابيز).
  // وكمان تعطيل/تفعيل وحذف — الحذف مسموح بس لو العنصر مش مستخدم في أي مستند.
  const UNITS = [['meter', 'متر'], ['piece', 'قطعة'], ['kg', 'كيلو']];
  const MATERIAL_KINDS = [['fabric', 'قماش'], ['accessory', 'إكسسوار']];

  const KINDS = {
    material: {
      table: 'materials',
      title: 'تعديل الخامة',
      hasCode: true,
      isMaterial: true,
      fields: [
        { name: 'name', label: 'اسم الخامة', required: true },
        { name: 'minimum_stock', label: 'الحد الأدنى', type: 'number' },
        { name: 'notes', label: 'ملاحظات' },
      ],
    },
    customer: {
      table: 'customers',
      title: 'تعديل العميل',
      hasCode: true,
      fields: [
        { name: 'name', label: 'اسم العميل', required: true },
        { name: 'phone', label: 'الهاتف' },
        { name: 'notes', label: 'ملاحظات' },
      ],
    },
    supplier: {
      table: 'suppliers',
      title: 'تعديل المورد',
      hasCode: false,
      fields: [
        { name: 'name', label: 'اسم المورد', required: true },
        { name: 'phone', label: 'الهاتف' },
        { name: 'notes', label: 'ملاحظات' },
      ],
    },
    model: {
      table: 'models',
      title: 'تعديل الموديل',
      hasCode: true,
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
  const errText = (e) => (e && (e.message || e.details || e.hint)) ? (e.message || e.details) : String(e || 'خطأ غير معروف');

  function refreshAll() {
    try { if (typeof clearReadCache === 'function') clearReadCache(); } catch (err) { /* ignore */ }
    try { if (typeof renderRoute === 'function') renderRoute(true); } catch (err) { /* ignore */ }
  }

  async function openBasicEdit(kind, id) {
    const cfg = KINDS[kind];
    const c = db();
    if (!cfg || !id || !c) return;
    document.getElementById('basicEditModal')?.remove();

    const { data: row, error } = await c.from(cfg.table).select('*').eq('id', id).maybeSingle();
    if (error || !row) { alert('تعذر تحميل البيانات: ' + (error?.message || 'الصف غير موجود')); return; }

    const inputs = [];
    if (cfg.hasCode) {
      inputs.push(`<label>الكود *<input name="code" type="text" value="${esc(row.code || '')}" maxlength="60" /></label>`);
    }
    if (cfg.isMaterial) {
      inputs.push(`<label>النوع<select name="kind">${MATERIAL_KINDS.map(([v, t]) => `<option value="${v}"${row.kind === v ? ' selected' : ''}>${t}</option>`).join('')}</select></label>`);
      const known = UNITS.some(([v]) => v === row.unit);
      inputs.push(`<label>الوحدة<select name="unit">${UNITS.map(([v, t]) => `<option value="${v}"${row.unit === v ? ' selected' : ''}>${t}</option>`).join('')}${known ? '' : `<option value="${esc(row.unit)}" selected>${esc(row.unit)}</option>`}</select></label>`);
    }
    for (const f of cfg.fields) {
      const value = f.csv ? asText(row[f.name]) : (row[f.name] == null ? '' : row[f.name]);
      const type = f.type === 'number' ? 'number' : 'text';
      const step = f.type === 'number' ? ' step="0.001" min="0"' : '';
      inputs.push(`<label>${esc(f.label)}${f.required ? ' *' : ''}<input name="${f.name}" type="${type}"${step} value="${esc(value)}" maxlength="200" /></label>`);
    }

    const isActive = row.active !== false;
    const el = document.createElement('div');
    el.id = 'basicEditModal';
    el.className = 'modal-backdrop';
    el.innerHTML = `<div class="modal-card" role="dialog" aria-modal="true">
      <div class="modal-head"><div><span class="eyebrow">تعديل بيانات</span><h3>${esc(cfg.title)}</h3><span>${esc(row.code || row.name || '')} ${isActive ? '' : '— <b style="color:#b45309">معطّل</b>'}</span></div><button type="button" class="modal-close" data-close-edit>×</button></div>
      <form class="modal-form" id="basicEditForm">
        ${inputs.join('')}
        <div class="rule-box">الكود لازم يكون مش مكرر. النوع ممنوع يتغير لو الخامة دخلت قص أو قائمة مكونات، والوحدة ممنوع تتغير لو عليها حركات مخزون.</div>
        <div id="basicEditStatus" class="modal-status"></div>
        <div class="modal-actions">
          <button type="button" class="button secondary" data-close-edit>إلغاء</button>
          <button type="button" class="button secondary" data-act="toggle">${isActive ? 'تعطيل' : 'تفعيل'}</button>
          <button type="button" class="button secondary" data-act="delete">حذف</button>
          <button type="submit" class="button">حفظ التعديل</button>
        </div>
      </form>
    </div>`;
    document.body.appendChild(el);
    const status = el.querySelector('#basicEditStatus');
    const say = (cls, msg) => { status.className = 'modal-status ' + cls; status.textContent = msg; };
    el.addEventListener('click', (e) => { if (e.target === el || e.target.closest('[data-close-edit]')) el.remove(); });

    el.querySelector('[data-act="toggle"]').addEventListener('click', async (e) => {
      const btn = e.currentTarget;
      btn.disabled = true; say('info', 'جارٍ التنفيذ…');
      const { error: err } = await c.rpc('set_master_active', { p_kind: kind, p_id: id, p_active: !isActive });
      if (err) { btn.disabled = false; say('error', errText(err)); return; }
      el.remove();
      try { if (typeof setStatus === 'function') setStatus(isActive ? 'تم تعطيل السجل. مش هيظهر في الاختيارات، وتاريخه محفوظ.' : 'تم تفعيل السجل.', 'info'); } catch (err2) { /* ignore */ }
      refreshAll();
    });

    el.querySelector('[data-act="delete"]').addEventListener('click', async (e) => {
      const btn = e.currentTarget;
      if (!confirm(`تأكيد حذف «${row.name || row.code || ''}» نهائيًا؟ الحذف مسموح بس لو العنصر مش مستخدم في أي مستند.`)) return;
      btn.disabled = true; say('info', 'جارٍ التحقق من الاستخدام…');
      const { error: err } = await c.rpc('delete_master', { p_kind: kind, p_id: id });
      if (err) { btn.disabled = false; say('error', errText(err)); return; }
      el.remove();
      try { if (typeof setStatus === 'function') setStatus('تم حذف السجل.', 'info'); } catch (err2) { /* ignore */ }
      refreshAll();
    });

    el.querySelector('#basicEditForm').addEventListener('submit', async (e) => {
      e.preventDefault();
      const form = e.currentTarget;
      const submit = form.querySelector('button[type="submit"]');
      const patch = {};
      for (const f of cfg.fields) {
        const raw = form.querySelector(`[name="${f.name}"]`).value.trim();
        if (f.required && !raw) { say('error', `${f.label} مطلوب.`); return; }
        if (f.csv) patch[f.name] = raw ? raw.split(',').map((x) => x.trim()).filter(Boolean) : [];
        else if (f.type === 'number') patch[f.name] = raw === '' ? null : Number(raw);
        else patch[f.name] = raw === '' ? null : raw;
      }
      const newCode = cfg.hasCode ? form.querySelector('[name="code"]').value.trim() : null;
      if (cfg.hasCode && !newCode) { say('error', 'الكود مطلوب.'); return; }
      const newKind = cfg.isMaterial ? form.querySelector('[name="kind"]').value : null;
      const newUnit = cfg.isMaterial ? form.querySelector('[name="unit"]').value : null;

      if (patch.name) {
        const { data: dup, error: dupErr } = await c.from(cfg.table).select('id').ilike('name', patch.name).neq('id', id).limit(1);
        if (dupErr) { say('error', 'تعذر التحقق من الاسم: ' + dupErr.message); return; }
        if (dup && dup.length) { say('error', 'الاسم ده مستخدم بالفعل في سجل تاني. اختار اسم مختلف.'); return; }
      }

      submit.disabled = true;
      say('info', 'جارٍ الحفظ…');

      if (cfg.hasCode && newCode !== (row.code || '')) {
        const { error: codeErr } = await c.rpc('edit_master_code', { p_kind: kind, p_id: id, p_code: newCode });
        if (codeErr) { submit.disabled = false; say('error', errText(codeErr)); return; }
      }
      if (cfg.isMaterial && (newKind !== row.kind || newUnit !== row.unit)) {
        const { error: specErr } = await c.rpc('edit_material_spec', { p_material_id: id, p_kind: newKind, p_unit: newUnit });
        if (specErr) { submit.disabled = false; say('error', errText(specErr)); return; }
      }

      const { error: upErr } = await c.from(cfg.table).update(patch).eq('id', id);
      if (upErr) { submit.disabled = false; say('error', 'تعذر الحفظ: ' + upErr.message); return; }
      el.remove();
      try { if (typeof setStatus === 'function') setStatus('تم حفظ التعديل.', 'info'); } catch (err) { /* ignore */ }
      refreshAll();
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
