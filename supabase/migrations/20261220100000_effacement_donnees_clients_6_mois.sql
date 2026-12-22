-- Effacement automatique des données personnelles des clients (choix d'Adja : 6 mois).
-- 1) Adresse de livraison des commandes terminées depuis plus de 6 mois : seule la ville reste.
-- 2) Compte client sans commande ni connexion depuis 6 mois : données personnelles effacées,
--    compte fermé, historiques comptables gardés anonymes (même effacement que la
--    suppression de compte demandée par le client).
-- Ne touche jamais aux vendeurs, livreurs, équipes ni à l'administration.

-- Fichiers à supprimer par l'API Storage (la base ne peut pas les effacer elle-même).
create table if not exists public.storage_purge_queue (
  id bigserial primary key,
  bucket_id text not null,
  name text not null,
  queued_at timestamptz not null default now()
);
alter table public.storage_purge_queue enable row level security;
revoke all on table public.storage_purge_queue from public, anon, authenticated;
revoke all on sequence public.storage_purge_queue_id_seq from public, anon, authenticated;

create or replace function private.purge_old_order_addresses(p_months integer default 6)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_count integer;
begin
  update public.orders o
     set delivery_address = jsonb_strip_nulls(jsonb_build_object('city', o.delivery_address -> 'city')),
         updated_at = now()
   where o.status in ('DELIVERED', 'CANCELLED', 'REFUNDED')
     and o.updated_at < now() - make_interval(months => p_months)
     and o.delivery_address is not null
     and o.delivery_address - 'city' <> '{}'::jsonb;
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;
revoke all on function private.purge_old_order_addresses(integer) from public, anon, authenticated;

-- Clients seulement : aucun autre rôle, aucune boutique, équipe, administration ou métier.
create or replace function private.is_customer_only(p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select not exists (select 1 from public.user_roles where user_id = p_user and role <> 'CUSTOMER')
     and not exists (select 1 from public.admin_users where user_id = p_user)
     and not exists (select 1 from public.sellers where user_id = p_user)
     and not exists (select 1 from public.seller_staff where user_id = p_user and status in ('INVITED', 'ACTIVE'))
     and not exists (select 1 from public.company_members where user_id = p_user)
     and not exists (select 1 from public.courier_applications where user_id = p_user)
     and not exists (select 1 from public.mechanics where user_id = p_user)
     and not exists (select 1 from public.service_providers where user_id = p_user)
     and not exists (select 1 from public.transport_drivers where user_id = p_user);
$$;
revoke all on function private.is_customer_only(uuid) from public, anon, authenticated;

create or replace function private.purge_inactive_customers(p_months integer default 6)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user uuid;
  v_count integer := 0;
  v_limit timestamptz := now() - make_interval(months => p_months);
begin
  for v_user in
    select u.id
      from auth.users u
      join public.profiles p on p.id = u.id
     where coalesce(u.email, '') not like '%@deleted.invalid'
       and p.status <> 'BLOCKED'
       and greatest(u.created_at, coalesce(u.last_sign_in_at, u.created_at),
                    coalesce((select max(o.created_at) from public.orders o where o.customer_id = u.id), u.created_at))
           < v_limit
       and private.is_customer_only(u.id)
       and jsonb_array_length(private.account_deletion_blockers(u.id)) = 0
     order by u.created_at
     limit 500
  loop
    update public.profiles set first_name = 'Compte', last_name = 'supprimé', display_name = null,
      phone = null, avatar_url = null, status = 'BLOCKED', referral_code = null, updated_at = now()
    where id = v_user;
    insert into public.storage_purge_queue(bucket_id, name)
    select 'address-media', unnest(photo_paths) from public.delivery_addresses
     where customer_id = v_user and cardinality(photo_paths) > 0;
    delete from public.delivery_addresses where customer_id = v_user;
    delete from public.coupon_recipients where user_id = v_user;
    delete from public.product_favorites where user_id = v_user;
    delete from public.shop_followers where user_id = v_user;
    update public.orders set delivery_address =
        jsonb_strip_nulls(jsonb_build_object('city', delivery_address -> 'city'))
     where customer_id = v_user and delivery_address is not null;
    update auth.users set email = 'supprime-' || v_user || '@deleted.invalid', phone = null,
      raw_user_meta_data = '{}'::jsonb, banned_until = 'infinity'
    where id = v_user;
    update public.account_deletion_requests set status = 'DONE',
      admin_note = 'Effacement automatique après 6 mois sans activité', processed_at = now()
    where user_id = v_user and status = 'PENDING';
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;
revoke all on function private.purge_inactive_customers(integer) from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    if exists (select 1 from cron.job where jobname = 'purge-customer-data-6-months') then
      perform cron.unschedule('purge-customer-data-6-months');
    end if;
    perform cron.schedule('purge-customer-data-6-months', '20 3 * * *',
      'select private.purge_old_order_addresses(6); select private.purge_inactive_customers(6);');
    -- Puis les photos d'adresse mises en file, supprimées par la fonction purge-storage-queue.
    if exists (select 1 from pg_extension where extname = 'pg_net') then
      if exists (select 1 from cron.job where jobname = 'purge-storage-queue') then
        perform cron.unschedule('purge-storage-queue');
      end if;
      perform cron.schedule('purge-storage-queue', '35 3 * * *', $c$
        select net.http_post(
          url := (select decrypted_secret from vault.decrypted_secrets where name = 'project_url' limit 1)
            || '/functions/v1/purge-storage-queue',
          headers := jsonb_build_object('Content-Type', 'application/json'),
          body := '{}'::jsonb,
          timeout_milliseconds := 30000
        );
      $c$);
    end if;
  end if;
end;
$$;
