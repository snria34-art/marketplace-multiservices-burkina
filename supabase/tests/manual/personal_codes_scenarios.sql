\pset tuples_only on
\set seller 'reset role; set request.jwt.claim.sub=''11111111-1111-4111-8111-111111111111''; set request.jwt.claims=''{"iat":1}''; set role authenticated;'
\set client 'reset role; set request.jwt.claim.sub=''22222222-2222-4222-8222-222222222222''; set role authenticated;'
\set admin 'reset role; set request.jwt.claim.sub=''33333333-3333-4333-8333-333333333333''; set role authenticated;'
:seller
\echo '1. statut vendeur (code requis, pas encore créé)'
select personal_code_status();
\echo '2. code trop simple refusé'
select set_personal_code('123456');
\echo '3. mauvais format refusé'
select set_personal_code('12ab56');
\echo '4. création du code'
select set_personal_code('482915');
\echo '5. changement sans ancien code refusé (jeton ancien)'
select set_personal_code('739204');
\echo '6. hash bcrypt stocké, jamais en clair'
reset role;
select code_hash like '$2a$%' and code_hash not like '%482915%' from private.personal_codes;
:seller
\echo '7. bon code -> journée ouverte'
select (verify_personal_code('482915','UNLOCK'))->>'first_unlock_today';
\echo '8. deuxième ouverture même jour -> même journée'
select (verify_personal_code('482915','UNLOCK'))->>'first_unlock_today';
select count(*), max(unlock_count) from work_sessions;
\echo '9. retrait sans code récent refusé'
select request_payout(1000);
\echo '10. code sensible puis retrait accepté'
select (verify_personal_code('482915','SENSITIVE'))->>'ok';
select request_payout(1000) is not null;
\echo '11. 5 erreurs -> blocage'
select (verify_personal_code('000001','UNLOCK'))->>'remaining_attempts';
select (verify_personal_code('000002','UNLOCK'))->>'remaining_attempts';
select (verify_personal_code('000003','UNLOCK'))->>'remaining_attempts';
select (verify_personal_code('000004','UNLOCK'))->>'remaining_attempts';
select (verify_personal_code('000005','UNLOCK'))->>'locked_until' is not null;
\echo '12. même le bon code est refusé pendant le blocage'
select (verify_personal_code('482915','UNLOCK'))->>'ok';
\echo '13. accès direct à la table des codes refusé'
select * from private.personal_codes;
\echo '14. vendeur ne voit pas le tableau admin'
select * from admin_work_sessions(current_date - 1, current_date);
\echo '15. client : code non applicable'
:client
select (personal_code_status())->>'required';
select set_personal_code('482915');
\echo '16. admin : connexions du jour avec nom et erreurs'
:admin
select display_name, roles, unlock_count, failed_today from admin_work_sessions(current_date - 1, current_date + 1);
\echo '17. admin réinitialise le code avec motif'
select admin_reset_personal_code('11111111-1111-4111-8111-111111111111','Téléphone perdu, demande vérifiée');
:seller
select (personal_code_status())->>'has_code';
\echo '18. journal immuable'
reset role;
delete from personal_code_events;
