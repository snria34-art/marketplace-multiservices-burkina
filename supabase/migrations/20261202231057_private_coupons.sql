-- Coupons privés et coupon « première commande » :
--  * visibility PUBLIC (affiché sur les fiches produit) ou PRIVATE (réservé aux
--    clients qui l'ont reçu, jamais affiché ni lisible par les autres) ;
--  * first_order_only : valable seulement pour une première commande payée ;
--  * le vendeur l'offre à ses clients (ceux qui ont déjà acheté chez lui),
--    l'admin à un client (par téléphone) ou à tous les clients ;
--  * chaque bénéficiaire est notifié et retrouve ses coupons dans « Mes coupons ».

alter table public.coupons
  add column if not exists visibility text not null default 'PUBLIC',
  add column if not exists first_order_only boolean not null default false;
alter table public.coupons drop constraint if exists coupons_visibility_valid;
alter table public.coupons add constraint coupons_visibility_valid
  check (visibility in ('PUBLIC','PRIVATE'));

create table if not exists public.coupon_recipients (
  coupon_id uuid not null references public.coupons(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  granted_by uuid references auth.users(id) on delete set null,
  granted_at timestamptz not null default now(),
  primary key (coupon_id, user_id)
);
create index if not exists coupon_recipients_user_idx on public.coupon_recipients(user_id);
alter table public.coupon_recipients enable row level security;
drop policy if exists coupon_recipients_own on public.coupon_recipients;
create policy coupon_recipients_own on public.coupon_recipients
  for select to authenticated using (user_id = (select auth.uid()));
revoke insert, update, delete on public.coupon_recipients from anon, authenticated;
grant select on public.coupon_recipients to authenticated;

-- Lecture : les coupons privés ne sont visibles que de leurs bénéficiaires et du vendeur.
drop policy if exists coupons_select on public.coupons;
create policy coupons_select on public.coupons for select to anon, authenticated
using (
  (active = true and now() >= starts_at and now() <= ends_at and visibility = 'PUBLIC')
  or seller_id in (select s.id from public.sellers s where s.user_id = (select auth.uid()))
  or exists (select 1 from public.coupon_recipients r
             where r.coupon_id = coupons.id and r.user_id = (select auth.uid()))
);

-- Contrôle d'éligibilité commun au paiement et à l'aperçu.
create or replace function private.assert_coupon_eligible(p_coupon_id uuid, p_user uuid)
returns void
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_coupon public.coupons%rowtype;
begin
  select * into v_coupon from public.coupons where id = p_coupon_id;
  if v_coupon.visibility = 'PRIVATE'
     and not exists (select 1 from public.coupon_recipients
                     where coupon_id = p_coupon_id and user_id = p_user) then
    raise exception 'coupon_invalid'; -- on ne révèle pas qu'un code privé existe
  end if;
  if v_coupon.first_order_only and exists (
       select 1 from public.orders o
       where o.customer_id = p_user
         and o.status not in ('PENDING_PAYMENT','CANCELLED')) then
    raise exception 'coupon_first_order_only';
  end if;
end;
$$;
revoke all on function private.assert_coupon_eligible(uuid, uuid) from public, anon, authenticated;

-- checkout_cart : contrôle d'éligibilité (modification ciblée).
do $patch$
declare
  v_def text := pg_get_functiondef('public.checkout_cart(uuid,jsonb,numeric,text,text)'::regprocedure);
begin
  if strpos(v_def, 'private.assert_coupon_eligible') > 0 then return; end if;
  if strpos(v_def, E'    v_coupon_id := v_coupon.id;\n') = 0 then
    raise exception 'checkout_cart_coupon_pattern_not_found';
  end if;
  v_def := replace(v_def, E'    v_coupon_id := v_coupon.id;\n',
    E'    perform private.assert_coupon_eligible(v_coupon.id, v_user);\n    v_coupon_id := v_coupon.id;\n');
  execute v_def;
end
$patch$;

-- preview_coupon : même contrôle.
do $patch$
declare
  v_def text := pg_get_functiondef('public.preview_coupon(uuid,text)'::regprocedure);
begin
  if strpos(v_def, 'private.assert_coupon_eligible') > 0 then return; end if;
  if strpos(v_def, E'    raise exception ''coupon_already_used'';\n  end if;\n') = 0 then
    raise exception 'preview_coupon_pattern_not_found';
  end if;
  v_def := replace(v_def, E'    raise exception ''coupon_already_used'';\n  end if;\n',
    E'    raise exception ''coupon_already_used'';\n  end if;\n  perform private.assert_coupon_eligible(v_coupon.id, v_user);\n');
  execute v_def;
end
$patch$;

-- Fiche produit : uniquement les coupons publics.
create or replace function public.product_coupons(p_product_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'code', c.code, 'discount_type', c.discount_type, 'discount_value', c.discount_value,
           'min_order_amount', c.min_order_amount, 'ends_at', c.ends_at,
           'first_order_only', c.first_order_only,
           'scope', case when c.seller_id is null then 'PLATFORM' else 'SHOP' end)
         order by (c.seller_id is null) desc, c.min_order_amount), '[]'::jsonb)
  from public.products p
  join public.shops sh on sh.id = p.shop_id
  join public.coupons c on (c.seller_id = sh.seller_id or c.seller_id is null)
  where p.id = p_product_id and p.status = 'ACTIVE'
    and c.visibility = 'PUBLIC'
    and c.active and now() >= c.starts_at and (c.ends_at is null or now() < c.ends_at)
    and (c.max_uses is null or c.used_count < c.max_uses);
$$;

-- Options d'un coupon (vendeur propriétaire, ou admin pour un coupon plateforme).
create or replace function public.set_coupon_options(p_coupon_id uuid, p_visibility text, p_first_order_only boolean)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_coupon public.coupons%rowtype;
begin
  perform private.require_active_account();
  if p_visibility not in ('PUBLIC','PRIVATE') then raise exception 'visibility_invalid'; end if;
  select * into v_coupon from public.coupons where id = p_coupon_id for update;
  if not found then raise exception 'coupon_not_found'; end if;
  if v_coupon.seller_id is null then
    if not private.is_admin() then raise exception 'admin_required'; end if;
  elsif v_coupon.seller_id is distinct from private.owned_seller_id((select auth.uid())) then
    raise exception 'coupon_not_owned';
  end if;
  update public.coupons set visibility = p_visibility, first_order_only = coalesce(p_first_order_only, false)
  where id = p_coupon_id;
end;
$$;
revoke all on function public.set_coupon_options(uuid, text, boolean) from public, anon;
grant execute on function public.set_coupon_options(uuid, text, boolean) to authenticated;

create or replace function private.notify_coupon_recipient(p_coupon_id uuid, p_user uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  c public.coupons%rowtype;
  v_from text;
begin
  select * into c from public.coupons where id = p_coupon_id;
  select coalesce((select sh.name from public.shops sh where sh.seller_id = c.seller_id
                   order by sh.created_at limit 1), 'Marketplace Burkina') into v_from;
  insert into public.notifications(user_id, type, title, body, data)
  values (p_user, 'coupon_granted', 'Un coupon pour vous',
          v_from || ' vous offre '
          || case when c.discount_type = 'PERCENT' then '−' || c.discount_value::integer || ' %'
                  else '−' || c.discount_value::integer || ' FCFA' end
          || case when c.min_order_amount > 0 then ' dès ' || c.min_order_amount::integer || ' FCFA' else '' end
          || '. Code : ' || c.code || '.',
          jsonb_build_object('coupon_code', c.code::text));
end;
$$;
revoke all on function private.notify_coupon_recipient(uuid, uuid) from public, anon, authenticated;

-- Vendeur : offrir un coupon à ses clients (tous, ou une liste).
create or replace function public.seller_grant_coupon(p_coupon_id uuid, p_user_ids uuid[] default null)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_seller uuid := private.owned_seller_id((select auth.uid()));
  v_user uuid;
  v_count integer := 0;
begin
  perform private.require_active_account();
  if v_seller is null then raise exception 'seller_required'; end if;
  if not exists (select 1 from public.coupons where id = p_coupon_id and seller_id = v_seller and active) then
    raise exception 'coupon_not_owned';
  end if;
  if p_user_ids is not null and cardinality(p_user_ids) > 500 then raise exception 'too_many_recipients'; end if;

  for v_user in
    select distinct o.customer_id
    from public.orders o
    join public.order_groups og on og.order_id = o.id
    join public.shops sh on sh.id = og.shop_id and sh.seller_id = v_seller
    where og.status in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP','IN_TRANSIT','DELIVERED')
      and (p_user_ids is null or o.customer_id = any(p_user_ids))
    limit 2000
  loop
    insert into public.coupon_recipients(coupon_id, user_id, granted_by)
    values (p_coupon_id, v_user, (select auth.uid()))
    on conflict do nothing;
    if found then
      perform private.notify_coupon_recipient(p_coupon_id, v_user);
      v_count := v_count + 1;
    end if;
  end loop;
  return v_count;
end;
$$;
revoke all on function public.seller_grant_coupon(uuid, uuid[]) from public, anon;
grant execute on function public.seller_grant_coupon(uuid, uuid[]) to authenticated;

-- Admin : offrir un coupon plateforme à un client (téléphone) ou à tous les clients.
create or replace function public.admin_grant_coupon(p_coupon_id uuid, p_phone text default null, p_all boolean default false)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid;
  v_count integer := 0;
  v_phone text := regexp_replace(coalesce(p_phone,''), '[^0-9+]', '', 'g');
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required'; end if;
  if not exists (select 1 from public.coupons where id = p_coupon_id and seller_id is null and active) then
    raise exception 'coupon_not_found';
  end if;
  if not coalesce(p_all, false) and length(v_phone) < 8 then raise exception 'phone_required'; end if;
  if coalesce(p_all, false) then perform private.require_recent_code(); end if;

  for v_user in
    select p.id from public.profiles p
    where coalesce(p.status::text, 'ACTIVE') = 'ACTIVE'
      and (coalesce(p_all, false)
           or regexp_replace(coalesce(p.phone,''), '[^0-9+]', '', 'g') in (v_phone, '+226' || v_phone, ltrim(v_phone, '+')))
    limit 50000
  loop
    insert into public.coupon_recipients(coupon_id, user_id, granted_by)
    values (p_coupon_id, v_user, (select auth.uid()))
    on conflict do nothing;
    if found then
      perform private.notify_coupon_recipient(p_coupon_id, v_user);
      v_count := v_count + 1;
    end if;
  end loop;
  if v_count = 0 and not coalesce(p_all, false) then raise exception 'customer_not_found'; end if;
  return v_count;
end;
$$;
revoke all on function public.admin_grant_coupon(uuid, text, boolean) from public, anon;
grant execute on function public.admin_grant_coupon(uuid, text, boolean) to authenticated;

-- Client : mes coupons (reçus + coupons plateforme publics), avec état.
create or replace function public.my_coupons()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  v_has_order boolean;
begin
  perform private.require_active_account();
  select exists (select 1 from public.orders where customer_id = v_user
                 and status not in ('PENDING_PAYMENT','CANCELLED')) into v_has_order;
  return coalesce((select jsonb_agg(x order by (x->>'usable')::boolean desc, x->>'ends_at') from (
    select jsonb_build_object(
      'code', c.code, 'discount_type', c.discount_type, 'discount_value', c.discount_value,
      'min_order_amount', c.min_order_amount, 'ends_at', c.ends_at,
      'scope', case when c.seller_id is null then 'PLATFORM' else 'SHOP' end,
      'shop_name', (select sh.name from public.shops sh where sh.seller_id = c.seller_id order by sh.created_at limit 1),
      'private', c.visibility = 'PRIVATE',
      'first_order_only', c.first_order_only,
      'used', exists (select 1 from public.coupon_usage u where u.coupon_id = c.id and u.user_id = v_user),
      'usable', c.active and now() >= c.starts_at and (c.ends_at is null or now() < c.ends_at)
                and (c.max_uses is null or c.used_count < c.max_uses)
                and not exists (select 1 from public.coupon_usage u where u.coupon_id = c.id and u.user_id = v_user)
                and not (c.first_order_only and v_has_order)) x
    from public.coupons c
    where (c.visibility = 'PRIVATE' and exists (select 1 from public.coupon_recipients r
                                                where r.coupon_id = c.id and r.user_id = v_user))
       or (c.visibility = 'PUBLIC' and c.seller_id is null and c.active
           and (c.ends_at is null or now() < c.ends_at))
    limit 100) s), '[]'::jsonb);
end;
$$;
revoke all on function public.my_coupons() from public, anon;
grant execute on function public.my_coupons() to authenticated;

-- Liste admin : visibilité, première commande, nombre de bénéficiaires.
do $patch$
declare
  v_def text := pg_get_functiondef('public.admin_list_platform_coupons()'::regprocedure);
begin
  if strpos(v_def, 'first_order_only') > 0 then return; end if;
  if strpos(v_def, $s$'active', c.active,$s$) = 0 then raise exception 'admin_list_pattern_not_found'; end if;
  v_def := replace(v_def, $s$'active', c.active,$s$,
    $s$'active', c.active, 'visibility', c.visibility, 'first_order_only', c.first_order_only,
      'recipients', (select count(*) from public.coupon_recipients r where r.coupon_id = c.id),$s$);
  execute v_def;
end
$patch$;
