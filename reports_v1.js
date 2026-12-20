(() => {
  const client = window.__masna3iClient || window.supabase?.createClient?.(
    'https://favitcmfzdlvgtwicxmb.supabase.co',
    'sb_publishable_to-VILINGqpWLu7Sod8ULQ_YBGMP7MZ'
  );
  if (!client) return;
  window.__masna3iClient = client;

  const iso = (d) => d.toISOString().slice(0, 10);
  const monthAgo = () => { const d = new Date(); d.setDate(d.getDate() - 29); return iso(d); };
  const today = () => iso(new Date());
  const sum = (rows, key) => rows.reduce((t, r) => t + Number(r?.[key] || 0), 0);
  const days = (a, b) => Math.max(0, Math.round((new Date(b) - new Date(a)) / 86400000));

  function drillModal(title, subtitle, rows, emptyText) {
    document.getElementById('drillModal')?.remove();
    const wrap = document.createElement('div');
    wrap.id = 'drillModal';
    wrap.className = 'modal-backdrop';
    const body = rows.length
      ? rows.map((r, i) => `<tr>
          <td>${i + 1}</td>
          <td><b>${escapeHtml(r.label)}</b>${r.sub ? `<br><span class="subtext">${escapeHtml(r.sub)}</span>` : ''}</td>
          <td>${r.value}</td>
          <td>${r.action ? `<button class="table-button" ${r.action}>تفاصيل</button>` : ''}</td>
        </tr>`).join('')
      : '';
    wrap.innerHTML = `<div class="modal-card" role="dialog" aria-modal="true">
      <div class="modal-head"><div><h3>${escapeHtml(title)}</h3><span>${escapeHtml(subtitle || '')}</span></div><button class="modal-close" data-drill-close>×</button></div>
      ${rows.length ? `<div class="table-wrap"><table><thead><tr><th>#</th><th>البند</th><th>القيمة</th><th></th></tr></thead><tbody>${body}</tbody></table></div>` : `<div class="empty-state"><b>${escapeHtml(emptyText || 'لا توجد بيانات في الفترة المحددة.')}</b></div>`}
    </div>`;
    document.body.appendChild(wrap);
    wrap.querySelectorAll('[data-drill-close]').forEach((b) => b.onclick = () => wrap.remove());
    wrap.addEventListener('click', (e) => { if (e.target === wrap) wrap.remove(); });
  }

  function drillInvoice(id) {
    if (typeof window.__printMasna3iInvoice === 'function') window.__printMasna3iInvoice(id);
  }
  function drillCustomer(id) {
    if (typeof window.__openCustomerAccount === 'function') window.__openCustomerAccount(id);
    else setStatus('شاشة حساب العميل غير جاهزة.', 'error');
  }

  async function load(from, to) {
    const q = (p) => p;
    const [daily, models, inventory, customers, suppliers, dq, ready, wip, money, clearance, invoices, salesRows, purchases, movements, expenses, returnsRows, returnLinesRows, discountRows, discountReversalRows] = await Promise.all([
      client.from('v_reporting_daily_financials').select('report_date,normal_sales,clearance_sales,return_redelivery_sales,gross_sales,return_credits,net_sales,historical_cogs,returned_cogs,net_cogs,gross_margin,collections,fixed_expenses,variable_expenses,operating_expenses').gte('report_date', from).lte('report_date', to).order('report_date'),
      client.from('v_model_sales_performance').select('report_date,sale_kind,model_id,model_code,model_name,pieces,sales_amount,historical_cogs').gte('report_date', from).lte('report_date', to),
      client.from('v_inventory_valuation').select('material_id,code,name,kind,unit,current_quantity,minimum_stock,inventory_value').order('code'),
      client.from('v_customer_account_balances').select('customer_id,name,net_balance,amount_due,customer_credit'),
      client.from('v_supplier_account_balances').select('supplier_id,name,payable_balance,purchases,payments'),
      client.from('v_reporting_data_quality').select('issue_code,issue_count'),
      client.from('v_ready_balances').select('model_id,model_code,model_name,ready_pieces'),
      client.from('v_wip_balances').select('model_id,model_code,model_name,wip_pieces'),
      client.from('v_money_balances').select('account_id,name,kind,active,balance').eq('active', true),
      client.from('v_reporting_daily_clearance').select('report_date,clearance_sales,clearance_cogs,clearance_result').gte('report_date', from).lte('report_date', to),
      client.from('v_invoice_balances').select('invoice_id,invoice_number,invoice_date,customer_id,invoice_total,collected_total,outstanding_total,returned_credit_total,sale_kind'),
      client.from('v_sales_report').select('invoice_id,invoice_number,invoice_date,customer_id,sale_kind,pieces,sales_amount').gte('invoice_date', from).lte('invoice_date', to),
      client.from('v_purchase_totals').select('purchase_invoice_id,supplier_id,total_amount'),
      client.from('money_movements').select('id,account_id,direction,amount,source_type,movement_date,reference,notes').gte('movement_date', from).lte('movement_date', to),
      client.from('expenses').select('id,expense_number,expense_date,amount,cost_type,account_id,description').gte('expense_date', from).lte('expense_date', to),
      client.from('returns').select('id,return_number,return_date,sale_id,notes,customer_note').gte('return_date', from).lte('return_date', to),
      client.from('return_lines').select('return_id,financial_credit_amount'),
      client.from('sale_discounts').select('id,document_number,discount_date,amount,reason,sale_id').gte('discount_date', from).lte('discount_date', to),
      client.from('sale_discount_reversals').select('id,document_number,reversal_date,amount,reason,discount_id').gte('reversal_date', from).lte('reversal_date', to)
    ]);
    [daily, models, inventory, customers, suppliers, dq, ready, wip, money, clearance, invoices, salesRows, purchases, movements, expenses, returnsRows, returnLinesRows, discountRows, discountReversalRows]
      .forEach((r) => { if (r.error) throw r.error; });
    return {
      daily: daily.data || [], models: models.data || [], inventory: inventory.data || [],
      customers: customers.data || [], suppliers: suppliers.data || [], dq: dq.data || [],
      ready: ready.data || [], wip: wip.data || [], money: money.data || [],
      clearance: clearance.data || [], invoices: invoices.data || [], salesRows: salesRows.data || [],
      purchases: purchases.data || [], movements: movements.data || [], expenses: expenses.data || [],
      returns: returnsRows.data || [],
      returnLines: returnLinesRows.data || [],
      discounts: discountRows.data || [],
      discountReversals: discountReversalRows.data || []
    };
  }

  let cache = null;

  async function render(from = monthAgo(), to = today()) {
    try {
      const d = await load(from, to);
      cache = d;

      const netSales = sum(d.daily, 'net_sales');
      const grossSales = sum(d.daily, 'gross_sales');
      const netCogs = sum(d.daily, 'net_cogs');
      const grossMargin = sum(d.daily, 'gross_margin');
      const collected = sum(d.daily, 'collections');
      const fixed = sum(d.daily, 'fixed_expenses');
      const variable = sum(d.daily, 'variable_expenses');
      const returnCredits = sum(d.daily, 'return_credits');
      const returnedCogs = sum(d.daily, 'returned_cogs');
      const clrSales = sum(d.clearance, 'clearance_sales');
      const clrCogs = sum(d.clearance, 'clearance_cogs');
      const clrResult = sum(d.clearance, 'clearance_result');

      const customerDue = d.customers.reduce((t, r) => t + Number(r.amount_due || 0), 0);
      const supplierDue = d.suppliers.reduce((t, r) => t + Math.max(Number(r.payable_balance || 0), 0), 0);
      const cashBank = d.money.reduce((t, r) => t + Number(r.balance || 0), 0);
      const readyPieces = sum(d.ready, 'ready_pieces');
      const wipPieces = sum(d.wip, 'wip_pieces');
      const inventoryValue = sum(d.inventory, 'inventory_value');
      const lowStock = d.inventory.filter((r) => r.minimum_stock != null && Number(r.current_quantity || 0) <= Number(r.minimum_stock)).length;
      const qualityIssues = sum(d.dq, 'issue_count');

      // صافي الربح = الهامش الإجمالي (المبيعات − تكلفة المبيعات) − المصروفات المتغيرة − المصروفات الثابتة
      // الخصومات المعكوسة بترجع تتخصم من صافي الربح العكسي (مش بتتخصم مرتين)
      const discountTotal = sum(d.discounts, 'amount') - sum(d.discountReversals, 'amount');
      const profit = grossMargin - variable - fixed - discountTotal;

      // أفضل عميل بالمبلغ وبالكمية
      const byCustomer = new Map();
      d.salesRows.forEach((r) => {
        if (!r.customer_id) return;
        const cur = byCustomer.get(r.customer_id) || { amount: 0, pieces: 0, name: d.customers.find((c) => c.customer_id === r.customer_id)?.name || 'عميل' };
        cur.amount += Number(r.sales_amount || 0);
        cur.pieces += Number(r.pieces || 0);
        byCustomer.set(r.customer_id, cur);
      });
      const customerList = [...byCustomer.entries()].map(([id, v]) => ({ id, ...v }));
      const bestCustomerAmount = customerList.slice().sort((a, b) => b.amount - a.amount)[0];
      const bestCustomerPieces = customerList.slice().sort((a, b) => b.pieces - a.pieces)[0];

      // أفضل مورد بالمشتريات
      const bySupplier = new Map();
      d.purchases.forEach((p) => {
        const cur = bySupplier.get(p.supplier_id) || { amount: 0, name: d.suppliers.find((s) => s.supplier_id === p.supplier_id)?.name || 'مورد' };
        cur.amount += Number(p.total_amount || 0);
        bySupplier.set(p.supplier_id, cur);
      });
      const bestSupplier = [...bySupplier.entries()].map(([id, v]) => ({ id, ...v })).sort((a, b) => b.amount - a.amount)[0];

      // أعلى وأقدم مديونية
      const owingCustomers = d.customers.filter((c) => Number(c.amount_due || 0) > 0).sort((a, b) => Number(b.amount_due) - Number(a.amount_due));
      const openInvoices = d.invoices.filter((i) => Number(i.outstanding_total || 0) > 0 && i.sale_kind !== 'return_redelivery').sort((a, b) => String(a.invoice_date).localeCompare(String(b.invoice_date)));

      // أكتر موديل اتباع + البضاعة الراكدة
      const byModel = new Map();
      d.models.forEach((r) => {
        if (r.sale_kind === 'return_redelivery') return;
        const cur = byModel.get(r.model_id) || { pieces: 0, amount: 0, code: r.model_code, name: r.model_name };
        cur.pieces += Number(r.pieces || 0);
        cur.amount += Number(r.sales_amount || 0);
        byModel.set(r.model_id, cur);
      });
      const modelList = [...byModel.entries()].map(([id, v]) => ({ id, ...v })).sort((a, b) => b.pieces - a.pieces);
      const soldModelIds = new Set(d.salesRows.length ? d.models.filter((m) => m.sale_kind !== 'return_redelivery').map((m) => m.model_id) : []);
      const deadStock = d.ready.filter((r) => Number(r.ready_pieces || 0) > 0 && !soldModelIds.has(r.model_id));

      // حركة الخزنة
      const cashIn = d.movements.filter((m) => m.direction === 'in').reduce((t, m) => t + Number(m.amount || 0), 0);
      const cashOut = d.movements.filter((m) => m.direction === 'out').reduce((t, m) => t + Number(m.amount || 0), 0);

      const warnings = qualityIssues
        ? `<div class="panel note-panel" style="margin-bottom:14px"><h3>تنبيه جودة الداتا</h3><p>يوجد ${qty(qualityIssues)} مشكلة في مؤشرات جودة التقارير. لا تعتمد النتائج حتى تُغلق.</p></div>`
        : '';

      const clickCard = (icon, label, value, meta, drill) =>
        `<div class="stat-card" style="cursor:pointer" data-drill="${escapeHtml(drill)}">
           <div class="stat-icon">${icon}</div><div><span>${label}</span><strong>${value}</strong><small>${meta}</small></div>
         </div>`;

      document.getElementById('view').innerHTML = `
        <div class="hero"><div><h2>مركز القرار</h2><p>كل رقم هنا قابل للضغط — يفتح المستند أو الحساب اللي وراه. الأرقام من الحركات الأصلية في الفترة المختارة.</p></div>
          <div class="hero-actions">
            <input type="date" id="reportFrom" value="${from}" class="inline-input" />
            <input type="date" id="reportTo" value="${to}" class="inline-input" />
            <button class="button secondary" id="applyReportFilter">تحديث الفترة</button>
          </div>
        </div>
        ${warnings}
        <div class="stats-grid">
          ${clickCard('↗', 'صافي المبيعات', money(netSales), 'اضغط لعرض الفواتير', 'sales')}
          ${clickCard('✓', 'التحصيلات', money(collected), 'اضغط لعرض التحصيلات', 'collections')}
          ${clickCard('●', 'مديونية العملاء', money(customerDue), `${qty(owingCustomers.length)} عميل مدين`, 'customers')}
          ${clickCard('▰', 'مديونية الموردين', money(supplierDue), 'اضغط لعرض الموردين', 'suppliers')}
        </div>
        <div class="stats-grid">
          ${clickCard('▣', 'النقد والبنك', moneyWithSign(cashBank), isNegativeMoney(cashBank) ? 'رصيد سالب — الخزنة مدينة' : 'اضغط لحركة الخزنة', 'cash')}
          ${clickCard('◈', 'قيمة المخزون', money(inventoryValue), `${qty(lowStock)} صنف عند الحد الأدنى`, 'inventory')}
          ${clickCard('◫', 'تحت التشغيل (WIP)', `${qty(wipPieces)} قطعة`, 'اضغط للتفاصيل', 'wip')}
          ${clickCard('◆', 'جاهز للبيع', `${qty(readyPieces)} قطعة`, 'اضغط للتفاصيل', 'ready')}
        </div>

        <div class="two-col">
          <div class="panel">
            <div class="panel-head"><div><h3>صافي الربح في الفترة</h3><span>صافي المبيعات − تكلفة المبيعات − مصروفات متغيرة − مصروفات ثابتة − خصومات. اضغط أي سطر لعرض مستنداته.</span></div><strong>${moneyWithSign(profit)}</strong></div>
            <div class="report-line" data-drill="sales"><span>صافي المبيعات</span><b>${money(netSales)}</b></div>
            <div class="report-line" data-drill="cogs"><span>− تكلفة المبيعات (بتكلفة وقت البيع)</span><b>${money(netCogs)}</b></div>
            <div class="report-line" data-drill="sale-discounts"><span>− خصومات على الفواتير</span><b>${money(discountTotal)}</b></div>
            <div class="report-line" data-drill="expenses-variable"><span>− مصروفات متغيرة</span><b>${money(variable)}</b></div>
            <div class="report-line" data-drill="expenses-fixed"><span>− مصروفات ثابتة</span><b>${money(fixed)}</b></div>
            <div class="report-line total"><span>صافي الربح</span><b>${moneyWithSign(profit)}</b></div>
            <p class="subtext" style="margin-top:8px">الهامش الإجمالي = صافي المبيعات − تكلفة المبيعات = ${money(grossMargin)}</p>
          </div>
          <div class="panel">
            <div class="panel-head"><div><h3>الخصم والتصفية</h3><span>كل واحد في سطر لوحده.</span></div></div>
            <div class="report-line" data-drill="discounts"><span>مرتجع (قطع رجعت)</span><b>${money(returnCredits)}</b></div>
            <div class="report-line" data-drill="sale-discounts"><span>خصم على الفواتير (من غير قطع)</span><b>${money(discountTotal)}</b></div>
            <div class="report-line" data-drill="discounts"><span>تكلفة البضاعة الراجعة (تُعكس)</span><b>${money(returnedCogs)}</b></div>
            <div class="report-line" data-drill="clearance"><span>إيراد التصفية</span><b>${money(clrSales)}</b></div>
            <div class="report-line" data-drill="clearance"><span>تكلفة التصفية</span><b>${money(clrCogs)}</b></div>
            <div class="report-line total" data-drill="clearance"><span>نتيجة التصفية</span><b>${moneyWithSign(clrResult)}</b></div>
          </div>
        </div>

        <div class="three-col">
          <div class="panel">
            <h3>أحسن عميل</h3>
            <div class="report-line" data-drill="best-customer-amount"><span>بالمبلغ</span><b>${bestCustomerAmount ? escapeHtml(bestCustomerAmount.name) + ' — ' + money(bestCustomerAmount.amount) : '—'}</b></div>
            <div class="report-line" data-drill="best-customer-pieces"><span>بالكمية</span><b>${bestCustomerPieces ? escapeHtml(bestCustomerPieces.name) + ' — ' + qty(bestCustomerPieces.pieces) + ' قطعة' : '—'}</b></div>
          </div>
          <div class="panel">
            <h3>أحسن مورد</h3>
            <div class="report-line" data-drill="best-supplier"><span>بالمشتريات</span><b>${bestSupplier ? escapeHtml(bestSupplier.name) + ' — ' + money(bestSupplier.amount) : '—'}</b></div>
          </div>
          <div class="panel">
            <h3>حركة الخزنة</h3>
            <div class="report-line" data-drill="cash"><span>داخل</span><b>${money(cashIn)}</b></div>
            <div class="report-line" data-drill="cash"><span>خارج</span><b>${money(cashOut)}</b></div>
            <div class="report-line total" data-drill="cash"><span>الصافي</span><b>${moneyWithSign(cashIn - cashOut)}</b></div>
          </div>
        </div>

        <div class="two-col">
          <div class="panel">
            <h3>المديونية</h3>
            <div class="report-line" data-drill="top-debt"><span>أعلى مديونية</span><b>${owingCustomers[0] ? escapeHtml(owingCustomers[0].name) + ' — ' + money(owingCustomers[0].amount_due) : '—'}</b></div>
            <div class="report-line" data-drill="oldest-debt"><span>أقدم مديونية</span><b>${openInvoices[0] ? escapeHtml(openInvoices[0].invoice_number) + ' — ' + escapeHtml(openInvoices[0].invoice_date) + ' (' + days(openInvoices[0].invoice_date, to) + ' يوم)' : '—'}</b></div>
          </div>
          <div class="panel">
            <h3>الموديلات</h3>
            <div class="report-line" data-drill="top-model"><span>أكتر موديل اتباع</span><b>${modelList[0] ? escapeHtml(modelList[0].code) + ' — ' + qty(modelList[0].pieces) + ' قطعة' : '—'}</b></div>
            <div class="report-line" data-drill="dead-stock"><span>بضاعة راكدة (جاهز ما اتباعش في الفترة)</span><b>${deadStock.length ? qty(deadStock.reduce((t, r) => t + Number(r.ready_pieces || 0), 0)) + ' قطعة' : 'لا يوجد'}</b></div>
          </div>
        </div>

        <div class="panel" style="margin-top:14px">
          <div class="panel-head"><div><h3>المؤشرات اليومية</h3><span>اضغط أي يوم لعرض حركاته.</span></div></div>
          ${table(['التاريخ', 'صافي المبيعات', 'صافي COGS', 'الهامش', 'التحصيلات'], d.daily.map((r) => `<tr data-drill="day-${escapeHtml(r.report_date)}" style="cursor:pointer"><td><b>${escapeHtml(r.report_date)}</b></td><td>${money(r.net_sales)}</td><td>${money(r.net_cogs)}</td><td>${moneyWithSign(r.gross_margin)}</td><td>${money(r.collections)}</td></tr>`), 'لا توجد حركة مالية في الفترة.')}
        </div>
      `;

      document.getElementById('applyReportFilter').onclick = async () => {
        const a = document.getElementById('reportFrom').value;
        const b = document.getElementById('reportTo').value;
        if (!a || !b || a > b) { setStatus('راجع الفترة الزمنية.', 'error'); return; }
        await render(a, b);
      };

      // الضغط على أي رقم يفتح اللي وراه
      document.getElementById('view').querySelectorAll('[data-drill]').forEach((el) => {
        el.addEventListener('click', (ev) => {
          ev.preventDefault();
          openDrill(el.dataset.drill);
        });
      });
    } catch (error) {
      setStatus(`تعذر تحميل التقارير: ${error.message}`, 'error');
    }
  }

  function openDrill(kind) {
    const d = cache;
    if (!d) return;
    if (kind === 'sales') {
      return drillModal('الفواتير', 'كل فاتورة في الفترة — اضغط تفاصيل لعرض الفاتورة', d.salesRows.map((r) => ({
        label: r.invoice_number, sub: `${r.invoice_date} — ${d.customers.find((c) => c.customer_id === r.customer_id)?.name || 'عميل غير محدد'}`, value: money(r.sales_amount),
        action: `data-drill-invoice="${escapeHtml(r.invoice_id)}"`
      })));
    }
    if (kind === 'collections') {
      const rows = d.movements.filter((m) => m.source_type === 'collection').map((m) => ({ label: m.reference || 'تحصيل', sub: `${m.movement_date} — ${d.money.find((a) => a.account_id === m.account_id)?.name || ''}`, value: money(m.amount) }));
      return drillModal('التحصيلات', 'حركات التحصيل في الفترة', rows);
    }
    if (kind === 'customers' || kind === 'top-debt') {
      const rows = d.customers.filter((c) => Number(c.amount_due || 0) > 0).sort((a, b) => Number(b.amount_due) - Number(a.amount_due)).map((c) => ({
        label: c.name, sub: `رصيد لصالح العميل: ${money(c.customer_credit)}`, value: money(c.amount_due), action: `data-drill-customer="${escapeHtml(c.customer_id)}"`
      }));
      return drillModal('مديونية العملاء', 'الأعلى أولًا', rows);
    }
    if (kind === 'suppliers') {
      const rows = d.suppliers.filter((s) => Number(s.payable_balance || 0) > 0).sort((a, b) => Number(b.payable_balance) - Number(a.payable_balance)).map((s) => ({
        label: s.name, sub: `مشتريات ${money(s.purchases)} — مدفوعات ${money(s.payments)}`, value: money(s.payable_balance)
      }));
      return drillModal('مديونية الموردين', '', rows);
    }
    if (kind === 'cash') {
      const rows = d.movements.slice().sort((a, b) => String(b.movement_date).localeCompare(String(a.movement_date))).map((m) => ({
        label: m.reference || m.source_type, sub: `${m.movement_date} — ${d.money.find((a) => a.account_id === m.account_id)?.name || ''} — ${m.notes || ''}`,
        value: `<span class="${m.direction === 'in' ? '' : 'amount-negative'}">${m.direction === 'in' ? '+' : '−'} ${money(m.amount)}</span>`
      }));
      return drillModal('حركة الخزنة', 'الحركات في الفترة', rows);
    }
    if (kind === 'inventory') {
      const rows = d.inventory.filter((r) => Number(r.current_quantity || 0) > 0 || Number(r.inventory_value || 0) > 0).map((r) => ({
        label: `${r.code} — ${r.name}`, sub: `${qty(r.current_quantity)} ${r.unit}${r.minimum_stock != null ? ' — الحد الأدنى ' + qty(r.minimum_stock) : ''}`, value: money(r.inventory_value)
      }));
      return drillModal('المخزون', 'الكمية والقيمة من الطبقات', rows);
    }
    if (kind === 'wip') {
      const rows = d.wip.filter((r) => Number(r.wip_pieces || 0) > 0).map((r) => ({ label: `${r.model_code} — ${r.model_name}`, sub: '', value: `${qty(r.wip_pieces)} قطعة` }));
      return drillModal('تحت التشغيل', 'القطع في الإنتاج', rows);
    }
    if (kind === 'ready') {
      const rows = d.ready.filter((r) => Number(r.ready_pieces || 0) > 0).map((r) => ({ label: `${r.model_code} — ${r.model_name}`, sub: '', value: `${qty(r.ready_pieces)} قطعة` }));
      return drillModal('جاهز للبيع', '', rows);
    }
    if (kind === 'expenses-variable' || kind === 'expenses-fixed') {
      const type = kind === 'expenses-variable' ? 'variable' : 'fixed';
      const rows = d.expenses.filter((e) => e.cost_type === type).map((e) => ({ label: e.expense_number, sub: `${e.expense_date} — ${e.description || ''}`, value: money(e.amount) }));
      return drillModal(type === 'variable' ? 'مصروفات متغيرة' : 'مصروفات ثابتة', 'كل مصروف بمستنده', rows);
    }
    if (kind === 'discounts') {
      const creditByReturn = new Map();
      d.returnLines.forEach((l) => {
        creditByReturn.set(l.return_id, (creditByReturn.get(l.return_id) || 0) + Number(l.financial_credit_amount || 0));
      });
      const rows = d.returns
        .slice()
        .sort((a, b) => String(b.return_date).localeCompare(String(a.return_date)))
        .map((r) => ({
          label: r.return_number,
          sub: `${r.return_date} — ${r.customer_note || r.notes || ''}`,
          value: money(creditByReturn.get(r.id) || 0)
        }));
      return drillModal('خصم ومرتجع', 'مستندات الخصم المسجلة من الفاتورة، بقيمة الخصم', rows, 'لا يوجد خصم أو مرتجع في الفترة.');
    }
    if (kind === 'sale-discounts') {
      const rows = d.discounts
        .slice()
        .sort((a, b) => String(b.discount_date).localeCompare(String(a.discount_date)))
        .map((x) => ({
          label: x.document_number,
          sub: `${x.discount_date} — ${x.reason || ''}`,
          value: money(x.amount)
        }));
      return drillModal('خصم على الفواتير', 'مستندات خصم بمبلغ، من غير أي حركة مخزون', rows, 'لا يوجد خصم في الفترة.');
    }
    if (kind === 'cogs') {
      const byModel = new Map();
      d.models.forEach((r) => {
        const key = `${r.model_code} — ${r.model_name}`;
        byModel.set(key, (byModel.get(key) || 0) + Number(r.historical_cogs || 0));
      });
      const rows = [...byModel.entries()].filter(([, v]) => v > 0).sort((a, b) => b[1] - a[1])
        .map(([key, v]) => ({ label: key, sub: '', value: money(v) }));
      return drillModal('تكلفة المبيعات المحتسبة', 'بتكلفة القطعة وقت البيع، موديل بموديل', rows, 'لا توجد تكلفة مبيعات في الفترة.');
    }
    if (kind === 'clearance') {
      const rows = d.salesRows.filter((r) => r.sale_kind === 'clearance_sale').map((r) => ({ label: r.invoice_number, sub: r.invoice_date, value: money(r.sales_amount), action: `data-drill-invoice="${escapeHtml(r.invoice_id)}"` }));
      return drillModal('بيع التصفية', 'الفواتير في الفترة', rows, 'لا يوجد بيع تصفية في الفترة.');
    }
    if (kind === 'best-customer-amount' || kind === 'best-customer-pieces') {
      const byAmount = kind === 'best-customer-amount';
      const rows = [...new Set(d.salesRows.map((r) => r.customer_id))].filter(Boolean).map((id) => {
        const rows2 = d.salesRows.filter((r) => r.customer_id === id);
        const amount = sum(rows2, 'sales_amount');
        const pieces = sum(rows2, 'pieces');
        return { label: d.customers.find((c) => c.customer_id === id)?.name || 'عميل', sub: '', sortKey: byAmount ? amount : pieces, value: byAmount ? money(amount) : `${qty(pieces)} قطعة`, action: `data-drill-customer="${escapeHtml(id)}"` };
      }).sort((a, b) => b.sortKey - a.sortKey);
      return drillModal(byAmount ? 'العملاء بالمبلغ' : 'العملاء بالكمية', '', rows);
    }
    if (kind === 'best-supplier') {
      const map = new Map();
      d.purchases.forEach((p) => { map.set(p.supplier_id, (map.get(p.supplier_id) || 0) + Number(p.total_amount || 0)); });
      const rows = [...map.entries()].map(([id, amount]) => ({ label: d.suppliers.find((s) => s.supplier_id === id)?.name || 'مورد', sub: '', sortKey: amount, value: money(amount) })).sort((a, b) => b.sortKey - a.sortKey);
      return drillModal('الموردون بالمشتريات', '', rows);
    }
    if (kind === 'top-model') {
      const map = new Map();
      d.models.filter((m) => m.sale_kind !== 'return_redelivery').forEach((m) => {
        const cur = map.get(m.model_id) || { pieces: 0, amount: 0, code: m.model_code, name: m.model_name };
        cur.pieces += Number(m.pieces || 0); cur.amount += Number(m.sales_amount || 0);
        map.set(m.model_id, cur);
      });
      const rows = [...map.values()].sort((a, b) => b.pieces - a.pieces).map((m) => ({ label: `${m.code} — ${m.name}`, sub: '', value: `${qty(m.pieces)} قطعة — ${money(m.amount)}` }));
      return drillModal('الموديلات بالمبيعات', '', rows);
    }
    if (kind === 'dead-stock') {
      const sold = new Set(d.models.filter((m) => m.sale_kind !== 'return_redelivery').map((m) => m.model_id));
      const rows = d.ready.filter((r) => Number(r.ready_pieces || 0) > 0 && !sold.has(r.model_id)).map((r) => ({ label: `${r.model_code} — ${r.model_name}`, sub: 'مفيش مبيعات في الفترة المختارة', value: `${qty(r.ready_pieces)} قطعة` }));
      return drillModal('بضاعة راكدة', 'جاهز موجود وما اتباعش في الفترة', rows, 'لا توجد بضاعة راكدة في الفترة.');
    }
    if (kind.startsWith('day-')) {
      const day = kind.slice(4);
      const rows = d.salesRows.filter((r) => r.invoice_date === day).map((r) => ({ label: r.invoice_number, sub: d.customers.find((c) => c.customer_id === r.customer_id)?.name || 'عميل غير محدد', value: money(r.sales_amount), action: `data-drill-invoice="${escapeHtml(r.invoice_id)}"` }));
      return drillModal('حركة يوم ' + day, 'الفواتير في هذا اليوم', rows, 'لا توجد فواتير في هذا اليوم.');
    }
  }

  document.addEventListener('click', (event) => {
    const inv = event.target.closest?.('[data-drill-invoice]');
    if (inv) { event.preventDefault(); drillInvoice(inv.dataset.drillInvoice); return; }
    const cus = event.target.closest?.('[data-drill-customer]');
    if (cus) { event.preventDefault(); drillCustomer(cus.dataset.drillCustomer); }
  });

  window.reportsView = () => render();
})();
