-- الخصم على الفاتورة ينقّص الرصيد زي المرتجع بالظبط.
-- v_invoice_balances: outstanding_total = الإجمالي − المدفوع − المرتجع − الخصم
-- v_customer_account_balances: net_balance / amount_due / customer_credit تطرح الخصومات كذلك
-- v_sales_report و v_reporting_daily_financials لم يتغيرا: تقرير المبيعات يظل «قبل الخصم»،
-- وصافي الربح في الواجهة يطرح الخصومات مرة واحدة (gross_margin − مصروفات − خصومات).

create or replace view public.v_invoice_balances as
 SELECT i.id AS invoice_id,
    i.invoice_number,
    i.invoice_date,
    s.customer_id,
    COALESCE(sum(COALESCE(il.agreed_line_total, il.line_total)), 0::numeric)::numeric(16,2) AS invoice_total,
    COALESCE(( SELECT sum(ca.amount) AS sum
           FROM collection_allocations ca
          WHERE ca.invoice_id = i.id), 0::numeric)::numeric(16,2) AS collected_total,
    GREATEST(COALESCE(sum(COALESCE(il.agreed_line_total, il.line_total)), 0::numeric)
        - COALESCE(( SELECT sum(ca.amount) AS sum
           FROM collection_allocations ca
          WHERE ca.invoice_id = i.id), 0::numeric)
        - COALESCE(( SELECT sum(rl.financial_credit_amount) AS sum
           FROM return_lines rl
             JOIN returns r ON r.id = rl.return_id
          WHERE r.sale_id = i.sale_id), 0::numeric)
        - COALESCE(( SELECT sum(sd.amount) AS sum
           FROM sale_discounts sd
          WHERE sd.sale_id = i.sale_id), 0::numeric), 0::numeric)::numeric(16,2) AS outstanding_total,
    s.sale_kind,
    COALESCE(( SELECT sum(rl.financial_credit_amount) AS sum
           FROM return_lines rl
             JOIN returns r ON r.id = rl.return_id
          WHERE r.sale_id = i.sale_id), 0::numeric)::numeric(16,2) AS returned_credit_total
   FROM invoices i
     JOIN sales s ON s.id = i.sale_id
     LEFT JOIN invoice_lines il ON il.invoice_id = i.id
  GROUP BY i.id, i.invoice_number, i.invoice_date, s.customer_id, s.sale_kind, i.sale_id;

create or replace view public.v_customer_account_balances as
 WITH opening AS (
         SELECT ob.customer_id,
            COALESCE(sum(ob.amount), 0::numeric)::numeric(16,2) AS opening_receivable
           FROM opening_balances ob
          WHERE ob.kind = 'customer_receivable'::opening_balance_kind AND ob.customer_id IS NOT NULL
          GROUP BY ob.customer_id
        ), sales AS (
         SELECT vsr.customer_id,
            COALESCE(sum(vsr.sales_amount), 0::numeric)::numeric(16,2) AS billed_sales
           FROM v_sales_report vsr
          WHERE vsr.customer_id IS NOT NULL
          GROUP BY vsr.customer_id
        ), direct_collections AS (
         SELECT c_1.customer_id,
            COALESCE(sum(c_1.amount), 0::numeric)::numeric(16,2) AS collected
           FROM collections c_1
          WHERE c_1.customer_id IS NOT NULL
          GROUP BY c_1.customer_id
        ), legacy_collections AS (
         SELECT s_1.customer_id,
            COALESCE(sum(ca.amount), 0::numeric)::numeric(16,2) AS collected
           FROM collection_allocations ca
             JOIN collections c_1 ON c_1.id = ca.collection_id
             JOIN invoices i ON i.id = ca.invoice_id
             JOIN public.sales s_1 ON s_1.id = i.sale_id
          WHERE c_1.customer_id IS NULL AND s_1.customer_id IS NOT NULL
          GROUP BY s_1.customer_id
        ), returns AS (
         SELECT s_1.customer_id,
            COALESCE(sum(rl.financial_credit_amount), 0::numeric)::numeric(16,2) AS return_credits
           FROM return_lines rl
             JOIN public.returns r_1 ON r_1.id = rl.return_id
             JOIN public.sales s_1 ON s_1.id = r_1.sale_id
          WHERE s_1.customer_id IS NOT NULL
          GROUP BY s_1.customer_id
        ), discounts AS (
         SELECT s_1.customer_id,
            COALESCE(sum(sd.amount), 0::numeric)::numeric(16,2) AS discount_total
           FROM sale_discounts sd
             JOIN public.sales s_1 ON s_1.id = sd.sale_id
          WHERE s_1.customer_id IS NOT NULL
          GROUP BY s_1.customer_id
        )
 SELECT c.id AS customer_id,
    c.code,
    c.name,
    COALESCE(o.opening_receivable, 0::numeric)::numeric(16,2) AS opening_receivable,
    COALESCE(s.billed_sales, 0::numeric)::numeric(16,2) AS billed_sales,
    (COALESCE(dc.collected, 0::numeric) + COALESCE(lc.collected, 0::numeric))::numeric(16,2) AS collected,
    COALESCE(r.return_credits, 0::numeric)::numeric(16,2) AS return_credits,
    (COALESCE(o.opening_receivable, 0::numeric) + COALESCE(s.billed_sales, 0::numeric) - COALESCE(dc.collected, 0::numeric) - COALESCE(lc.collected, 0::numeric) - COALESCE(r.return_credits, 0::numeric) - COALESCE(ds.discount_total, 0::numeric))::numeric(16,2) AS net_balance,
    GREATEST(COALESCE(o.opening_receivable, 0::numeric) + COALESCE(s.billed_sales, 0::numeric) - COALESCE(dc.collected, 0::numeric) - COALESCE(lc.collected, 0::numeric) - COALESCE(r.return_credits, 0::numeric) - COALESCE(ds.discount_total, 0::numeric), 0::numeric)::numeric(16,2) AS amount_due,
    GREATEST(- (COALESCE(o.opening_receivable, 0::numeric) + COALESCE(s.billed_sales, 0::numeric) - COALESCE(dc.collected, 0::numeric) - COALESCE(lc.collected, 0::numeric) - COALESCE(r.return_credits, 0::numeric) - COALESCE(ds.discount_total, 0::numeric)), 0::numeric)::numeric(16,2) AS customer_credit
   FROM customers c
     LEFT JOIN opening o ON o.customer_id = c.id
     LEFT JOIN sales s ON s.customer_id = c.id
     LEFT JOIN direct_collections dc ON dc.customer_id = c.id
     LEFT JOIN legacy_collections lc ON lc.customer_id = c.id
     LEFT JOIN returns r ON r.customer_id = c.id
     LEFT JOIN discounts ds ON ds.customer_id = c.id;

grant select on public.v_invoice_balances to authenticated;
grant select on public.v_customer_account_balances to authenticated;
