-- Tarif fixe et prix de groupe fixés par le Chef des livreurs (jamais par la plateforme).
alter table public.delivery_companies
  add column if not exists fixed_fee numeric check (fixed_fee is null or fixed_fee >= 0),
  add column if not exists group_fee numeric check (group_fee is null or group_fee >= 0);

drop function if exists public.my_delivery_company();
create function public.my_delivery_company()
returns table(id uuid, name text, phone text, city text, address text, status text,
  review_note text, created_at timestamptz, fixed_fee numeric, group_fee numeric)
language plpgsql stable security definer
set search_path to 'pg_catalog', 'public'
as $function$
begin
  perform private.require_active_account();
  return query select c.id, c.name, c.phone, c.city, c.address, c.status, c.review_note,
      c.created_at, c.fixed_fee, c.group_fee
    from public.delivery_companies c where c.owner_id = (select auth.uid());
end $function$;
revoke all on function public.my_delivery_company() from public, anon;
grant execute on function public.my_delivery_company() to authenticated;

create or replace function public.company_set_tariff(p_fixed_fee numeric, p_group_fee numeric)
returns void language plpgsql security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_company uuid := private.my_approved_company();
begin
  if (p_fixed_fee is not null and p_fixed_fee < 0) or (p_group_fee is not null and p_group_fee < 0) then
    raise exception 'invalid_fee';
  end if;
  update public.delivery_companies
     set fixed_fee = p_fixed_fee, group_fee = p_group_fee, updated_at = now()
   where id = v_company;
end $function$;

-- Une commande sans prix prend le tarif fixe de l'entreprise s'il existe.
create or replace function public.company_create_order(
  p_recipient_name text, p_recipient_phone text,
  p_pickup_address jsonb, p_delivery_address jsonb,
  p_description text default null, p_weight_kg numeric default null,
  p_cash_to_collect numeric default 0, p_agreed_fee numeric default null,
  p_courier_id uuid default null)
returns uuid language plpgsql security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_company uuid := private.my_approved_company(); v_user uuid := (select auth.uid());
        v_id uuid; v_code text; v_fee numeric;
begin
  if jsonb_typeof(p_pickup_address) <> 'object' or jsonb_typeof(p_delivery_address) <> 'object' then
    raise exception 'invalid_address';
  end if;
  if nullif(trim(coalesce(p_pickup_address->>'address_line', p_pickup_address->>'city', '')), '') is null
     or nullif(trim(coalesce(p_delivery_address->>'address_line', p_delivery_address->>'city', '')), '') is null then
    raise exception 'address_required';
  end if;
  if p_courier_id is not null and not private.company_order_courier_ok(v_company, p_courier_id) then
    raise exception 'courier_not_in_company';
  end if;
  select coalesce(p_agreed_fee, c.fixed_fee) into v_fee from public.delivery_companies c where c.id = v_company;
  loop
    v_code := 'ENT-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
    exit when not exists (select 1 from public.company_delivery_orders where tracking_code = v_code);
  end loop;
  insert into public.company_delivery_orders(
    company_id, created_by, tracking_code, recipient_name, recipient_phone,
    pickup_address, delivery_address, description, weight_kg, cash_to_collect,
    agreed_fee, fee_set_by, status, courier_id, assigned_at)
  values (v_company, v_user, v_code, trim(p_recipient_name), nullif(trim(p_recipient_phone), ''),
    p_pickup_address, p_delivery_address, nullif(trim(p_description), ''), p_weight_kg,
    coalesce(p_cash_to_collect, 0), v_fee, case when v_fee is null then null else v_user end,
    case when p_courier_id is null then 'CREATED' else 'ASSIGNED' end,
    p_courier_id, case when p_courier_id is null then null else now() end)
  returning id into v_id;
  if p_courier_id is not null then
    perform private.company_notify(p_courier_id, 'company_order_assigned', 'Nouvelle course de votre entreprise',
      'Retrait : ' || coalesce(nullif(trim(p_pickup_address->>'address_line'), ''), p_pickup_address->>'city', '?') ||
      ' → Livraison : ' || concat_ws(', ', nullif(trim(p_delivery_address->>'sector'), ''),
        nullif(trim(p_delivery_address->>'city'), ''), nullif(trim(p_delivery_address->>'address_line'), '')),
      jsonb_build_object('order_id', v_id::text));
  end if;
  return v_id;
end $function$;

-- Prix de groupe : un même prix par course pour plusieurs livraisons (2 minimum).
create or replace function public.company_apply_group_fee(p_order_ids uuid[], p_fee numeric default null)
returns integer language plpgsql security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_company uuid := private.my_approved_company(); v_fee numeric; v_n integer;
begin
  if coalesce(array_length(p_order_ids, 1), 0) < 2 then raise exception 'group_needs_two_orders'; end if;
  select coalesce(p_fee, group_fee) into v_fee from public.delivery_companies where id = v_company;
  if v_fee is null or v_fee < 0 then raise exception 'invalid_fee'; end if;
  update public.company_delivery_orders
     set agreed_fee = v_fee, fee_set_by = (select auth.uid()), updated_at = now()
   where company_id = v_company and id = any(p_order_ids) and status in ('CREATED','ASSIGNED','ACCEPTED');
  get diagnostics v_n = row_count;
  if v_n < 2 then raise exception 'order_not_editable'; end if;
  return v_n;
end $function$;

revoke all on function public.company_set_tariff(numeric,numeric), public.company_apply_group_fee(uuid[],numeric) from public, anon;
grant execute on function public.company_set_tariff(numeric,numeric), public.company_apply_group_fee(uuid[],numeric) to authenticated;
