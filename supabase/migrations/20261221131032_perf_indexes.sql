-- masna3i: performance indexes (approved 2026-12-21)
-- 8 recommendations -> 10 indexes (rec 6 and rec 7 each cover two FK columns)
create index if not exists idx_sale_lines_sale on public.sale_lines(sale_id);
create index if not exists idx_invoices_factory_date on public.invoices(factory_id, invoice_date);
create index if not exists idx_sale_ready_allocations_sale_line on public.sale_ready_allocations(sale_line_id);
create index if not exists idx_invoice_lines_model on public.invoice_lines(model_id);
create index if not exists idx_purchase_lines_invoice on public.purchase_lines(purchase_invoice_id);
create index if not exists idx_inventory_movements_cutting_op on public.inventory_movements(cutting_operation_id);
create index if not exists idx_inventory_movements_purchase_line on public.inventory_movements(purchase_line_id);
create index if not exists idx_cutting_inputs_operation on public.cutting_inputs(cutting_operation_id);
create index if not exists idx_cutting_input_allocations_input on public.cutting_input_allocations(cutting_input_id);
create index if not exists idx_expenses_account on public.expenses(account_id);
