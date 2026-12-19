-- Sécurité des accès (audit du 19 déc. 2026).
-- 1. Remboursements et versements vendeurs : le code personnel est exigé côté
--    serveur (l'écran le demandait déjà, mais le serveur ne le vérifiait pas).
-- 2. Suspension / blocage de compte : code personnel exigé, et seul le
--    propriétaire peut toucher au statut d'un compte propriétaire.
-- 3. Réservations de services : un client ne peut plus fixer lui-même le
--    statut ni le montant de sa réservation.
-- 4. Médias (produits, boutiques, documents) : un fichier ne peut plus être
--    déplacé dans le dossier d'un autre vendeur.
-- Les traitements automatiques (webhooks, tâches planifiées) n'ont pas
-- d'utilisateur connecté (auth.uid() nul) et ne sont pas concernés.

-- 1. Remboursements et versements -------------------------------------------
create or replace function private.guard_money_decision()
returns trigger
language plpgsql
security definer
set search_path to ''
as $$
begin
  if (select auth.uid()) is null then
    return new;
  end if;
  if new.status is distinct from old.status then
    perform private.require_recent_code();
  end if;
  return new;
end;
$$;

revoke all on function private.guard_money_decision() from public, anon, authenticated;

drop trigger if exists trg_refunds_require_code on public.refunds;
create trigger trg_refunds_require_code
  before update on public.refunds
  for each row execute function private.guard_money_decision();

drop trigger if exists trg_seller_payouts_require_code on public.seller_payouts;
create trigger trg_seller_payouts_require_code
  before update on public.seller_payouts
  for each row execute function private.guard_money_decision();

-- 2. Statut des comptes -------------------------------------------------------
create or replace function private.guard_account_status_change()
returns trigger
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_actor uuid := (select auth.uid());
  v_target_is_owner boolean;
begin
  if v_actor is null or new.status is not distinct from old.status then
    return new;
  end if;

  select exists (
    select 1
    from public.admin_users au
    join public.admin_roles r on r.id = au.admin_role_id
    where au.user_id = new.id and au.active and r.name = 'Propriétaire'
  ) into v_target_is_owner;

  if v_target_is_owner and new.id <> v_actor and not private.is_owner() then
    raise exception 'owner_account_protected' using errcode = '42501';
  end if;

  perform private.require_recent_code();
  return new;
end;
$$;

revoke all on function private.guard_account_status_change() from public, anon, authenticated;

drop trigger if exists trg_profiles_status_requires_code on public.profiles;
create trigger trg_profiles_status_requires_code
  before update of status on public.profiles
  for each row execute function private.guard_account_status_change();

-- 3. Réservations de services -------------------------------------------------
create or replace function private.guard_service_booking()
returns trigger
language plpgsql
security definer
set search_path to ''
as $$
begin
  if (select auth.uid()) is null or private.is_admin() then
    return new;
  end if;

  if tg_op = 'INSERT' then
    new.status := 'REQUESTED';
    new.total_amount := (select s.price from public.services s where s.id = new.service_id);
    return new;
  end if;

  if new.total_amount is distinct from old.total_amount
     or new.service_id is distinct from old.service_id
     or new.customer_id is distinct from old.customer_id then
    raise exception 'booking_fields_locked' using errcode = '42501';
  end if;

  if new.status is distinct from old.status
     and not (new.status = 'CANCELLED' and old.status in ('REQUESTED', 'CONFIRMED')) then
    raise exception 'booking_status_locked' using errcode = '42501';
  end if;

  return new;
end;
$$;

revoke all on function private.guard_service_booking() from public, anon, authenticated;

drop trigger if exists trg_service_bookings_guard on public.service_bookings;
create trigger trg_service_bookings_guard
  before insert or update on public.service_bookings
  for each row execute function private.guard_service_booking();

-- 4. Médias : déplacement limité aux dossiers du propriétaire ----------------
drop policy if exists product_media_owner_manage on storage.objects;
create policy product_media_owner_manage on storage.objects
  for update to authenticated
  using (
    bucket_id = 'product-media'
    and owner_id = (select (auth.uid())::text)
  )
  with check (
    bucket_id = 'product-media'
    and owner_id = (select (auth.uid())::text)
    and (storage.foldername(objects.name))[1] = 'products'
    and exists (
      select 1
      from public.products p
      join public.shops s on s.id = p.shop_id
      join public.sellers se on se.id = s.seller_id
      where p.id::text = (storage.foldername(objects.name))[2]
        and se.user_id = (select auth.uid())
    )
  );

drop policy if exists shop_media_owner_manage on storage.objects;
create policy shop_media_owner_manage on storage.objects
  for update to authenticated
  using (
    bucket_id = 'shop-media'
    and owner_id = (select (auth.uid())::text)
  )
  with check (
    bucket_id = 'shop-media'
    and owner_id = (select (auth.uid())::text)
    and (storage.foldername(objects.name))[1] = 'shops'
    and exists (
      select 1
      from public.shops s
      join public.sellers se on se.id = s.seller_id
      where s.id::text = (storage.foldername(objects.name))[2]
        and se.user_id = (select auth.uid())
    )
  );

drop policy if exists documents_owner_manage on storage.objects;
create policy documents_owner_manage on storage.objects
  for update to authenticated
  using (
    bucket_id = 'documents'
    and owner_id = (select (auth.uid())::text)
  )
  with check (
    bucket_id = 'documents'
    and owner_id = (select (auth.uid())::text)
    and (storage.foldername(objects.name))[1] = 'sellers'
    and exists (
      select 1
      from public.sellers se
      where se.id::text = (storage.foldername(objects.name))[2]
        and se.user_id = (select auth.uid())
    )
  );

-- 5. Suspension de compte : le journal attend SUSPEND / BLOCK / REACTIVATE.
--    Avant, la fonction écrivait le statut (SUSPENDED, ACTIVE…) et le bouton
--    « Suspendre » de l'admin échouait toujours.
create or replace function public.admin_set_account_status(
  p_user_id uuid,
  p_status public.account_status,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_action text;
begin
  if not private.is_admin() then
    raise exception 'admin access required' using errcode='42501';
  end if;

  if p_user_id = auth.uid() and p_status in ('SUSPENDED','BLOCKED') then
    raise exception 'cannot disable current admin account' using errcode='22023';
  end if;

  v_action := case p_status::text
    when 'SUSPENDED' then 'SUSPEND'
    when 'BLOCKED' then 'BLOCK'
    when 'ACTIVE' then 'REACTIVATE'
  end;
  if v_action is null then
    raise exception 'unsupported_account_status' using errcode='22023';
  end if;

  update public.profiles
  set status=p_status,updated_at=now()
  where id=p_user_id;

  if not found then
    raise exception 'user not found' using errcode='P0002';
  end if;

  update auth.users
  set banned_until = case
    when p_status = 'ACTIVE'::public.account_status then null
    else now() + interval '100 years'
  end
  where id=p_user_id;

  insert into public.account_actions(target_user_id,actor_id,action,reason)
  values(p_user_id,auth.uid(),v_action,p_reason);
end;
$function$;

revoke all on function public.admin_set_account_status(uuid, public.account_status, text) from public, anon;
grant execute on function public.admin_set_account_status(uuid, public.account_status, text) to authenticated;
