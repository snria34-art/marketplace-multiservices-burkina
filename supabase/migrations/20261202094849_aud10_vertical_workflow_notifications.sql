-- AUD-10 — Notifications des parcours verticaux.
--
-- Les flux Créatifs, Immobilier, Professionnels (devis), Agriculture et Santé
-- changent d'état via des RPC sécurisées, mais aucune notification n'était
-- créée : le prestataire ignorait les nouvelles demandes et le client les
-- décisions. Ces triggers insèrent dans public.notifications, déjà consommée
-- par l'écran Notifications et par dispatch-push-notifications.
--
-- Règles :
--  * aucune identité client (nom, UUID, téléphone) n'est envoyée au prestataire ;
--  * Santé : texte générique, sans nom de produit ni mention d'ordonnance,
--    car une notification push peut s'afficher sur l'écran verrouillé ;
--  * une notification ne bloque jamais la transaction métier (exception avalée,
--    comme private.notify_service_request) ;
--  * fonctions dans le schéma private, SECURITY DEFINER, search_path vide,
--    EXECUTE retiré à PUBLIC/anon/authenticated (triggers uniquement).

create or replace function private.vertical_notify(
  p_user_id uuid,
  p_type text,
  p_title text,
  p_body text,
  p_route text,
  p_data jsonb
) returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_user_id is null then
    return;
  end if;
  insert into public.notifications(user_id, type, title, body, data)
  values (
    p_user_id,
    p_type,
    p_title,
    p_body,
    coalesce(p_data, '{}'::jsonb) || jsonb_build_object('type', p_type, 'route', p_route)
  );
end;
$$;

create or replace function private.provider_user_id(p_provider_id uuid)
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select sp.user_id from public.service_providers sp where sp.id = p_provider_id;
$$;

create or replace function private.format_amount(p_value numeric)
returns text
language sql
immutable
set search_path = ''
as $$
  -- « 150 000 » quel que soit lc_numeric ; décimales conservées sans zéros inutiles.
  select case
    when p_value is null then ''
    when p_value = trunc(p_value)
      then replace(pg_catalog.to_char(p_value, 'FM999,999,999,990'), ',', ' ')
    else replace(pg_catalog.to_char(trunc(p_value), 'FM999,999,999,990'), ',', ' ')
      || ',' || pg_catalog.split_part(pg_catalog.trim_scale(p_value - trunc(p_value))::text, '.', 2)
  end;
$$;

-- Créatifs -------------------------------------------------------------------
create or replace function private.notify_creative_booking()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_provider_user uuid;
  v_service_name text;
begin
  if tg_op = 'UPDATE' and old.status is not distinct from new.status then
    return new;
  end if;

  select private.provider_user_id(cs.provider_id), cs.name
  into v_provider_user, v_service_name
  from public.creative_services cs where cs.id = new.service_id;

  if tg_op = 'INSERT' then
    perform private.vertical_notify(
      v_provider_user, 'creative_booking', 'Nouvelle demande de prestation',
      'Une demande a été reçue pour « ' || coalesce(v_service_name, 'votre service') || ' ».',
      '/creative', jsonb_build_object('creative_booking_id', new.id::text));
  elsif new.status = 'CANCELLED' and old.status = 'REQUESTED'
        and auth.uid() is not distinct from new.customer_id then
    -- Annulation par le client (cancel_creative_booking). Un refus du
    -- prestataire (respond_creative_booking) pose aussi CANCELLED : il est
    -- traité plus bas et notifie le client.
    perform private.vertical_notify(
      v_provider_user, 'creative_booking', 'Demande annulée',
      'Le client a annulé sa demande pour « ' || coalesce(v_service_name, 'votre service') || ' ».',
      '/creative', jsonb_build_object('creative_booking_id', new.id::text));
  else
    perform private.vertical_notify(
      new.customer_id, 'creative_booking',
      case new.status
        when 'CONFIRMED' then 'Prestation confirmée'
        when 'IN_PROGRESS' then 'Prestation en cours'
        when 'COMPLETED' then 'Prestation terminée'
        when 'CANCELLED' then 'Demande refusée'
        else 'Mise à jour de votre prestation'
      end,
      coalesce(v_service_name, 'Votre prestation') || ' : ' ||
        case new.status
          when 'CONFIRMED' then 'confirmée' ||
            case when new.agreed_amount is not null
              then ' pour ' || private.format_amount(new.agreed_amount) || ' F' else '' end || '.'
          when 'IN_PROGRESS' then 'en cours.'
          when 'COMPLETED' then 'terminée.'
          when 'CANCELLED' then 'non retenue par le prestataire.'
          else lower(replace(new.status, '_', ' ')) || '.'
        end,
      '/creative', jsonb_build_object('creative_booking_id', new.id::text));
  end if;
  return new;
exception when others then
  return new;
end;
$$;

drop trigger if exists creative_bookings_notification on public.creative_bookings;
create trigger creative_bookings_notification
after insert or update of status on public.creative_bookings
for each row execute function private.notify_creative_booking();

-- Immobilier -----------------------------------------------------------------
create or replace function private.notify_real_estate_visit_request()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owner uuid;
  v_title text;
begin
  if tg_op = 'UPDATE' and old.status is not distinct from new.status then
    return new;
  end if;

  select private.provider_user_id(l.provider_id), l.title
  into v_owner, v_title
  from public.real_estate_listings l where l.id = new.listing_id;

  if tg_op = 'INSERT' then
    perform private.vertical_notify(
      v_owner, 'real_estate_visit', 'Nouvelle demande de visite',
      'Une visite est demandée pour « ' || coalesce(v_title, 'votre annonce') || ' ».',
      '/real-estate', jsonb_build_object('visit_request_id', new.id::text));
  elsif new.status = 'CANCELLED' then
    perform private.vertical_notify(
      v_owner, 'real_estate_visit', 'Demande de visite annulée',
      'La demande de visite pour « ' || coalesce(v_title, 'votre annonce') || ' » a été annulée.',
      '/real-estate', jsonb_build_object('visit_request_id', new.id::text));
  elsif new.status in ('ACCEPTED', 'DECLINED') then
    perform private.vertical_notify(
      new.requester_id, 'real_estate_visit',
      case new.status when 'ACCEPTED' then 'Visite acceptée' else 'Visite refusée' end,
      coalesce(v_title, 'Annonce') || ' : ' ||
        case new.status
          when 'ACCEPTED' then 'le propriétaire accepte votre demande. Le créneau reste à confirmer avec lui.'
          else 'le propriétaire n''a pas retenu votre demande.'
        end,
      '/real-estate', jsonb_build_object('visit_request_id', new.id::text));
  end if;
  return new;
exception when others then
  return new;
end;
$$;

drop trigger if exists real_estate_visit_requests_notification on public.real_estate_visit_requests;
create trigger real_estate_visit_requests_notification
after insert or update of status on public.real_estate_visit_requests
for each row execute function private.notify_real_estate_visit_request();

-- Professionnels : nouvelle demande de devis (le client est déjà notifié par
-- private.notify_service_request) -------------------------------------------
create or replace function private.notify_professional_request_provider()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_provider_user uuid;
  v_profession text;
begin
  if new.professional_profile_id is null then
    return new;
  end if;
  if tg_op = 'UPDATE' and (old.status is not distinct from new.status or new.status <> 'CANCELLED') then
    return new;
  end if;

  select private.provider_user_id(pp.provider_id), pp.profession
  into v_provider_user, v_profession
  from public.professional_profiles pp where pp.id = new.professional_profile_id;

  perform private.vertical_notify(
    v_provider_user, 'professional_request',
    case when tg_op = 'INSERT' then 'Nouvelle demande de devis' else 'Demande de devis annulée' end,
    case when tg_op = 'INSERT'
      then 'Un client demande un devis (' || coalesce(v_profession, 'service professionnel') || ').'
      else 'Le client a annulé sa demande de devis.'
    end,
    '/professionals', jsonb_build_object('service_request_id', new.id::text));
  return new;
exception when others then
  return new;
end;
$$;

drop trigger if exists service_requests_professional_provider_notification on public.service_requests;
create trigger service_requests_professional_provider_notification
after insert or update of status on public.service_requests
for each row execute function private.notify_professional_request_provider();

create or replace function private.notify_service_quote()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_customer uuid;
  v_amount text := private.format_amount(new.amount) || ' ' || coalesce(new.currency, 'XOF');
begin
  if tg_op = 'UPDATE' and old.status is not distinct from new.status then
    return new;
  end if;

  if tg_op = 'INSERT' and new.status = 'PROPOSED' then
    select sr.customer_id into v_customer from public.service_requests sr where sr.id = new.request_id;
    perform private.vertical_notify(
      v_customer, 'service_quote', 'Devis reçu',
      'Un professionnel vous propose un devis de ' || v_amount || '.',
      '/professionals', jsonb_build_object('service_quote_id', new.id::text));
  elsif tg_op = 'UPDATE' and new.status in ('ACCEPTED', 'REJECTED') then
    perform private.vertical_notify(
      private.provider_user_id(new.provider_id), 'service_quote',
      case new.status when 'ACCEPTED' then 'Devis accepté' else 'Devis refusé' end,
      'Votre devis de ' || v_amount || ' a été ' ||
        case new.status when 'ACCEPTED' then 'accepté' else 'refusé' end || ' par le client.',
      '/professionals', jsonb_build_object('service_quote_id', new.id::text));
  end if;
  return new;
exception when others then
  return new;
end;
$$;

drop trigger if exists service_quotes_notification on public.service_quotes;
create trigger service_quotes_notification
after insert or update of status on public.service_quotes
for each row execute function private.notify_service_quote();

-- Agriculture ----------------------------------------------------------------
create or replace function private.notify_agriculture_order_request()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_seller_user uuid;
  v_label text := coalesce(new.listing_name, 'produit agricole');
begin
  if tg_op = 'UPDATE' and old.status is not distinct from new.status then
    return new;
  end if;

  select s.user_id into v_seller_user from public.sellers s where s.id = new.seller_id;

  if tg_op = 'INSERT' then
    perform private.vertical_notify(
      v_seller_user, 'agriculture_order', 'Nouvelle commande agricole',
      'Commande de ' || private.format_amount(new.quantity) || ' ' || coalesce(new.unit, '') ||
        ' de « ' || v_label || ' ».',
      '/agriculture', jsonb_build_object('agriculture_order_id', new.id::text));
  elsif new.status = 'CANCELLED' then
    perform private.vertical_notify(
      v_seller_user, 'agriculture_order', 'Commande agricole annulée',
      'Le client a annulé sa commande de « ' || v_label || ' ». Le stock réservé est libéré.',
      '/agriculture', jsonb_build_object('agriculture_order_id', new.id::text));
  elsif new.status in ('ACCEPTED', 'REJECTED', 'FULFILLED') then
    perform private.vertical_notify(
      new.customer_id, 'agriculture_order',
      case new.status
        when 'ACCEPTED' then 'Commande acceptée'
        when 'REJECTED' then 'Commande refusée'
        else 'Commande remise'
      end,
      '« ' || v_label || ' » : ' ||
        case new.status
          when 'ACCEPTED' then 'le vendeur accepte votre commande.'
          when 'REJECTED' then 'le vendeur n''a pas pu accepter votre commande.'
          else 'le vendeur indique que la remise est effectuée.'
        end,
      '/agriculture', jsonb_build_object('agriculture_order_id', new.id::text));
  end if;
  return new;
exception when others then
  return new;
end;
$$;

drop trigger if exists agriculture_order_requests_notification on public.agriculture_order_requests;
create trigger agriculture_order_requests_notification
after insert or update of status on public.agriculture_order_requests
for each row execute function private.notify_agriculture_order_request();

-- Santé (textes volontairement génériques) ----------------------------------
create or replace function private.notify_health_order_request()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_pharmacy_user uuid;
begin
  if tg_op = 'UPDATE' and old.status is not distinct from new.status then
    return new;
  end if;

  select private.provider_user_id(hp.provider_id) into v_pharmacy_user
  from public.health_providers hp where hp.id = new.health_provider_id;

  if tg_op = 'INSERT' then
    perform private.vertical_notify(
      v_pharmacy_user, 'health_order', 'Nouvelle demande',
      'Une nouvelle demande est à examiner.',
      '/health', jsonb_build_object('health_order_id', new.id::text));
  elsif new.status = 'CANCELLED' then
    perform private.vertical_notify(
      v_pharmacy_user, 'health_order', 'Demande annulée',
      'Une demande a été annulée par le client.',
      '/health', jsonb_build_object('health_order_id', new.id::text));
  elsif new.status in ('APPROVED_FOR_DISPENSING', 'ACCEPTED', 'REJECTED', 'EXPIRED', 'DISPENSED') then
    perform private.vertical_notify(
      new.customer_id, 'health_order', 'Suivi de votre demande santé',
      case new.status
        when 'APPROVED_FOR_DISPENSING' then 'Votre demande a été validée par l''établissement.'
        when 'ACCEPTED' then 'Votre demande a été acceptée par l''établissement.'
        when 'REJECTED' then 'Votre demande n''a pas été retenue. Ouvrez l''application pour le détail.'
        when 'EXPIRED' then 'Votre demande a expiré.'
        else 'Votre demande est marquée comme remise.'
      end,
      '/health', jsonb_build_object('health_order_id', new.id::text));
  end if;
  return new;
exception when others then
  return new;
end;
$$;

drop trigger if exists health_order_requests_notification on public.health_order_requests;
create trigger health_order_requests_notification
after insert or update of status on public.health_order_requests
for each row execute function private.notify_health_order_request();

-- Privilèges : ces fonctions ne sont appelées que par les triggers.
revoke all on function private.vertical_notify(uuid, text, text, text, text, jsonb) from public, anon, authenticated;
revoke all on function private.provider_user_id(uuid) from public, anon, authenticated;
revoke all on function private.format_amount(numeric) from public, anon, authenticated;
revoke all on function private.notify_creative_booking() from public, anon, authenticated;
revoke all on function private.notify_real_estate_visit_request() from public, anon, authenticated;
revoke all on function private.notify_professional_request_provider() from public, anon, authenticated;
revoke all on function private.notify_service_quote() from public, anon, authenticated;
revoke all on function private.notify_agriculture_order_request() from public, anon, authenticated;
revoke all on function private.notify_health_order_request() from public, anon, authenticated;
