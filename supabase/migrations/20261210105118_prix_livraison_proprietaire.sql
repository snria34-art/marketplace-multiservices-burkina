-- Le propriétaire fixe, modifie, active/désactive et supprime les règles de prix de livraison.
create or replace function public.owner_delivery_settings()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  if not private.is_owner() then raise exception 'owner_only'; end if;
  return jsonb_build_object(
    'mode', coalesce((select s.value ->> 'mode' from public.platform_settings s where s.key = 'delivery_fee_mode'), 'FREE'),
    'rules', coalesce((select jsonb_agg(jsonb_build_object(
        'id', r.id, 'name', r.name, 'min_distance_km', r.min_distance_km,
        'max_distance_km', r.max_distance_km, 'base_fee', r.base_fee,
        'per_km_fee', r.per_km_fee, 'per_stop_fee', r.per_stop_fee, 'active', r.active)
        order by r.min_distance_km) from public.delivery_pricing_rules r), '[]'::jsonb));
end;
$$;

create or replace function public.owner_save_delivery_rule(
  p_id uuid, p_name text, p_min numeric, p_max numeric,
  p_base numeric, p_per_km numeric, p_per_stop numeric, p_active boolean)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare v_id uuid;
begin
  if not private.is_owner() then raise exception 'owner_only'; end if;
  if coalesce(btrim(p_name), '') = '' then raise exception 'name_required'; end if;
  if p_min is null or p_min < 0 or (p_max is not null and p_max <= p_min) then
    raise exception 'distance_invalid';
  end if;
  if coalesce(p_base, 0) < 0 or coalesce(p_per_km, 0) < 0 or coalesce(p_per_stop, 0) < 0 then
    raise exception 'fee_invalid';
  end if;
  if p_id is null then
    insert into public.delivery_pricing_rules(name, min_distance_km, max_distance_km, base_fee, per_km_fee, per_stop_fee, weight_fee, active)
    values (btrim(p_name), p_min, p_max, coalesce(p_base, 0), coalesce(p_per_km, 0), coalesce(p_per_stop, 0), 0, coalesce(p_active, true))
    returning id into v_id;
  else
    update public.delivery_pricing_rules
       set name = btrim(p_name), min_distance_km = p_min, max_distance_km = p_max,
           base_fee = coalesce(p_base, 0), per_km_fee = coalesce(p_per_km, 0),
           per_stop_fee = coalesce(p_per_stop, 0), active = coalesce(p_active, true)
     where id = p_id
    returning id into v_id;
    if v_id is null then raise exception 'rule_not_found'; end if;
  end if;
  return v_id;
end;
$$;

create or replace function public.owner_set_delivery_rule_active(p_id uuid, p_active boolean)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if not private.is_owner() then raise exception 'owner_only'; end if;
  update public.delivery_pricing_rules set active = coalesce(p_active, false) where id = p_id;
  if not found then raise exception 'rule_not_found'; end if;
  return coalesce(p_active, false);
end;
$$;

create or replace function public.owner_delete_delivery_rule(p_id uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if not private.is_owner() then raise exception 'owner_only'; end if;
  delete from public.delivery_pricing_rules where id = p_id;
  if not found then raise exception 'rule_not_found'; end if;
end;
$$;

revoke all on function public.owner_delivery_settings() from public, anon;
revoke all on function public.owner_save_delivery_rule(uuid, text, numeric, numeric, numeric, numeric, numeric, boolean) from public, anon;
revoke all on function public.owner_set_delivery_rule_active(uuid, boolean) from public, anon;
revoke all on function public.owner_delete_delivery_rule(uuid) from public, anon;
grant execute on function public.owner_delivery_settings() to authenticated;
grant execute on function public.owner_save_delivery_rule(uuid, text, numeric, numeric, numeric, numeric, numeric, boolean) to authenticated;
grant execute on function public.owner_set_delivery_rule_active(uuid, boolean) to authenticated;
grant execute on function public.owner_delete_delivery_rule(uuid) to authenticated;
