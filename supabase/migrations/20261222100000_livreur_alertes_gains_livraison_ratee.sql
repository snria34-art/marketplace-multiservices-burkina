-- Espace livreur : alertes, gains et livraison ratée (22 déc. 2026).
--
-- 1. Alertes
--    - Un téléphone déjà inscrit par un autre compte qui s'est déconnecté peut
--      être repris par le compte connecté (avant : erreur device_already_registered,
--      le livreur ne recevait plus rien sur ce téléphone).
--    - my_push_status : le livreur voit si les alertes arrivent sur un téléphone.
--    - Une mission confiée par l'équipe prévient le livreur.
-- 2. Gains
--    - Chaque livraison terminée enregistre un gain (frais de livraison payés par
--      le client pour ce colis) dans courier_earnings, « à recevoir ».
--    - courier_my_earnings : gains du jour, du mois, à recevoir, déjà payés.
--    - admin_courier_earnings / admin_mark_courier_earnings_paid : la propriétaire
--      voit ce qu'elle doit à chaque livreur et note le paiement.
-- 3. Livraison ratée
--    - courier_release_assignment : rendre une mission avant d'avoir pris le colis.
--    - La décision de l'équipe sur un problème de livraison prévient le livreur.
--    - courier_return_to_shop : après « retour à la boutique », le livreur photographie
--      le colis rendu et termine la mission.
--    - get_courier_assignments renvoie le dernier problème signalé et la décision.

-- ---------------------------------------------------------------------------
-- 1. Alertes
-- ---------------------------------------------------------------------------

create or replace function public.register_notification_device(p_platform text, p_push_token text)
returns uuid
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
  v_platform text := upper(trim(coalesce(p_platform,'')));
  v_token text := trim(coalesce(p_push_token,''));
  v_existing_user uuid;
  v_existing_active boolean;
  v_id uuid;
begin
  perform private.require_active_account();

  if v_user is null then
    raise exception 'not_authenticated';
  end if;

  if v_platform not in ('ANDROID','IOS') then
    raise exception 'invalid_platform';
  end if;

  if v_token = '' or length(v_token) > 4096 then
    raise exception 'invalid_device';
  end if;

  insert into public.notification_devices(
    user_id, platform, push_token, active, last_seen_at
  )
  values(v_user, v_platform, v_token, true, now())
  on conflict(push_token) do nothing;

  select nd.id, nd.user_id, nd.active
  into v_id, v_existing_user, v_existing_active
  from public.notification_devices nd
  where nd.push_token = v_token
  for update;

  if v_existing_user <> v_user then
    -- Le téléphone appartient à la dernière personne connectée. Un autre compte
    -- encore actif sur ce téléphone garde la main ; un compte déconnecté la cède.
    if coalesce(v_existing_active, false) then
      raise exception 'device_already_registered' using errcode='42501';
    end if;
  end if;

  update public.notification_devices
  set user_id = v_user,
      platform = v_platform,
      active = true,
      last_seen_at = now()
  where id = v_id;

  return v_id;
end;
$function$;

revoke all on function public.register_notification_device(text, text) from public, anon;
grant execute on function public.register_notification_device(text, text) to authenticated, service_role;

create or replace function public.my_push_status()
returns jsonb
language plpgsql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
begin
  if v_user is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'active_devices', (select count(*) from public.notification_devices nd
                       where nd.user_id = v_user and nd.active),
    'last_seen_at', (select max(nd.last_seen_at) from public.notification_devices nd
                     where nd.user_id = v_user and nd.active)
  );
end;
$function$;

revoke all on function public.my_push_status() from public, anon;
grant execute on function public.my_push_status() to authenticated, service_role;

create or replace function public.admin_dispatch_package(p_package_id uuid, p_courier_id uuid)
returns uuid
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_id uuid;
  v_from text;
  v_to text;
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'not_authorized' using errcode = '42501'; end if;
  if not exists (select 1 from public.order_packages op
                 join public.order_groups og on og.id = op.order_group_id
                 where op.id = p_package_id and og.status = 'READY_FOR_PICKUP') then
    raise exception 'package_not_ready_for_assignment';
  end if;
  v_id := public.assign_package_to_courier(p_package_id, p_courier_id);

  select concat_ws(', ', nullif(trim(sh.name), ''), nullif(trim(sh.address), '')),
         concat_ws(', ', nullif(trim(o.delivery_address->>'sector'), ''),
                         nullif(trim(o.delivery_address->>'city'), ''))
    into v_from, v_to
  from public.order_packages op
  join public.order_groups og on og.id = op.order_group_id
  join public.orders o on o.id = og.order_id
  join public.shops sh on sh.id = og.shop_id
  where op.id = p_package_id;

  insert into public.notifications(user_id, type, title, body, data)
  values (p_courier_id, 'courier_mission_assigned', 'Une mission vous est confiée',
          'Retrait : ' || coalesce(nullif(v_from, ''), 'boutique') ||
          ' → Livraison : ' || coalesce(nullif(v_to, ''), 'adresse du client') ||
          '. Ouvrez l’espace livreur pour l’accepter.',
          jsonb_build_object('type', 'courier_mission_assigned', 'package_id', p_package_id::text));
  return v_id;
end;
$function$;

revoke all on function public.admin_dispatch_package(uuid, uuid) from public, anon;
grant execute on function public.admin_dispatch_package(uuid, uuid) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2. Gains
-- ---------------------------------------------------------------------------

alter table public.courier_earnings
  add column if not exists paid_at timestamptz,
  add column if not exists paid_by uuid references auth.users(id);

alter table public.courier_earnings
  drop constraint if exists courier_earnings_status_check;
alter table public.courier_earnings
  add constraint courier_earnings_status_check check (status in ('PENDING', 'PAID'));
alter table public.courier_earnings
  drop constraint if exists courier_earnings_amount_check;
alter table public.courier_earnings
  add constraint courier_earnings_amount_check check (amount >= 0);

create unique index if not exists courier_earnings_one_per_assignment
  on public.courier_earnings(delivery_assignment_id)
  where delivery_assignment_id is not null;
create index if not exists idx_courier_earnings_paid_by on public.courier_earnings(paid_by);

create or replace function private.record_courier_earning()
returns trigger
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_fee numeric;
  v_packages integer;
  v_order uuid;
begin
  if new.status::text <> 'DELIVERED' or old.status is not distinct from new.status then
    return null;
  end if;

  select o.id, coalesce(o.delivery_fee, 0)
    into v_order, v_fee
  from public.order_packages op
  join public.order_groups og on og.id = op.order_group_id
  join public.orders o on o.id = og.order_id
  where op.id = new.package_id;
  if v_order is null then return null; end if;

  -- Les frais de livraison sont payés une fois par commande : ils sont partagés
  -- entre les colis de la commande.
  select count(*)::integer into v_packages
  from public.order_packages op
  join public.order_groups og on og.id = op.order_group_id
  where og.order_id = v_order;

  insert into public.courier_earnings(courier_id, delivery_assignment_id, amount, currency, status, metadata)
  values (new.courier_id, new.id,
          round(v_fee / greatest(coalesce(v_packages, 1), 1), 0), 'XOF', 'PENDING',
          jsonb_build_object('package_id', new.package_id, 'order_id', v_order,
                             'order_delivery_fee', v_fee, 'packages_in_order', v_packages))
  on conflict (delivery_assignment_id) where delivery_assignment_id is not null do nothing;
  return null;
end;
$function$;

revoke all on function private.record_courier_earning() from public, anon, authenticated;

drop trigger if exists trg_record_courier_earning on public.delivery_assignments;
create trigger trg_record_courier_earning
  after update of status on public.delivery_assignments
  for each row execute function private.record_courier_earning();

create or replace function public.courier_my_earnings()
returns jsonb
language plpgsql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
  v_day timestamptz := date_trunc('day', now() at time zone 'Africa/Ouagadougou') at time zone 'Africa/Ouagadougou';
  v_month timestamptz := date_trunc('month', now() at time zone 'Africa/Ouagadougou') at time zone 'Africa/Ouagadougou';
begin
  perform private.require_active_account();
  if v_user is null or not private.has_role('COURIER'::public.user_role) then
    raise exception 'courier_role_required' using errcode = '42501';
  end if;

  return jsonb_build_object(
    'today_count', (select count(*) from public.courier_earnings e where e.courier_id = v_user and e.created_at >= v_day),
    'today_amount', (select coalesce(sum(e.amount), 0) from public.courier_earnings e where e.courier_id = v_user and e.created_at >= v_day),
    'month_count', (select count(*) from public.courier_earnings e where e.courier_id = v_user and e.created_at >= v_month),
    'month_amount', (select coalesce(sum(e.amount), 0) from public.courier_earnings e where e.courier_id = v_user and e.created_at >= v_month),
    'pending_amount', (select coalesce(sum(e.amount), 0) from public.courier_earnings e where e.courier_id = v_user and e.status = 'PENDING'),
    'paid_amount', (select coalesce(sum(e.amount), 0) from public.courier_earnings e where e.courier_id = v_user and e.status = 'PAID'),
    'last_paid_at', (select max(e.paid_at) from public.courier_earnings e where e.courier_id = v_user and e.status = 'PAID'),
    'company_month_amount', (select coalesce(sum(c.agreed_fee), 0) from public.company_delivery_orders c
                             where c.courier_id = v_user and c.status = 'DELIVERED' and c.delivered_at >= v_month),
    'recent', coalesce((
      select jsonb_agg(x.j order by x.created_at desc)
      from (
        select e.created_at,
               jsonb_build_object('amount', e.amount, 'status', e.status, 'created_at', e.created_at,
                                  'paid_at', e.paid_at, 'shop_name', sh.name,
                                  'package_id', e.metadata->>'package_id') as j
        from public.courier_earnings e
        left join public.order_packages op on op.id = (e.metadata->>'package_id')::uuid
        left join public.order_groups og on og.id = op.order_group_id
        left join public.shops sh on sh.id = og.shop_id
        where e.courier_id = v_user
        order by e.created_at desc
        limit 30
      ) x), '[]'::jsonb)
  );
end;
$function$;

revoke all on function public.courier_my_earnings() from public, anon;
grant execute on function public.courier_my_earnings() to authenticated, service_role;

create or replace function public.admin_courier_earnings()
returns jsonb
language plpgsql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
begin
  perform private.require_active_account();
  if not coalesce(private.is_owner(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'courier_id', x.courier_id, 'name', x.name, 'deliveries', x.n,
             'amount', x.total, 'oldest_at', x.oldest)
           order by x.oldest)
    from (
      select e.courier_id,
             coalesce(nullif(pr.display_name, ''), nullif(trim(coalesce(pr.first_name, '') || ' ' || coalesce(pr.last_name, '')), ''), 'Livreur') as name,
             count(*) as n, sum(e.amount) as total, min(e.created_at) as oldest
      from public.courier_earnings e
      left join public.profiles pr on pr.id = e.courier_id
      where e.status = 'PENDING'
      group by 1, 2
    ) x), '[]'::jsonb);
end;
$function$;

revoke all on function public.admin_courier_earnings() from public, anon;
grant execute on function public.admin_courier_earnings() to authenticated, service_role;

create or replace function public.admin_mark_courier_earnings_paid(p_courier_id uuid)
returns integer
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_n integer;
  v_total numeric;
begin
  perform private.require_active_account();
  if not coalesce(private.is_owner(), false) then raise exception 'admin_required' using errcode = '42501'; end if;

  with paid as (
    update public.courier_earnings
       set status = 'PAID', paid_at = now(), paid_by = (select auth.uid())
     where courier_id = p_courier_id and status = 'PENDING'
    returning amount
  )
  select count(*)::integer, coalesce(sum(amount), 0) into v_n, v_total from paid;

  if v_n > 0 then
    insert into public.notifications(user_id, type, title, body, data)
    values (p_courier_id, 'courier_paid', 'Gains payés',
            'Vos gains de ' || v_n || ' livraison' || case when v_n > 1 then 's' else '' end ||
            ' (' || trim(to_char(v_total, 'FM999G999G999')) || ' FCFA) sont notés comme payés.',
            jsonb_build_object('type', 'courier_paid'));
  end if;
  return v_n;
end;
$function$;

revoke all on function public.admin_mark_courier_earnings_paid(uuid) from public, anon;
grant execute on function public.admin_mark_courier_earnings_paid(uuid) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3. Livraison ratée
-- ---------------------------------------------------------------------------

-- 3a. Rendre une mission avant d'avoir pris le colis.
-- Un colis déjà « prêt » (sa mission a été rendue ou annulée) peut de nouveau être
-- confié : avant, seul un colis « CREATED » pouvait l'être, et il restait bloqué.
create or replace function public.assign_package_to_courier(p_package_id uuid, p_courier_id uuid)
returns uuid
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_id uuid;
begin
  if not exists ( select 1 from public.profiles pr join public.user_roles ur on ur.user_id = pr.id and ur.role = 'COURIER'::public.user_role where pr.id = p_courier_id and pr.status = 'ACTIVE'::public.account_status ) then raise exception 'courier_not_found'; end if;
  if private.cod_unconfirmed((select og.order_id from public.order_packages op join public.order_groups og on og.id=op.order_group_id where op.id=p_package_id)) then
    raise exception 'cod_not_confirmed';
  end if;
  if exists ( select 1 from public.delivery_assignments where package_id = p_package_id and status not in ('CANCELLED','DELIVERED') ) then raise exception 'package_already_assigned'; end if;
  update public.order_packages op set status = 'READY_FOR_PICKUP', updated_at = now() from public.order_groups og join public.orders o on o.id = og.order_id where op.id = p_package_id and op.order_group_id = og.id and op.status in ('CREATED', 'READY_FOR_PICKUP') and o.status in ( 'PAID', 'CONFIRMED', 'PREPARING', 'READY_FOR_PICKUP', 'PARTIALLY_FULFILLED' ) and og.status in ( 'PAID', 'CONFIRMED', 'PREPARING', 'READY_FOR_PICKUP', 'PARTIALLY_FULFILLED' ) returning op.id into v_id;
  if v_id is null then raise exception 'package_not_ready_for_assignment'; end if;
  insert into public.delivery_assignments( package_id, courier_id, status, assigned_at ) values( p_package_id, p_courier_id, 'ASSIGNED', now() ) returning id into v_id;
  return v_id;
end $function$;

create or replace function public.courier_release_assignment(p_assignment_id uuid, p_reason text default null)
returns uuid
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
  v_package uuid;
  v_from text;
  v_to text;
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then
    raise exception 'courier_role_required' using errcode = '42501';
  end if;

  update public.delivery_assignments da
     set status = 'CANCELLED', completed_at = now()
   where da.id = p_assignment_id
     and da.courier_id = v_user
     and da.status in ('ASSIGNED', 'ACCEPTED')
     and exists (select 1 from public.order_packages op
                 where op.id = da.package_id and op.status in ('CREATED', 'READY_FOR_PICKUP'))
  returning da.package_id into v_package;

  if v_package is null then
    raise exception 'assignment_not_releasable';
  end if;

  insert into public.delivery_assignment_events(assignment_id, actor_id, event_type, metadata)
  values (p_assignment_id, v_user, 'COURIER_RELEASED',
          jsonb_build_object('package_id', v_package,
                             'reason', left(nullif(trim(coalesce(p_reason, '')), ''), 300)));

  select concat_ws(', ', nullif(trim(sh.name), ''), nullif(trim(sh.address), '')),
         concat_ws(', ', nullif(trim(o.delivery_address->>'sector'), ''),
                         nullif(trim(o.delivery_address->>'city'), ''))
    into v_from, v_to
  from public.order_packages op
  join public.order_groups og on og.id = op.order_group_id
  join public.orders o on o.id = og.order_id
  join public.shops sh on sh.id = og.shop_id
  where op.id = v_package;

  -- La mission redevient disponible : les autres livreurs disponibles sont prévenus.
  insert into public.notifications(user_id, type, title, body, data)
  select ur.user_id, 'courier_new_mission', 'Nouvelle mission disponible',
         'Retrait : ' || coalesce(nullif(v_from, ''), 'boutique') ||
         ' → Livraison : ' || coalesce(nullif(v_to, ''), 'adresse du client'),
         jsonb_build_object('type', 'courier_new_mission', 'package_id', v_package::text)
  from public.user_roles ur
  left join public.courier_applications ca on ca.user_id = ur.user_id
  where ur.role = 'COURIER'::public.user_role
    and ur.user_id <> v_user
    and coalesce(ca.available, true)
  limit 200;

  insert into public.notifications(user_id, type, title, body, data)
  select au.user_id, 'admin_mission_released', 'Mission rendue par un livreur',
         'Un livreur a rendu une mission avant le retrait. Elle est de nouveau proposée aux livreurs.',
         jsonb_build_object('package_id', v_package)
  from public.admin_users au where au.active;

  return v_package;
end;
$function$;

revoke all on function public.courier_release_assignment(uuid, text) from public, anon;
grant execute on function public.courier_release_assignment(uuid, text) to authenticated, service_role;

-- 3b. La décision de l'équipe prévient aussi le livreur.
create or replace function public.admin_resolve_delivery_incident(p_id uuid, p_resolution text, p_note text default null)
returns void
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_customer uuid; v_order uuid; v_courier uuid; v_package uuid; v_body text; v_courier_body text;
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required' using errcode = '42501'; end if;
  if p_resolution not in ('REDELIVER','RETURN_TO_SHOP','CUSTOMER_CONTACTED','CLOSED') then raise exception 'invalid_resolution'; end if;
  update public.delivery_incidents set resolution = p_resolution, handled_at = now(), handled_by = (select auth.uid()), handled_note = left(nullif(trim(coalesce(p_note,'')),''), 500)
   where id = p_id and resolution is null returning courier_id, package_id into v_courier, v_package;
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

  v_courier_body := case p_resolution
    when 'REDELIVER' then 'Livrez de nouveau ce colis : le client est prévenu.'
    when 'RETURN_TO_SHOP' then 'Rapportez ce colis à la boutique, puis touchez « Rapporté à la boutique » dans l’espace livreur.'
    when 'CUSTOMER_CONTACTED' then 'Le service client a joint le client. Appelez-le avant de repasser.'
    else 'Le problème signalé est clos.' end;
  if v_courier is not null then
    insert into public.notifications(user_id, type, title, body, data)
    values (v_courier, 'courier_issue_update', 'Problème de livraison : décision de l’équipe', v_courier_body,
            jsonb_build_object('type', 'courier_issue_update', 'package_id', v_package::text, 'resolution', p_resolution));
  end if;
end $function$;

revoke all on function public.admin_resolve_delivery_incident(uuid, text, text) from public, anon;
grant execute on function public.admin_resolve_delivery_incident(uuid, text, text) to authenticated, service_role;

-- 3c. Retour à la boutique : photo du colis rendu, puis fin de la mission.
alter table public.delivery_evidence drop constraint if exists delivery_evidence_evidence_type_check;
alter table public.delivery_evidence
  add constraint delivery_evidence_evidence_type_check
  check (evidence_type = any (array['PICKUP'::text, 'DELIVERY'::text, 'RETURN'::text]));

create or replace function private.package_return_ordered(p_package_id uuid)
returns boolean
language sql
stable
security definer
set search_path to ''
as $function$
  select coalesce((
    select i.resolution = 'RETURN_TO_SHOP'
    from public.delivery_incidents i
    where i.package_id = p_package_id
    order by i.created_at desc
    limit 1), false);
$function$;

revoke all on function private.package_return_ordered(uuid) from public, anon, authenticated;

create or replace function private.attach_delivery_evidence(p_package_id uuid, p_storage_path text, p_media_type text, p_evidence_type text, p_duration_seconds numeric default null, p_person_visible boolean default false, p_person_consent boolean default false)
returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare v_uid uuid := (select auth.uid()); v_assignment uuid; v_assignment_status text; v_id uuid;
begin
  if v_uid is null or not private.is_active_account() then raise exception 'active_authentication_required'; end if;
  if split_part(coalesce(p_storage_path,''),'/',1) <> v_uid::text
     or split_part(coalesce(p_storage_path,''),'/',2) <> 'delivery' then raise exception 'invalid_media_path'; end if;
  if upper(p_evidence_type) not in ('PICKUP','DELIVERY','RETURN') then raise exception 'invalid_evidence_type'; end if;
  if upper(p_evidence_type) in ('DELIVERY','RETURN') and upper(p_media_type)<>'IMAGE' then raise exception 'delivery_photo_required'; end if;
  if upper(p_media_type) not in ('IMAGE','VIDEO') then raise exception 'invalid_media_type'; end if;
  if upper(p_media_type)='IMAGE' and p_duration_seconds is not null then raise exception 'image_duration_not_allowed'; end if;
  if upper(p_media_type)='VIDEO' and (p_duration_seconds is null or p_duration_seconds<=0 or p_duration_seconds>6) then
    raise exception 'evidence_video_too_long';
  end if;
  if coalesce(p_person_visible,false) and not coalesce(p_person_consent,false) then raise exception 'person_consent_required'; end if;
  select da.id,da.status::text into v_assignment,v_assignment_status
  from public.delivery_assignments da
  where da.package_id=p_package_id and da.courier_id=v_uid
  order by da.assigned_at desc limit 1;
  if v_assignment is null then raise exception 'courier_not_assigned_to_package'; end if;
  if upper(p_evidence_type)='PICKUP' and v_assignment_status<>'ACCEPTED' then
    raise exception 'pickup_evidence_requires_accepted_assignment';
  end if;
  if upper(p_evidence_type)='DELIVERY' and v_assignment_status<>'IN_TRANSIT' then
    raise exception 'delivery_evidence_requires_in_transit_assignment';
  end if;
  if upper(p_evidence_type)='RETURN' and (v_assignment_status not in ('PICKED_UP','IN_TRANSIT')
       or not private.package_return_ordered(p_package_id)) then
    raise exception 'return_not_ordered';
  end if;
  if not exists (select 1 from storage.objects o where o.bucket_id='order-feedback-media' and o.name=p_storage_path) then
    raise exception 'media_object_missing';
  end if;
  insert into public.delivery_evidence(
    package_id,assignment_id,courier_id,evidence_type,media_type,storage_path,
    duration_seconds,person_visible,person_consent
  ) values (
    p_package_id,v_assignment,v_uid,upper(p_evidence_type),upper(p_media_type),
    p_storage_path,p_duration_seconds,coalesce(p_person_visible,false),coalesce(p_person_consent,false)
  ) returning id into v_id;
  return v_id;
end;
$function$;

-- Même droits qu'avant : l'enveloppe public.attach_delivery_evidence (non secdef) l'appelle.
revoke all on function private.attach_delivery_evidence(uuid, text, text, text, numeric, boolean, boolean) from public, anon;
grant execute on function private.attach_delivery_evidence(uuid, text, text, text, numeric, boolean, boolean) to authenticated, service_role;

create or replace function public.courier_return_to_shop(p_package_id uuid)
returns uuid
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
  v_assignment uuid;
  v_shop_owner uuid;
  v_shop_name text;
  v_order uuid;
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then
    raise exception 'courier_role_required' using errcode = '42501';
  end if;

  perform 1 from public.order_packages where id = p_package_id for update;

  select da.id into v_assignment
  from public.delivery_assignments da
  join public.order_packages op on op.id = da.package_id
  where da.package_id = p_package_id and da.courier_id = v_user
    and da.status in ('PICKED_UP', 'IN_TRANSIT')
    and op.status in ('PICKED_UP', 'IN_TRANSIT')
  for update of da;
  if v_assignment is null then
    raise exception 'active_courier_assignment_required';
  end if;

  if not private.package_return_ordered(p_package_id) then
    raise exception 'return_not_ordered';
  end if;

  if not exists (select 1 from public.delivery_evidence de
                 where de.package_id = p_package_id and de.assignment_id = v_assignment
                   and de.courier_id = v_user and de.evidence_type = 'RETURN' and de.media_type = 'IMAGE') then
    raise exception 'return_photo_required';
  end if;

  update public.order_packages set status = 'RETURNED', updated_at = now() where id = p_package_id;
  update public.delivery_assignments set status = 'RETURNED', completed_at = now() where id = v_assignment;

  insert into public.delivery_events(package_id, actor_id, status, metadata)
  values (p_package_id, v_user, 'RETURNED', jsonb_build_object('return_photo', true));
  insert into public.delivery_assignment_events(assignment_id, actor_id, event_type, metadata)
  values (v_assignment, v_user, 'PACKAGE_RETURNED_TO_SHOP', jsonb_build_object('package_id', p_package_id));

  select s.user_id, sh.name, og.order_id into v_shop_owner, v_shop_name, v_order
  from public.order_packages op
  join public.order_groups og on og.id = op.order_group_id
  join public.shops sh on sh.id = og.shop_id
  join public.sellers s on s.id = sh.seller_id
  where op.id = p_package_id;

  if v_shop_owner is not null then
    insert into public.notifications(user_id, type, title, body, data)
    values (v_shop_owner, 'package_returned', 'Colis rapporté à la boutique',
            'Le livreur indique avoir rapporté un colis non livré. Vérifiez-le et prévenez le service client en cas de problème.',
            jsonb_build_object('package_id', p_package_id, 'order_id', v_order));
  end if;

  insert into public.notifications(user_id, type, title, body, data)
  select au.user_id, 'admin_package_returned', 'Colis rapporté à la boutique',
         'Un livreur a rapporté un colis non livré à ' || coalesce(nullif(v_shop_name, ''), 'la boutique') || '. Décidez de la suite de la commande.',
         jsonb_build_object('package_id', p_package_id, 'order_id', v_order)
  from public.admin_users au where au.active;

  return v_assignment;
end;
$function$;

revoke all on function public.courier_return_to_shop(uuid) from public, anon;
grant execute on function public.courier_return_to_shop(uuid) to authenticated, service_role;

-- 3d. Le livreur voit sur sa mission le problème signalé et la décision.
drop function if exists public.get_courier_assignments();
create function public.get_courier_assignments()
returns table(assignment_id uuid, package_id uuid, status public.delivery_status, assigned_at timestamptz,
              shop_name text, shop_address text, shop_phone text, recipient_name text, recipient_phone text,
              delivery_address_line text, delivery_city text, delivery_latitude text, delivery_longitude text,
              shop_latitude text, shop_longitude text, delivery_sector text, delivery_province text, delivery_region text,
              issue_reason text, issue_at timestamptz, issue_resolution text, issue_note text)
language plpgsql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
begin
  perform private.require_active_account();
  if v_user is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if not private.has_role('COURIER'::public.user_role) then
    raise exception 'courier_role_required' using errcode = '42501';
  end if;

  return query
  select
    da.id, da.package_id, da.status, da.assigned_at, sh.name, sh.address,
    case when da.status in ('ACCEPTED','PICKED_UP','IN_TRANSIT') then sh.phone else null end,
    case when da.status in ('ACCEPTED','PICKED_UP','IN_TRANSIT') then o.delivery_address->>'recipient_name' else null end,
    case when da.status in ('ACCEPTED','PICKED_UP','IN_TRANSIT') then o.delivery_address->>'phone' else null end,
    o.delivery_address->>'address_line',
    o.delivery_address->>'city',
    o.delivery_address->>'latitude',
    o.delivery_address->>'longitude',
    case when sh.location is null then null else st_y(sh.location::geometry)::text end,
    case when sh.location is null then null else st_x(sh.location::geometry)::text end,
    o.delivery_address->>'sector', o.delivery_address->>'province', o.delivery_address->>'region',
    i.reason, i.created_at, i.resolution, i.handled_note
  from public.delivery_assignments da
  join public.order_packages op on op.id = da.package_id
  join public.order_groups og on og.id = op.order_group_id
  join public.shops sh on sh.id = og.shop_id
  join public.orders o on o.id = og.order_id
  left join lateral (
    select di.reason, di.created_at, di.resolution, di.handled_note
    from public.delivery_incidents di
    where di.package_id = da.package_id and di.courier_id = da.courier_id
      and di.created_at >= da.assigned_at
    order by di.created_at desc
    limit 1
  ) i on true
  where da.courier_id=v_user
    and da.status in ('ASSIGNED','ACCEPTED','PICKED_UP','IN_TRANSIT')
    and op.status in ('READY_FOR_PICKUP','PICKED_UP','IN_TRANSIT')
    and og.status <> 'CANCELLED'
    and o.status not in ('CANCELLED','REFUNDED')
  order by da.assigned_at desc;
end;
$function$;

revoke all on function public.get_courier_assignments() from public, anon;
grant execute on function public.get_courier_assignments() to authenticated, service_role;
