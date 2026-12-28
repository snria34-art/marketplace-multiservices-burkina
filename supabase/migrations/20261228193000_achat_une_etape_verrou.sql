-- Achat en une étape : verrouiller le client avant de mettre son panier de
-- côté, comme add_to_cart. Sans cela, un ajout au panier fait au même moment
-- depuis un autre appareil (client sans panier) pouvait se glisser dans la
-- commande de l'article seul.
create or replace function private.buy_now_park_cart(p_user uuid)
returns uuid
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_parked uuid;
begin
  perform 1 from public.profiles where id = p_user for update;

  select id into v_parked
  from public.carts
  where customer_id = p_user
    and status = 'ACTIVE'
  for update;

  if v_parked is not null then
    update public.carts set status = 'ABANDONED' where id = v_parked;
  end if;
  return v_parked;
end;
$function$;

revoke all on function private.buy_now_park_cart(uuid) from public, anon, authenticated;
