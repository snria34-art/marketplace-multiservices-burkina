-- Équipe : liste et traitement des livraisons impossibles signalées par les livreurs.
alter table public.delivery_incidents add column if not exists resolution text check (resolution is null or resolution in ('REDELIVER','RETURN_TO_SHOP','CUSTOMER_CONTACTED','CLOSED')), add column if not exists handled_at timestamptz, add column if not exists handled_by uuid references auth.users(id), add column if not exists handled_note text;

create or replace function public.admin_delivery_incidents(p_only_open boolean default true)
returns table(id uuid, package_id uuid, order_id uuid, shop_name text, courier_name text, courier_phone text, recipient_name text, recipient_phone text, reason text, note text, created_at timestamptz, resolution text, handled_at timestamptz, handled_note text)
language plpgsql stable security definer set search_path = 'pg_catalog','public' as $$
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required' using errcode = '42501'; end if;
  return query
    select i.id, i.package_id, o.id, sh.name,
      coalesce(nullif(pr.display_name,''), nullif(pr.first_name,''), 'Livreur'), pr.phone,
      o.delivery_address->>'recipient_name', o.delivery_address->>'phone',
      i.reason, i.note, i.created_at, i.resolution, i.handled_at, i.handled_note
    from public.delivery_incidents i
    join public.order_packages op on op.id = i.package_id
    join public.order_groups og on og.id = op.order_group_id
    join public.orders o on o.id = og.order_id
    join public.shops sh on sh.id = og.shop_id
    left join public.profiles pr on pr.id = i.courier_id
    where (not p_only_open) or i.resolution is null
    order by i.created_at desc limit 100;
end $$;

create or replace function public.admin_resolve_delivery_incident(p_id uuid, p_resolution text, p_note text default null) returns void
language plpgsql security definer set search_path = 'pg_catalog','public' as $$
declare
  v_customer uuid; v_order uuid; v_courier uuid; v_body text;
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required' using errcode = '42501'; end if;
  if p_resolution not in ('REDELIVER','RETURN_TO_SHOP','CUSTOMER_CONTACTED','CLOSED') then raise exception 'invalid_resolution'; end if;
  update public.delivery_incidents set resolution = p_resolution, handled_at = now(), handled_by = (select auth.uid()), handled_note = left(nullif(trim(coalesce(p_note,'')),''), 500)
   where id = p_id and resolution is null returning courier_id into v_courier;
  if not found then raise exception 'incident_not_open'; end if;
  select o.customer_id, o.id into v_customer, v_order from public.delivery_incidents i join public.order_packages op on op.id = i.package_id join public.order_groups og on og.id = op.order_group_id join public.orders o on o.id = og.order_id where i.id = p_id;
  v_body := case p_resolution
    when 'REDELIVER' then 'Votre colis sera livré de nouveau. Restez joignable.'
    when 'RETURN_TO_SHOP' then 'Votre colis retourne à la boutique. Le service client vous contacte pour la suite.'
    when 'CUSTOMER_CONTACTED' then 'Le service client a pris contact avec vous au sujet de la livraison.'
    else 'Le problème de livraison signalé est clos.' end;
  if v_customer is not null then
    insert into public.notifications(user_id, type, title, body, data) values (v_customer, 'delivery_issue', 'Livraison : suite donnée', v_body, jsonb_build_object('order_id', v_order));
  end if;
end $$;
revoke all on function public.admin_delivery_incidents(boolean) from public, anon;
grant execute on function public.admin_delivery_incidents(boolean) to authenticated;
revoke all on function public.admin_resolve_delivery_incident(uuid,text,text) from public, anon;
grant execute on function public.admin_resolve_delivery_incident(uuid,text,text) to authenticated;
