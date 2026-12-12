-- Agents de surveillance (lecture seule). Aucun agent ne modifie de l'argent.
-- Les agents "finance" ne sont lisibles et lançables que par le propriétaire.

create table public.ai_agents (
  code text primary key,
  name text not null,
  description text not null,
  phase integer not null,
  finance boolean not null default false,
  sort integer not null
);
create table public.ai_agent_runs (
  id uuid primary key default gen_random_uuid(),
  agent_code text not null references public.ai_agents(code),
  status text not null check (status in ('OK','ALERT')),
  summary text not null,
  findings jsonb not null default '[]'::jsonb,
  finance boolean not null default false,
  run_by uuid,
  created_at timestamptz not null default now()
);
create index idx_ai_agent_runs_agent on public.ai_agent_runs(agent_code, created_at desc);
alter table public.ai_agents enable row level security;
alter table public.ai_agent_runs enable row level security;
revoke all on public.ai_agents, public.ai_agent_runs from anon, authenticated;

insert into public.ai_agents(code, name, description, phase, finance, sort) values
 ('ESCROW','Escrow et audit financier','Paiements, séquestre, reversements, doublons. Réservé au propriétaire.',1,true,1),
 ('SENTINELLE','Sentinelle technique','Notifications bloquées, stocks incohérents, livraisons coincées.',1,false,2),
 ('KYB','Vendeurs et conformité','Demandes en attente de validation : vendeurs, livreurs, entreprises.',2,false,3),
 ('CATALOGUE','Catalogue et modération','Prix anormaux, fiches incomplètes, produits suspects.',1,false,4),
 ('LOGISTIQUE','Logistique et groupage','Achats groupés échus, colis sans livreur, incidents de livraison.',3,false,5),
 ('LITIGES','Litiges et service client','Litiges ouverts depuis trop longtemps.',2,false,6),
 ('QA','Contrôle qualité','Tables sans protection, totaux de commande, fonctions essentielles.',3,false,7),
 ('ORCHESTRATEUR','Directeur des opérations','Lance les autres agents et résume la journée.',3,false,8);

create or replace function private.is_owner()
returns boolean language sql stable security definer
set search_path to ''
as $$
  select exists (
    select 1 from public.admin_users au
    join public.admin_roles r on r.id = au.admin_role_id
    join public.profiles p on p.id = au.user_id
    where au.user_id = auth.uid() and au.active = true
      and r.name = 'Propriétaire' and p.status = 'ACTIVE'::public.account_status
  );
$$;

-- Compte les lignes d'une requête constante (colonne id) et garde 5 exemples d'identifiants.
create or replace function private.agent_probe(p_title text, p_sql text)
returns jsonb language plpgsql security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare n bigint; s text[];
begin
  execute 'select count(*), (array_agg(id))[1:5] from (' || p_sql || ') q' into n, s;
  if coalesce(n, 0) = 0 then return '[]'::jsonb; end if;
  return jsonb_build_array(jsonb_build_object('title', p_title, 'count', n, 'samples', to_jsonb(coalesce(s, '{}'::text[]))));
end $function$;

create or replace function private.agent_eval(p_code text)
returns jsonb language plpgsql security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare f jsonb := '[]'::jsonb; v_orders bigint; v_revenue numeric;
begin
  if p_code = 'ESCROW' then
    f := f || private.agent_probe('Commandes payées sans paiement réussi',
      $q$select o.id::text id from public.orders o where o.status::text not in ('PENDING_PAYMENT','CANCELLED')
         and not exists (select 1 from public.payments p where p.order_id = o.id and p.status::text in ('SUCCEEDED','PARTIALLY_REFUNDED','REFUNDED'))$q$);
    f := f || private.agent_probe('Paiement réussi mais commande encore en attente de paiement',
      $q$select o.id::text id from public.orders o where o.status::text = 'PENDING_PAYMENT'
         and exists (select 1 from public.payments p where p.order_id = o.id and p.status::text = 'SUCCEEDED')$q$);
    f := f || private.agent_probe('Montant payé différent du total de la commande',
      $q$select o.id::text id from public.orders o join public.payments p on p.order_id = o.id and p.status::text = 'SUCCEEDED'
         where p.amount <> o.total$q$);
    f := f || private.agent_probe('Plusieurs paiements réussis pour une même commande',
      $q$select order_id::text id from public.payments where status::text = 'SUCCEEDED' group by order_id having count(*) > 1$q$);
    f := f || private.agent_probe('Écritures comptables déséquilibrées',
      $q$select journal_id::text id from public.ledger_entries group by journal_id having sum(debit) <> sum(credit)$q$);
    f := f || private.agent_probe('Reversements vendeur suspects (montant négatif ou référence en double)',
      $q$select id::text id from public.seller_payouts where amount <= 0
         or (provider_reference is not null and provider_reference in
             (select provider_reference from public.seller_payouts where provider_reference is not null group by 1 having count(*) > 1))$q$);
  elsif p_code = 'SENTINELLE' then
    f := f || private.agent_probe('Notifications push en échec répété',
      $q$select id::text id from public.notifications where push_attempts >= 3 and push_sent_at is null$q$);
    f := f || private.agent_probe('Stocks incohérents (négatif ou réservé > disponible)',
      $q$select product_id::text id from public.inventory where quantity < 0 or reserved_quantity < 0 or reserved_quantity > quantity$q$);
    f := f || private.agent_probe('Missions affectées non acceptées depuis plus de 30 minutes',
      $q$select id::text id from public.delivery_assignments where status::text = 'ASSIGNED' and assigned_at < now() - interval '30 minutes'$q$);
  elsif p_code = 'KYB' then
    f := f || private.agent_probe('Vendeurs en attente de vérification depuis plus de 48 h',
      $q$select id::text id from public.sellers where verification_status::text = 'PENDING' and updated_at < now() - interval '48 hours'$q$);
    f := f || private.agent_probe('Demandes de livreur en attente depuis plus de 48 h',
      $q$select user_id::text id from public.courier_applications where status = 'PENDING' and created_at < now() - interval '48 hours'$q$);
    f := f || private.agent_probe('Entreprises de livraison en attente depuis plus de 48 h',
      $q$select id::text id from public.delivery_companies where status = 'PENDING' and created_at < now() - interval '48 hours'$q$);
  elsif p_code = 'CATALOGUE' then
    f := f || private.agent_probe('Produits actifs avec un prix nul ou négatif',
      $q$select id::text id from public.products where status::text = 'ACTIVE' and price <= 0$q$);
    f := f || private.agent_probe('Produits actifs sans description',
      $q$select id::text id from public.products where status::text = 'ACTIVE' and coalesce(trim(description), '') = ''$q$);
    f := f || private.agent_probe('Prix barré inférieur au prix de vente',
      $q$select id::text id from public.products where compare_at_price is not null and compare_at_price < price$q$);
    f := f || private.agent_probe('Prix très inférieur à la médiane de la catégorie (erreur de saisie probable)',
      $q$select p.id::text id from public.products p join (
           select category_id, percentile_cont(0.5) within group (order by price) med, count(*) n
           from public.products where status::text = 'ACTIVE' and price > 0 group by category_id) m
         on m.category_id = p.category_id and m.n >= 5
         where p.status::text = 'ACTIVE' and p.price > 0 and p.price < m.med * 0.05$q$);
  elsif p_code = 'LOGISTIQUE' then
    f := f || private.agent_probe('Achats groupés échus et non clôturés',
      $q$select id::text id from public.group_buys where closed_at is null and ends_at < now()$q$);
    f := f || private.agent_probe('Colis prêts depuis plus de 3 h sans livreur',
      $q$select op.id::text id from public.order_packages op where op.status::text in ('CREATED','READY_FOR_PICKUP')
         and op.updated_at < now() - interval '3 hours'
         and exists (select 1 from public.order_groups og where og.id = op.order_group_id and og.status::text = 'READY_FOR_PICKUP')
         and not exists (select 1 from public.delivery_assignments da where da.package_id = op.id and da.status::text not in ('CANCELLED','DELIVERED'))$q$);
  elsif p_code = 'LITIGES' then
    f := f || private.agent_probe('Litiges non résolus depuis plus de 48 h',
      $q$select id::text id from public.disputes where resolved_at is null and created_at < now() - interval '48 hours'$q$);
  elsif p_code = 'QA' then
    f := f || private.agent_probe('Tables publiques sans protection par ligne (RLS)',
      $q$select tablename::text id from pg_tables where schemaname = 'public' and not rowsecurity$q$);
    f := f || private.agent_probe('Commandes dont le total ne correspond pas au calcul',
      $q$select id::text id from public.orders where total <> subtotal + delivery_fee - discount_total$q$);
    f := f || private.agent_probe('Fonctions essentielles manquantes',
      $q$select n id from unnest(array['checkout_cart','courier_claim_package','assign_package_to_courier','courier_available_packages','get_courier_assignments']) n
         where not exists (select 1 from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'public' and p.proname = n)$q$);
  end if;
  return jsonb_build_object(
    'status', case when jsonb_array_length(f) = 0 then 'OK' else 'ALERT' end,
    'summary', case when jsonb_array_length(f) = 0 then 'Aucune anomalie.'
                    else jsonb_array_length(f) || ' type(s) d''anomalie à vérifier.' end,
    'findings', f);
end $function$;

create or replace function public.admin_agents_overview()
returns table(code text, name text, description text, phase integer, finance boolean, locked boolean,
  last_status text, last_summary text, last_run_at timestamptz)
language plpgsql stable security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_owner boolean;
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required' using errcode = '42501'; end if;
  v_owner := private.is_owner();
  return query
  select a.code, a.name, a.description, a.phase, a.finance, (a.finance and not v_owner),
         case when a.finance and not v_owner then null else r.status end,
         case when a.finance and not v_owner then null else r.summary end,
         case when a.finance and not v_owner then null else r.created_at end
    from public.ai_agents a
    left join lateral (select x.status, x.summary, x.created_at from public.ai_agent_runs x
                        where x.agent_code = a.code order by x.created_at desc limit 1) r on true
   order by a.sort;
end $function$;

create or replace function public.admin_run_agent(p_code text)
returns jsonb language plpgsql security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare a public.ai_agents; v_owner boolean; r jsonb; c record; v_id uuid;
        v_all jsonb := '[]'::jsonb; v_alerts int := 0; v_orders bigint; v_revenue numeric;
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required' using errcode = '42501'; end if;
  v_owner := private.is_owner();
  select * into a from public.ai_agents where code = upper(coalesce(p_code, ''));
  if a.code is null then raise exception 'agent_not_found'; end if;
  if a.finance and not v_owner then raise exception 'owner_only' using errcode = '42501'; end if;

  if a.code = 'ORCHESTRATEUR' then
    for c in select code, name, finance from public.ai_agents where code <> 'ORCHESTRATEUR' order by sort loop
      if c.finance and not v_owner then continue; end if;
      r := private.agent_eval(c.code);
      insert into public.ai_agent_runs(agent_code, status, summary, findings, finance, run_by)
      values (c.code, r->>'status', r->>'summary', r->'findings', c.finance, (select auth.uid()));
      if r->>'status' = 'ALERT' then
        v_alerts := v_alerts + 1;
        v_all := v_all || jsonb_build_array(jsonb_build_object('title', c.name || ' : ' || (r->>'summary'),
                                                              'count', jsonb_array_length(r->'findings')));
      end if;
    end loop;
    select count(*) into v_orders from public.orders
     where created_at >= date_trunc('day', now() - interval '1 day') and created_at < date_trunc('day', now());
    v_all := v_all || jsonb_build_array(jsonb_build_object('title', 'Commandes de la veille', 'count', v_orders));
    if v_owner then
      select coalesce(sum(total), 0) into v_revenue from public.orders
       where status::text not in ('PENDING_PAYMENT','CANCELLED','REFUNDED')
         and created_at >= date_trunc('day', now() - interval '1 day') and created_at < date_trunc('day', now());
      v_all := v_all || jsonb_build_array(jsonb_build_object('title', 'Chiffre d''affaires de la veille (FCFA)', 'count', round(v_revenue)));
    end if;
    r := jsonb_build_object('status', case when v_alerts = 0 then 'OK' else 'ALERT' end,
      'summary', case when v_alerts = 0 then 'Rien à signaler.' else v_alerts || ' agent(s) signalent des points à vérifier.' end,
      'findings', v_all);
  else
    r := private.agent_eval(a.code);
  end if;

  insert into public.ai_agent_runs(agent_code, status, summary, findings, finance, run_by)
  values (a.code, r->>'status', r->>'summary', r->'findings', a.finance, (select auth.uid()))
  returning id into v_id;
  return r || jsonb_build_object('id', v_id, 'agent', a.code);
end $function$;

create or replace function public.admin_agent_runs(p_code text)
returns table(id uuid, status text, summary text, findings jsonb, created_at timestamptz)
language plpgsql stable security definer
set search_path to 'pg_catalog', 'public'
as $function$
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required' using errcode = '42501'; end if;
  return query
  select r.id, r.status, r.summary, r.findings, r.created_at
    from public.ai_agent_runs r
   where r.agent_code = upper(coalesce(p_code, '')) and (not r.finance or private.is_owner())
   order by r.created_at desc limit 10;
end $function$;

revoke all on function public.admin_agents_overview(), public.admin_run_agent(text), public.admin_agent_runs(text) from public, anon;
grant execute on function public.admin_agents_overview(), public.admin_run_agent(text), public.admin_agent_runs(text) to authenticated;
revoke all on function private.is_owner(), private.agent_probe(text,text), private.agent_eval(text) from public, anon, authenticated;
