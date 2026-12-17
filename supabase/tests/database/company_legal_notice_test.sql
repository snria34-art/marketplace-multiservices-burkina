-- Mentions légales : lisibles par tous, sans les données fiscales internes.
begin;
select plan(3);

select ok(
  has_function_privilege('anon', 'public.company_legal_notice()', 'EXECUTE'),
  'anyone can read the legal notice'
);

insert into public.platform_settings(key, value)
values ('company', '{"name":"Faso Marché","rccm":"BF-OUA-1","regime":"RNI","tax_office":"DGE","vat_rate":18}'::jsonb)
on conflict (key) do update set value = excluded.value;

select is(public.company_legal_notice() ->> 'name', 'Faso Marché', 'the company name is public');
select ok(
  not (public.company_legal_notice() ? 'regime') and not (public.company_legal_notice() ? 'vat_rate'),
  'tax details stay private'
);

select * from finish();
rollback;
