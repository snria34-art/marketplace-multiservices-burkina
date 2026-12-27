-- Course d'entreprise « Livraison impossible » après le retrait :
-- elle passe en RETURNING (retour en cours) au lieu d'être annulée tout de suite,
-- reste visible chez le livreur, et se termine quand il confirme « Colis rapporté »
-- (ou quand l'entreprise confirme l'avoir récupéré).
begin;

alter table public.company_delivery_orders drop constraint if exists company_delivery_orders_status_check;
alter table public.company_delivery_orders add constraint company_delivery_orders_status_check
  check (status in ('CREATED','ASSIGNED','ACCEPTED','PICKED_UP','RETURNING','DELIVERED','CANCELLED'));

create or replace function public.company_cancel_order(p_order_id uuid)
returns void language plpgsql security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_company uuid := private.my_approved_company(); o public.company_delivery_orders;
begin
  select * into o from public.company_delivery_orders
   where id = p_order_id and company_id = v_company for update;
  if o.id is null then raise exception 'order_not_cancellable'; end if;
  if o.status = 'PICKED_UP' then
    -- Le livreur a le colis : il doit le rapporter, la course reste chez lui.
    update public.company_delivery_orders set status = 'RETURNING', updated_at = now() where id = o.id;
    if o.courier_id is not null then
      perform private.company_notify(o.courier_id, 'company_order_update', 'Course ' || o.tracking_code,
        'Livraison impossible : rapportez le colis à l’adresse de départ.',
        jsonb_build_object('order_id', o.id::text, 'status', 'RETURNING'));
    end if;
  elsif o.status in ('CREATED','ASSIGNED','ACCEPTED','RETURNING') then
    -- RETURNING : l'entreprise confirme avoir récupéré le colis.
    update public.company_delivery_orders set status = 'CANCELLED', updated_at = now() where id = o.id;
  else
    raise exception 'order_not_cancellable';
  end if;
end $function$;

create or replace function public.courier_company_order_step(p_order_id uuid, p_step text, p_code text default null)
returns text language plpgsql security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare o public.company_delivery_orders; v_new text; v_owner uuid;
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then raise exception 'courier_role_required' using errcode = '42501'; end if;
  select * into o from public.company_delivery_orders
   where id = p_order_id and courier_id = (select auth.uid()) for update;
  if o.id is null then raise exception 'order_not_found'; end if;
  if p_step = 'accept' and o.status = 'ASSIGNED' then
    v_new := 'ACCEPTED';
    update public.company_delivery_orders set status = v_new, accepted_at = now(), updated_at = now() where id = o.id;
  elsif p_step = 'pickup' and o.status = 'ACCEPTED' then
    v_new := 'PICKED_UP';
    update public.company_delivery_orders set status = v_new, picked_up_at = now(), updated_at = now() where id = o.id;
  elsif p_step = 'deliver' and o.status = 'PICKED_UP' then
    if not private.check_handover_code('COMPANY_ORDER', o.id, p_code) then
      return null;
    end if;
    v_new := 'DELIVERED';
    update public.company_delivery_orders set status = v_new, delivered_at = now(), updated_at = now() where id = o.id;
  elsif p_step = 'return' and o.status = 'RETURNING' then
    v_new := 'CANCELLED';
    update public.company_delivery_orders set status = v_new, updated_at = now() where id = o.id;
  else
    raise exception 'invalid_step';
  end if;
  select owner_id into v_owner from public.delivery_companies where id = o.company_id;
  perform private.company_notify(v_owner, 'company_order_update', 'Course ' || o.tracking_code,
    case v_new when 'ACCEPTED' then 'Le livreur a accepté la course.'
               when 'PICKED_UP' then 'Le colis a été récupéré.'
               when 'CANCELLED' then 'Le livreur a rapporté le colis.'
               else 'Le colis a été livré.' end,
    jsonb_build_object('order_id', o.id::text, 'status', v_new));
  return v_new;
end $function$;

create or replace function public.courier_company_orders()
returns table(id uuid, company_name text, tracking_code text, status text, recipient_name text, recipient_phone text, pickup_address jsonb, delivery_address jsonb, description text, cash_to_collect numeric, agreed_fee numeric, assigned_at timestamptz)
language plpgsql stable security definer
set search_path to 'pg_catalog', 'public'
as $function$
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then raise exception 'courier_role_required' using errcode = '42501'; end if;
  return query
  select o.id, c.name, o.tracking_code, o.status, o.recipient_name, o.recipient_phone,
         o.pickup_address, o.delivery_address, o.description, o.cash_to_collect, o.agreed_fee, o.assigned_at
    from public.company_delivery_orders o
    join public.delivery_companies c on c.id = o.company_id
   where o.courier_id = (select auth.uid()) and o.status in ('ASSIGNED','ACCEPTED','PICKED_UP','RETURNING')
   order by o.assigned_at desc;
end $function$;

create or replace function public.company_remove_courier(p_courier_id uuid)
returns void language plpgsql security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_company uuid := private.my_approved_company();
begin
  if exists (select 1 from public.company_delivery_orders
              where company_id = v_company and courier_id = p_courier_id
                and status in ('ASSIGNED','ACCEPTED','PICKED_UP','RETURNING')) then
    raise exception 'courier_has_active_orders';
  end if;
  update public.delivery_company_couriers set status = 'REMOVED', responded_at = now()
   where company_id = v_company and courier_id = p_courier_id;
end $function$;

create or replace function public.company_couriers()
returns table(courier_id uuid, name text, phone text, code text, status text, active_orders bigint)
language plpgsql stable security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_company uuid := private.my_approved_company();
begin
  return query
  select dcc.courier_id,
         coalesce(nullif(trim(coalesce(p.display_name, '')), ''), nullif(trim(coalesce(p.first_name, '') || ' ' || coalesce(p.last_name, '')), ''), 'Livreur'),
         case when dcc.status = 'ACTIVE' then p.phone else null end,
         private.courier_code(dcc.courier_id), dcc.status,
         (select count(*) from public.company_delivery_orders o
           where o.company_id = v_company and o.courier_id = dcc.courier_id
             and o.status in ('ASSIGNED','ACCEPTED','PICKED_UP','RETURNING'))
    from public.delivery_company_couriers dcc
    join public.profiles p on p.id = dcc.courier_id
   where dcc.company_id = v_company and dcc.status <> 'REMOVED'
   order by dcc.status, dcc.invited_at desc;
end $function$;

commit;
