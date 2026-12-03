-- Correctif : les visiteurs non connectés (rôle anon) ne pouvaient pas charger le
-- catalogue (« permission denied for table sellers »). Les règles de lecture de
-- products, shops, promotions et coupons consultaient directement les tables
-- sellers et coupon_recipients, que le rôle anon n'a pas le droit de lire.
-- On passe par deux fonctions de contrôle (security definer) qui répondent
-- simplement « non » pour un visiteur. Aucune donnée n'est rendue plus visible.

create or replace function private.is_my_seller(p_seller_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select (select auth.uid()) is not null
     and exists (select 1 from public.sellers s where s.id = p_seller_id and s.user_id = (select auth.uid()));
$$;
revoke all on function private.is_my_seller(uuid) from public;
grant execute on function private.is_my_seller(uuid) to anon, authenticated;

create or replace function private.is_my_shop(p_shop_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select (select auth.uid()) is not null
     and exists (select 1 from public.shops sh join public.sellers s on s.id = sh.seller_id
                 where sh.id = p_shop_id and s.user_id = (select auth.uid()));
$$;
revoke all on function private.is_my_shop(uuid) from public;
grant execute on function private.is_my_shop(uuid) to anon, authenticated;

create or replace function private.is_coupon_recipient(p_coupon_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select (select auth.uid()) is not null
     and exists (select 1 from public.coupon_recipients r
                 where r.coupon_id = p_coupon_id and r.user_id = (select auth.uid()));
$$;
revoke all on function private.is_coupon_recipient(uuid) from public;
grant execute on function private.is_coupon_recipient(uuid) to anon, authenticated;

alter policy products_read on public.products using (
  private.is_admin()
  or ((status = 'ACTIVE'::public.product_status)
      and ((not is_expirable) or expiry_date is null or expiry_date >= current_date)
      and exists (select 1 from public.shops s where s.id = products.shop_id
                  and s.status = 'ACTIVE'::public.shop_status
                  and s.verification_status = 'VERIFIED'::public.verification_status))
  or private.is_my_shop(shop_id));

alter policy shops_read on public.shops using (
  ((status = 'ACTIVE'::public.shop_status) and (verification_status = 'VERIFIED'::public.verification_status))
  or private.is_my_seller(seller_id));

alter policy promotions_select on public.promotions using (
  ((active = true) and (now() >= starts_at) and (now() <= ends_at))
  or private.is_my_seller(seller_id));

alter policy coupons_select on public.coupons using (
  (active = true and now() >= starts_at and now() <= ends_at and visibility = 'PUBLIC')
  or private.is_my_seller(seller_id)
  or private.is_coupon_recipient(id));
