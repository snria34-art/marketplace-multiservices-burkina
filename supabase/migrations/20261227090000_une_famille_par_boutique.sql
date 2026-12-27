-- Une seule famille de produits par boutique.
-- 1. Nouvelle famille « Cheveux, mèches et perruques » (sortie de Beauté) :
--    une boutique de cosmétiques ne vend plus de mèches.
-- 2. Chaque boutique a une famille principale (shops.product_family_id).
--    Elle voit tout le catalogue de cette famille, et des familles
--    proches permises avec elle (category_type_mixes).
-- 3. Les articles déjà en ligne hors famille restent, mais on n'en ajoute plus.
begin;

-- 1. Famille Cheveux.
insert into public.category_types(name, slug, is_active, sort_order)
values ('Cheveux, mèches et perruques', 'cheveux-meches-et-perruques', true, 31)
on conflict (slug) do nothing;

update public.categories c
   set category_type_id = t.id, updated_at = now()
  from public.category_types t
 where t.slug = 'cheveux-meches-et-perruques'
   and c.slug = 'beaute-hygiene-et-soins--meches-et-perruques';

insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, 'cheveux-meches-et-perruques--' || v.slug, true, v.sort_order
from (values
  ('Tissages et rajouts', 'tissages-et-rajouts', 102),
  ('Postiches et nattes synthétiques', 'postiches-et-nattes', 103),
  ('Accessoires cheveux (bonnets, filets, peignes)', 'accessoires-cheveux', 104)
) as v(name, slug, sort_order)
join public.category_types t on t.slug = 'cheveux-meches-et-perruques'
on conflict (slug) do nothing;

-- 2. Famille principale de la boutique.
alter table public.shops
  add column if not exists product_family_id uuid
  references public.category_types(id) on delete set null;
create index if not exists shops_product_family_idx on public.shops(product_family_id);
grant select (product_family_id) on public.shops to anon, authenticated;

-- Familles qui peuvent se mélanger (dans les deux sens).
create table if not exists public.category_type_mixes (
  type_id uuid not null references public.category_types(id) on delete cascade,
  other_type_id uuid not null references public.category_types(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (type_id, other_type_id),
  check (type_id <> other_type_id)
);
alter table public.category_type_mixes enable row level security;
drop policy if exists category_type_mixes_read on public.category_type_mixes;
create policy category_type_mixes_read on public.category_type_mixes
  for select to anon, authenticated using (true);
revoke all on public.category_type_mixes from anon, authenticated;
grant select on public.category_type_mixes to anon, authenticated;

-- Mélanges proposés par défaut (l'équipe peut en ajouter ou en retirer).
-- Les sacs et chaussures ne se mélangent pas avec les vêtements.
with groups(g, slug) as (values
  (1, 'mode-et-habillement'), (1, 'mode-femme'), (1, 'mode-homme'), (1, 'sous-vetements-et-lingerie'),
  (2, 'telephones-et-accessoires'), (2, 'electronique-et-informatique'), (2, 'telecoms-et-objets-connectes'),
  (3, 'electromenager'), (3, 'energie-solaire-et-electricite'),
  (4, 'maison-meubles-et-decoration'), (4, 'meubles-et-literie'), (4, 'linge-de-maison'),
  (5, 'hotels-restaurants-et-cafes'), (5, 'equipements-professionnels'),
  (6, 'construction-et-bricolage'), (6, 'securite-et-protection')
), ids as (
  select g.g, t.id from groups g join public.category_types t on t.slug = g.slug
)
insert into public.category_type_mixes(type_id, other_type_id)
select a.id, b.id from ids a join ids b on a.g = b.g and a.id <> b.id
on conflict do nothing;

create or replace function private.family_allows(p_family uuid, p_type uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $function$
  select p_family is not null and p_type is not null and (
    p_type = p_family
    or exists (select 1 from public.category_type_mixes m
               where m.type_id = p_family and m.other_type_id = p_type)
  );
$function$;
revoke all on function private.family_allows(uuid, uuid) from public, anon, authenticated;

-- Boutiques existantes : la famille qui a le plus d'articles (sinon de catégories cochées).
with counts as (
  select s.id as shop_id, c.category_type_id as type_id,
         count(p.id) filter (where p.status not in ('ARCHIVED'::public.product_status, 'REJECTED'::public.product_status)) as n_products,
         count(distinct sc.category_id) as n_categories
  from public.shops s
  join public.shop_categories sc on sc.shop_id = s.id
  join public.categories c on c.id = sc.category_id
  left join public.products p on p.shop_id = s.id and p.category_id = sc.category_id
  group by 1, 2
), ranked as (
  select cn.shop_id, cn.type_id,
         row_number() over (partition by cn.shop_id
                            order by cn.n_products desc, cn.n_categories desc, t.sort_order) as rk
  from counts cn join public.category_types t on t.id = cn.type_id
)
update public.shops s set product_family_id = r.type_id
from ranked r
where r.shop_id = s.id and r.rk = 1 and s.product_family_id is null;

-- 3. Choix de la famille et de ses catégories.
create or replace function public.seller_set_shop_family(
  p_shop_id uuid,
  p_family_id uuid,
  p_category_ids uuid[]
)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
declare
  v_user uuid := (select auth.uid());
  v_ids uuid[];
  v_count integer;
begin
  perform private.require_active_account();
  if v_user is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  if not exists (
    select 1 from public.shops s
    join public.sellers se on se.id = s.seller_id
    where s.id = p_shop_id and se.user_id = v_user
  ) and not private.has_active_seller_access(p_shop_id, 'shop_profile') then
    raise exception 'shop_not_owned' using errcode = '42501';
  end if;

  if not exists (select 1 from public.category_types t where t.id = p_family_id and t.is_active) then
    raise exception 'family_invalid' using errcode = '22023';
  end if;

  select coalesce(array_agg(distinct x), '{}') into v_ids
  from unnest(coalesce(p_category_ids, '{}')) as x
  where x is not null;

  v_count := coalesce(array_length(v_ids, 1), 0);
  if v_count = 0 then
    raise exception 'categories_required' using errcode = '22023';
  end if;
  if v_count > 120 then
    raise exception 'too_many_categories' using errcode = '22023';
  end if;

  if (select count(*) from public.categories c
      where c.id = any(v_ids) and c.is_active) <> v_count then
    raise exception 'category_invalid' using errcode = '22023';
  end if;

  -- Chaque catégorie est dans la famille (ou une famille permise avec elle),
  -- sauf une ancienne catégorie qui a encore des articles : elle reste.
  if exists (
    select 1 from public.categories c
    where c.id = any(v_ids)
      and not private.family_allows(p_family_id, c.category_type_id)
      and not (
        exists (select 1 from public.shop_categories sc
                where sc.shop_id = p_shop_id and sc.category_id = c.id)
        and exists (select 1 from public.products p
                    where p.shop_id = p_shop_id and p.category_id = c.id
                      and p.status not in ('ARCHIVED'::public.product_status, 'REJECTED'::public.product_status))
      )
  ) then
    raise exception 'category_not_in_family' using errcode = '22023';
  end if;

  -- Une catégorie qui a encore des articles ne peut pas être retirée.
  if exists (
    select 1 from public.products p
    where p.shop_id = p_shop_id
      and p.category_id is not null
      and not (p.category_id = any(v_ids))
      and p.status not in ('ARCHIVED'::public.product_status, 'REJECTED'::public.product_status)
  ) then
    raise exception 'category_in_use' using errcode = '22023';
  end if;

  update public.shops set product_family_id = p_family_id
  where id = p_shop_id and product_family_id is distinct from p_family_id;

  delete from public.shop_categories
  where shop_id = p_shop_id and not (category_id = any(v_ids));

  insert into public.shop_categories(shop_id, category_id)
  select p_shop_id, x from unnest(v_ids) as x
  on conflict do nothing;

  return v_count;
end;
$function$;

revoke all on function public.seller_set_shop_family(uuid, uuid, uuid[]) from public, anon;
grant execute on function public.seller_set_shop_family(uuid, uuid, uuid[]) to authenticated;

-- Ancienne fonction (anciennes versions de l'App) : garde la famille de la boutique,
-- ou prend celle de la plupart des catégories choisies.
create or replace function public.seller_set_shop_categories(
  p_shop_id uuid,
  p_category_ids uuid[]
)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
declare
  v_family uuid;
begin
  select s.product_family_id into v_family from public.shops s where s.id = p_shop_id;

  if v_family is null then
    select c.category_type_id into v_family
    from public.categories c
    join public.category_types t on t.id = c.category_type_id
    where c.id = any(coalesce(p_category_ids, '{}'))
    group by c.category_type_id, t.sort_order
    order by count(*) desc, t.sort_order
    limit 1;
  end if;

  if v_family is null then
    raise exception 'categories_required' using errcode = '22023';
  end if;

  return public.seller_set_shop_family(p_shop_id, v_family, p_category_ids);
end;
$function$;

revoke all on function public.seller_set_shop_categories(uuid, uuid[]) from public, anon;
grant execute on function public.seller_set_shop_categories(uuid, uuid[]) to authenticated;

-- Un nouvel article (ou un article déplacé) doit être dans la famille de la boutique.
create or replace function private.enforce_shop_category()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
declare
  v_category_changed boolean;
  v_family uuid;
begin
  -- Base de données, migrations et équipe de la plateforme : pas de limite.
  if (select auth.uid()) is null or private.is_admin() then
    return new;
  end if;

  v_category_changed := tg_op = 'INSERT'
    or new.category_id is distinct from old.category_id
    or new.shop_id is distinct from old.shop_id;

  if v_category_changed then
    if new.category_id is null then
      raise exception 'category_required' using errcode = '22023';
    end if;

    if not exists (
      select 1 from public.shop_categories sc
      where sc.shop_id = new.shop_id and sc.category_id = new.category_id
    ) then
      raise exception 'category_not_allowed_for_shop' using errcode = '42501';
    end if;

    select s.product_family_id into v_family from public.shops s where s.id = new.shop_id;
    if v_family is not null and not private.family_allows(
         v_family,
         (select c.category_type_id from public.categories c where c.id = new.category_id)) then
      raise exception 'category_not_allowed_for_shop' using errcode = '42501';
    end if;
  end if;

  -- Le poids est exigé à la création, quand il change, et quand l'article
  -- part en validation ou en vente (anciens articles sans poids).
  if (v_category_changed
      or new.weight_grams is distinct from old.weight_grams
      or (new.status is distinct from old.status
          and new.status in ('PENDING_REVIEW'::public.product_status, 'ACTIVE'::public.product_status)))
     and new.weight_grams is null
     and not private.category_without_weight(new.category_id) then
    raise exception 'weight_required' using errcode = '22023';
  end if;

  return new;
end;
$function$;

revoke all on function private.enforce_shop_category() from public, anon, authenticated;

commit;
