-- Audit (2e passe) :
-- 1. Codes de retrait / livraison à 6 chiffres sans limite d'essais : un livreur pouvait
--    tester les combinaisons et valider une livraison sans le client. Désormais 5 essais
--    faux -> code bloqué 30 min, admins prévenus. Les échecs sont enregistrés sans lever
--    d'erreur (sinon le compteur serait annulé) : la fonction renvoie NULL = code incorrect.
-- 2. L'admin peut lire les pièces des vendeurs (CNIB, RCCM…) pour les valider.

create table if not exists private.package_code_attempts (
  package_id uuid not null references public.order_packages(id) on delete cascade,
  kind text not null check (kind in ('PICKUP','DELIVERY')),
  failures integer not null default 0,
  locked_until timestamptz,
  last_failed_at timestamptz,
  primary key (package_id, kind)
);
alter table private.package_code_attempts enable row level security;
revoke all on private.package_code_attempts from public, anon, authenticated;

-- Renvoie true si le code est bon ; sinon enregistre l'échec et renvoie false.
create or replace function private.check_package_code(
  p_package_id uuid, p_kind text, p_code text, p_expected_hash text)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public, extensions
as $$
declare
  v_row private.package_code_attempts%rowtype;
begin
  select * into v_row from private.package_code_attempts
  where package_id = p_package_id and kind = p_kind for update;

  if found and v_row.locked_until is not null and v_row.locked_until > now() then
    raise exception 'code_attempts_locked'
      using hint = 'Trop d''essais. Réessayez après ' || to_char(v_row.locked_until at time zone 'UTC', 'HH24:MI') || ' UTC.';
  end if;

  if p_expected_hash is not null
     and encode(extensions.digest(trim(p_code), 'sha256'), 'hex') = p_expected_hash then
    delete from private.package_code_attempts where package_id = p_package_id and kind = p_kind;
    return true;
  end if;

  insert into private.package_code_attempts(package_id, kind, failures, last_failed_at)
  values (p_package_id, p_kind, 1, now())
  on conflict (package_id, kind) do update
     set failures = case when private.package_code_attempts.locked_until is not null
                          and private.package_code_attempts.locked_until <= now()
                         then 1 else private.package_code_attempts.failures + 1 end,
         locked_until = case when private.package_code_attempts.locked_until is not null
                              and private.package_code_attempts.locked_until <= now()
                             then null else private.package_code_attempts.locked_until end,
         last_failed_at = now()
  returning * into v_row;

  if v_row.failures >= 5 then
    update private.package_code_attempts set locked_until = now() + interval '30 minutes'
     where package_id = p_package_id and kind = p_kind;
    insert into public.notifications(user_id, type, title, body, data)
    select au.user_id, 'admin_package_code_locked', 'Codes colis : trop d''essais',
           'Un code de ' || case p_kind when 'PICKUP' then 'retrait' else 'livraison' end
           || ' a été bloqué après 5 essais faux.',
           jsonb_build_object('package_id', p_package_id, 'courier_id', (select auth.uid()))
    from public.admin_users au where au.active;
  end if;
  return false;
end;
$$;
revoke all on function private.check_package_code(uuid, text, text, text) from public, anon, authenticated;

create or replace function public.confirm_package_pickup(p_package_id uuid, p_pickup_code text)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public, extensions
as $function$
declare
 v_assignment public.delivery_assignments%rowtype;
 v_package public.order_packages%rowtype;
begin
 perform private.require_active_account();
 if not private.has_role('COURIER'::public.user_role) then
   raise exception 'courier_role_required' using errcode='42501';
 end if;
 if p_pickup_code is null or length(trim(p_pickup_code)) < 4 then raise exception 'pickup_code_required'; end if;
 select * into v_assignment from public.delivery_assignments
 where package_id=p_package_id and courier_id=(select auth.uid()) and status='ACCEPTED' for update;
 if not found then raise exception 'assignment_not_found'; end if;
 select * into v_package from public.order_packages where id=p_package_id for update;
 if not found then raise exception 'package_not_found'; end if;
 if v_package.status <> 'READY_FOR_PICKUP' then raise exception 'package_not_ready'; end if;
 if not exists (
   select 1 from public.delivery_evidence de
   where de.package_id=p_package_id and de.assignment_id=v_assignment.id
     and de.courier_id=(select auth.uid()) and de.evidence_type='PICKUP'
 ) then raise exception 'pickup_photo_required'; end if;
 -- Code vérifié en dernier, avec limite d'essais. NULL = code incorrect.
 if not private.check_package_code(p_package_id, 'PICKUP', p_pickup_code, v_package.pickup_code_hash) then
   return null;
 end if;
 perform public.consume_package_inventory(p_package_id);
 update public.order_packages set status='PICKED_UP',picked_up_at=now(),updated_at=now()
 where id=p_package_id;
 update public.delivery_assignments set status='PICKED_UP',accepted_at=coalesce(accepted_at,now())
 where id=v_assignment.id;
 insert into public.delivery_assignment_events(assignment_id,actor_id,event_type,metadata)
 values(v_assignment.id,(select auth.uid()),'PACKAGE_PICKED_UP',jsonb_build_object('package_id',p_package_id));
 return v_assignment.id;
end;
$function$;

create or replace function public.confirm_package_delivery(p_package_id uuid, p_delivery_code text)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public, extensions
as $function$
declare
 v_id uuid;
 v_hash text;
begin
 perform private.require_active_account();
 if not private.has_role('COURIER'::public.user_role) then raise exception 'courier_role_required' using errcode = '42501'; end if;
 if p_delivery_code is null or p_delivery_code !~ '^[0-9]{6}$' then raise exception 'delivery_code_invalid'; end if;
 if not exists (
   select 1 from public.delivery_evidence de
   join public.delivery_assignments da on da.id=de.assignment_id
   where de.package_id=p_package_id and de.courier_id=(select auth.uid())
     and de.evidence_type='DELIVERY' and de.media_type='IMAGE'
     and da.courier_id=(select auth.uid()) and da.package_id=p_package_id and da.status='IN_TRANSIT'
 ) then raise exception 'delivery_photo_required'; end if;

 select p.delivery_code_hash into v_hash
 from public.order_packages p
 where p.id=p_package_id and p.status='IN_TRANSIT'
   and exists(select 1 from public.delivery_assignments da
              where da.package_id=p.id and da.courier_id=(select auth.uid()) and da.status='IN_TRANSIT')
 for update of p;
 if not found then raise exception 'delivery_not_authorized_or_code_invalid'; end if;

 -- Code vérifié avec limite d'essais. NULL = code incorrect.
 if not private.check_package_code(p_package_id, 'DELIVERY', p_delivery_code, v_hash) then
   return null;
 end if;

 update public.order_packages p
 set status='DELIVERED',delivered_at=now(),updated_at=now()
 where p.id=p_package_id and p.status='IN_TRANSIT'
 returning p.id into v_id;
 if v_id is null then raise exception 'delivery_not_authorized_or_code_invalid'; end if;
 insert into public.delivery_events(package_id,actor_id,status,metadata)
 values(p_package_id,(select auth.uid()),'DELIVERED','{"delivery_photo_required":true}'::jsonb);
 perform public.sync_after_package_delivery(p_package_id);
 return v_id;
end;
$function$;

-- L'admin peut lire les pièces justificatives des vendeurs.
drop policy if exists documents_admin_read on storage.objects;
create policy documents_admin_read on storage.objects
  for select to authenticated
  using (bucket_id = 'documents' and (select public.is_admin_actor()));
