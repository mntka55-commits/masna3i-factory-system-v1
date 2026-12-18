# Customer returns removed from V1 — 2026-12-18

Owner decision, confirmed 18 December 2026: customer returns are removed from
the system, not hidden. This records what was removed, what was deliberately
kept, and how it was verified.

## Removed
- `returns` is gone from the navigation, from the navigation groups and from the
  route registry in `app.js`. It is not behind a flag; there is no route.
- `index.html` no longer loads `returns_v1.js`. The file is kept with a
  retirement banner so nobody re-wires it by mistake.
- The customer summary in the account statement no longer shows the return
  credit line, and two screens no longer promise returns in their copy.
- `supabase/migrations/20261218230000_remove_customer_returns_v1.sql` revokes
  EXECUTE on `post_return`, `post_return_repair_to_ready` and
  `post_return_redelivery` from `authenticated`, `public` and `anon`.

## Deliberately kept
- No function is dropped. No table, row or column is deleted. The return tables
  and their data stay unused; removing objects is a later step with a backup.
- `post_supplier_return` keeps its grant. It is the purchase-side return behind
  the Suppliers screen, which is still in use and outside this decision. Worth
  an explicit owner confirmation before anything touches it.
- Printed invoice and account statement keep the `return_redelivery` and
  `مرتجع شراء` labels. Historical rows of those kinds would still print
  correctly, and the purchase-side label is live.

## Effect on existing figures
Every return table is empty: `returns`, `return_lines`, `return_damage_lots`,
`supplier_returns` and `sales` of kind `return_redelivery` all hold 0 rows.

Several views still reference returns in their formulas and are left untouched:
`v_customer_account_balances` and `v_customer_account_statement` (customer
credit side), `v_reporting_daily_financials` (subtracts return credits from
gross sales and adds returned COGS back into net COGS), `v_invoice_balances`,
`v_reporting_data_quality`, plus the return-specific reports
`v_returns_report`, `v_return_cogs`, `v_return_damage_balances` and the
supplier-side `v_supplier_account_balances`, `v_supplier_account_statement`,
`v_purchase_balances`, `v_supplier_returns_report`.

Because every return term is zero, no figure changes today. The revoke is what
keeps them at zero.

## Verification
- `node tests/returns_removed_test.mjs` — source check: no returns nav entry, no
  returns id in a navigation group, no returns route, `index.html` does not load
  `returns_v1.js`, and the purchase-side supplier returns module is still
  loaded. ALL CHECKS PASSED.
- `supabase/tests/returns_removed_test.sql` — run with the migration in one
  transaction that ended in ROLLBACK: `authenticated` cannot execute any of the
  three customer return writers, a real call as `authenticated` is refused with
  `insufficient_privilege`, and `post_supplier_return` keeps its grant.
  ALL CHECKS PASSED.

## Ordering
The revoke is applied together with the merge, not before it, so there is no
window where the deployed screen still offers a return button that the database
would refuse.
