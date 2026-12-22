-- Agent « Escrow et audit financier » : une commande payée à la livraison
-- (paiement CASH_ON_DELIVERY encore PROCESSING) n'est pas une « commande payée
-- sans paiement réussi » : l'argent est encaissé par le livreur à la remise.
-- Elle est signalée à part seulement si elle attend depuis plus de 7 jours.
-- Le reste de la fonction est identique à la version en ligne du 22/12/2026.

CREATE OR REPLACE FUNCTION private.agent_eval(p_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare f jsonb := '[]'::jsonb; v_orders bigint; v_revenue numeric;
begin
  if p_code = 'ESCROW' then
    f := f || private.agent_probe('Commandes payées sans paiement réussi',
      $q$select o.id::text id from public.orders o where o.status::text not in ('PENDING_PAYMENT','CANCELLED')
         and not exists (select 1 from public.payments p where p.order_id = o.id and p.status::text in ('SUCCEEDED','PARTIALLY_REFUNDED','REFUNDED'))
         and not exists (select 1 from public.payments p where p.order_id = o.id
                           and p.provider::text = 'CASH_ON_DELIVERY' and p.status::text = 'PROCESSING')$q$);
    f := f || private.agent_probe('Paiements à la livraison non encaissés depuis plus de 7 jours',
      $q$select o.id::text id from public.orders o
         join public.payments p on p.order_id = o.id
          and p.provider::text = 'CASH_ON_DELIVERY' and p.status::text = 'PROCESSING'
         where o.status::text not in ('CANCELLED','DELIVERED','REFUNDED')
           and o.created_at < now() - interval '7 days'$q$);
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
      $q$select tablename::text id from pg_tables where schemaname = 'public' and not rowsecurity and tablename <> 'spatial_ref_sys'$q$);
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
