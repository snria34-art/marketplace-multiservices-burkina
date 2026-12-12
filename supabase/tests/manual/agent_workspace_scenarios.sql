-- Scénarios : espace agent (lecture filtrée par rôle).
\pset tuples_only on
\set issa 'reset role; set request.jwt.claim.sub=''22222222-2222-4222-8222-222222222222''; set request.jwt.claims=''{"iat":1}''; set role authenticated;'
\set moussa 'reset role; set request.jwt.claim.sub=''44444444-4444-4444-8444-444444444444''; set role authenticated;'
\echo '1. journée non ouverte -> données refusées'
:issa
select (verify_personal_code('730418','SENSITIVE'))->>'ok';
reset role; delete from public.work_sessions where user_id='22222222-2222-4222-8222-222222222222';
:issa
select agent_orders();
\echo '2. préparateur : journée ouverte, voit seulement les commandes à préparer de SON fournisseur, sans montants ni adresse'
select (verify_personal_code('730418','UNLOCK'))->>'ok';
select jsonb_array_length(agent_orders()), agent_orders()->0->>'status', agent_orders()->0->'subtotal', agent_orders()->0->'delivery_address';
select jsonb_array_length(agent_stock()), agent_stock()->0->>'available';
\echo '3. livreur : commandes en livraison avec adresse, pas de stock'
reset role; update public.seller_staff set role_code='LIVREUR' where user_id='22222222-2222-4222-8222-222222222222' and status='ACTIVE';
:issa
select jsonb_array_length(agent_orders()), agent_orders()->0->>'status', agent_orders()->0->'delivery_address'->>'ville';
select agent_stock();
\echo '4. gérant : tout, avec montants'
reset role; update public.seller_staff set role_code='MANAGER' where user_id='22222222-2222-4222-8222-222222222222' and status='ACTIVE';
:issa
select jsonb_array_length(agent_orders()), agent_context()->>'can_see_amounts';
\echo '5. journée terminée -> plus d accès'
select (end_my_work_day())->>'ok';
select agent_orders();
\echo '6. un client non agent n a rien'
:moussa
select agent_context() is null;
select agent_orders();
