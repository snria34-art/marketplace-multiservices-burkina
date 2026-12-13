-- 1) Recherche intelligente du catalogue
--    * insensible aux accents et aux majuscules (« telephone » trouve « Téléphone ») ;
--    * tous les mots doivent être présents, dans n'importe quel ordre ;
--    * cherche dans le nom, la description et le nom de la boutique ;
--    * classement : mots trouvés dans le nom d'abord, puis le plus récent.
--    SECURITY INVOKER : les règles d'accès (RLS) des produits s'appliquent
--    exactement comme pour la liste normale.
-- 2) Retrait automatique (chaque nuit) des produits anti-gaspi périmés.

create extension if not exists unaccent with schema extensions;

create or replace function private.search_norm(p_text text)
returns text
language sql
immutable
parallel safe
set search_path = ''
as $$
  select lower(extensions.unaccent('extensions.unaccent'::regdictionary, coalesce(p_text, '')));
$$;
revoke all on function private.search_norm(text) from public;
grant execute on function private.search_norm(text) to anon, authenticated, service_role;

create or replace function public.search_products(
  p_query text,
  p_category_ids uuid[] default null,
  p_limit integer default 24,
  p_offset integer default 0
)
returns setof public.products
language sql
stable
security invoker
set search_path = ''
as $$
  with q as (
    select coalesce(array_remove(
             regexp_split_to_array(private.search_norm(left(trim(coalesce(p_query, '')), 80)), '[^[:alnum:]]+'),
             ''), '{}') as words
  ),
  hits as (
    select p as prod,
           p.created_at,
           private.search_norm(p.name) as n_name,
           private.search_norm(p.name || ' ' || coalesce(p.description, '') || ' ' || coalesce(s.name, '')) as n_all
    from public.products p
    left join public.shops s on s.id = p.shop_id
    where p.status = 'ACTIVE'::public.product_status
      and (p_category_ids is null or p.category_id = any (p_category_ids))
  )
  select (h.prod).*
  from hits h, q
  where cardinality(q.words) > 0
    and not exists (select 1 from unnest(q.words) w where strpos(h.n_all, w) = 0)
  order by
    (select count(*) from unnest(q.words) w where strpos(h.n_name, w) > 0) desc,
    (strpos(h.n_name, q.words[1]) = 1) desc,
    h.created_at desc
  limit least(greatest(coalesce(p_limit, 24), 1), 100)
  offset greatest(coalesce(p_offset, 0), 0);
$$;
revoke all on function public.search_products(text, uuid[], integer, integer) from public;
grant execute on function public.search_products(text, uuid[], integer, integer) to anon, authenticated;

-- Retrait des produits périmés (la vente était déjà bloquée au paiement
-- et ils étaient masqués ; ici ils passent aussi en INACTIF côté vendeur).
create or replace function private.expire_products()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  update public.products
     set status = 'INACTIVE'::public.product_status
   where is_expirable
     and expiry_date < current_date
     and status = 'ACTIVE'::public.product_status;
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;
revoke all on function private.expire_products() from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    if exists (select 1 from cron.job where jobname = 'expire-products') then
      perform cron.unschedule('expire-products');
    end if;
    perform cron.schedule('expire-products', '5 0 * * *', 'select private.expire_products();');
  end if;
end;
$$;
