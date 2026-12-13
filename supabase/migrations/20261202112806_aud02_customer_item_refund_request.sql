-- Exporté depuis la base en ligne (supabase_migrations.schema_migrations) le 2026-12-02.
-- Migration déjà appliquée en production mais absente du dépôt : ne pas la rejouer à la main.

-- AUD-02 — Demande de remboursement par article côté client.
--
-- Jusqu'ici le client ne pouvait saisir qu'un montant global
-- (request_refund). Il choisit désormais les articles et quantités ; le
-- montant est calculé par le serveur à partir du prix payé de chaque ligne,
-- jamais fourni par le client. Les lignes demandées sont conservées pour
-- préremplir la ventilation admin (set_refund_allocations), qui reste
-- l'unique source des écritures vendeur.

create table if not exists public.refund_request_items (
  id uuid primary key default gen_random_uuid(),
  refund_id uuid not null references public.refunds(id) on delete cascade,
  order_item_id uuid not null references public.order_items(id) on delete restrict,
  quantity integer not null check (quantity > 0),
  requested_amount numeric(14,2) not null
    check (requested_amount > 0 and requested_amount = trunc(requested_amount)),
  created_at timestamptz not null default now(),
  constraint refund_request_items_refund_item_key unique (refund_id, order_item_id)
);

create index if not exists idx_refund_request_items_order_item
  on public.refund_request_items(order_item_id);

alter table public.refund_request_items enable row level security;

revoke all on public.refund_request_items from public, anon, authenticated;

comment on table public.refund_request_items is
  'Articles et quantités demandés par le client. Indicatif pour l''admin : seules les refund_allocations validées produisent des écritures vendeur.';

create or replace function public.request_item_refund(
  p_order_id uuid,
  p_items jsonb,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_entry record;
  v_item public.order_items%rowtype;
  v_already integer;
  v_already_amount numeric(14,2);
  v_amount numeric(14,2);
  v_total numeric(14,2) := 0;
  v_refund_id uuid;
  v_lines jsonb := '[]'::jsonb;
  v_line jsonb;
begin
  if v_user is null then
    raise exception 'not_authenticated';
  end if;
  perform private.require_active_account();

  if p_order_id is null then
    raise exception 'order_required';
  end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array'
     or jsonb_array_length(p_items) = 0 or jsonb_array_length(p_items) > 50 then
    raise exception 'refund_items_required';
  end if;
  if p_reason is not null and char_length(p_reason) > 1000 then
    raise exception 'refund_reason_too_long';
  end if;

  -- Verrou de la commande : sérialise les demandes concurrentes du client.
  perform 1 from public.orders o
  where o.id = p_order_id and o.customer_id = v_user
  for update;
  if not found then
    raise exception 'not_authorized';
  end if;

  if (select count(distinct x.order_item_id) <> count(*)
      from jsonb_to_recordset(p_items) as x(order_item_id uuid, quantity integer)) then
    raise exception 'refund_item_duplicated';
  end if;

  for v_entry in
    select * from jsonb_to_recordset(p_items) as x(order_item_id uuid, quantity integer)
  loop
    if v_entry.order_item_id is null or v_entry.quantity is null or v_entry.quantity <= 0 then
      raise exception 'refund_item_quantity_required';
    end if;

    select oi.* into v_item
    from public.order_items oi
    join public.order_groups og on og.id = oi.order_group_id
    where oi.id = v_entry.order_item_id and og.order_id = p_order_id
    for update of oi;
    if not found then
      raise exception 'refund_item_not_in_order';
    end if;

    -- Quantité et montant déjà engagés : demandes client ou ventilations
    -- admin encore actives. Le maximum des deux évite de compter deux fois
    -- une demande qui a ensuite été ventilée.
    select
      greatest(coalesce(rq.qty, 0), coalesce(al.qty, 0))::integer,
      greatest(coalesce(rq.amount, 0), coalesce(al.amount, 0))
    into v_already, v_already_amount
    from (
      select sum(rri.quantity) as qty, sum(rri.requested_amount) as amount
      from public.refund_request_items rri
      join public.refunds r on r.id = rri.refund_id
      where rri.order_item_id = v_item.id
        and r.status not in ('REJECTED','CANCELLED')
    ) rq
    cross join (
      select sum(ra.quantity) as qty, sum(ra.customer_amount) as amount
      from public.refund_allocations ra
      join public.refunds r on r.id = ra.refund_id
      where ra.order_item_id = v_item.id
        and r.status not in ('REJECTED','CANCELLED')
    ) al;

    if v_already + v_entry.quantity > v_item.quantity then
      raise exception 'refund_quantity_exceeds_remaining';
    end if;

    -- Prorata cumulé arrondi au franc inférieur, moins ce qui est déjà
    -- demandé : la somme des demandes actives d'une ligne ne dépasse jamais
    -- son total et l'égale exactement quand toutes les unités sont rendues,
    -- même après le refus d'une demande intermédiaire.
    v_amount := trunc(v_item.total_price * (v_already + v_entry.quantity) / v_item.quantity)
      - v_already_amount;
    if v_amount <= 0 then
      raise exception 'refund_item_amount_invalid';
    end if;

    v_total := v_total + v_amount;
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'order_item_id', v_item.id, 'quantity', v_entry.quantity, 'amount', v_amount));
  end loop;

  -- request_refund applique les contrôles existants : paiement réussi,
  -- devise XOF, plafond cumulé du paiement, compte actif.
  v_refund_id := public.request_refund(p_order_id, v_total, nullif(trim(p_reason), ''));

  for v_line in select value from jsonb_array_elements(v_lines)
  loop
    insert into public.refund_request_items(refund_id, order_item_id, quantity, requested_amount)
    values (
      v_refund_id,
      (v_line->>'order_item_id')::uuid,
      (v_line->>'quantity')::integer,
      (v_line->>'amount')::numeric
    );
  end loop;

  return v_refund_id;
end;
$function$;

revoke all on function public.request_item_refund(uuid, jsonb, text) from public, anon;
grant execute on function public.request_item_refund(uuid, jsonb, text) to authenticated;

-- Lecture des articles demandés : client propriétaire ou administrateur.
create or replace function public.get_refund_request_items(p_refund_id uuid)
returns table (
  order_item_id uuid,
  quantity integer,
  requested_amount numeric
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null then
    raise exception 'not_authenticated';
  end if;
  if not private.is_admin() and not exists (
    select 1 from public.refunds r
    join public.orders o on o.id = r.order_id
    where r.id = p_refund_id and o.customer_id = auth.uid()
  ) then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  return query
  select rri.order_item_id, rri.quantity, rri.requested_amount
  from public.refund_request_items rri
  where rri.refund_id = p_refund_id
  order by rri.created_at, rri.id;
end;
$function$;

revoke all on function public.get_refund_request_items(uuid) from public, anon;
grant execute on function public.get_refund_request_items(uuid) to authenticated;
;
