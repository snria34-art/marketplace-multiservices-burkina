-- Sécurité et performance, suite à l'analyse Supabase du 15 décembre 2026.
--
-- 1) Exécution anonyme retirée sur trois fonctions internes que l'application n'appelle pas
--    directement : ad_daily_price (utilisée seulement par des fonctions réservées aux comptes
--    connectés), quote_restaurant_menu_item et snapshot_restaurant_item_customizations (panier).
-- 2) Une seule règle de lecture par rôle sur six tables restaurant et géographie. Les règles
--    permissives se cumulaient (avertissement de performance). Les conditions de lecture et
--    d'écriture restent identiques : la règle ALL est découpée en insertion, modification et
--    suppression, et la lecture est fusionnée en une règle par rôle.

do $$
declare
  r record;
begin
  for r in
    select p.oid::regprocedure as sig
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname in ('ad_daily_price', 'quote_restaurant_menu_item', 'snapshot_restaurant_item_customizations')
  loop
    execute format('revoke execute on function %s from anon', r.sig);
  end loop;
end
$$;

-- bf_quartiers : lecture ouverte inchangée ; écriture réservée à l'administrateur.
drop policy if exists bf_quartiers_admin on public.bf_quartiers;

create policy bf_quartiers_admin_insert on public.bf_quartiers
  for insert to authenticated
  with check (private.is_admin());

create policy bf_quartiers_admin_update on public.bf_quartiers
  for update to authenticated
  using (private.is_admin())
  with check (private.is_admin());

create policy bf_quartiers_admin_delete on public.bf_quartiers
  for delete to authenticated
  using (private.is_admin());

-- restaurant_menus
drop policy if exists restaurant_public_menu on public.restaurant_menus;
drop policy if exists restaurant_seller_menu_read on public.restaurant_menus;

create policy restaurant_menus_read_anon on public.restaurant_menus
  for select to anon
  using (restaurant_menus.active = true);

create policy restaurant_menus_read_auth on public.restaurant_menus
  for select to authenticated
  using (
    restaurant_menus.active = true
    or exists (
      select 1
      from restaurant_profiles rp
      join shops s on s.id = rp.shop_id
      join sellers se on se.id = s.seller_id
      where rp.id = restaurant_menus.restaurant_id
        and se.user_id = (select auth.uid())
    )
  );

-- restaurant_menu_items
drop policy if exists restaurant_public_items on public.restaurant_menu_items;
drop policy if exists restaurant_seller_item_read on public.restaurant_menu_items;

create policy restaurant_menu_items_read_anon on public.restaurant_menu_items
  for select to anon
  using (restaurant_menu_items.active = true);

create policy restaurant_menu_items_read_auth on public.restaurant_menu_items
  for select to authenticated
  using (
    restaurant_menu_items.active = true
    or exists (
      select 1
      from restaurant_menus m
      join restaurant_profiles rp on rp.id = m.restaurant_id
      join shops s on s.id = rp.shop_id
      join sellers se on se.id = s.seller_id
      where m.id = restaurant_menu_items.menu_id
        and se.user_id = (select auth.uid())
    )
  );

-- restaurant_profiles
drop policy if exists restaurant_public_profile on public.restaurant_profiles;
drop policy if exists restaurant_seller_profile_read on public.restaurant_profiles;

create policy restaurant_profiles_read_anon on public.restaurant_profiles
  for select to anon
  using (
    exists (
      select 1
      from shops s
      where s.id = restaurant_profiles.shop_id
        and s.status = 'ACTIVE'::shop_status
        and s.verification_status = 'VERIFIED'::verification_status
    )
  );

create policy restaurant_profiles_read_auth on public.restaurant_profiles
  for select to authenticated
  using (
    exists (
      select 1
      from shops s
      where s.id = restaurant_profiles.shop_id
        and s.status = 'ACTIVE'::shop_status
        and s.verification_status = 'VERIFIED'::verification_status
    )
    or exists (
      select 1
      from shops s
      join sellers se on se.id = s.seller_id
      where s.id = restaurant_profiles.shop_id
        and se.user_id = (select auth.uid())
    )
  );

-- restaurant_menu_item_option_groups
drop policy if exists restaurant_active_option_groups_read on public.restaurant_menu_item_option_groups;
drop policy if exists restaurant_seller_option_groups_manage on public.restaurant_menu_item_option_groups;

create policy restaurant_option_groups_read_anon on public.restaurant_menu_item_option_groups
  for select to anon
  using (
    restaurant_menu_item_option_groups.active = true
    and exists (
      select 1
      from restaurant_menu_items mi
      join restaurant_menus m on m.id = mi.menu_id
      where mi.id = restaurant_menu_item_option_groups.menu_item_id
        and mi.active = true
        and m.active = true
    )
  );

create policy restaurant_option_groups_read_auth on public.restaurant_menu_item_option_groups
  for select to authenticated
  using (
    (
      restaurant_menu_item_option_groups.active = true
      and exists (
        select 1
        from restaurant_menu_items mi
        join restaurant_menus m on m.id = mi.menu_id
        where mi.id = restaurant_menu_item_option_groups.menu_item_id
          and mi.active = true
          and m.active = true
      )
    )
    or exists (
      select 1
      from restaurant_menu_items mi
      join restaurant_menus m on m.id = mi.menu_id
      join restaurant_profiles rp on rp.id = m.restaurant_id
      join shops s on s.id = rp.shop_id
      join sellers se on se.id = s.seller_id
      where mi.id = restaurant_menu_item_option_groups.menu_item_id
        and se.user_id = (select auth.uid())
    )
  );

create policy restaurant_option_groups_seller_insert on public.restaurant_menu_item_option_groups
  for insert to authenticated
  with check (
    exists (
      select 1
      from restaurant_menu_items mi
      join restaurant_menus m on m.id = mi.menu_id
      join restaurant_profiles rp on rp.id = m.restaurant_id
      join shops s on s.id = rp.shop_id
      join sellers se on se.id = s.seller_id
      where mi.id = restaurant_menu_item_option_groups.menu_item_id
        and se.user_id = (select auth.uid())
    )
  );

create policy restaurant_option_groups_seller_update on public.restaurant_menu_item_option_groups
  for update to authenticated
  using (
    exists (
      select 1
      from restaurant_menu_items mi
      join restaurant_menus m on m.id = mi.menu_id
      join restaurant_profiles rp on rp.id = m.restaurant_id
      join shops s on s.id = rp.shop_id
      join sellers se on se.id = s.seller_id
      where mi.id = restaurant_menu_item_option_groups.menu_item_id
        and se.user_id = (select auth.uid())
    )
  )
  with check (
    exists (
      select 1
      from restaurant_menu_items mi
      join restaurant_menus m on m.id = mi.menu_id
      join restaurant_profiles rp on rp.id = m.restaurant_id
      join shops s on s.id = rp.shop_id
      join sellers se on se.id = s.seller_id
      where mi.id = restaurant_menu_item_option_groups.menu_item_id
        and se.user_id = (select auth.uid())
    )
  );

create policy restaurant_option_groups_seller_delete on public.restaurant_menu_item_option_groups
  for delete to authenticated
  using (
    exists (
      select 1
      from restaurant_menu_items mi
      join restaurant_menus m on m.id = mi.menu_id
      join restaurant_profiles rp on rp.id = m.restaurant_id
      join shops s on s.id = rp.shop_id
      join sellers se on se.id = s.seller_id
      where mi.id = restaurant_menu_item_option_groups.menu_item_id
        and se.user_id = (select auth.uid())
    )
  );

-- restaurant_menu_item_options
drop policy if exists restaurant_active_options_read on public.restaurant_menu_item_options;
drop policy if exists restaurant_seller_options_manage on public.restaurant_menu_item_options;

create policy restaurant_options_read_anon on public.restaurant_menu_item_options
  for select to anon
  using (
    restaurant_menu_item_options.active = true
    and exists (
      select 1
      from restaurant_menu_item_option_groups g
      join restaurant_menu_items mi on mi.id = g.menu_item_id
      join restaurant_menus m on m.id = mi.menu_id
      where g.id = restaurant_menu_item_options.option_group_id
        and g.active = true
        and mi.active = true
        and m.active = true
    )
    and (
      (
        restaurant_menu_item_options.linked_product_id is null
        and exists (
          select 1
          from restaurant_menu_item_option_groups g
          where g.id = restaurant_menu_item_options.option_group_id
            and g.component_type = 'CUSTOM'::text
        )
      )
      or (
        restaurant_menu_item_options.linked_product_id is not null
        and exists (
          select 1
          from products p
          join restaurant_menu_item_option_groups g on g.id = restaurant_menu_item_options.option_group_id
          join restaurant_menu_items mi on mi.id = g.menu_item_id
          join restaurant_menus m on m.id = mi.menu_id
          join restaurant_profiles rp on rp.id = m.restaurant_id
          where p.id = restaurant_menu_item_options.linked_product_id
            and p.shop_id = rp.shop_id
            and p.status = 'ACTIVE'::product_status
        )
      )
    )
  );

create policy restaurant_options_read_auth on public.restaurant_menu_item_options
  for select to authenticated
  using (
    (
      restaurant_menu_item_options.active = true
      and exists (
        select 1
        from restaurant_menu_item_option_groups g
        join restaurant_menu_items mi on mi.id = g.menu_item_id
        join restaurant_menus m on m.id = mi.menu_id
        where g.id = restaurant_menu_item_options.option_group_id
          and g.active = true
          and mi.active = true
          and m.active = true
      )
      and (
        (
          restaurant_menu_item_options.linked_product_id is null
          and exists (
            select 1
            from restaurant_menu_item_option_groups g
            where g.id = restaurant_menu_item_options.option_group_id
              and g.component_type = 'CUSTOM'::text
          )
        )
        or (
          restaurant_menu_item_options.linked_product_id is not null
          and exists (
            select 1
            from products p
            join restaurant_menu_item_option_groups g on g.id = restaurant_menu_item_options.option_group_id
            join restaurant_menu_items mi on mi.id = g.menu_item_id
            join restaurant_menus m on m.id = mi.menu_id
            join restaurant_profiles rp on rp.id = m.restaurant_id
            where p.id = restaurant_menu_item_options.linked_product_id
              and p.shop_id = rp.shop_id
              and p.status = 'ACTIVE'::product_status
          )
        )
      )
    )
    or exists (
      select 1
      from restaurant_menu_item_option_groups g
      join restaurant_menu_items mi on mi.id = g.menu_item_id
      join restaurant_menus m on m.id = mi.menu_id
      join restaurant_profiles rp on rp.id = m.restaurant_id
      join shops s on s.id = rp.shop_id
      join sellers se on se.id = s.seller_id
      where g.id = restaurant_menu_item_options.option_group_id
        and se.user_id = (select auth.uid())
    )
  );

create policy restaurant_options_seller_insert on public.restaurant_menu_item_options
  for insert to authenticated
  with check (
    exists (
      select 1
      from restaurant_menu_item_option_groups g
      join restaurant_menu_items mi on mi.id = g.menu_item_id
      join restaurant_menus m on m.id = mi.menu_id
      join restaurant_profiles rp on rp.id = m.restaurant_id
      join shops s on s.id = rp.shop_id
      join sellers se on se.id = s.seller_id
      where g.id = restaurant_menu_item_options.option_group_id
        and se.user_id = (select auth.uid())
    )
  );

create policy restaurant_options_seller_update on public.restaurant_menu_item_options
  for update to authenticated
  using (
    exists (
      select 1
      from restaurant_menu_item_option_groups g
      join restaurant_menu_items mi on mi.id = g.menu_item_id
      join restaurant_menus m on m.id = mi.menu_id
      join restaurant_profiles rp on rp.id = m.restaurant_id
      join shops s on s.id = rp.shop_id
      join sellers se on se.id = s.seller_id
      where g.id = restaurant_menu_item_options.option_group_id
        and se.user_id = (select auth.uid())
    )
  )
  with check (
    exists (
      select 1
      from restaurant_menu_item_option_groups g
      join restaurant_menu_items mi on mi.id = g.menu_item_id
      join restaurant_menus m on m.id = mi.menu_id
      join restaurant_profiles rp on rp.id = m.restaurant_id
      join shops s on s.id = rp.shop_id
      join sellers se on se.id = s.seller_id
      where g.id = restaurant_menu_item_options.option_group_id
        and se.user_id = (select auth.uid())
    )
  );

create policy restaurant_options_seller_delete on public.restaurant_menu_item_options
  for delete to authenticated
  using (
    exists (
      select 1
      from restaurant_menu_item_option_groups g
      join restaurant_menu_items mi on mi.id = g.menu_item_id
      join restaurant_menus m on m.id = mi.menu_id
      join restaurant_profiles rp on rp.id = m.restaurant_id
      join shops s on s.id = rp.shop_id
      join sellers se on se.id = s.seller_id
      where g.id = restaurant_menu_item_options.option_group_id
        and se.user_id = (select auth.uid())
    )
  );
