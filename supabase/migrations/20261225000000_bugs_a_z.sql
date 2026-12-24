-- Corrections de la revue complète des bugs (24-25 déc. 2026).
-- Chaque point est petit et ne change que ce qui est cassé.

-- Remplace un morceau de texte dans une fonction existante, et s'arrête si le
-- morceau n'est plus là (la fonction a changé : il faut relire la correction).
create or replace function private.patch_function_text(p_fn regprocedure, p_old text, p_new text)
returns void language plpgsql set search_path = '' as $$
declare v_def text := pg_catalog.pg_get_functiondef(p_fn);
begin
  if pg_catalog.strpos(v_def, p_old) = 0 then
    raise exception 'patch_function_text: texte introuvable dans % : %', p_fn, p_old;
  end if;
  execute pg_catalog.replace(v_def, p_old, p_new);
end $$;
revoke all on function private.patch_function_text(regprocedure, text, text) from public, anon, authenticated;

-- 1. Scan des billets de bus : la fonction vérifie déjà la compagnie et le
--    chauffeur, mais les comptes connectés n'avaient pas le droit de l'appeler.
grant execute on function public.validate_transport_ticket(uuid) to authenticated;

-- 2. Réponse du support : support_reply écrit 'ANSWERED' (affiché « Réponse
--    reçue » dans l'App) mais la règle de la table refusait ce statut, donc
--    aucune réponse ne pouvait être envoyée.
alter table public.support_tickets drop constraint if exists support_tickets_status_check;
alter table public.support_tickets add constraint support_tickets_status_check
  check (status in ('OPEN', 'IN_PROGRESS', 'WAITING_USER', 'ANSWERED', 'RESOLVED', 'CLOSED'));

-- 3. Après un premier remboursement partiel, le paiement passe en
--    PARTIALLY_REFUNDED : un 2e refus vendeur ou un litige doit encore pouvoir
--    rembourser le reste (le montant restant est déjà calculé par ces fonctions).
select private.patch_function_text('private.queue_seller_refusal_refund(uuid,text)',
  'and status = ''SUCCEEDED''', 'and status in (''SUCCEEDED'', ''PARTIALLY_REFUNDED'')');
select private.patch_function_text('public.admin_resolve_dispute(uuid,text,numeric,text)',
  'and status = ''SUCCEEDED''', 'and status in (''SUCCEEDED'', ''PARTIALLY_REFUNDED'')');
select private.patch_function_text('public.admin_dispute_detail(uuid)',
  'and status = ''SUCCEEDED''', 'and status in (''SUCCEEDED'', ''PARTIALLY_REFUNDED'')');

-- 4. Tableau de bord : les signalements de fraude écartés ou confirmés
--    restaient comptés « à traiter ».
select private.patch_function_text('public.get_admin_dashboard()',
  'where status not in (''RESOLVED'', ''CLOSED'')', 'where status in (''OPEN'', ''REVIEWING'')');

-- 5. Messages avec un montant vide (« Montant proposé :  F ») :
--    private.format_amount(null) renvoie '' et non null.
select private.patch_function_text('public.market_refuse_list(uuid,text,text,numeric)',
  'private.format_amount(round(p_proposed_amount))', 'nullif(private.format_amount(round(p_proposed_amount)), '''')');
select private.patch_function_text('public.market_pick_courier(uuid,uuid,numeric)',
  'private.format_amount(round(p_delivery_fee))', 'nullif(private.format_amount(round(p_delivery_fee)), '''')');
select private.patch_function_text('public.agent_update_ride(uuid,text)',
  'private.format_amount(r.fare_estimate)', 'nullif(private.format_amount(r.fare_estimate), '''')');
select private.patch_function_text('private.on_transport_request_created()',
  'private.format_amount(new.fare_estimate)', 'nullif(private.format_amount(new.fare_estimate), '''')');
select private.patch_function_text('private.on_transport_request_created()',
  'private.format_amount(new.fee)', 'nullif(private.format_amount(new.fee), '''')');

-- 6. Marché : l'agent ne peut plus accepter une liste dont le jour est passé.
select private.patch_function_text('public.market_accept_list(uuid)',
  'if e.status <> ''SENT'' then raise exception ''invalid_status''; end if;',
  'if e.status <> ''SENT'' then raise exception ''invalid_status''; end if;
  if e.market_date < private.market_today() then raise exception ''market_date_invalid''; end if;');

-- 7. Marché : si le livreur appelé ne répond pas ou disparaît, l'agent peut le
--    libérer et en appeler un autre (avant que les achats soient récupérés).
create or replace function public.market_release_courier(p_errand_id uuid)
returns void language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare e public.market_errands%rowtype := private.market_agent_errand(p_errand_id);
        v_courier uuid := e.courier_user_id;
begin
  if e.status not in ('ACCEPTED', 'BOUGHT') or e.courier_status not in ('REQUESTED', 'ACCEPTED') then
    raise exception 'invalid_status';
  end if;
  update public.market_errands
     set courier_status = 'DECLINED', courier_user_id = null, delivery_fee = null, updated_at = now()
   where id = e.id;
  if v_courier is not null then
    perform private.market_notify(v_courier, 'courier_market_request', 'Course du marché retirée',
      'L’agent d’achat a confié cette course à un autre livreur.', '/courier', e.id);
  end if;
end $$;
revoke all on function public.market_release_courier(uuid) from public, anon;
grant execute on function public.market_release_courier(uuid) to authenticated;

-- 8. Le vendeur voit les caractéristiques et les photos de ses propres
--    articles, même pas encore publiés (avant : liste vide, puis caractéristiques
--    effacées à l'enregistrement ; vignettes vides).
drop policy if exists product_attributes_owner_read on public.product_attributes;
create policy product_attributes_owner_read on public.product_attributes
  for select to authenticated
  using (exists (select 1 from public.products p
                 where p.id = product_attributes.product_id and private.is_my_shop(p.shop_id)));

drop policy if exists product_media_owner_read on storage.objects;
create policy product_media_owner_read on storage.objects
  for select to authenticated
  using (bucket_id = 'product-media' and owner_id = (select auth.uid())::text);

drop function private.patch_function_text(regprocedure, text, text);
