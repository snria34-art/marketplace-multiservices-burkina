begin;
select plan(9);

select has_function(
  'public', 'admin_list_product_questions', array['text', 'integer'],
  'la liste administrateur des questions produit existe'
);

select has_function(
  'public', 'admin_list_seller_access_requests', array['text', 'integer'],
  'la liste administrateur des demandes d''accès vendeur existe'
);

select ok(
  not has_function_privilege('anon', 'public.admin_list_product_questions(text,integer)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.admin_list_seller_access_requests(text,integer)', 'EXECUTE'),
  'les visiteurs anonymes ne peuvent pas appeler les listes administrateur'
);

select ok(
  has_function_privilege('authenticated', 'public.admin_list_product_questions(text,integer)', 'EXECUTE')
  and has_function_privilege('authenticated', 'public.admin_list_seller_access_requests(text,integer)', 'EXECUTE'),
  'les comptes connectés peuvent appeler les listes, le contrôle administrateur étant dans la fonction'
);

select ok(
  (select prosecdef from pg_proc where oid = 'public.admin_list_product_questions(text,integer)'::regprocedure)
  and (select prosecdef from pg_proc where oid = 'public.admin_list_seller_access_requests(text,integer)'::regprocedure),
  'les deux listes sont SECURITY DEFINER'
);

select throws_ok(
  $$ select * from public.admin_list_product_questions() $$,
  '42501',
  'account_not_active',
  'la liste des questions refuse un appel sans compte actif'
);

select throws_ok(
  $$ select * from public.admin_list_seller_access_requests() $$,
  '42501',
  'account_not_active',
  'la liste des demandes refuse un appel sans compte actif'
);

select ok(
  not has_table_privilege('anon', 'public.product_questions', 'SELECT')
  and not has_table_privilege('authenticated', 'public.product_questions', 'SELECT'),
  'les questions produit restent fermées à la lecture directe'
);

select ok(
  not has_table_privilege('authenticated', 'private.seller_access_requests', 'SELECT'),
  'les demandes d''accès restent fermées à la lecture directe'
);

select * from finish();
rollback;
