-- Suppression de compte (exigée par Google Play et par la loi n° 037-2026/ALP).
--  * Le titulaire demande la suppression depuis l'App (ou par la page web).
--  * L'admin traite la demande : vérifie qu'aucune commande, aucun litige ni
--    aucun solde vendeur n'est en cours, puis anonymise le compte (code personnel).
--  * Les pièces comptables (commandes, paiements, grand livre) sont conservées
--    sous forme anonymisée, comme l'exige la loi comptable.

create table if not exists public.account_deletion_requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  reason text,
  status text not null default 'PENDING' check (status in ('PENDING','DONE','REFUSED','CANCELLED')),
  admin_note text,
  created_at timestamptz not null default now(),
  processed_at timestamptz,
  processed_by uuid
);
create unique index if not exists account_deletion_one_pending on public.account_deletion_requests(user_id)
  where status = 'PENDING';
alter table public.account_deletion_requests enable row level security;
revoke all on public.account_deletion_requests from anon, authenticated;

create or replace function public.request_account_deletion(p_reason text default null)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  v_id uuid;
  v_admin uuid;
begin
  if v_user is null then raise exception 'not_authenticated'; end if;
  select id into v_id from public.account_deletion_requests where user_id = v_user and status = 'PENDING';
  if v_id is null then
    insert into public.account_deletion_requests(user_id, reason)
    values (v_user, nullif(left(trim(coalesce(p_reason,'')), 500), ''))
    returning id into v_id;
    for v_admin in
      select distinct ur.user_id from public.user_roles ur
      where ur.role in ('ADMIN'::public.user_role, 'SUPER_ADMIN'::public.user_role)
    loop
      insert into public.notifications(user_id, type, title, body, data)
      values (v_admin, 'account_deletion_requested', 'Demande de suppression de compte',
              'Un utilisateur demande la suppression de son compte.', jsonb_build_object('request_id', v_id));
    end loop;
  end if;
  return public.my_account_deletion();
end;
$$;
revoke all on function public.request_account_deletion(text) from public, anon;
grant execute on function public.request_account_deletion(text) to authenticated;

create or replace function public.cancel_account_deletion()
returns void
language sql
security definer
set search_path = pg_catalog, public
as $$
  update public.account_deletion_requests set status = 'CANCELLED', processed_at = now()
  where user_id = (select auth.uid()) and status = 'PENDING';
$$;
revoke all on function public.cancel_account_deletion() from public, anon;
grant execute on function public.cancel_account_deletion() to authenticated;

create or replace function public.my_account_deletion()
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select (select jsonb_build_object('id', id, 'status', status, 'created_at', created_at, 'admin_note', admin_note)
          from public.account_deletion_requests where user_id = (select auth.uid())
          order by created_at desc limit 1);
$$;
revoke all on function public.my_account_deletion() from public, anon;
grant execute on function public.my_account_deletion() to authenticated;

-- Ce qui empêche la suppression immédiate (à régler d'abord).
create or replace function private.account_deletion_blockers(p_user uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce(jsonb_agg(b), '[]'::jsonb) from (
    select 'Commandes en cours : ' || count(*) b from public.orders
    where customer_id = p_user and status in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP','IN_TRANSIT','PARTIALLY_FULFILLED','DISPUTED')
    having count(*) > 0
    union all
    select 'Litiges ouverts : ' || count(*) from public.disputes
    where (opened_by = p_user or against_user_id = p_user) and status in ('OPEN','UNDER_REVIEW')
    having count(*) > 0
    union all
    select 'Remboursements en cours : ' || count(*) from public.refunds r join public.orders o on o.id = r.order_id
    where o.customer_id = p_user and r.status in ('REQUESTED','APPROVED','PROCESSING','PENDING')
    having count(*) > 0
    union all
    select 'Commandes vendeur en cours : ' || count(*) from public.order_groups og
    join public.shops sh on sh.id = og.shop_id join public.sellers se on se.id = sh.seller_id
    where se.user_id = p_user and og.status in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP','IN_TRANSIT')
    having count(*) > 0
    union all
    select 'Solde vendeur non versé : ' || round(sum(le.credit - le.debit))::bigint || ' FCFA'
    from public.ledger_entries le join public.sellers se on se.id = le.seller_id
    where se.user_id = p_user and le.account_code = 'SELLER_PAYABLE'
    having round(sum(le.credit - le.debit)) <> 0
  ) s;
$$;
revoke all on function private.account_deletion_blockers(uuid) from public, anon, authenticated;

create or replace function public.admin_account_deletions()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', r.id, 'user_id', r.user_id, 'status', r.status, 'reason', r.reason, 'created_at', r.created_at,
      'name', (select coalesce(nullif(display_name,''), first_name) from public.profiles where id = r.user_id),
      'phone', (select phone from public.profiles where id = r.user_id),
      'blockers', private.account_deletion_blockers(r.user_id)) order by r.created_at)
    from public.account_deletion_requests r where r.status = 'PENDING'), '[]'::jsonb);
end;
$$;
revoke all on function public.admin_account_deletions() from public, anon;
grant execute on function public.admin_account_deletions() to authenticated;

-- Traitement : anonymisation (code personnel), ou refus motivé.
create or replace function public.admin_process_account_deletion(p_request_id uuid, p_approve boolean, p_note text default null)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  r public.account_deletion_requests%rowtype;
  v_blockers jsonb;
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required'; end if;
  perform private.require_recent_code();
  select * into r from public.account_deletion_requests where id = p_request_id and status = 'PENDING' for update;
  if not found then raise exception 'request_not_found'; end if;
  if r.user_id = (select auth.uid()) then raise exception 'cannot_delete_self'; end if;

  if not p_approve then
    if length(trim(coalesce(p_note,''))) < 5 then raise exception 'note_required'; end if;
    update public.account_deletion_requests set status = 'REFUSED', admin_note = trim(p_note),
      processed_at = now(), processed_by = (select auth.uid()) where id = r.id;
    insert into public.notifications(user_id, type, title, body, data)
    values (r.user_id, 'account_deletion_refused', 'Suppression de compte reportée', trim(p_note), '{}'::jsonb);
    return;
  end if;

  v_blockers := private.account_deletion_blockers(r.user_id);
  if jsonb_array_length(v_blockers) > 0 then
    raise exception 'account_deletion_blocked' using hint = v_blockers::text;
  end if;

  -- Données personnelles effacées ; historiques comptables conservés anonymes.
  update public.profiles set first_name = 'Compte', last_name = 'supprimé', display_name = null,
    phone = null, avatar_url = null, status = 'BLOCKED', referral_code = null, updated_at = now()
  where id = r.user_id;
  delete from public.delivery_addresses where customer_id = r.user_id;
  delete from public.coupon_recipients where user_id = r.user_id;
  delete from public.product_favorites where user_id = r.user_id;
  delete from public.shop_followers where user_id = r.user_id;
  update public.seller_staff set status = 'REVOKED', revoked_at = now() where user_id = r.user_id and status in ('INVITED','ACTIVE');
  update auth.users set email = 'supprime-' || r.user_id || '@deleted.invalid', phone = null,
    raw_user_meta_data = '{}'::jsonb, banned_until = 'infinity'
  where id = r.user_id;

  update public.account_deletion_requests set status = 'DONE', admin_note = nullif(trim(coalesce(p_note,'')), ''),
    processed_at = now(), processed_by = (select auth.uid()) where id = r.id;
end;
$$;
revoke all on function public.admin_process_account_deletion(uuid, boolean, text) from public, anon;
grant execute on function public.admin_process_account_deletion(uuid, boolean, text) to authenticated;
