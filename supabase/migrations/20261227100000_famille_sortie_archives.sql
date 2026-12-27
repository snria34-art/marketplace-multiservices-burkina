-- Une famille par boutique : un article archivé ou refusé hors de la famille
-- ne peut pas revenir, et un article ne repart en vente que dans une
-- catégorie encore cochée par la boutique.
begin;

create or replace function private.enforce_shop_category()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
declare
  v_category_changed boolean;
  v_leaves_archive boolean;
  v_to_sale boolean;
  v_family uuid;
begin
  -- Base de données, migrations et équipe de la plateforme : pas de limite.
  if (select auth.uid()) is null or private.is_admin() then
    return new;
  end if;

  v_category_changed := tg_op = 'INSERT'
    or new.category_id is distinct from old.category_id
    or new.shop_id is distinct from old.shop_id;
  v_leaves_archive := tg_op = 'UPDATE'
    and new.status is distinct from old.status
    and old.status in ('ARCHIVED'::public.product_status, 'REJECTED'::public.product_status);
  v_to_sale := tg_op = 'UPDATE'
    and new.status is distinct from old.status
    and new.status in ('PENDING_REVIEW'::public.product_status, 'ACTIVE'::public.product_status);

  if v_category_changed or v_leaves_archive or v_to_sale then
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

  -- Nouvel article, article déplacé ou sorti des archives : dans la famille.
  if v_category_changed or v_leaves_archive then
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
      or v_to_sale)
     and new.weight_grams is null
     and not private.category_without_weight(new.category_id) then
    raise exception 'weight_required' using errcode = '22023';
  end if;

  return new;
end;
$function$;

revoke all on function private.enforce_shop_category() from public, anon, authenticated;

commit;
