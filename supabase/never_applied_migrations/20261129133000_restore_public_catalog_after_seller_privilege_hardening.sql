begin;

create or replace function private.auth_user_owns_shop(p_shop_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select
    (select auth.uid()) is not null
    and p_shop_id is not null
    and exists (
      select 1
      from public.shops sh
      join public.sellers se on se.id = sh.seller_id
      where sh.id = p_shop_id
        and se.user_id = (select auth.uid())
    );
$function$;

alter function private.auth_user_owns_shop(uuid) owner to postgres;
revoke all on function private.auth_user_owns_shop(uuid) from public, anon, authenticated;
grant usage on schema private to authenticated;
grant execute on function private.auth_user_owns_shop(uuid) to authenticated;

drop policy if exists shops_owner_read on public.shops;
drop policy if exists shops_read on public.shops;
drop policy if exists shops_authenticated_read on public.shops;
drop policy if exists shops_owner_update on public.shops;

create policy shops_public_read
on public.shops
for select to anon
using (
  status = 'ACTIVE'::public.shop_status
  and verification_status = 'VERIFIED'::public.verification_status
);

create policy shops_authenticated_read
on public.shops
for select to authenticated
using (
  (
    status = 'ACTIVE'::public.shop_status
    and verification_status = 'VERIFIED'::public.verification_status
  )
  or private.is_admin()
  or private.auth_user_owns_shop(id)
  or private.has_active_seller_access(id, 'shop_profile'::text)
);

create policy shops_owner_update
on public.shops
for update to authenticated
using (private.auth_user_owns_shop(id))
with check (private.auth_user_owns_shop(id));

drop policy if exists products_owner_read on public.products;
drop policy if exists products_read on public.products;
drop policy if exists products_authenticated_read on public.products;
drop policy if exists products_shared_access_read on public.products;
drop policy if exists products_owner_insert on public.products;
drop policy if exists products_owner_update on public.products;

create policy products_read
on public.products
for select to anon
using (
  status = 'ACTIVE'::public.product_status
  and (
    not is_expirable
    or expiry_date is null
    or expiry_date >= current_date
  )
  and exists (
    select 1
    from public.shops sh
    where sh.id = products.shop_id
      and sh.status = 'ACTIVE'::public.shop_status
      and sh.verification_status = 'VERIFIED'::public.verification_status
  )
);

create policy products_authenticated_read
on public.products
for select to authenticated
using (
  private.is_admin()
  or (
    status = 'ACTIVE'::public.product_status
    and (
      not is_expirable
      or expiry_date is null
      or expiry_date >= current_date
    )
    and exists (
      select 1
      from public.shops sh
      where sh.id = products.shop_id
        and sh.status = 'ACTIVE'::public.shop_status
        and sh.verification_status = 'VERIFIED'::public.verification_status
    )
  )
  or private.auth_user_owns_shop(shop_id)
  or (
    status <> 'ARCHIVED'::public.product_status
    and private.has_active_seller_access(shop_id, 'products'::text)
  )
);

create policy products_owner_insert
on public.products
for insert to authenticated
with check (private.auth_user_owns_shop(shop_id));

create policy products_owner_update
on public.products
for update to authenticated
using (private.auth_user_owns_shop(shop_id))
with check (private.auth_user_owns_shop(shop_id));

revoke select on table public.sellers from public, anon, authenticated;
revoke select (
  id,
  user_id,
  business_name,
  business_phone,
  verification_status,
  created_at,
  updated_at
) on table public.sellers from public, anon, authenticated;
grant select (id, business_name, verification_status)
  on table public.sellers
  to anon;
grant select (
  id,
  user_id,
  business_name,
  business_phone,
  verification_status,
  created_at,
  updated_at
) on table public.sellers to authenticated;

commit;
