-- Fiche produit : « Caractéristiques » (marque, origine, poids…) saisies par
-- le fournisseur, comme les attributs produit de 1688 / Pinduoduo.

create or replace function public.seller_set_product_attributes(p_product_id uuid, p_attributes jsonb)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_count integer := 0;
  v_item jsonb;
  v_name text;
  v_value text;
begin
  perform private.require_active_account();
  if not exists (select 1 from public.products p where p.id = p_product_id and private.is_my_shop(p.shop_id)) then
    raise exception 'product_not_owned' using errcode = '42501';
  end if;
  if jsonb_typeof(coalesce(p_attributes, '[]'::jsonb)) <> 'array' or jsonb_array_length(coalesce(p_attributes, '[]'::jsonb)) > 20 then
    raise exception 'attributes_invalid';
  end if;

  delete from public.product_attributes where product_id = p_product_id;
  for v_item in select * from jsonb_array_elements(coalesce(p_attributes, '[]'::jsonb)) loop
    v_name := left(trim(coalesce(v_item ->> 'name', '')), 40);
    v_value := left(trim(coalesce(v_item ->> 'value', '')), 120);
    continue when v_name = '' or v_value = '';
    insert into public.product_attributes(product_id, attribute_name, attribute_value, sort_order)
    values (p_product_id, v_name, v_value, v_count);
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;
revoke all on function public.seller_set_product_attributes(uuid, jsonb) from public, anon;
grant execute on function public.seller_set_product_attributes(uuid, jsonb) to authenticated;

-- Produits de démonstration : quelques caractéristiques pour voir le rendu.
insert into public.product_attributes(product_id, attribute_name, attribute_value, sort_order)
select p.id, a.name, a.value, a.ord
from public.products p
join public.shops s on s.id = p.shop_id and s.seller_id = 'de300000-0000-4000-8000-000000000002'
left join public.categories c on c.id = p.category_id
cross join lateral (
  values
    ('Catégorie', c.name, 0),
    ('Conditionnement', substring(p.name from '(\d+[,.]?\d*\s?(kg|g|L|W|m|yards|prises))'), 1),
    ('Origine', case when p.name ~* '(bagr|mil |soumbala|karit|dan fani|ouaga|artisan|bissap)'
                     then 'Burkina Faso' end, 2),
    ('Conservation', case when p.name ~* '(riz|farine|mil |huile|tomate|soumbala|bissap)'
                          then 'Au sec, à l''abri de la chaleur' end, 3)
) as a(name, value, ord)
where a.value is not null
  and not exists (select 1 from public.product_attributes x where x.product_id = p.id);
