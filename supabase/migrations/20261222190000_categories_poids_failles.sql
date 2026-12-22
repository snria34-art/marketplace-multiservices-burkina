-- Corrige deux failles de la règle « catégories par boutique et poids ».
-- 1. Une boutique ne peut plus décocher une catégorie qui a encore des articles.
-- 2. Un article sans poids ne peut plus partir en validation ni en vente.
begin;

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

  -- Une catégorie qui a encore des articles en vente ou en attente ne peut pas être retirée.
  if exists (
    select 1 from public.products p
    where p.shop_id = p_shop_id
      and p.category_id is not null
      and not (p.category_id = any(v_ids))
      and p.status not in ('ARCHIVED'::public.product_status, 'REJECTED'::public.product_status)
  ) then
    raise exception 'category_in_use' using errcode = '22023';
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

drop trigger if exists products_enforce_shop_category on public.products;
create trigger products_enforce_shop_category
  before insert or update of category_id, shop_id, weight_grams, status on public.products
  for each row execute function private.enforce_shop_category();

commit;
