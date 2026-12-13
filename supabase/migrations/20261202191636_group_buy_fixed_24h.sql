-- Décision du propriétaire (2026-12-02) : tout achat groupé dure 24 heures,
-- pour tous les produits. Le vendeur ne choisit plus la durée.
-- La clôture automatique (toutes les 5 min) ferme chaque groupe à sa 24e heure.

update public.products set group_duration_hours = 24 where group_duration_hours <> 24;
alter table public.products alter column group_duration_hours set default 24;

alter table public.products drop constraint if exists products_group_offer_valid;
alter table public.products add constraint products_group_offer_valid check (
  group_target between 2 and 50
  and group_duration_hours = 24
  and (group_price is null or (group_price > 0 and group_price < price))
);

comment on column public.products.group_duration_hours is
  'Toujours 24 : durée d''un achat groupé à partir du paiement de celui qui le lance.';

-- Les groupes déjà créés suivent la même règle.
update public.group_buys set duration_hours = 24
 where duration_hours is distinct from 24 and status in ('PENDING','OPEN');

-- p_duration_hours est conservé pour compatibilité mais ignoré.
create or replace function public.set_product_group_offer(
  p_product_id uuid,
  p_group_price numeric,
  p_group_target integer default 2,
  p_duration_hours integer default 24)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated'; end if;

  if not exists (
    select 1 from public.products p
    join public.shops s on s.id = p.shop_id
    where p.id = p_product_id
      and s.seller_id = private.owned_seller_id(v_user)) then
    raise exception 'product_not_owned';
  end if;

  perform private.require_recent_code();

  if p_group_price is not null and p_group_target is null then
    raise exception 'group_offer_invalid';
  end if;

  update public.products
     set group_price = p_group_price,
         group_target = coalesce(p_group_target, group_target),
         group_duration_hours = 24,
         updated_at = now()
   where id = p_product_id;
end;
$$;

revoke all on function public.set_product_group_offer(uuid, numeric, integer, integer) from public, anon;
grant execute on function public.set_product_group_offer(uuid, numeric, integer, integer) to authenticated;
