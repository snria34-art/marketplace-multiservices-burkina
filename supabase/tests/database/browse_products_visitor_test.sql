begin;
select plan(2);

-- Comme en production : la préférence de prix n'est pas exécutable par anon.
revoke execute on function public.my_price_preference() from anon, public;

set local role anon;
select lives_ok(
  $$select * from public.browse_products(null::uuid[], 'recent', null, null, 24, 0)$$,
  'un visiteur sans compte peut charger le catalogue de l''accueil'
);
select lives_ok(
  $$select * from public.browse_products(null::uuid[], 'cheapest', null, null, 24, 0)$$,
  'un visiteur sans compte peut trier le catalogue par prix'
);
reset role;

select * from finish();
rollback;
