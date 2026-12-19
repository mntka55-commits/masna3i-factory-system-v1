-- Customer returns are removed from V1 by the owner's decision on 2026-12-18.
--
-- The screen, its route and its navigation entry are gone from the application.
-- This migration closes the database side by revoking EXECUTE on the customer
-- return writers, so nothing can post a return even from a cached page or a
-- direct RPC call.
--
-- What is deliberately NOT done here:
--   * No function is dropped, no table, row or column is deleted. The return
--     tables and their data stay exactly where they are, unused. Removing
--     database objects is a separate later step, with a backup.
--   * post_supplier_return is NOT touched. It is the purchase-side return used
--     by the Suppliers screen, which is still in use and outside this decision.
--
-- Privilege note: PostgreSQL grants EXECUTE to PUBLIC by default, so revoking
-- from PUBLIC is what actually closes the door; revoking from authenticated
-- removes the explicit grant on top of it.

revoke all on function public.post_return(text, uuid, date, jsonb, text) from authenticated;
revoke all on function public.post_return(text, uuid, date, jsonb, text) from public;
revoke all on function public.post_return(text, uuid, date, jsonb, text) from anon;

revoke all on function public.post_return_repair_to_ready(uuid, integer) from authenticated;
revoke all on function public.post_return_repair_to_ready(uuid, integer) from public;
revoke all on function public.post_return_repair_to_ready(uuid, integer) from anon;

revoke all on function public.post_return_redelivery(text, date, uuid, integer, numeric, text) from authenticated;
revoke all on function public.post_return_redelivery(text, date, uuid, integer, numeric, text) from public;
revoke all on function public.post_return_redelivery(text, date, uuid, integer, numeric, text) from anon;

-- 2026-12-19: the owner extended the decision to the purchase side. There is no
-- returns screen at all, so the supplier return writer is closed too. Same
-- discipline: nothing is dropped, the supplier return tables and their data
-- stay in place, unused.
revoke all on function public.post_supplier_return(text, uuid, date, jsonb, text) from authenticated;
revoke all on function public.post_supplier_return(text, uuid, date, jsonb, text) from public;
revoke all on function public.post_supplier_return(text, uuid, date, jsonb, text) from anon;
