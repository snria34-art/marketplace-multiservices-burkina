-- Bouclier anti-fraude et anti-abus.
-- 1. Limitation de fréquence (commandes, messages, questions, signalements).
-- 2. Journal des alertes (fraud_events) avec alerte aux administrateurs.
-- 3. Règles : achat dans sa propre boutique interdit (faux avis, fausses ventes),
--    trop de commandes impayées, pièce d'identité déjà utilisée par un autre compte,
--    même téléphone de livraison sur plusieurs comptes, numéros et liens WhatsApp
--    masqués dans les discussions acheteur ↔ boutique.
-- 4. Fonctions d'administration : liste des alertes, marquer comme traitée.

-- ------------------------------------------------------------ Fréquence
create table if not exists private.rate_events (
  id bigint generated always as identity primary key,
  user_id uuid not null,
  action text not null,
  created_at timestamptz not null default now()
);
create index if not exists rate_events_user_action_idx on private.rate_events(user_id, action, created_at desc);
alter table private.rate_events enable row level security;
revoke all on private.rate_events from public, anon, authenticated;

create or replace function private.rate_limit(p_action text, p_max integer, p_window interval)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  v_count integer;
begin
  if v_user is null then return; end if;
  if (select private.is_admin()) then return; end if;
  delete from private.rate_events
   where user_id = v_user and action = p_action and created_at < now() - greatest(p_window, interval '1 day');
  select count(*) into v_count from private.rate_events
   where user_id = v_user and action = p_action and created_at > now() - p_window;
  if v_count >= p_max then
    raise exception 'rate_limited' using hint = p_action;
  end if;
  insert into private.rate_events(user_id, action) values (v_user, p_action);
end;
$$;
revoke all on function private.rate_limit(text, integer, interval) from public, anon, authenticated;

-- ------------------------------------------------------------ Alertes
alter table public.fraud_events add column if not exists reviewed_at timestamptz;
alter table public.fraud_events add column if not exists reviewed_by uuid references auth.users(id) on delete set null;
create index if not exists fraud_events_open_idx on public.fraud_events(created_at desc) where reviewed_at is null;
create index if not exists fraud_events_user_idx on public.fraud_events(user_id, created_at desc);

create or replace function private.fraud_flag(
  p_user uuid, p_type text, p_score numeric, p_severity text,
  p_entity_type text default null, p_entity_id uuid default null, p_metadata jsonb default '{}'::jsonb)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  -- Une seule alerte ouverte par compte et par type sur 24 h.
  if exists (select 1 from public.fraud_events
              where user_id is not distinct from p_user and event_type = p_type
                and reviewed_at is null and created_at > now() - interval '24 hours') then
    return;
  end if;
  insert into public.fraud_events(user_id, event_type, risk_score, severity, entity_type, entity_id, metadata)
  values (p_user, p_type, p_score, p_severity, p_entity_type, p_entity_id, coalesce(p_metadata, '{}'::jsonb));
  if p_severity in ('HIGH', 'CRITICAL') then
    insert into public.notifications(user_id, type, title, body, data)
    select au.user_id, 'admin_fraud_alert', 'Alerte de sécurité',
           private.fraud_label(p_type), jsonb_build_object('user_id', p_user, 'type', p_type)
      from public.admin_users au where au.active;
  end if;
end;
$$;

create or replace function private.fraud_label(p_type text)
returns text language sql immutable set search_path = '' as $$
  select case p_type
    when 'self_purchase' then 'Tentative d''achat dans sa propre boutique'
    when 'unpaid_orders' then 'Trop de commandes impayées'
    when 'order_burst' then 'Rafale de commandes'
    when 'many_cancellations' then 'Beaucoup de commandes annulées'
    when 'kyc_duplicate_id' then 'Pièce d''identité déjà utilisée par un autre compte'
    when 'shared_delivery_phone' then 'Même téléphone de livraison sur plusieurs comptes'
    when 'contact_sharing' then 'Partage de numéro ou de lien hors plateforme'
    when 'message_flood' then 'Envoi massif de messages'
    else p_type end;
$$;
revoke all on function private.fraud_flag(uuid, text, numeric, text, text, uuid, jsonb) from public, anon, authenticated;

-- ------------------------------------------------------------ Commandes
create or replace function private.guard_order_fraud()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  v_unpaid integer;
  v_cancelled integer;
begin
  if v_user is null or new.customer_id is distinct from v_user then return new; end if;
  if (select private.is_admin()) then return new; end if;

  begin
    perform private.rate_limit('order', 10, interval '1 hour');
  exception when others then
    raise exception 'rate_limited' using hint = 'order';
  end;

  select count(*) into v_unpaid from public.orders
   where customer_id = v_user and status = 'PENDING_PAYMENT' and created_at > now() - interval '24 hours';
  if v_unpaid >= 5 then
    raise exception 'too_many_unpaid_orders';
  end if;

  select count(*) into v_cancelled from public.orders
   where customer_id = v_user and status = 'CANCELLED' and created_at > now() - interval '30 days';
  if v_cancelled >= 5 then
    perform private.fraud_flag(v_user, 'many_cancellations', 60, 'MEDIUM', 'user', v_user,
                               jsonb_build_object('cancelled_30d', v_cancelled));
  end if;
  if v_unpaid >= 3 then
    perform private.fraud_flag(v_user, 'unpaid_orders', 40, 'LOW', 'user', v_user,
                               jsonb_build_object('unpaid_24h', v_unpaid));
  end if;
  return new;
end;
$$;
drop trigger if exists trg_guard_order_fraud on public.orders;
create trigger trg_guard_order_fraud before insert on public.orders
  for each row execute function private.guard_order_fraud();

-- Achat dans sa propre boutique (propriétaire ou vendeur de la boutique).
create or replace function private.guard_self_purchase()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_customer uuid;
begin
  select o.customer_id into v_customer from public.orders o where o.id = new.order_id;
  if v_customer is null then return new; end if;
  if exists (select 1 from public.shops sh join public.sellers s on s.id = sh.seller_id
              where sh.id = new.shop_id
                and (s.user_id = v_customer
                     or exists (select 1 from public.seller_staff st
                                 where st.seller_id = s.id and st.user_id = v_customer and st.status = 'ACTIVE'))) then
    raise exception 'self_purchase_forbidden';
  end if;
  return new;
end;
$$;
drop trigger if exists trg_guard_self_purchase on public.order_groups;
create trigger trg_guard_self_purchase before insert on public.order_groups
  for each row execute function private.guard_self_purchase();

-- ------------------------------------------------------------ Discussions
create or replace function private.mask_contact(p_text text)
returns text language sql immutable set search_path = '' as $$
  select regexp_replace(
           regexp_replace(coalesce(p_text, ''),
             '(https?://)?(www\.)?(wa\.me|chat\.whatsapp\.com|api\.whatsapp\.com|t\.me)/\S*', '[lien masqué]', 'gi'),
           '(\+|00)?[0-9](?:[ .\-]?[0-9]){7,}', '[numéro masqué]', 'g');
$$;

create or replace function private.guard_message()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_shop uuid;
  v_masked text;
begin
  if new.sender_id is null or (select auth.uid()) is null then return new; end if;
  begin
    perform private.rate_limit('message', 30, interval '5 minutes');
  exception when others then
    raise exception 'rate_limited' using hint = 'message';
  end;
  select c.shop_id into v_shop from public.conversations c where c.id = new.conversation_id;
  if v_shop is not null and new.body is not null then
    v_masked := private.mask_contact(new.body);
    if v_masked <> new.body then
      new.body := v_masked;
      perform private.fraud_flag(new.sender_id, 'contact_sharing', 30, 'LOW', 'conversation', new.conversation_id, '{}'::jsonb);
    end if;
  end if;
  return new;
end;
$$;
drop trigger if exists trg_guard_message on public.messages;
create trigger trg_guard_message before insert on public.messages
  for each row execute function private.guard_message();

-- ------------------------------------------------------------ Questions et signalements
create or replace function private.guard_question()
returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  perform private.rate_limit('question', 10, interval '1 hour');
  return new;
end;
$$;
drop trigger if exists trg_guard_question on public.product_questions;
create trigger trg_guard_question before insert on public.product_questions
  for each row execute function private.guard_question();

create or replace function private.guard_fraud_report()
returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  perform private.rate_limit('fraud_report', 5, interval '1 day');
  return new;
end;
$$;
drop trigger if exists trg_guard_fraud_report on public.fraud_reports;
create trigger trg_guard_fraud_report before insert on public.fraud_reports
  for each row execute function private.guard_fraud_report();

-- ------------------------------------------------------------ Identité
create or replace function private.guard_kyc_duplicate()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_other uuid;
begin
  select k.user_id into v_other from public.kyc_submissions k
   where k.user_id <> new.user_id and k.id_type = new.id_type
     and upper(k.id_number) = upper(new.id_number) and k.status in ('PENDING', 'APPROVED')
   limit 1;
  if v_other is not null then
    raise exception 'kyc_id_already_used';
  end if;
  return new;
end;
$$;
drop trigger if exists trg_guard_kyc_duplicate on public.kyc_submissions;
create trigger trg_guard_kyc_duplicate before insert or update of id_number, id_type on public.kyc_submissions
  for each row execute function private.guard_kyc_duplicate();

-- ------------------------------------------------------------ Adresses
create or replace function private.flag_shared_delivery_phone()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_digits text := right(regexp_replace(coalesce(new.phone, ''), '\D', '', 'g'), 8);
  v_accounts integer;
begin
  if length(v_digits) < 8 then return new; end if;
  select count(distinct da.customer_id) into v_accounts from public.delivery_addresses da
   where da.customer_id <> new.customer_id
     and right(regexp_replace(coalesce(da.phone, ''), '\D', '', 'g'), 8) = v_digits;
  if v_accounts >= 2 then
    perform private.fraud_flag(new.customer_id, 'shared_delivery_phone', 50, 'MEDIUM', 'user', new.customer_id,
                               jsonb_build_object('other_accounts', v_accounts));
  end if;
  return new;
end;
$$;
drop trigger if exists trg_flag_shared_delivery_phone on public.delivery_addresses;
create trigger trg_flag_shared_delivery_phone after insert or update of phone on public.delivery_addresses
  for each row execute function private.flag_shared_delivery_phone();

revoke all on function private.guard_order_fraud(), private.guard_self_purchase(), private.guard_message(),
  private.guard_question(), private.guard_fraud_report(), private.guard_kyc_duplicate(),
  private.flag_shared_delivery_phone() from public, anon, authenticated;

-- ------------------------------------------------------------ Administration
create or replace function public.admin_fraud_events(p_open_only boolean default true, p_limit integer default 100)
returns table(id uuid, user_id uuid, email text, account_status text, event_type text, label text,
              severity text, risk_score numeric, metadata jsonb, created_at timestamptz, reviewed_at timestamptz)
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  if not (select private.is_admin()) then raise exception 'forbidden'; end if;
  return query
    select f.id, f.user_id, u.email::text, p.status::text, f.event_type, private.fraud_label(f.event_type),
           f.severity, f.risk_score, f.metadata, f.created_at, f.reviewed_at
      from public.fraud_events f
      left join auth.users u on u.id = f.user_id
      left join public.profiles p on p.id = f.user_id
     where not p_open_only or f.reviewed_at is null
     order by f.created_at desc
     limit least(greatest(coalesce(p_limit, 100), 1), 500);
end;
$$;
revoke all on function public.admin_fraud_events(boolean, integer) from public, anon;
grant execute on function public.admin_fraud_events(boolean, integer) to authenticated;

create or replace function public.admin_review_fraud_event(p_event_id uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if not (select private.is_admin()) then raise exception 'forbidden'; end if;
  update public.fraud_events set reviewed_at = now(), reviewed_by = (select auth.uid())
   where id = p_event_id and reviewed_at is null;
end;
$$;
revoke all on function public.admin_review_fraud_event(uuid) from public, anon;
grant execute on function public.admin_review_fraud_event(uuid) to authenticated;

-- L'aperçu envoyé en notification est masqué lui aussi.
create or replace function private.notify_shop_message(p_conv uuid, p_sender uuid, p_body text)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  c public.conversations%rowtype;
  v_shop text;
  v_user uuid;
  v_preview text := left(case when p_body is null then 'Pièce jointe' else private.mask_contact(p_body) end, 120);
begin
  select * into c from public.conversations where id = p_conv;
  select name into v_shop from public.shops where id = c.shop_id;
  if p_sender = c.customer_id then
    for v_user in
      select se.user_id from public.shops sh join public.sellers se on se.id = sh.seller_id where sh.id = c.shop_id
      union
      select st.user_id from public.shops sh join public.seller_staff st on st.seller_id = sh.seller_id
      where sh.id = c.shop_id and st.status = 'ACTIVE' and st.role_code in ('MANAGER','VENDEUR')
    loop
      insert into public.notifications(user_id, type, title, body, data)
      values (v_user, 'shop_message', 'Message d''un client', v_preview,
              jsonb_build_object('conversation_id', p_conv));
    end loop;
  else
    insert into public.notifications(user_id, type, title, body, data)
    values (c.customer_id, 'shop_message', coalesce(v_shop, 'La boutique') || ' vous a répondu', v_preview,
            jsonb_build_object('conversation_id', p_conv));
  end if;
end;
$$;
revoke all on function private.notify_shop_message(uuid, uuid, text) from public, anon, authenticated;
