-- Scénarios : agents des fournisseurs, descente, actions sensibles.
-- Base de test locale (voir personal_codes_scenarios.sql pour l'environnement).
\pset tuples_only on
\set awa   'reset role; set request.jwt.claim.sub=''11111111-1111-4111-8111-111111111111''; set request.jwt.claims=''{"iat":1}''; set role authenticated;'
\set issa  'reset role; set request.jwt.claim.sub=''22222222-2222-4222-8222-222222222222''; set request.jwt.claims=''{"iat":1}''; set role authenticated;'
\set admin 'reset role; set request.jwt.claim.sub=''33333333-3333-4333-8333-333333333333''; set request.jwt.claims=''{"iat":1}''; set role authenticated;'
\set moussa 'reset role; set request.jwt.claim.sub=''44444444-4444-4444-8444-444444444444''; set request.jwt.claims=''{"iat":1}''; set role authenticated;'

:awa
select set_personal_code('482915');
\echo '1. ajout d''agent sans code récent refusé'
select invite_seller_staff('70 00 00 02', 'VENDEUR');
\echo '2. avec code : invitation par numéro (format différent) acceptée'
select (verify_personal_code('482915','SENSITIVE'))->>'ok';
select invite_seller_staff('+226 70000002', 'VENDEUR') is not null;
\echo '3. numéro inconnu refusé'
select invite_seller_staff('+226 79999999', 'VENDEUR');
\echo '4. avant acceptation, Issa (client) n''a pas besoin de code'
:issa
select (personal_code_status())->>'required';
\echo '5. Issa accepte -> devient agent, code requis'
select answer_staff_invitation(((my_staff_invitation())->>'id')::uuid, true);
select (personal_code_status())->>'required', (personal_code_status())->'roles';
select set_personal_code('730418');
select (verify_personal_code('730418','UNLOCK'))->>'first_unlock_today';
\echo '6. un autre fournisseur ne peut pas l''inviter (déjà rattaché)'
\echo '7. Awa voit son agent et sa journée'
:awa
select display_name, phone_hint, role_code, status, today_started_at is not null from my_seller_staff();
select count(*) from work_sessions where user_id = '22222222-2222-4222-8222-222222222222';
\echo '8. Moussa (non lié) ne voit pas les journées d''Issa'
:moussa
select count(*) from work_sessions;
\echo '9. descente : Awa active la fermeture automatique à une heure déjà passée'
:awa
select (verify_personal_code('482915','SENSITIVE'))->>'ok';
select set_my_work_policy(true, to_char((now() at time zone 'Africa/Ouagadougou') - interval '1 minute', 'HH24:MI'), false);
\echo '10. Issa : bon code mais journée fermée -> App refermée, journée clôturée AUTO_CLOSE'
:issa
select (personal_code_status())->>'day_closed';
select verify_personal_code('730418','UNLOCK') - 'closed_at';
reset role;
select end_reason from work_sessions where user_id = '22222222-2222-4222-8222-222222222222';
\echo '11. la règle ne s''applique pas à Awa (applies_to_owner = false)'
:awa
select (verify_personal_code('482915','UNLOCK'))->>'ok';
\echo '12. changement de prix sans code refusé, avec code accepté'
:awa
reset role; delete from private.code_elevations;
:awa
update products set price = 1200;
select (verify_personal_code('482915','SENSITIVE'))->>'ok';
update products set price = 1200;
reset role; select price from products;
\echo '13. admin : validation de remboursement sans code refusée'
:admin
select set_personal_code('915062');
update refunds set status = 'APPROVED';
select (verify_personal_code('915062','SENSITIVE'))->>'ok';
update refunds set status = 'APPROVED';
reset role; select status from refunds;
\echo '14. Awa retire son agent -> Issa redevient client, plus de code requis'
:awa
select (verify_personal_code('482915','SENSITIVE'))->>'ok';
select revoke_seller_staff((select id from my_seller_staff() limit 1));
:issa
select (personal_code_status())->>'required';
\echo '15. fin de journée manuelle'
:awa
select (end_my_work_day())->>'ok';
reset role; select end_reason from work_sessions where user_id = '11111111-1111-4111-8111-111111111111';
