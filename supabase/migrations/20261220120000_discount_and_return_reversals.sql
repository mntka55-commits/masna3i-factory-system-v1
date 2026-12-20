-- مستندات عكس الخصم والمرتجع: الأصل ما بيتعدلش ولا بيتمسح، والعكس مستند مستقل برقم وسبب.
-- عكس الخصم: مستحق الفاتورة يزيد بقيمة الخصم، مفيش أي حركة مخزون.
-- عكس المرتجع: مستحق الفاتورة يزيد بقيمة المرتجع، والقطع اللي رجعت للمخزون تخرج تاني (fail-closed).

create table if not exists public.sale_discount_reversals (
  id uuid primary key default gen_random_uuid(),
  factory_id uuid not null references public.factories(id) on delete cascade,
  document_number text not null,
  discount_id uuid not null references public.sale_discounts(id),
  reversal_date date not null,
  amount numeric(16,2) not null check (amount > 0),
  reason text not null check (length(btrim(reason)) >= 3),
  created_at timestamptz not null default now(),
  constraint sale_discount_reversals_number_unique unique (document_number),
  constraint sale_discount_reversals_discount_unique unique (discount_id)
);

create table if not exists public.sale_return_reversals (
  id uuid primary key default gen_random_uuid(),
  factory_id uuid not null references public.factories(id) on delete cascade,
  document_number text not null,
  return_id uuid not null references public.returns(id),
  reversal_date date not null,
  amount numeric(16,2) not null check (amount > 0),
  reason text not null check (length(btrim(reason)) >= 3),
  created_at timestamptz not null default now(),
  constraint sale_return_reversals_number_unique unique (document_number),
  constraint sale_return_reversals_return_unique unique (return_id)
);

drop trigger if exists set_factory_scope on public.sale_discount_reversals;
create trigger set_factory_scope before insert on public.sale_discount_reversals for each row execute function private.set_factory_scope();
drop trigger if exists lock_document_mutation on public.sale_discount_reversals;
create trigger lock_document_mutation before update or delete on public.sale_discount_reversals for each row execute function private.block_committed_document_change();

drop trigger if exists set_factory_scope on public.sale_return_reversals;
create trigger set_factory_scope before insert on public.sale_return_reversals for each row execute function private.set_factory_scope();
drop trigger if exists lock_document_mutation on public.sale_return_reversals;
create trigger lock_document_mutation before update or delete on public.sale_return_reversals for each row execute function private.block_committed_document_change();

alter table public.sale_discount_reversals enable row level security;
alter table public.sale_return_reversals enable row level security;

drop policy if exists sale_discount_reversals_read on public.sale_discount_reversals;
create policy sale_discount_reversals_read on public.sale_discount_reversals for select to authenticated using (private.is_factory_member(factory_id));
drop policy if exists sale_return_reversals_read on public.sale_return_reversals;
create policy sale_return_reversals_read on public.sale_return_reversals for select to authenticated using (private.is_factory_member(factory_id));

grant select on public.sale_discount_reversals to authenticated;
grant select on public.sale_return_reversals to authenticated;

create or replace function public.post_sale_discount_reversal(
  p_discount_id uuid,
  p_document_number text,
  p_reason text,
  p_reversal_date date default null
) returns uuid
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_number text;
  v_reason text;
  v_discount record;
  v_id uuid;
  v_date date;
begin
  v_number := nullif(btrim(coalesce(p_document_number, '')), '');
  if v_number is null then raise exception 'رقم مستند العكس مطلوب'; end if;
  v_reason := nullif(btrim(coalesce(p_reason, '')), '');
  if v_reason is null or length(v_reason) < 3 then raise exception 'سبب العكس مطلوب (٣ حروف على الأقل)'; end if;
  if p_discount_id is null then raise exception 'الخصم المطلوب عكسه غير محدد'; end if;

  select d.id, d.sale_id, d.amount, d.factory_id into v_discount
  from public.sale_discounts d where d.id = p_discount_id for update;
  if not found then raise exception 'مستند الخصم غير موجود'; end if;

  if exists (select 1 from public.sale_discount_reversals r where r.discount_id = p_discount_id) then
    raise exception 'الخصم ده اتعمله عكس قبل كده';
  end if;

  v_date := coalesce(p_reversal_date, current_date);

  insert into public.sale_discount_reversals(document_number, discount_id, reversal_date, amount, reason, factory_id)
  values (v_number, p_discount_id, v_date, v_discount.amount, v_reason, v_discount.factory_id)
  returning id into v_id;

  return v_id;
exception
  when unique_violation then
    raise exception 'رقم المستند % مستخدم قبل كده', p_document_number;
end;
$$;

create or replace function public.post_sale_return_reversal(
  p_return_id uuid,
  p_document_number text,
  p_reason text,
  p_reversal_date date default null
) returns uuid
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_number text;
  v_reason text;
  v_return record;
  v_id uuid;
  v_date date;
  v_total numeric(16,2) := 0;
  v_line record;
  v_lot record;
  v_available integer;
  v_left integer;
  v_take integer;
begin
  v_number := nullif(btrim(coalesce(p_document_number, '')), '');
  if v_number is null then raise exception 'رقم مستند العكس مطلوب'; end if;
  v_reason := nullif(btrim(coalesce(p_reason, '')), '');
  if v_reason is null or length(v_reason) < 3 then raise exception 'سبب العكس مطلوب (٣ حروف على الأقل)'; end if;
  if p_return_id is null then raise exception 'المرتجع المطلوب عكسه غير محدد'; end if;

  select r.id, r.sale_id, r.factory_id, r.return_number into v_return
  from public.returns r where r.id = p_return_id for update;
  if not found then raise exception 'مستند المرتجع غير موجود'; end if;

  if exists (select 1 from public.sale_return_reversals rr where rr.return_id = p_return_id) then
    raise exception 'المرتجع ده اتعمله عكس قبل كده';
  end if;

  select coalesce(sum(rl.financial_credit_amount), 0) into v_total
  from public.return_lines rl where rl.return_id = p_return_id;

  if v_total <= 0 then
    raise exception 'المرتجع ده مفيش عليه قيمة مالية تتعكس';
  end if;

  -- fail-closed: القطع لازم تكون لسه موجودة في المخزون، وإلا نرفض
  for v_line in
    select rl.id, rl.quantity, rl.outcome
    from public.return_lines rl
    where rl.return_id = p_return_id
    order by rl.created_at, rl.id
  loop
    if v_line.outcome = 'good_ready' then
      select coalesce(sum(l.remaining_pieces), 0) into v_available
      from public.ready_lots l where l.source_return_line_id = v_line.id;
      if v_available < v_line.quantity then
        raise exception 'مش ممكن عكس المرتجع: % قطعة من اللي رجعت اتصرفوا أو اتحركوا بعد كده (المتاح في المخزون % فقط)', v_line.quantity, v_available;
      end if;
    else
      select coalesce(sum(dl.remaining_pieces), 0) into v_available
      from public.return_damage_lots dl where dl.return_line_id = v_line.id;
      if v_available < v_line.quantity then
        raise exception 'مش ممكن عكس المرتجع: % قطعة من التالف اتحركت بعد كده (المتاح % فقط)', v_line.quantity, v_available;
      end if;
    end if;
  end loop;

  -- خروج القطع من المخزون تاني
  for v_line in
    select rl.id, rl.quantity, rl.outcome
    from public.return_lines rl
    where rl.return_id = p_return_id
    order by rl.created_at, rl.id
  loop
    v_left := v_line.quantity;
    if v_line.outcome = 'good_ready' then
      for v_lot in
        select l.id, l.remaining_pieces from public.ready_lots l
        where l.source_return_line_id = v_line.id and l.remaining_pieces > 0
        order by l.created_at, l.id for update
      loop
        exit when v_left <= 0;
        v_take := least(v_left, v_lot.remaining_pieces);
        update public.ready_lots set remaining_pieces = remaining_pieces - v_take where id = v_lot.id;
        v_left := v_left - v_take;
      end loop;
    else
      for v_lot in
        select dl.id, dl.remaining_pieces from public.return_damage_lots dl
        where dl.return_line_id = v_line.id and dl.remaining_pieces > 0
        order by dl.id for update
      loop
        exit when v_left <= 0;
        v_take := least(v_left, v_lot.remaining_pieces);
        update public.return_damage_lots set remaining_pieces = remaining_pieces - v_take where id = v_lot.id;
        v_left := v_left - v_take;
      end loop;
    end if;
    if v_left > 0 then
      raise exception 'مش ممكن عكس المرتجع: % قطعة مش موجودة في المخزون', v_left;
    end if;
  end loop;

  v_date := coalesce(p_reversal_date, current_date);

  insert into public.sale_return_reversals(document_number, return_id, reversal_date, amount, reason, factory_id)
  values (v_number, p_return_id, v_date, v_total, v_reason, v_return.factory_id)
  returning id into v_id;

  return v_id;
exception
  when unique_violation then
    raise exception 'رقم المستند % مستخدم قبل كده', p_document_number;
end;
$$;

grant execute on function public.post_sale_discount_reversal(uuid, text, text, date) to authenticated;
grant execute on function public.post_sale_return_reversal(uuid, text, text, date) to authenticated;
