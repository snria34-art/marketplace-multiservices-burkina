-- Comptabilité (CDC §552-558, §722) :
--  1. Règles de commission : globale, famille, catégorie, fournisseur, avec dates d'effet.
--  2. Grand livre interne immuable en partie double (débit = crédit par écriture).
--  3. Clôture automatique : à la fin de la fenêtre de retour, chaque sous-commande
--     livrée crédite le vendeur et prélève la commission, calculée au franc par
--     ligne (finalize_seller_group n'était jamais appelée : soldes vendeurs à zéro).
--  4. Rapprochement périodique et soldes calculés depuis les écritures.
--
-- Aucun taux n'est inventé : sans règle active, la commission vaut 0 %
-- et le rapprochement le signale à l'admin.

-- ─── 1. Règles de commission ────────────────────────────────────────────────
create table if not exists public.commission_rules (
  id uuid primary key default gen_random_uuid(),
  scope text not null check (scope in ('GLOBAL','CATEGORY_TYPE','CATEGORY','SELLER')),
  scope_id uuid,
  rate numeric(6,3) not null check (rate >= 0 and rate <= 100),
  starts_at timestamptz not null default now(),
  ends_at timestamptz,
  note text,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  check ((scope = 'GLOBAL') = (scope_id is null)),
  check (ends_at is null or ends_at > starts_at)
);
create index if not exists commission_rules_lookup_idx
  on public.commission_rules(scope, scope_id, starts_at desc);
create index if not exists commission_rules_created_by_idx
  on public.commission_rules(created_by);

alter table public.commission_rules enable row level security;
drop policy if exists commission_rules_admin_read on public.commission_rules;
create policy commission_rules_admin_read on public.commission_rules
  for select to authenticated using ((select private.is_admin()));
revoke insert, update, delete on public.commission_rules from anon, authenticated;

-- Taux applicable à une ligne : le plus précis l'emporte
-- (fournisseur > catégorie > famille > global), à la date donnée.
create or replace function private.commission_rate_for(
  p_seller_id uuid, p_category_id uuid, p_at timestamptz default now())
returns numeric
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce((
    select r.rate
    from public.commission_rules r
    left join public.categories c on c.id = p_category_id
    where r.starts_at <= p_at and (r.ends_at is null or r.ends_at > p_at)
      and (   (r.scope = 'SELLER' and r.scope_id = p_seller_id)
           or (r.scope = 'CATEGORY' and r.scope_id = p_category_id)
           or (r.scope = 'CATEGORY_TYPE' and r.scope_id = c.category_type_id)
           or  r.scope = 'GLOBAL')
    order by case r.scope when 'SELLER' then 1 when 'CATEGORY' then 2
                          when 'CATEGORY_TYPE' then 3 else 4 end,
             r.starts_at desc
    limit 1), 0);
$$;

-- Commission exacte d'une sous-commande : arrondie au franc par ligne, puis additionnée.
create or replace function private.commission_amount_for_group(p_order_group_id uuid)
returns numeric
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce(sum(round(oi.total_price
           * private.commission_rate_for(sh.seller_id, p.category_id, o.created_at) / 100, 0)), 0)
  from public.order_groups og
  join public.orders o on o.id = og.order_id
  join public.shops sh on sh.id = og.shop_id
  join public.order_items oi on oi.order_group_id = og.id
  left join public.products p on p.id = oi.product_id
  where og.id = p_order_group_id;
$$;

-- Crédit vendeur + commission d'une sous-commande livrée (même schéma d'écritures
-- que finalize_seller_group : vente brute, puis commission en négatif).
create or replace function private.finalize_group_with_rules(p_order_group_id uuid)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_group public.order_groups%rowtype;
  v_seller uuid;
  v_comm numeric;
  v_rate numeric;
begin
  select * into v_group from public.order_groups where id = p_order_group_id for update;
  if not found then raise exception 'order_group_not_found'; end if;
  if v_group.status <> 'DELIVERED' then raise exception 'group_not_delivered'; end if;

  select sh.seller_id into v_seller from public.shops sh where sh.id = v_group.shop_id;
  if v_seller is null then raise exception 'seller_not_found'; end if;

  v_comm := least(private.commission_amount_for_group(p_order_group_id), v_group.subtotal);
  v_rate := case when v_group.subtotal > 0 then round(v_comm / v_group.subtotal * 100, 6) else 0 end;

  insert into public.commissions(seller_id, order_group_id, rate, base_amount, commission_amount, currency, status)
  values (v_seller, p_order_group_id, v_rate, v_group.subtotal, v_comm, 'XOF', 'POSTED')
  on conflict (order_group_id) where order_group_id is not null do nothing;
  if not found then
    return false; -- déjà réglée
  end if;

  insert into public.seller_ledger(seller_id, order_group_id, entry_type, amount, currency, reference_id)
  values (v_seller, p_order_group_id, 'SALE', v_group.subtotal, 'XOF', p_order_group_id);
  if v_comm > 0 then
    insert into public.seller_ledger(seller_id, order_group_id, entry_type, amount, currency, reference_id)
    values (v_seller, p_order_group_id, 'COMMISSION', -v_comm, 'XOF', p_order_group_id);
  end if;
  return true;
end;
$$;

revoke all on function private.commission_amount_for_group(uuid) from public, anon, authenticated;
revoke all on function private.finalize_group_with_rules(uuid) from public, anon, authenticated;
revoke all on function private.commission_rate_for(uuid, uuid, timestamptz) from public, anon, authenticated;

-- Admin : créer une règle (code personnel exigé, trace dans admin_change_log si présente).
create or replace function public.admin_set_commission_rule(
  p_scope text, p_scope_id uuid, p_rate numeric,
  p_starts_at timestamptz default now(), p_note text default null)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_id uuid;
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'not_authorized' using errcode = '42501'; end if;
  perform private.require_recent_code();
  if p_note is null or length(trim(p_note)) < 3 then raise exception 'reason_required'; end if;

  -- La règle précédente du même périmètre s'arrête quand la nouvelle commence.
  update public.commission_rules
     set ends_at = coalesce(p_starts_at, now())
   where scope = p_scope and scope_id is not distinct from p_scope_id
     and (ends_at is null or ends_at > coalesce(p_starts_at, now()))
     and starts_at < coalesce(p_starts_at, now());

  insert into public.commission_rules(scope, scope_id, rate, starts_at, note, created_by)
  values (p_scope, p_scope_id, p_rate, coalesce(p_starts_at, now()), trim(p_note), (select auth.uid()))
  returning id into v_id;
  return v_id;
end;
$$;

revoke all on function public.admin_set_commission_rule(text, uuid, numeric, timestamptz, text) from public, anon;
grant execute on function public.admin_set_commission_rule(text, uuid, numeric, timestamptz, text) to authenticated;

-- ─── 2. Grand livre en partie double ────────────────────────────────────────
create table if not exists public.ledger_accounts (
  code text primary key,
  name text not null,
  kind text not null check (kind in ('ASSET','LIABILITY','REVENUE','EXPENSE'))
);

insert into public.ledger_accounts(code, name, kind) values
  ('PSP_CASH',             'Fonds chez les prestataires de paiement', 'ASSET'),
  ('CUSTOMER_FUNDS_HELD',  'Argent client en attente (commandes non clôturées)', 'LIABILITY'),
  ('SELLER_PAYABLE',       'Montant dû aux vendeurs', 'LIABILITY'),
  ('PAYOUTS_IN_TRANSIT',   'Versements vendeurs en cours', 'LIABILITY'),
  ('PLATFORM_COMMISSION',  'Commissions de la plateforme', 'REVENUE'),
  ('DELIVERY_FEES',        'Frais de livraison encaissés', 'LIABILITY'),
  ('PLATFORM_ADJUSTMENTS', 'Ajustements et pertes plateforme', 'EXPENSE')
on conflict (code) do nothing;

create table if not exists public.ledger_journals (
  id uuid primary key default gen_random_uuid(),
  event_type text not null,
  source_table text not null,
  source_id text not null,
  order_id uuid,
  order_group_id uuid,
  seller_id uuid,
  memo text,
  created_at timestamptz not null default now(),
  unique (source_table, source_id, event_type)
);

create table if not exists public.ledger_entries (
  id bigint generated always as identity primary key,
  journal_id uuid not null references public.ledger_journals(id),
  account_code text not null references public.ledger_accounts(code),
  seller_id uuid,
  debit numeric(14,2) not null default 0 check (debit >= 0),
  credit numeric(14,2) not null default 0 check (credit >= 0),
  currency text not null default 'XOF' check (currency = 'XOF'),
  created_at timestamptz not null default now(),
  check ((debit = 0) <> (credit = 0))
);
create index if not exists ledger_entries_journal_idx on public.ledger_entries(journal_id);
create index if not exists ledger_entries_account_idx on public.ledger_entries(account_code, seller_id);
create index if not exists ledger_journals_order_idx on public.ledger_journals(order_id);
create index if not exists ledger_journals_group_idx on public.ledger_journals(order_group_id);
create index if not exists ledger_journals_seller_idx on public.ledger_journals(seller_id);

alter table public.ledger_accounts enable row level security;
alter table public.ledger_journals enable row level security;
alter table public.ledger_entries enable row level security;
drop policy if exists ledger_accounts_admin_read on public.ledger_accounts;
create policy ledger_accounts_admin_read on public.ledger_accounts
  for select to authenticated using ((select private.is_admin()));
drop policy if exists ledger_journals_admin_read on public.ledger_journals;
create policy ledger_journals_admin_read on public.ledger_journals
  for select to authenticated using ((select private.is_admin()));
drop policy if exists ledger_entries_admin_read on public.ledger_entries;
create policy ledger_entries_admin_read on public.ledger_entries
  for select to authenticated using ((select private.is_admin()));
revoke insert, update, delete, truncate on public.ledger_accounts, public.ledger_journals, public.ledger_entries
  from anon, authenticated;

-- Immuable : aucune modification ni suppression, même par une fonction.
create or replace function private.ledger_immutable()
returns trigger language plpgsql set search_path = '' as $$
begin
  raise exception 'ledger_immutable' using hint = 'Corriger par une écriture de contrepassation.';
end $$;
drop trigger if exists ledger_entries_immutable on public.ledger_entries;
create trigger ledger_entries_immutable before update or delete on public.ledger_entries
  for each row execute function private.ledger_immutable();
drop trigger if exists ledger_journals_immutable on public.ledger_journals;
create trigger ledger_journals_immutable before update or delete on public.ledger_journals
  for each row execute function private.ledger_immutable();

-- Écriture équilibrée et idempotente.
-- p_lines : [{"account":"PSP_CASH","debit":1000}, {"account":"SELLER_PAYABLE","credit":1000,"seller_id":"…"}]
create or replace function private.post_journal(
  p_event_type text, p_source_table text, p_source_id text,
  p_lines jsonb, p_order_id uuid default null, p_order_group_id uuid default null,
  p_seller_id uuid default null, p_memo text default null)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_journal uuid;
  v_debit numeric := 0;
  v_credit numeric := 0;
  v_line jsonb;
begin
  for v_line in select value from jsonb_array_elements(p_lines) loop
    v_debit := v_debit + coalesce((v_line->>'debit')::numeric, 0);
    v_credit := v_credit + coalesce((v_line->>'credit')::numeric, 0);
  end loop;
  if v_debit <> v_credit then
    raise exception 'ledger_unbalanced: % <> %', v_debit, v_credit;
  end if;
  if v_debit = 0 then
    return null; -- rien à comptabiliser
  end if;

  insert into public.ledger_journals(event_type, source_table, source_id, order_id,
                                     order_group_id, seller_id, memo)
  values (p_event_type, p_source_table, p_source_id, p_order_id, p_order_group_id,
          p_seller_id, p_memo)
  on conflict (source_table, source_id, event_type) do nothing
  returning id into v_journal;

  if v_journal is null then
    return null; -- déjà comptabilisé
  end if;

  insert into public.ledger_entries(journal_id, account_code, seller_id, debit, credit)
  select v_journal, l->>'account', nullif(l->>'seller_id','')::uuid,
         coalesce((l->>'debit')::numeric, 0), coalesce((l->>'credit')::numeric, 0)
  from jsonb_array_elements(p_lines) l
  where coalesce((l->>'debit')::numeric, 0) + coalesce((l->>'credit')::numeric, 0) > 0;

  return v_journal;
end;
$$;
revoke all on function private.post_journal(text, text, text, jsonb, uuid, uuid, uuid, text) from public, anon, authenticated;

-- ─── 3. Alimentation automatique du grand livre ─────────────────────────────
-- a. Paiement confirmé : l'argent client entre chez le prestataire.
create or replace function private.ledger_on_payment()
returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.status = 'SUCCEEDED' and old.status is distinct from 'SUCCEEDED' then
    perform private.post_journal('PAYMENT_RECEIVED', 'payments', new.id::text,
      jsonb_build_array(
        jsonb_build_object('account','PSP_CASH','debit',new.amount),
        jsonb_build_object('account','CUSTOMER_FUNDS_HELD','credit',new.amount)),
      new.order_id, null, null, 'Paiement ' || coalesce(new.provider,''));
  end if;
  return null;
end $$;
drop trigger if exists trg_ledger_on_payment on public.payments;
create trigger trg_ledger_on_payment after update of status on public.payments
  for each row execute function private.ledger_on_payment();

-- b. Remboursement effectué : l'argent sort vers le client.
create or replace function private.ledger_on_refund()
returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.status = 'COMPLETED' and old.status is distinct from 'COMPLETED' then
    perform private.post_journal('REFUND_PAID', 'refunds', new.id::text,
      jsonb_build_array(
        jsonb_build_object('account','CUSTOMER_FUNDS_HELD','debit',new.amount),
        jsonb_build_object('account','PSP_CASH','credit',new.amount)),
      new.order_id, null, null, left(coalesce(new.reason,''), 200));
  end if;
  return null;
end $$;
drop trigger if exists trg_ledger_on_refund on public.refunds;
create trigger trg_ledger_on_refund after update of status on public.refunds
  for each row execute function private.ledger_on_refund();

-- c. Registre vendeur : chaque mouvement a sa contrepartie.
create or replace function private.ledger_on_seller_entry()
returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare
  v_abs numeric := abs(new.amount);
  v_other text;
  v_order uuid;
begin
  v_other := case new.entry_type
    when 'SALE' then 'CUSTOMER_FUNDS_HELD'
    when 'SALE_REVERSAL' then 'CUSTOMER_FUNDS_HELD'
    when 'REFUND' then 'CUSTOMER_FUNDS_HELD'
    when 'COMMISSION' then 'PLATFORM_COMMISSION'
    when 'COMMISSION_REVERSAL' then 'PLATFORM_COMMISSION'
    when 'PAYOUT' then 'PAYOUTS_IN_TRANSIT'
    when 'PAYOUT_REVERSAL' then 'PAYOUTS_IN_TRANSIT'
    else 'PLATFORM_ADJUSTMENTS' end;

  select og.order_id into v_order from public.order_groups og where og.id = new.order_group_id;

  -- Montant positif = le vendeur est crédité ; négatif = débité.
  perform private.post_journal('SELLER_' || new.entry_type, 'seller_ledger', new.id::text,
    case when new.amount > 0 then jsonb_build_array(
        jsonb_build_object('account', v_other, 'debit', v_abs),
        jsonb_build_object('account','SELLER_PAYABLE','credit', v_abs, 'seller_id', new.seller_id))
    else jsonb_build_array(
        jsonb_build_object('account','SELLER_PAYABLE','debit', v_abs, 'seller_id', new.seller_id),
        jsonb_build_object('account', v_other, 'credit', v_abs)) end,
    v_order, new.order_group_id, new.seller_id, new.entry_type);
  return null;
end $$;
drop trigger if exists trg_ledger_on_seller_entry on public.seller_ledger;
create trigger trg_ledger_on_seller_entry after insert on public.seller_ledger
  for each row execute function private.ledger_on_seller_entry();

-- d. Versement vendeur payé : l'argent quitte le prestataire.
create or replace function private.ledger_on_payout()
returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.status = 'PAID' and old.status is distinct from 'PAID' then
    perform private.post_journal('PAYOUT_PAID', 'seller_payouts', new.id::text,
      jsonb_build_array(
        jsonb_build_object('account','PAYOUTS_IN_TRANSIT','debit',new.amount),
        jsonb_build_object('account','PSP_CASH','credit',new.amount)),
      null, null, new.seller_id, 'Versement ' || coalesce(new.provider,''));
  end if;
  return null;
end $$;
drop trigger if exists trg_ledger_on_payout on public.seller_payouts;
create trigger trg_ledger_on_payout after update of status on public.seller_payouts
  for each row execute function private.ledger_on_payout();

revoke all on function private.ledger_on_payment(), private.ledger_on_refund(),
  private.ledger_on_seller_entry(), private.ledger_on_payout(), private.ledger_immutable()
  from public, anon, authenticated;

-- ─── 4. Clôture des commandes : crédit vendeur, commission, frais de livraison ──
create or replace function private.settle_order(p_order_id uuid)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_order public.orders%rowtype;
  v_group record;
  v_count integer := 0;
begin
  select * into v_order from public.orders where id = p_order_id for update;
  if not found or v_order.completed_at is null then
    return 0;
  end if;

  for v_group in
    select og.id from public.order_groups og
    where og.order_id = p_order_id and og.status = 'DELIVERED'
      and not exists (select 1 from public.commissions c where c.order_group_id = og.id)
  loop
    perform private.finalize_group_with_rules(v_group.id);
    v_count := v_count + 1;
  end loop;

  -- Les frais de livraison payés par le client sortent des fonds en attente.
  if coalesce(v_order.delivery_fee, 0) > 0 then
    perform private.post_journal('DELIVERY_FEE_EARNED', 'orders', p_order_id::text,
      jsonb_build_array(
        jsonb_build_object('account','CUSTOMER_FUNDS_HELD','debit', v_order.delivery_fee),
        jsonb_build_object('account','DELIVERY_FEES','credit', v_order.delivery_fee)),
      p_order_id, null, null, 'Frais de livraison');
  end if;
  return v_count;
end;
$$;
revoke all on function private.settle_order(uuid) from public, anon, authenticated;

create or replace function private.settle_on_order_completed()
returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.completed_at is not null and old.completed_at is null then
    perform private.settle_order(new.id);
  end if;
  return null;
end $$;
revoke all on function private.settle_on_order_completed() from public, anon, authenticated;
drop trigger if exists trg_settle_on_order_completed on public.orders;
create trigger trg_settle_on_order_completed after update of completed_at on public.orders
  for each row execute function private.settle_on_order_completed();

-- Rattrapage : commandes clôturées mais pas encore réglées (sécurité si un appel a échoué).
create or replace function private.settle_pending_orders()
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_order record;
  v_total integer := 0;
begin
  for v_order in
    select distinct o.id from public.orders o
    join public.order_groups og on og.order_id = o.id and og.status = 'DELIVERED'
    where o.completed_at is not null
      and not exists (select 1 from public.commissions c where c.order_group_id = og.id)
    limit 500
  loop
    v_total := v_total + private.settle_order(v_order.id);
  end loop;
  return v_total;
end;
$$;
revoke all on function private.settle_pending_orders() from public, anon, authenticated;

-- ─── 5. Rapprochement ───────────────────────────────────────────────────────
create table if not exists public.reconciliation_runs (
  id uuid primary key default gen_random_uuid(),
  started_at timestamptz not null default now(),
  ok boolean not null,
  issues jsonb not null default '[]'::jsonb,
  totals jsonb not null default '{}'::jsonb
);
alter table public.reconciliation_runs enable row level security;
drop policy if exists reconciliation_runs_admin_read on public.reconciliation_runs;
create policy reconciliation_runs_admin_read on public.reconciliation_runs
  for select to authenticated using ((select private.is_admin()));
revoke insert, update, delete on public.reconciliation_runs from anon, authenticated;

create or replace function private.run_reconciliation()
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_issues jsonb := '[]'::jsonb;
  v_totals jsonb;
  v_id uuid;
  r record;
begin
  -- Écritures déséquilibrées (ne devrait jamais arriver).
  for r in
    select journal_id, sum(debit) d, sum(credit) c from public.ledger_entries
    group by journal_id having sum(debit) <> sum(credit) limit 50
  loop
    v_issues := v_issues || jsonb_build_object('type','journal_desequilibre','journal_id',r.journal_id,'debit',r.d,'credit',r.c);
  end loop;

  -- Registre vendeur et grand livre doivent donner le même solde.
  for r in
    with sl as (select seller_id, sum(amount) s from public.seller_ledger group by seller_id),
         gl as (select seller_id, sum(credit - debit) s from public.ledger_entries
                where account_code = 'SELLER_PAYABLE' group by seller_id)
    select coalesce(sl.seller_id, gl.seller_id) seller_id, coalesce(sl.s,0) registre, coalesce(gl.s,0) grand_livre
    from sl full join gl on gl.seller_id = sl.seller_id
    where coalesce(sl.s,0) <> coalesce(gl.s,0) limit 50
  loop
    v_issues := v_issues || jsonb_build_object('type','solde_vendeur_ecart','seller_id',r.seller_id,
                                               'registre',r.registre,'grand_livre',r.grand_livre);
  end loop;

  -- Paiements réussis sans écriture.
  for r in
    select p.id from public.payments p
    where p.status = 'SUCCEEDED'
      and not exists (select 1 from public.ledger_journals j
                      where j.source_table = 'payments' and j.source_id = p.id::text)
    limit 50
  loop
    v_issues := v_issues || jsonb_build_object('type','paiement_non_comptabilise','payment_id',r.id);
  end loop;

  -- Commande clôturée dont l'argent client n'est pas soldé.
  for r in
    select j.order_id, sum(e.credit - e.debit) reste
    from public.ledger_entries e join public.ledger_journals j on j.id = e.journal_id
    join public.orders o on o.id = j.order_id
    where e.account_code = 'CUSTOMER_FUNDS_HELD' and o.completed_at is not null
    group by j.order_id having sum(e.credit - e.debit) <> 0 limit 50
  loop
    v_issues := v_issues || jsonb_build_object('type','fonds_client_non_soldes','order_id',r.order_id,'reste',r.reste);
  end loop;

  -- Aucune règle de commission active.
  if not exists (select 1 from public.commission_rules where scope = 'GLOBAL'
                 and starts_at <= now() and (ends_at is null or ends_at > now())) then
    v_issues := v_issues || jsonb_build_object('type','commission_globale_absente',
      'message','Aucun taux de commission global : les ventes sont réglées à 0 %.');
  end if;

  select jsonb_object_agg(account_code, solde) into v_totals
  from (select account_code, sum(debit - credit) solde from public.ledger_entries group by account_code) t;

  insert into public.reconciliation_runs(ok, issues, totals)
  values (jsonb_array_length(v_issues) = 0, v_issues, coalesce(v_totals, '{}'::jsonb))
  returning id into v_id;
  return v_id;
end;
$$;
revoke all on function private.run_reconciliation() from public, anon, authenticated;

-- Admin : lancer un rapprochement maintenant et lire les soldes.
create or replace function public.admin_run_reconciliation()
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare v_id uuid;
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'not_authorized' using errcode = '42501'; end if;
  perform private.settle_pending_orders();
  v_id := private.run_reconciliation();
  return (select to_jsonb(r) from public.reconciliation_runs r where r.id = v_id);
end;
$$;
revoke all on function public.admin_run_reconciliation() from public, anon;
grant execute on function public.admin_run_reconciliation() to authenticated;

create or replace function public.admin_ledger_balances()
returns table (account_code text, account_name text, kind text, debit numeric, credit numeric, balance numeric)
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'not_authorized' using errcode = '42501'; end if;
  return query
    select a.code, a.name, a.kind, coalesce(sum(e.debit),0), coalesce(sum(e.credit),0),
           case when a.kind in ('ASSET','EXPENSE') then coalesce(sum(e.debit - e.credit),0)
                else coalesce(sum(e.credit - e.debit),0) end
    from public.ledger_accounts a
    left join public.ledger_entries e on e.account_code = a.code
    group by a.code, a.name, a.kind
    order by a.code;
end;
$$;
revoke all on function public.admin_ledger_balances() from public, anon;
grant execute on function public.admin_ledger_balances() to authenticated;

-- Vendeur : soldes calculés depuis les écritures (CDC §558).
create or replace function public.my_seller_balance()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_seller uuid := private.owned_seller_id((select auth.uid()));
begin
  perform private.require_active_account();
  if v_seller is null then raise exception 'seller_required'; end if;
  return jsonb_build_object(
    'available', (select coalesce(sum(amount),0) from public.seller_ledger where seller_id = v_seller),
    'gross_sales', (select coalesce(sum(amount),0) from public.seller_ledger
                    where seller_id = v_seller and entry_type in ('SALE','SALE_REVERSAL')),
    'commissions', (select coalesce(-sum(amount),0) from public.seller_ledger
                    where seller_id = v_seller and entry_type in ('COMMISSION','COMMISSION_REVERSAL')),
    'refunds', (select coalesce(-sum(amount),0) from public.seller_ledger
                where seller_id = v_seller and entry_type = 'REFUND'),
    'paid_out', (select coalesce(-sum(amount),0) from public.seller_ledger
                 where seller_id = v_seller and entry_type in ('PAYOUT','PAYOUT_REVERSAL')),
    -- En attente : commandes payées, pas encore clôturées (fenêtre de retour en cours).
    'pending', (select coalesce(sum(og.subtotal),0)
                from public.order_groups og
                join public.shops sh on sh.id = og.shop_id and sh.seller_id = v_seller
                join public.orders o on o.id = og.order_id
                where og.status in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP','IN_TRANSIT','DELIVERED')
                  and o.completed_at is null),
    'currency', 'XOF');
end;
$$;
revoke all on function public.my_seller_balance() from public, anon;
grant execute on function public.my_seller_balance() to authenticated;

-- Tâches planifiées : rattrapage des clôtures (15 min) et rapprochement (chaque nuit 02:10).
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    if exists (select 1 from cron.job where jobname = 'settle-completed-orders') then
      perform cron.unschedule('settle-completed-orders');
    end if;
    perform cron.schedule('settle-completed-orders', '*/15 * * * *',
                          'select private.settle_pending_orders();');
    if exists (select 1 from cron.job where jobname = 'nightly-reconciliation') then
      perform cron.unschedule('nightly-reconciliation');
    end if;
    perform cron.schedule('nightly-reconciliation', '10 2 * * *',
                          'select private.run_reconciliation();');
  end if;
end;
$$;

-- CDC « Regroupage : cible 4 » : objectif par défaut d'un achat groupé.
alter table public.products alter column group_target set default 4;
