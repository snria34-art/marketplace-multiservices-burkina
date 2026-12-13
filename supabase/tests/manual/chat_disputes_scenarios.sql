-- Discussion client-boutique, reçus, litiges. Suite de counter_scenarios.sql.
\set ON_ERROR_STOP 1
create temp table results(n serial, name text, ok boolean);
create or replace function t(p_name text, p_ok boolean) returns void language sql as $$ insert into results(name, ok) values (p_name, coalesce(p_ok,false)) $$;
create or replace function err(p_sql text) returns text language plpgsql as $$ begin execute p_sql; return 'no_error'; exception when others then return sqlerrm; end $$;
create or replace function as_user(u uuid) returns void language sql as $$ select set_config('test.uid', u::text, false) $$;
update shops set status = 'ACTIVE';
delete from notifications where type in ('shop_message','dispute_message','dispute_opened');
select set_config('test.admin','no',false); select set_config('test.code','ok',false);

-- Issa (b2, client) écrit à la boutique A
select as_user('b2000000-0000-0000-0000-00000000000b');
create temp table cv as select contact_shop('61000000-0000-0000-0000-000000000001', 'Avez-vous la taille L ?', '71000000-0000-0000-0000-000000000001') id;
select t('1 message envoyé avec le nom du produit', exists (select 1 from messages where conversation_id=(select id from cv) and body like '[PA] Avez-vous%'));
select t('2 propriétaire, gérant et vendeuse notifiés (3)', (select count(*) from notifications where type='shop_message')=3);
select t('3 même conversation au 2e message', contact_shop('61000000-0000-0000-0000-000000000001', 'Et en bleu ?')=(select id from cv));
-- Vendeuse (d2, journée ouverte) répond
select as_user('d2000000-0000-0000-0000-00000000000d');
select t('4 la vendeuse voit la conversation (2 non lus)', exists (select 1 from jsonb_array_elements(my_shop_conversations()) c where c->>'id'=(select id::text from cv) and (c->>'unread')::int=2));
select send_shop_message((select id from cv), 'Oui, en L et en bleu.');
select t('5 le client est notifié de la réponse', exists (select 1 from notifications where user_id='b2000000-0000-0000-0000-00000000000b' and type='shop_message' and title like 'A vous a répondu'));
select t('6a ouverture côté boutique', (select (shop_conversation((select id from cv))->>'side'))='SHOP');
select t('6b non lus remis à 0 pour la vendeuse', (select (c->>'unread')::int from jsonb_array_elements(my_shop_conversations()) c where c->>'id'=(select id::text from cv))=0);
-- Préparateur et étranger exclus
select as_user('d3000000-0000-0000-0000-00000000000d');
select t('7 préparateur exclu', err(format($$select shop_conversation(%L)$$,(select id from cv)))='conversation_not_found');
select as_user('b4000000-0000-0000-0000-00000000000b');
select t('8 autre client exclu', err(format($$select send_shop_message(%L,'coucou')$$,(select id from cv)))='conversation_not_found');
select as_user('a1000000-0000-0000-0000-00000000000a');
select t('9 la boutique ne peut pas s''écrire à elle-même', err($$select contact_shop('61000000-0000-0000-0000-000000000001','test')$$)='own_shop');

-- Reçu : commande 1 d'Awa (A + B)
select as_user('b1000000-0000-0000-0000-00000000000b');
create temp table rc as select order_receipt('01000000-0000-0000-0000-000000000001') j;
select t('10 reçu client : 2 boutiques, total 14000, numéro CMD', (select jsonb_array_length(j->'shops')=2 and (j->>'total')::numeric=14000 and j->>'ref' like 'CMD-%' from rc));
select as_user('a2000000-0000-0000-0000-00000000000a');
select t('11 reçu vendeur B : sa seule boutique, sans total client', (select jsonb_array_length(j->'shops')=1 and j->>'total' is null from (select order_receipt('01000000-0000-0000-0000-000000000001') j) x));
select as_user('b2000000-0000-0000-0000-00000000000b');
select t('12 reçu d''un autre client refusé', err($$select order_receipt('01000000-0000-0000-0000-000000000001')$$)='order_not_found');

-- Litige d'Awa sur la commande 2 (payée 9500)
select as_user('b1000000-0000-0000-0000-00000000000b');
create temp table dp as select open_dispute('01000000-0000-0000-0000-000000000002','Produit abîmé à la livraison') id;
select set_config('test.admin','yes',false); select as_user('e1000000-0000-0000-0000-00000000000e');
select admin_review_dispute((select id from dp));
select t('13 examen : la boutique est associée et notifiée', (select status='UNDER_REVIEW' and against_user_id is not null from disputes where id=(select id from dp)) and exists (select 1 from notifications where type='dispute_opened'));
select set_config('test.admin','no',false); select as_user('b1000000-0000-0000-0000-00000000000b');
select t('14 second litige bloqué pendant l''examen', err($$select open_dispute('01000000-0000-0000-0000-000000000002','encore')$$)='dispute_already_open');
select set_config('test.admin','yes',false); select as_user('e1000000-0000-0000-0000-00000000000e');
select admin_dispute_message((select id from dp), 'Merci d''envoyer une photo du colis.');
select t('15 message admin : client et boutique notifiés', (select count(*) from notifications where type='dispute_message')=2);
create temp table dd as select admin_dispute_detail((select id from dp)) j;
select t('16 détail : remboursable 9500', (select (j->>'refundable')::numeric from dd)=9500);
select t('17 montant au-delà du remboursable refusé', err(format($$select admin_resolve_dispute(%L,'REFUND',20000,'produit cassé confirmé')$$,(select id from dp)))='amount_above_refundable');
select set_config('test.code','',false);
select t('18 décision sans code refusée', err(format($$select admin_resolve_dispute(%L,'REFUND',3000,'produit cassé confirmé')$$,(select id from dp)))='personal_code_required');
select set_config('test.code','ok',false);
create temp table rs as select admin_resolve_dispute((select id from dp),'REFUND',3000,'produit cassé confirmé') j;
select t('19 remboursement partiel 3000 créé en attente de validation', (select amount=3000 and status='REQUESTED' from refunds where id=(select (j->>'refund_id')::uuid from rs)));
select t('20 litige résolu, décision écrite dans la discussion', (select status from disputes where id=(select id from dp))='RESOLVED' and exists (select 1 from dispute_messages where dispute_id=(select id from dp) and body like 'Décision : remboursement de 3000%'));
select t('21 litige clos : nouvelle décision refusée', err(format($$select admin_resolve_dispute(%L,'REJECT',null,'rien à faire')$$,(select id from dp)))='dispute_closed');
select set_config('test.admin','no',false);
select t('22 non-admin refusé', err($$select admin_disputes()$$)='admin_required');

select n, name, case when ok then 'OK' else 'ÉCHEC' end from results order by n;
select count(*) filter (where ok) || '/' || count(*) bilan from results;
