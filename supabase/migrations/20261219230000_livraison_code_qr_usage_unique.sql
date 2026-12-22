-- Livraison : code QR à usage unique à la place du code à 6 chiffres affiché en clair.
--
-- Avant : un code de livraison permanent (6 chiffres) était créé dès la commande et
-- affiché en clair au client, avant même la confirmation et avant qu'un livreur soit
-- désigné. Désormais :
--   * le client n'obtient un code QR que quand son colis est en route avec un livreur
--     (ou arrivé à son point relais) ;
--   * chaque code QR porte un secret aléatoire de 256 bits, dont la base ne garde que
--     l'empreinte ; il expire au bout de 10 minutes, et en demander un nouveau annule
--     l'ancien ;
--   * seul le livreur désigné pour ce colis (ou le point relais du colis) peut le valider,
--     une seule fois : le code est marqué utilisé dans la même opération que la livraison ;
--   * secours si la caméra ne marche pas : un code de 6 chiffres lié au même code QR,
--     affiché au client seulement s'il le demande, avec les mêmes règles (une fois,
--     10 minutes, 5 essais faux puis blocage de 30 minutes).

create table if not exists private.delivery_qr_tokens (
  id uuid primary key default gen_random_uuid(),
  package_id uuid not null references public.order_packages(id) on delete cascade,
  customer_id uuid not null references public.profiles(id) on delete cascade,
  token_hash text not null unique,
  backup_code_hash text not null,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  revoked_at timestamptz,
  used_at timestamptz,
  used_by uuid
);
create index if not exists delivery_qr_tokens_package_idx
  on private.delivery_qr_tokens(package_id, created_at desc);
alter table private.delivery_qr_tokens enable row level security;
revoke all on private.delivery_qr_tokens from public, anon, authenticated;

-- Le code permanent n'est plus créé ni montré ; les codes déjà créés sont effacés.
drop trigger if exists trg_issue_delivery_code on public.orders;
delete from private.order_delivery_codes;

create or replace function public.my_order_delivery_code(p_order_id uuid)
returns text
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  -- Remplacé par my_delivery_qr : gardé pour les anciennes versions de l'App.
  select null::text;
$$;
revoke all on function public.my_order_delivery_code(uuid) from public, anon;
grant execute on function public.my_order_delivery_code(uuid) to authenticated;

-- Lit ce que le livreur a scanné ou saisi : code QR « MPBF1.<colis>.<secret> »
-- ou code de secours à 6 chiffres.
create or replace function private.parse_delivery_secret(p_package_id uuid, p_input text)
returns table(secret text, is_backup boolean)
language plpgsql
immutable
set search_path = pg_catalog
as $$
declare
  v text := btrim(coalesce(p_input, ''));
  m text[];
begin
  if v ~ '^[0-9]{6}$' then
    return query select v, true;
    return;
  end if;
  m := regexp_match(v, '^MPBF1\.([0-9a-fA-F-]{36})\.([A-Za-z0-9_-]{43})$');
  if m is null then
    raise exception 'delivery_code_invalid';
  end if;
  if lower(m[1]) <> p_package_id::text then
    raise exception 'delivery_qr_wrong_package';
  end if;
  return query select m[2], false;
end;
$$;
revoke all on function private.parse_delivery_secret(uuid, text) from public, anon, authenticated;

-- Consomme un code QR (ou son code de secours) pour un colis.
-- Renvoie 'ok', 'invalid' (essai faux compté), 'expired' (périmé ou remplacé) ou 'used'.
create or replace function private.use_delivery_secret(p_package_id uuid, p_input text)
returns text
language plpgsql
security definer
set search_path = pg_catalog, public, extensions
as $$
declare
  v_secret text;
  v_backup boolean;
  v_lock timestamptz;
  v_hash text;
  v_tok private.delivery_qr_tokens%rowtype;
begin
  select s.secret, s.is_backup into v_secret, v_backup
  from private.parse_delivery_secret(p_package_id, p_input) s;

  select a.locked_until into v_lock from private.package_code_attempts a
  where a.package_id = p_package_id and a.kind = 'DELIVERY';
  if v_lock is not null and v_lock > now() then
    raise exception 'code_attempts_locked'
      using hint = 'Trop d''essais. Réessayez après ' || to_char(v_lock at time zone 'UTC', 'HH24:MI') || ' UTC.';
  end if;

  v_hash := encode(extensions.digest(v_secret, 'sha256'), 'hex');
  select * into v_tok from private.delivery_qr_tokens t
  where t.package_id = p_package_id
    and (case when v_backup then t.backup_code_hash else t.token_hash end) = v_hash
  order by t.created_at desc
  limit 1
  for update;

  if not found then
    -- Essai faux : compté (5 essais faux -> code bloqué 30 min, admins prévenus).
    perform private.check_package_code(p_package_id, 'DELIVERY', v_secret, null);
    return 'invalid';
  end if;
  if v_tok.used_at is not null then
    return 'used';
  end if;
  if v_tok.revoked_at is not null or v_tok.expires_at <= now() then
    return 'expired';
  end if;

  update private.delivery_qr_tokens
     set used_at = now(), used_by = (select auth.uid())
   where id = v_tok.id;
  update private.delivery_qr_tokens
     set revoked_at = now()
   where package_id = p_package_id and id <> v_tok.id
     and used_at is null and revoked_at is null;
  delete from private.package_code_attempts
   where package_id = p_package_id and kind = 'DELIVERY';
  return 'ok';
end;
$$;
revoke all on function private.use_delivery_secret(uuid, text) from public, anon, authenticated;

-- Client : un code QR neuf pour chaque colis de sa commande qui est en route.
create or replace function public.my_delivery_qr(p_order_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = pg_catalog, public, extensions
as $$
declare
  v_user uuid := (select auth.uid());
  r record;
  v_secret text;
  v_backup text;
  v_exp timestamptz;
  v_out jsonb := '[]'::jsonb;
begin
  perform private.require_active_account();
  if not exists (select 1 from public.orders o where o.id = p_order_id and o.customer_id = v_user) then
    raise exception 'order_not_owned' using errcode = '42501';
  end if;

  for r in
    select op.id, sh.name as shop_name, (op.pickup_point_id is not null) as at_relay
    from public.order_packages op
    join public.order_groups og on og.id = op.order_group_id
    join public.shops sh on sh.id = og.shop_id
    where og.order_id = p_order_id
      and op.status = 'IN_TRANSIT'
      and (
        (op.pickup_point_id is null and exists (
           select 1 from public.delivery_assignments da
           where da.package_id = op.id and da.status = 'IN_TRANSIT'))
        or (op.pickup_point_id is not null
            and op.relay_received_at is not null and op.relay_collected_at is null)
      )
    order by op.created_at, op.id
    for update of op
  loop
    if (select count(*) from private.delivery_qr_tokens t
        where t.package_id = r.id and t.created_at > now() - interval '1 hour') >= 30 then
      raise exception 'delivery_qr_rate_limited';
    end if;

    -- Un seul code QR valable à la fois : le précédent est annulé.
    update private.delivery_qr_tokens
       set revoked_at = now()
     where package_id = r.id and used_at is null and revoked_at is null;

    v_secret := rtrim(translate(encode(extensions.gen_random_bytes(32), 'base64'), '+/', '-_'), '=');
    v_backup := private.random_six_digits();
    v_exp := now() + interval '10 minutes';
    insert into private.delivery_qr_tokens(package_id, customer_id, token_hash, backup_code_hash, expires_at)
    values (r.id, v_user,
            encode(extensions.digest(v_secret, 'sha256'), 'hex'),
            encode(extensions.digest(v_backup, 'sha256'), 'hex'),
            v_exp);

    v_out := v_out || jsonb_build_array(jsonb_build_object(
      'package_id', r.id,
      'shop_name', r.shop_name,
      'at_relay', r.at_relay,
      'qr', 'MPBF1.' || r.id::text || '.' || v_secret,
      'backup_code', v_backup,
      'expires_at', v_exp));
  end loop;

  return jsonb_build_object('packages', v_out, 'server_time', now());
end;
$$;
revoke all on function public.my_delivery_qr(uuid) from public, anon;
grant execute on function public.my_delivery_qr(uuid) to authenticated;

-- Livreur : valide la remise en scannant le code QR du client (ou son code de secours).
-- Renvoie {"status": "delivered" | "invalid" | "expired" | "used" | "already_delivered"}.
create or replace function public.courier_confirm_delivery_qr(p_package_id uuid, p_code text)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, extensions
as $$
declare
  v_user uuid := (select auth.uid());
  v_status text;
  v_id uuid;
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then
    raise exception 'courier_role_required' using errcode = '42501';
  end if;
  if not exists (select 1 from public.delivery_assignments da
                 where da.package_id = p_package_id and da.courier_id = v_user) then
    raise exception 'delivery_not_authorized_or_code_invalid';
  end if;

  perform 1 from public.order_packages p where p.id = p_package_id for update;
  if exists (select 1 from public.order_packages p where p.id = p_package_id and p.status = 'DELIVERED') then
    return jsonb_build_object('status', 'already_delivered');
  end if;

  -- Seul le livreur désigné, en cours de livraison de ce colis, peut valider.
  if not exists (
    select 1 from public.order_packages p
    join public.delivery_assignments da on da.package_id = p.id
    where p.id = p_package_id and p.status = 'IN_TRANSIT'
      and da.courier_id = v_user and da.status = 'IN_TRANSIT'
  ) then
    raise exception 'delivery_not_authorized_or_code_invalid';
  end if;

  if not exists (
    select 1 from public.delivery_evidence de
    join public.delivery_assignments da on da.id = de.assignment_id
    where de.package_id = p_package_id and de.courier_id = v_user
      and de.evidence_type = 'DELIVERY' and de.media_type = 'IMAGE'
      and da.courier_id = v_user and da.package_id = p_package_id and da.status = 'IN_TRANSIT'
  ) then
    raise exception 'delivery_photo_required';
  end if;

  v_status := private.use_delivery_secret(p_package_id, p_code);
  if v_status <> 'ok' then
    return jsonb_build_object('status', v_status);
  end if;

  update public.order_packages p
     set status = 'DELIVERED', delivered_at = now(), updated_at = now()
   where p.id = p_package_id and p.status = 'IN_TRANSIT'
  returning p.id into v_id;
  if v_id is null then
    raise exception 'delivery_not_authorized_or_code_invalid';
  end if;

  insert into public.delivery_events(package_id, actor_id, status, metadata)
  values (p_package_id, v_user, 'DELIVERED',
          jsonb_build_object('delivery_photo_required', true,
                             'proof', case when btrim(coalesce(p_code, '')) ~ '^[0-9]{6}$'
                                           then 'BACKUP_CODE' else 'QR' end));
  perform public.sync_after_package_delivery(p_package_id);
  return jsonb_build_object('status', 'delivered', 'package_id', v_id);
end;
$$;
revoke all on function public.courier_confirm_delivery_qr(uuid, text) from public, anon;
grant execute on function public.courier_confirm_delivery_qr(uuid, text) to authenticated;

-- Ancienne entrée (anciennes versions de l'App livreur) : même contrôle, même code QR.
create or replace function public.confirm_package_delivery(p_package_id uuid, p_delivery_code text)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public, extensions
as $$
declare
  v jsonb;
begin
  v := public.courier_confirm_delivery_qr(p_package_id, p_delivery_code);
  case v->>'status'
    when 'delivered' then return (v->>'package_id')::uuid;
    when 'invalid' then return null;
    when 'expired' then raise exception 'delivery_qr_expired';
    else raise exception 'delivery_already_done';
  end case;
end;
$$;
revoke all on function public.confirm_package_delivery(uuid, text) from public, anon;
grant execute on function public.confirm_package_delivery(uuid, text) to authenticated;

-- Point relais : remet le colis contre le code QR du client (ou son code de secours).
create or replace function public.relay_hand_over(p_package_id uuid, p_code text)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public, extensions
as $$
declare
  v_user uuid := (select auth.uid());
  v_status text;
begin
  perform private.require_active_account();
  perform 1
    from public.order_packages op
    join public.pickup_points pp on pp.id = op.pickup_point_id
   where op.id = p_package_id and pp.operator_user_id = v_user and pp.active
     and op.relay_received_at is not null and op.relay_collected_at is null
     and op.status::text = 'IN_TRANSIT'
   for update of op;
  if not found then
    raise exception 'relay_hand_over_not_allowed';
  end if;

  v_status := private.use_delivery_secret(p_package_id, p_code);
  if v_status = 'invalid' then
    return false;
  elsif v_status = 'expired' then
    raise exception 'delivery_qr_expired';
  elsif v_status <> 'ok' then
    raise exception 'delivery_already_done';
  end if;

  update public.order_packages
     set status = 'DELIVERED', delivered_at = now(), relay_collected_at = now(), updated_at = now()
   where id = p_package_id;
  insert into public.delivery_events(package_id, actor_id, status, metadata)
  values (p_package_id, v_user, 'DELIVERED', jsonb_build_object('relay_hand_over', true));
  perform public.sync_after_package_delivery(p_package_id);
  return true;
end;
$$;
revoke all on function public.relay_hand_over(uuid, text) from public, anon;
grant execute on function public.relay_hand_over(uuid, text) to authenticated;
