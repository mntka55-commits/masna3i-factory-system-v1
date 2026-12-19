-- Three money writers were reachable by the anonymous key.
--
-- post_customer_collection_account and post_supplier_payment_account were
-- created without an explicit grant, so PostgreSQL's PUBLIC default left them
-- executable by anon. post_opening_balance carried an explicit PUBLIC grant.
-- Anyone holding the public anon key could call them without signing in.
--
-- Each one now runs for signed-in users only. The application calls all three
-- after login, so nothing in the app changes.

revoke all on function public.post_customer_collection_account(uuid, numeric, date, uuid, text, text) from public;
revoke all on function public.post_customer_collection_account(uuid, numeric, date, uuid, text, text) from anon;
grant execute on function public.post_customer_collection_account(uuid, numeric, date, uuid, text, text) to authenticated;

revoke all on function public.post_supplier_payment_account(uuid, numeric, date, uuid, text, text) from public;
revoke all on function public.post_supplier_payment_account(uuid, numeric, date, uuid, text, text) from anon;
grant execute on function public.post_supplier_payment_account(uuid, numeric, date, uuid, text, text) to authenticated;

revoke all on function public.post_opening_balance(opening_balance_kind, date, uuid, uuid, uuid, uuid, numeric, numeric, numeric, text, uuid) from public;
revoke all on function public.post_opening_balance(opening_balance_kind, date, uuid, uuid, uuid, uuid, numeric, numeric, numeric, text, uuid) from anon;
grant execute on function public.post_opening_balance(opening_balance_kind, date, uuid, uuid, uuid, uuid, numeric, numeric, numeric, text, uuid) to authenticated;
