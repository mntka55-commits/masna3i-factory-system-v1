(() => {
  const appRoot = document.getElementById('app');
  if (!appRoot) return;

  const today = () => new Date().toISOString().slice(0, 10);

  function rowTemplate(fabric, rowIndex) {
    const options = fabric.map((m) => `<option value="${m.material_id}">${escapeHtml(m.code)} — ${escapeHtml(m.name)} (متاح ${qty(m.current_quantity)} ${escapeHtml(unitLabel(m.unit))})</option>`).join('');
    return `<div class="cut-input-row" data-cut-row="${rowIndex}">
      <label>القماش
        <select data-cut-material required>
          <option value="">اختر القماش</option>${options}
        </select>
      </label>
      <label>الكمية الفعلية
        <input data-cut-quantity type="number" min="0.001" step="0.001" required placeholder="مثال: 150" />
      </label>
      <button type="button" class="button secondary cut-remove" data-remove-cut-row title="حذف الخامة" ${rowIndex === 0 ? 'disabled' : ''}>حذف</button>
    </div>`;
  }

  function cutDocumentNumber() {
    const now = new Date();
    const stamp = `${now.getFullYear()}${String(now.getMonth() + 1).padStart(2, '0')}${String(now.getDate()).padStart(2, '0')}`;
    return `CUT-${stamp}-${Math.random().toString(36).slice(2, 6).toUpperCase()}`;
  }

  // A retried request carries the same document number, so the database rejects
  // the duplicate. For the operator that is a success, not a failure.
  function isDuplicateDocument(error) {
    return error?.code === '23505' || /already exists|متسجل بالفعل/i.test(error?.message || '');
  }

  async function cuttingView() {
    const [models, inventory] = await Promise.all([
      fetchOne('models', 'id,code,name'),
      fetchOne('v_inventory_balances', 'material_id,name,code,unit,current_quantity,kind'),
    ]);

    const fabric = inventory.filter((x) => x.kind === 'fabric');
    const modelOptions = models.map((m) => `<option value="${m.id}">${escapeHtml(m.code)} — ${escapeHtml(m.name)}</option>`).join('');

    document.getElementById('view').innerHTML = `
      <div class="hero">
        <div><h2>القص والإنتاج</h2><p>تسجيل قصة قص فعلية واحدة: موديل واحد + أقمشة فعلية + قطع فعلية، ثم دخول WIP تلقائيًا.</p></div>
      </div>
      <div class="steps">
        <span class="done">1 اختيار الموديل</span>
        <span class="done">2 الأقمشة الفعلية</span>
        <span class="done">3 القطع الفعلية</span>
        <span class="done">4 دخول WIP</span>
      </div>
      <form id="cuttingForm" class="two-col">
        <div class="panel form-panel">
          <h3>تسجيل قصة قص</h3>
          <div class="rule-box">القصة تخص موديلًا واحدًا، ويمكن أن تستخدم أكثر من خامة. يتم تسجيل الأمتار الفعلية والقطع الفعلية في حركة واحدة ذرية.</div>

          <label>تاريخ القص
            <input id="cutDate" type="date" value="${today()}" required />
          </label>

          <label>رقم القصة (رقم المستند)
            <input id="cutDocumentNumber" type="text" value="${cutDocumentNumber()}" required maxlength="60" />
          </label>

          <label>الموديل
            <select id="cutModel" required>
              <option value="">اختر الموديل</option>${modelOptions}
            </select>
          </label>

          <div class="panel-subhead"><div><h4>الأقمشة الفعلية</h4><span>تُخصم من المخزن عند نجاح التسجيل فقط</span></div><button type="button" class="button secondary" id="addCutFabric">＋ إضافة قماش</button></div>
          <div id="cutInputs">${fabric.length ? rowTemplate(fabric, 0) : '<div class="empty-state compact"><b>لا توجد أقمشة في المخزن</b><span>سجل شراء قماش أولًا قبل تنفيذ قصة قص.</span></div>'}</div>

          <label>عدد القطع الفعلية
            <input id="cutPieces" type="number" min="1" step="1" required placeholder="مثال: 200" />
          </label>

          <div class="rule-box cut-accessory-note" id="cutAccessoryNote" hidden></div>

          <label>ملاحظات
            <textarea id="cutNotes" rows="3" placeholder="ملاحظات اختيارية عن القصة"></textarea>
          </label>

          <div id="cutStatus" class="modal-status"></div>
          <div class="modal-actions"><button type="submit" class="button" id="cutSubmit" ${fabric.length ? '' : 'disabled'}>تسجيل قصة القص</button></div>
        </div>

        <div class="panel note-panel">
          <h3>القواعد المثبتة</h3>
          <p>• القصة تخص موديلًا واحدًا.</p>
          <p>• يمكن استخدام أكثر من خامة في نفس القصة.</p>
          <p>• كل كمية قماش تُسجل ككمية فعلية، وليست متوقعة.</p>
          <p>• عدد القطع يُسجل فعليًا في نفس العملية.</p>
          <p>• عند النجاح، يتم خصم الأقمشة من طبقات المخزون وفق منطق FIFO ثم إنشاء WIP بعدد القطع الفعلية.</p>
          <p>• عند عدم كفاية أي خامة، العملية كلها تُرفض دون خصم جزئي.</p>
        </div>
      </form>`;

    const form = document.getElementById('cuttingForm');
    const inputs = document.getElementById('cutInputs');
    const add = document.getElementById('addCutFabric');
    const submit = document.getElementById('cutSubmit');
    const status = document.getElementById('cutStatus');

    let rowCount = 1;

    function bindRows() {
      inputs.querySelectorAll('[data-remove-cut-row]').forEach((button) => {
        button.onclick = () => {
          const row = button.closest('[data-cut-row]');
          if (!row || inputs.querySelectorAll('[data-cut-row]').length <= 1) return;
          row.remove();
        };
      });
    }

    add.onclick = () => {
      if (!fabric.length) return;
      inputs.insertAdjacentHTML('beforeend', rowTemplate(fabric, rowCount++));
      bindRows();
    };

    bindRows();

    // The database consumes the model's accessories from stock on every posted
    // cutting (model_materials x pieces, FIFO). Show the operator that number
    // before saving so nothing leaves the store room silently.
    const accessoryNote = document.getElementById('cutAccessoryNote');
    const modelSelect = document.getElementById('cutModel');
    const piecesInput = document.getElementById('cutPieces');
    let modelAccessories = [];
    let accessoryToken = 0;
    const round3 = (n) => Math.round(n * 1000) / 1000;

    function renderAccessoryNote() {
      if (!modelAccessories.length) { accessoryNote.hidden = true; accessoryNote.innerHTML = ''; return; }
      accessoryNote.hidden = false;
      const pieces = Number(piecesInput.value);
      if (!Number.isInteger(pieces) || pieces <= 0) {
        const recipe = modelAccessories.map((a) => `${escapeHtml(a.name)} × ${qty(a.perPiece)} ${escapeHtml(unitLabel(a.unit))} للقطعة`).join(' · ');
        accessoryNote.innerHTML = `<b>هيتم صرف إكسسوارات مع القصة:</b> ${recipe} — اكتب عدد القطع لعرض الكمية الكلية.`;
        return;
      }
      let short = false;
      const lines = modelAccessories.map((a) => {
        const need = round3(a.perPiece * pieces);
        const isShort = a.available < need;
        if (isShort) short = true;
        return `${escapeHtml(a.name)} <b>${qty(need)}</b> ${escapeHtml(unitLabel(a.unit))}${isShort ? ` <span class="status-pill warning">المتاح ${qty(a.available)} فقط</span>` : ''}`;
      });
      accessoryNote.innerHTML = `<b>هيتم صرف من المخزن مع القصة:</b> ${lines.join(' · ')}`
        + (short ? '<div style="margin-top:7px;font-weight:700">⚠ الإكسسوار مش كافي — التسجيل هيترفض لحد ما تسجل شراء.</div>' : '');
    }

    async function loadModelAccessories(modelId) {
      const token = ++accessoryToken;
      if (!modelId) { modelAccessories = []; renderAccessoryNote(); return; }
      const { data, error } = await client
        .from('model_materials')
        .select('quantity_per_piece, material_id, materials(name, code, unit, kind)')
        .eq('model_id', modelId);
      if (token !== accessoryToken) return;
      if (error) { modelAccessories = []; accessoryNote.hidden = true; return; }
      modelAccessories = (data || [])
        .filter((row) => row.materials && row.materials.kind === 'accessory' && Number(row.quantity_per_piece) > 0)
        .map((row) => ({
          name: row.materials.name,
          code: row.materials.code,
          unit: row.materials.unit,
          perPiece: Number(row.quantity_per_piece),
          available: Number((inventory.find((x) => x.material_id === row.material_id) || {}).current_quantity || 0),
        }));
      renderAccessoryNote();
    }

    modelSelect.onchange = () => { loadModelAccessories(modelSelect.value); };
    piecesInput.oninput = renderAccessoryNote;
    renderAccessoryNote();
    // A restored draft fills the model select without firing change, so pick the
    // accessories up again once the form has settled.
    setTimeout(() => { if (modelSelect.value) loadModelAccessories(modelSelect.value); }, 400);

    form.addEventListener('submit', async (event) => {
      event.preventDefault();
      status.textContent = '';
      status.className = 'modal-status';
      submit.disabled = true;

      try {
        const documentNumber = document.getElementById('cutDocumentNumber').value.trim();
        const modelId = document.getElementById('cutModel').value;
        const cuttingDate = document.getElementById('cutDate').value;
        const pieces = Number(document.getElementById('cutPieces').value);
        const notes = document.getElementById('cutNotes').value.trim();
        const rows = [...inputs.querySelectorAll('[data-cut-row]')];
        const pInputs = rows.map((row) => ({
          material_id: row.querySelector('[data-cut-material]').value,
          quantity: Number(row.querySelector('[data-cut-quantity]').value),
        }));

        if (!documentNumber) throw new Error('رقم القصة مطلوب.');
        if (!modelId) throw new Error('اختر الموديل أولًا.');
        if (!cuttingDate) throw new Error('اختر تاريخ القص.');
        if (!Number.isInteger(pieces) || pieces <= 0) throw new Error('عدد القطع الفعلية يجب أن يكون رقمًا صحيحًا أكبر من صفر.');
        if (!pInputs.length || pInputs.some((x) => !x.material_id || !Number.isFinite(x.quantity) || x.quantity <= 0)) throw new Error('أدخل قماشًا وكمية فعلية صحيحة لكل سطر.');

        setStatus('جارٍ تسجيل قصة القص…');
        const { error } = await client.rpc('post_cutting', {
          p_model_id: modelId,
          p_cutting_date: cuttingDate,
          p_actual_pieces: pieces,
          p_inputs: pInputs,
          p_document_number: documentNumber,
          p_notes: notes || null,
        });
        if (error) throw error;

        setStatus('تم تسجيل قصة القص ودخول الناتج إلى WIP بنجاح.', 'success');
        status.textContent = 'تم تسجيل القصة بنجاح.';
        status.className = 'modal-status success';
        setTimeout(() => renderRoute(true), 500);
      } catch (error) {
        if (isDuplicateDocument(error)) {
          status.textContent = 'القصة دي كانت متسجلة بالفعل — مفيش حاجة اتكررت.';
          status.className = 'modal-status success';
          setStatus('القصة دي كانت متسجلة بالفعل. الشاشة اتحدّثت.', 'info');
          clearReadCache();
          setTimeout(() => renderRoute(true), 900);
          return;
        }
        status.textContent = `تعذر تسجيل القصة: ${error.message}`;
        status.className = 'modal-status error';
        submit.disabled = false;
        setStatus('تعذر تسجيل قصة القص.', 'error');
      }
    });
  }

  window.cuttingView = cuttingView;

  if (location.hash.replace('#', '') === 'cutting' && document.getElementById('view')) cuttingView();
})();
