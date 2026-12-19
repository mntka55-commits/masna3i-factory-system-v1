-- One write path per money document.
--
-- post_sale_and_invoice and post_clearance_sale_and_invoice were the original
-- writers. The v2 wrappers call them to add an external customer name. Both
-- generations were executable by authenticated, so the same invoice could be
-- posted two different ways. The cores move to the private schema, which the
-- API does not expose, and only the v2 wrappers stay callable.
--
-- post_customer_collection (allocation based) is closed the same way: the
-- application posts collections through post_customer_collection_account.
-- Nothing calls the old writer, so no grant is needed anywhere.
--
-- No function is dropped and no data changes.

alter function public.post_sale_and_invoice(text, date, jsonb, uuid, text)
  set schema private;
alter function private.post_sale_and_invoice(text, date, jsonb, uuid, text)
  rename to sale_and_invoice_core;

alter function public.post_clearance_sale_and_invoice(text, date, jsonb, uuid, text)
  set schema private;
alter function private.post_clearance_sale_and_invoice(text, date, jsonb, uuid, text)
  rename to clearance_sale_and_invoice_core;

-- The private schema is not one the API exposes, so a signed-in user cannot
-- reach these functions directly. The v2 wrappers are SECURITY INVOKER and
-- call the cores as the signed-in user, so they keep the execute grant.
revoke all on function private.sale_and_invoice_core(text, date, jsonb, uuid, text) from public;
revoke all on function private.sale_and_invoice_core(text, date, jsonb, uuid, text) from anon;
grant execute on function private.sale_and_invoice_core(text, date, jsonb, uuid, text) to authenticated;

revoke all on function private.clearance_sale_and_invoice_core(text, date, jsonb, uuid, text) from public;
revoke all on function private.clearance_sale_and_invoice_core(text, date, jsonb, uuid, text) from anon;
grant execute on function private.clearance_sale_and_invoice_core(text, date, jsonb, uuid, text) to authenticated;

revoke all on function public.post_customer_collection(uuid, numeric, date, uuid, jsonb, text, text) from authenticated;
revoke all on function public.post_customer_collection(uuid, numeric, date, uuid, jsonb, text, text) from public;
revoke all on function public.post_customer_collection(uuid, numeric, date, uuid, jsonb, text, text) from anon;

-- The two wrappers now call the private cores. Their bodies are unchanged
-- apart from the call target.

create or replace function public.post_sale_and_invoice_v2(
  p_invoice_number text, p_sale_date date, p_items jsonb,
  p_customer_id uuid default null, p_external_customer_name text default null,
  p_notes text default null
)
returns jsonb
language plpgsql
security invoker
set search_path to 'public'
as $function$
declare
  v_result jsonb;
  v_sale_id uuid;
  v_external_name text;
begin
  v_external_name := nullif(trim(p_external_customer_name), '');

  if p_customer_id is not null and v_external_name is not null then
    raise exception 'choose a registered customer or an external customer, not both';
  end if;

  if p_customer_id is null and v_external_name is null then
    -- anonymous/external sale is still allowed without a saved account name
    null;
  end if;

  v_result := private.sale_and_invoice_core(
    p_invoice_number,
    p_sale_date,
    p_items,
    p_customer_id,
    p_notes
  );

  v_sale_id := (v_result->>'sale_id')::uuid;

  if v_external_name is not null then
    update public.sales
    set external_customer_name = v_external_name
    where id = v_sale_id;
  end if;

  return v_result;
end;
$function$;

create or replace function public.post_clearance_sale_and_invoice_v2(
  p_invoice_number text, p_sale_date date, p_items jsonb,
  p_customer_id uuid default null, p_external_customer_name text default null,
  p_notes text default null
)
returns jsonb
language plpgsql
security invoker
set search_path to 'public'
as $function$
declare
  v_result jsonb;
  v_sale_id uuid;
  v_external_name text;
begin
  v_external_name := nullif(trim(p_external_customer_name), '');

  if p_customer_id is not null and v_external_name is not null then
    raise exception 'choose a registered customer or an external customer, not both';
  end if;

  v_result := private.clearance_sale_and_invoice_core(
    p_invoice_number,
    p_sale_date,
    p_items,
    p_customer_id,
    p_notes
  );

  v_sale_id := (v_result->>'sale_id')::uuid;

  if v_external_name is not null then
    update public.sales
    set external_customer_name = v_external_name
    where id = v_sale_id;
  end if;

  return v_result;
end;
$function$;

revoke all on function public.post_sale_and_invoice_v2(text, date, jsonb, uuid, text, text) from anon;
revoke all on function public.post_sale_and_invoice_v2(text, date, jsonb, uuid, text, text) from public;
grant execute on function public.post_sale_and_invoice_v2(text, date, jsonb, uuid, text, text) to authenticated;

revoke all on function public.post_clearance_sale_and_invoice_v2(text, date, jsonb, uuid, text, text) from anon;
revoke all on function public.post_clearance_sale_and_invoice_v2(text, date, jsonb, uuid, text, text) from public;
grant execute on function public.post_clearance_sale_and_invoice_v2(text, date, jsonb, uuid, text, text) to authenticated;
