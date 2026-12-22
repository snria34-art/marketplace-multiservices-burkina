-- Catégories par boutique.
-- 1. Ajoute les catégories qui manquaient pour le Burkina.
-- 2. Chaque boutique choisit ses catégories (shop_categories).
-- 3. Un article ne peut être créé ou déplacé que dans une catégorie choisie par sa boutique.
-- 4. Le poids est obligatoire (sauf produits numériques) ; viande, poisson, volaille,
--    bétail, fruits et légumes demandent un poids exact.
begin;

-- 1. Catégories manquantes (rangées dans les familles existantes).
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.type_slug || '--' || v.slug, true, v.sort_order
from (values
  ('epicerie-et-alimentation', 'Sodas et boissons gazeuses', 'sodas-et-boissons-gazeuses', 121),
  ('epicerie-et-alimentation', 'Boissons locales (bissap, gingembre, zoom-koom)', 'boissons-locales', 122),
  ('mode-femme', 'Hauts et chemisiers', 'hauts-et-chemisiers', 104),
  ('mode-femme', 'Jupes et pantalons', 'jupes-et-pantalons', 105),
  ('beaute-hygiene-et-soins', 'Ongles et manucure', 'ongles-et-manucure', 111),
  ('maison-meubles-et-decoration', 'Charbon et bois de chauffe', 'charbon-et-bois', 103),
  ('agriculture-elevage-et-peche', 'Bétail (moutons, chèvres, bœufs)', 'betail', 81),
  ('agriculture-elevage-et-peche', 'Volaille (poulets, pintades)', 'volaille', 82),
  ('bebe-enfants-et-maternite', 'Vêtements enfant', 'vetements-enfant', 11)
) as v(type_slug, name, slug, sort_order)
join public.category_types t on t.slug = v.type_slug
on conflict (slug) do nothing;

-- 2. Catégories choisies par chaque boutique.
create table if not exists public.shop_categories (
  shop_id uuid not null references public.shops(id) on delete cascade,
  category_id uuid not null references public.categories(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (shop_id, category_id)
);
create index if not exists shop_categories_category_idx on public.shop_categories(category_id);

alter table public.shop_categories enable row level security;

drop policy if exists active_account_guard on public.shop_categories;
create policy active_account_guard on public.shop_categories
  as restrictive for all to authenticated
  using ((select private.is_active_account()))
  with check ((select private.is_active_account()));

drop policy if exists shop_categories_read on public.shop_categories;
create policy shop_categories_read on public.shop_categories
  for select to authenticated
  using (
    exists (select 1 from public.shops s
            where s.id = shop_categories.shop_id
              and s.status = 'ACTIVE'::public.shop_status
              and s.verification_status = 'VERIFIED'::public.verification_status)
    or private.is_my_shop(shop_id)
    or private.has_active_seller_access(shop_id, 'products')
    or private.is_admin()
  );

revoke all on public.shop_categories from anon, authenticated;
grant select on public.shop_categories to authenticated;

-- Les boutiques existantes gardent les catégories de leurs articles actuels.
insert into public.shop_categories(shop_id, category_id)
select distinct p.shop_id, p.category_id
from public.products p
where p.category_id is not null
on conflict do nothing;

-- Le fournisseur (ou un membre de son équipe qui gère la boutique) choisit ses catégories.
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

  select coalesce(array_agg(distinct x), '{}') into v_ids
  from unnest(coalesce(p_category_ids, '{}')) as x
  where x is not null;

  v_count := coalesce(array_length(v_ids, 1), 0);
  if v_count = 0 then
    raise exception 'categories_required' using errcode = '22023';
  end if;
  if v_count > 80 then
    raise exception 'too_many_categories' using errcode = '22023';
  end if;

  if (select count(*) from public.categories c
      where c.id = any(v_ids) and c.is_active) <> v_count then
    raise exception 'category_invalid' using errcode = '22023';
  end if;

  delete from public.shop_categories
  where shop_id = p_shop_id and not (category_id = any(v_ids));

  insert into public.shop_categories(shop_id, category_id)
  select p_shop_id, x from unnest(v_ids) as x
  on conflict do nothing;

  return v_count;
end;
$function$;

revoke all on function public.seller_set_shop_categories(uuid, uuid[]) from public, anon;
grant execute on function public.seller_set_shop_categories(uuid, uuid[]) to authenticated;

-- 3. Poids des articles.
alter table public.products
  add column if not exists weight_grams integer;
alter table public.products
  drop constraint if exists products_weight_grams_check;
alter table public.products
  add constraint products_weight_grams_check
  check (weight_grams is null or weight_grams between 1 and 2000000);

alter table public.categories
  add column if not exists weight_must_be_exact boolean not null default false;

update public.categories set weight_must_be_exact = true
where slug in (
  'epicerie-et-alimentation--viandes-et-poissons',
  'epicerie-et-alimentation--fruits',
  'epicerie-et-alimentation--legumes',
  'agriculture-elevage-et-peche--peche',
  'agriculture-elevage-et-peche--betail',
  'agriculture-elevage-et-peche--volaille'
);

-- Vrai si la catégorie se passe de poids (produits numériques).
create or replace function private.category_without_weight(p_category_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $function$
  select exists (
    select 1 from public.categories c
    join public.category_types t on t.id = c.category_type_id
    where c.id = p_category_id and t.slug = 'produits-numeriques'
  );
$function$;
revoke all on function private.category_without_weight(uuid) from public, anon, authenticated;

-- Création d'article : même fonction, avec le poids en plus.
drop function if exists public.create_seller_product(uuid, text, numeric, uuid, text, integer, boolean, date);

create or replace function public.create_seller_product(
  p_shop_id uuid,
  p_name text,
  p_price numeric,
  p_category_id uuid default null,
  p_description text default null,
  p_initial_stock integer default 0,
  p_is_expirable boolean default false,
  p_expiry_date date default null,
  p_weight_grams integer default null
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
declare
  v_user uuid := auth.uid();
  v_product uuid;
  v_slug_base text;
  v_slug text;
begin
  perform private.require_active_account();
  if v_user is null then
    raise exception 'not_authenticated' using errcode='42501';
  end if;

  if p_name is null or length(trim(p_name)) < 2 or length(trim(p_name)) > 180 then
    raise exception 'name_invalid' using errcode='22023';
  end if;

  if p_price is null or p_price < 0 then
    raise exception 'price_invalid' using errcode='22023';
  end if;

  if p_initial_stock is null or p_initial_stock < 0 or p_initial_stock > 1000000 then
    raise exception 'stock_invalid' using errcode='22023';
  end if;

  if p_is_expirable and p_expiry_date is null then
    raise exception 'expiry_date_required' using errcode='22023';
  end if;

  if p_is_expirable and p_expiry_date < current_date then
    raise exception 'expiry_date_invalid' using errcode='22023';
  end if;

  if p_weight_grams is not null and (p_weight_grams < 1 or p_weight_grams > 2000000) then
    raise exception 'weight_invalid' using errcode='22023';
  end if;

  if not exists (
    select 1
    from public.shops s
    join public.sellers se on se.id=s.seller_id
    where s.id=p_shop_id
      and se.user_id=v_user
  ) then
    raise exception 'shop_not_owned' using errcode='42501';
  end if;

  if p_category_id is not null and not exists (
    select 1 from public.categories c
    where c.id=p_category_id and c.is_active=true
  ) then
    raise exception 'category_invalid' using errcode='22023';
  end if;

  v_slug_base := regexp_replace(lower(trim(p_name)), '[^a-z0-9]+', '-', 'g');
  v_slug_base := regexp_replace(v_slug_base, '(^-|-$)', '', 'g');
  if v_slug_base is null or v_slug_base='' then
    v_slug_base := 'produit';
  end if;
  v_slug := v_slug_base || '-' || substring(md5(gen_random_uuid()::text),1,8);

  insert into public.products(
    shop_id, category_id, name, slug, description, price,
    status, is_expirable, expiry_date, weight_grams
  )
  values(
    p_shop_id, p_category_id, trim(p_name), v_slug,
    nullif(trim(coalesce(p_description,'')), ''),
    p_price, 'DRAFT', p_is_expirable, p_expiry_date, p_weight_grams
  )
  returning id into v_product;

  insert into public.inventory(product_id, quantity, reserved_quantity)
  values(v_product, p_initial_stock, 0);

  return v_product;
end;
$function$;

revoke all on function public.create_seller_product(uuid, text, numeric, uuid, text, integer, boolean, date, integer) from public, anon;
grant execute on function public.create_seller_product(uuid, text, numeric, uuid, text, integer, boolean, date, integer) to authenticated;

-- Changer le poids d'un article existant.
create or replace function public.seller_set_product_weight(
  p_product_id uuid,
  p_weight_grams integer
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
declare
  v_user uuid := (select auth.uid());
  v_shop uuid;
begin
  perform private.require_active_account();
  if v_user is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  select shop_id into v_shop from public.products where id = p_product_id;
  if v_shop is null then
    raise exception 'product_not_found' using errcode = 'P0002';
  end if;

  if not exists (
    select 1 from public.shops s
    join public.sellers se on se.id = s.seller_id
    where s.id = v_shop and se.user_id = v_user
  ) and not private.has_active_seller_access(v_shop, 'products') then
    raise exception 'shop_not_owned' using errcode = '42501';
  end if;

  if p_weight_grams is null or p_weight_grams < 1 or p_weight_grams > 2000000 then
    raise exception 'weight_invalid' using errcode = '22023';
  end if;

  update public.products
     set weight_grams = p_weight_grams, updated_at = now()
   where id = p_product_id;
end;
$function$;

revoke all on function public.seller_set_product_weight(uuid, integer) from public, anon;
grant execute on function public.seller_set_product_weight(uuid, integer) to authenticated;

-- 4. Règles sur chaque article : catégorie de la boutique et poids.
create or replace function private.enforce_shop_category()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
declare
  v_category_changed boolean;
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
  end if;

  if (v_category_changed or new.weight_grams is distinct from old.weight_grams)
     and new.weight_grams is null
     and not private.category_without_weight(new.category_id) then
    raise exception 'weight_required' using errcode = '22023';
  end if;

  return new;
end;
$function$;

revoke all on function private.enforce_shop_category() from public, anon, authenticated;

drop trigger if exists products_enforce_shop_category on public.products;
create trigger products_enforce_shop_category
  before insert or update of category_id, shop_id, weight_grams on public.products
  for each row execute function private.enforce_shop_category();

commit;
