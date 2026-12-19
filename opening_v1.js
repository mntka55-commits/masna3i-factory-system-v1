(() => {
  const today = () => new Date().toISOString().slice(0, 10);

  async function openingSetupView() {
    const [accounts, customers, suppliers, materials, models, openings] = await Promise.all([
      fetchOne('money_accounts', 'id,name,kind,active'),
      fetchOne('customers', 'id,code,name'),
      fetchOne('suppliers', 'id,name'),
      fetchOne('materials', 'id,code,name,kind,unit'),
      fetchOne('models', 'id,code,name'),
      fetchOne(
        'opening_balances',
        'id,kind,effective_date,account_id,customer_id,supplier_id,material_id,model_id,quantity,unit_cost,amount,notes'
      ),
    ]);

    const activeAccounts = accounts.filter((x) => x.active);
    const used = (kind, id, key) => openings.some((x) => x.kind === kind && x[key] === id);

    const labelFor = (kind) => ({
      cash: 'نقدية',
      bank: 'بنك',
      inventory: 'مخزون',
      customer_receivable: 'رصيد عميل',
      supplier_payable: 'رصيد مورد',
      ready: 'جاهز للبيع',
      wip: 'تحت التشغيل (WIP)',
    }[kind] || kind);

    const targetFor = (x) => {
      if (x.kind === 'cash' || x.kind === 'bank') return accounts.find((a) => a.id === x.account_id)?.name;
      if (x.kind === 'inventory') return materials.find((m) => m.id === x.material_id)?.name;
      if (x.kind === 'customer_receivable') return customers.find((c) => c.id === x.customer_id)?.name;
      if (x.kind === 'supplier_payable') return suppliers.find((s) => s.id === x.supplier_id)?.name;
      if (x.kind === 'ready' || x.kind === 'wip') {
        const model = models.find((m) => m.id === x.model_id);
        return model ? `${model.code} — ${model.name}` : null;
      }
      return null;
    };

    const valueFor = (x) => {
      if (x.kind === 'inventory' || x.kind === 'ready' || x.kind === 'wip') {
        const unit = x.kind === 'inventory'
          ? (materials.find((m) => m.id === x.material_id)?.unit || '')
          : 'قطعة';
        return `${qty(x.quantity)} ${unit} × ${money(x.unit_cost)}`;
      }
      return money(x.amount);
    };

    const rows = openings.map((x) => (
      `<tr><td>${escapeHtml(labelFor(x.kind))}</td><td>${escapeHtml(targetFor(x) || '—')}</td><td>${escapeHtml(x.effective_date)}</td><td>${escapeHtml(valueFor(x))}</td><td>مسجل</td>` +
      `<td class="opening-actions"><button type="button" class="button ghost" data-edit-opening="${escapeHtml(x.id)}">تعديل</button>` +
      `<button type="button" class="button ghost danger" data-delete-opening="${escapeHtml(x.id)}">حذف</button></td></tr>`
    ));

    document.getElementById('view').innerHTML = `
      <div class="hero">
        <div>
          <h2>الإعداد الافتتاحي</h2>
          <p>تسجيل أرصدة بداية المصنع كحركات افتتاحية مستقلة — بدون تعديل مباشر للأرصدة.</p>
        </div>
      </div>

      <div class="panel note-panel">
        <b>قاعدة التشغيل:</b>
        الافتتاحي يُسجل مرة واحدة لكل حساب أو كيان.
        لو المصنع شغال وعنده قطع تحت التشغيل وقت بداية البرنامج، سجّلها برصيد «تحت التشغيل (WIP)» لكل موديل على حدة — وتنقل منها للجاهز للبيع بعد كده زي أي دفعة قص.
        الإنتاج الجديد مش محتاج رصيد افتتاحي؛ يبدأ من أول قصة قص فعلية.
      </div>

      <div class="panel form-panel">
        <h3>إضافة رصيد افتتاحي</h3>
        <form id="openingForm" class="stack-form">
          <label>نوع الرصيد
            <select id="openingKind" required>
              <option value="cash">نقدية</option>
              <option value="bank">بنك</option>
              <option value="inventory">مخزون</option>
              <option value="customer_receivable">رصيد عميل</option>
              <option value="supplier_payable">رصيد مورد</option>
              <option value="ready">جاهز للبيع</option>
              <option value="wip">تحت التشغيل (WIP)</option>
            </select>
          </label>

          <div id="openingTarget"></div>

          <label>تاريخ الرصيد
            <input id="openingDate" type="date" value="${today()}" required>
          </label>

          <div id="openingValue"></div>

          <label>ملاحظات
            <input id="openingNotes" maxlength="300" placeholder="اختياري">
          </label>

          <div class="modal-actions">
            <button type="submit" class="button" id="saveOpening">حفظ الرصيد الافتتاحي</button>
            <button type="button" class="button ghost" id="cancelOpeningEdit" style="display:none">إلغاء التعديل</button>
          </div>
          <div class="field-help" id="openingEditNote"></div>

          <div class="global-status" id="openingStatus"></div>
        </form>
      </div>

      <div class="panel">
        <div class="panel-head">
          <div>
            <h3>الأرصدة الافتتاحية المسجلة</h3>
            <span>قراءة من الحركات الأصلية.</span>
          </div>
        </div>
        ${table(['النوع','الكيان','التاريخ','القيمة','الحالة','إجراءات'], rows, 'لا توجد أرصدة افتتاحية مسجلة حتى الآن.')}
        <small class="field-help">الحذف بيشيل الحركة الافتتاحية من الأصل. لو الرصيد اتستخدم بعد كده (مخزون اتصرف، قطع اتنقلت للجاهز، أو الحساب اتحرك) الحذف بيترفض بحماية منعًا لأي فرق في الأرصدة.</small>
      </div>
    `;

    const kind = document.getElementById('openingKind');
    const target = document.getElementById('openingTarget');
    const value = document.getElementById('openingValue');

    const optionList = (items, placeholder, disabledFn) => (
      '<label>' + placeholder +
      '<select id="openingTargetId" required><option value="">اختر</option>' +
      items.map((x) => (
        '<option value="' + escapeHtml(x.id) + '" ' +
        ((disabledFn && disabledFn(x.id)) ? 'disabled' : '') + '>' +
        escapeHtml(x.code ? x.code + ' — ' + x.name : x.name) +
        '</option>'
      )).join('') +
      '</select></label>'
    );

    function renderFields() {
      const k = kind.value;

      if (k === 'cash' || k === 'bank') {
        target.innerHTML = optionList(activeAccounts, 'الحساب', (id) => used(k, id, 'account_id'));
        value.innerHTML = '<label>المبلغ الافتتاحي<input id="openingAmount" type="number" min="0.01" step="0.01" required placeholder="مثال: 10000"></label>';
        return;
      }

      if (k === 'inventory') {
        target.innerHTML = optionList(materials, 'الخامة', (id) => used(k, id, 'material_id'));
        value.innerHTML = '<div class="two-col"><label>الكمية<input id="openingQuantity" type="number" min="0.01" step="0.01" required></label><label>قيمة الوحدة الافتتاحية<input id="openingUnitCost" type="number" min="0" step="0.01" required></label></div>';
        return;
      }

      if (k === 'customer_receivable') {
        target.innerHTML = optionList(customers, 'العميل', (id) => used(k, id, 'customer_id'));
        value.innerHTML = '<label>المبلغ المستحق على العميل<input id="openingAmount" type="number" min="0.01" step="0.01" required></label><small class="field-help">هذا يعني أن العميل مدين للمصنع بهذا المبلغ.</small>';
        return;
      }

      if (k === 'supplier_payable') {
        target.innerHTML = optionList(suppliers, 'المورد', (id) => used(k, id, 'supplier_id'));
        value.innerHTML = '<label>المبلغ المستحق للمورد<input id="openingAmount" type="number" min="0.01" step="0.01" required></label><small class="field-help">هذا يعني أن المصنع مدين للمورد بهذا المبلغ.</small>';
        return;
      }

      if (k === 'wip') {
        target.innerHTML = optionList(models, 'الموديل', (id) => used('wip', id, 'model_id')) +
          '<button type="button" class="button ghost" id="newModelBtn">＋ موديل جديد</button>';
        value.innerHTML = '<div class="two-col"><label>عدد القطع تحت التشغيل<input id="openingQuantity" type="number" min="1" step="1" required></label><label>تكلفة القطعة الافتتاحية<input id="openingUnitCost" type="number" min="0" step="0.01" required></label></div><small class="field-help">بيفتح دفعة تحت التشغيل حقيقية بنفس التكلفة، وتنقل منها للجاهز للبيع زي أي دفعة قص عادية.</small>';
        const newModelBtn = document.getElementById('newModelBtn');
        if (newModelBtn) {
          newModelBtn.onclick = () => {
            if (typeof window.openModelCreate !== 'function') return;
            window.openModelCreate((created) => {
              clearReadCache();
              models.push({ id: created.id, code: created.code, name: created.name });
              renderFields();
              const select = document.getElementById('openingTargetId');
              if (select) select.value = created.id;
              setStatus(`تم إنشاء الموديل «${created.code || ''} — ${created.name || ''}» واختياره. كمّل عدد القطع والتكلفة.`, 'info');
            });
          };
        }
        return;
      }

      target.innerHTML = optionList(models, 'الموديل', (id) => used('ready', id, 'model_id'));
      value.innerHTML = '<div class="two-col"><label>عدد القطع الجاهزة<input id="openingQuantity" type="number" min="1" step="1" required></label><label>تكلفة القطعة الافتتاحية<input id="openingUnitCost" type="number" min="0" step="0.01" required></label></div><small class="field-help">التكلفة هنا هي تكلفة القطعة التاريخية التي سيحملها رصيد الجاهز للبيع عند فتح المصنع.</small>';
    }

    kind.onchange = renderFields;
    renderFields();

    let editingId = null;
    const saveButton = document.getElementById('saveOpening');
    const cancelEdit = document.getElementById('cancelOpeningEdit');
    const editNote = document.getElementById('openingEditNote');

    const clearEdit = () => {
      editingId = null;
      saveButton.textContent = 'حفظ الرصيد الافتتاحي';
      cancelEdit.style.display = 'none';
      editNote.textContent = '';
    };

    cancelEdit.onclick = () => {
      clearEdit();
      kind.value = 'cash';
      renderFields();
      document.getElementById('openingNotes').value = '';
    };

    function startEdit(id) {
      const row = openings.find((x) => x.id === id);
      if (!row) return;
      editingId = id;
      kind.value = row.kind;
      renderFields();
      document.getElementById('openingDate').value = row.effective_date;
      document.getElementById('openingNotes').value = row.notes || '';
      const targetSelect = document.getElementById('openingTargetId');
      const targetValue = row.account_id || row.customer_id || row.supplier_id || row.material_id || row.model_id;
      if (targetSelect && targetValue) targetSelect.value = targetValue;
      const qtyInput = document.getElementById('openingQuantity');
      if (qtyInput && row.quantity != null) qtyInput.value = row.quantity;
      const costInput = document.getElementById('openingUnitCost');
      if (costInput && row.unit_cost != null) costInput.value = row.unit_cost;
      const amountInput = document.getElementById('openingAmount');
      if (amountInput && row.amount != null) amountInput.value = row.amount;
      saveButton.textContent = 'حفظ التعديل';
      cancelEdit.style.display = '';
      editNote.textContent = 'تعديل الرصيد = حذف الحركة الافتتاحية وإعادة تسجيلها بالقيم الجديدة. لو الرصيد اتستخدم بعد كده التعديل هيترفض.';
      document.getElementById('openingForm').scrollIntoView({ behavior: 'smooth', block: 'center' });
    }

    document.querySelectorAll('[data-edit-opening]').forEach((btn) => {
      btn.onclick = () => startEdit(btn.getAttribute('data-edit-opening'));
    });

    document.querySelectorAll('[data-delete-opening]').forEach((btn) => {
      btn.onclick = async () => {
        const id = btn.getAttribute('data-delete-opening');
        const row = openings.find((x) => x.id === id);
        const label = row ? `${labelFor(row.kind)} — ${targetFor(row) || ''}` : '';
        if (!confirm(`حذف الرصيد الافتتاحي (${label})؟
الحركة الافتتاحية هتتشال من الأصل. لو الرصيد اتستخدم بعد كده الحذف هيترفض.`)) return;
        btn.disabled = true;
        const { error } = await client.rpc('delete_opening_balance', { p_opening_balance_id: id });
        if (error) {
          btn.disabled = false;
          setStatus('مش ممكن نحذف الرصيد ده: ' + error.message, 'error');
          return;
        }
        setStatus('تم حذف الرصيد الافتتاحي وعكس حركته.', 'info');
        await renderRoute(true);
      };
    });

    document.getElementById('openingForm').onsubmit = async (event) => {
      event.preventDefault();

      const button = document.getElementById('saveOpening');
      const status = document.getElementById('openingStatus');
      const k = kind.value;
      const targetId = document.getElementById('openingTargetId')?.value;

      if (!targetId) {
        status.textContent = 'اختر الحساب أو الكيان أولًا.';
        return;
      }

      const params = {
        p_kind: k,
        p_effective_date: document.getElementById('openingDate').value,
        p_account_id: null,
        p_customer_id: null,
        p_supplier_id: null,
        p_material_id: null,
        p_quantity: null,
        p_unit_cost: null,
        p_amount: null,
        p_notes: document.getElementById('openingNotes').value.trim() || null,
        p_model_id: null,
      };

      if (k === 'cash' || k === 'bank') {
        params.p_account_id = targetId;
        params.p_amount = Number(document.getElementById('openingAmount').value || 0);
      } else if (k === 'inventory') {
        params.p_material_id = targetId;
        params.p_quantity = Number(document.getElementById('openingQuantity').value || 0);
        params.p_unit_cost = Number(document.getElementById('openingUnitCost').value || 0);
      } else if (k === 'customer_receivable') {
        params.p_customer_id = targetId;
        params.p_amount = Number(document.getElementById('openingAmount').value || 0);
      } else if (k === 'supplier_payable') {
        params.p_supplier_id = targetId;
        params.p_amount = Number(document.getElementById('openingAmount').value || 0);
      } else if (k === 'ready' || k === 'wip') {
        params.p_model_id = targetId;
        params.p_quantity = Number(document.getElementById('openingQuantity').value || 0);
        params.p_unit_cost = Number(document.getElementById('openingUnitCost').value || 0);
      }

      button.disabled = true;
      button.textContent = editingId ? 'جارٍ حفظ التعديل…' : 'جارٍ الحفظ…';
      status.textContent = '';

      const { error } = editingId
        ? await client.rpc('update_opening_balance', { p_opening_balance_id: editingId, ...params })
        : await client.rpc('post_opening_balance', params);

      if (error) {
        status.textContent = 'تعذر حفظ الرصيد: ' + error.message;
        button.disabled = false;
        button.textContent = editingId ? 'حفظ التعديل' : 'حفظ الرصيد الافتتاحي';
        return;
      }

      clearEdit();
      setStatus('تم تسجيل الرصيد الافتتاحي كحركة مستقلة.', 'info');
      await renderRoute(true);
    };
  }

  window.openingSetupView = openingSetupView;
})();