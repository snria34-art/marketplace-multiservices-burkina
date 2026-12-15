-- Corrections des forfaits mensuels, suite à l'analyse Supabase.
--
-- 1) Une seule règle de lecture par type d'utilisateur : auparavant, les connectés
--    cumulaient deux règles permissives sur la même lecture. Les visiteurs voient les
--    forfaits actifs des boutiques actives et vérifiées ; les connectés voient la même
--    chose, plus tous les forfaits de leurs propres restaurants.
-- 2) Index sur la clé étrangère plan_id des abonnements, pour les jointures et les
--    contrôles lors de la suppression d'un forfait.

drop policy if exists restaurant_meal_plans_public_read on public.restaurant_meal_plans;
drop policy if exists restaurant_meal_plans_seller_read on public.restaurant_meal_plans;

create policy restaurant_meal_plans_public_read on public.restaurant_meal_plans
  for select to anon
  using (
    active and exists (
      select 1
      from public.restaurant_profiles rp
      join public.shops sh on sh.id = rp.shop_id
      where rp.id = restaurant_meal_plans.restaurant_id
        and sh.status = 'ACTIVE'
        and sh.verification_status = 'VERIFIED'
    )
  );

create policy restaurant_meal_plans_read_authenticated on public.restaurant_meal_plans
  for select to authenticated
  using (
    (
      active and exists (
        select 1
        from public.restaurant_profiles rp
        join public.shops sh on sh.id = rp.shop_id
        where rp.id = restaurant_meal_plans.restaurant_id
          and sh.status = 'ACTIVE'
          and sh.verification_status = 'VERIFIED'
      )
    )
    or exists (
      select 1
      from public.restaurant_profiles rp
      where rp.id = restaurant_meal_plans.restaurant_id
        and private.is_my_shop(rp.shop_id)
    )
  );

create index if not exists restaurant_meal_subscriptions_plan_idx
  on public.restaurant_meal_subscriptions (plan_id);
