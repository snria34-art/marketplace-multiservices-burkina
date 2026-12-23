-- Page promo des fêtes : la liste des coupons publics.
begin;
select plan(3);

select has_function('public', 'festive_coupons', array[]::text[], 'festive_coupons existe');
select is(jsonb_typeof(public.festive_coupons()), 'array', 'renvoie une liste');
select ok(
  not exists (
    select 1 from jsonb_array_elements(public.festive_coupons()) e
    where (e->>'starts_at')::timestamptz > now() + interval '24 hours'
  ),
  'aucun coupon qui s''ouvre dans plus de 24 h');

select * from finish();
rollback;
