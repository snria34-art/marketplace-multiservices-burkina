-- Retours clients traités.
-- Avant : open_return créait une demande « Demandé » que personne ne pouvait
-- voir ni traiter (ni la boutique, ni l'équipe). Le retour restait
-- « Demandé » pour toujours.
-- 1. La boutique est prévenue à chaque nouvelle demande.
-- 2. La boutique voit ses demandes et les accepte ou les refuse
--    (un refus demande toujours un motif, montré au client).
-- 3. L'équipe voit toutes les demandes, peut décider à la place de la
--    boutique et clore un retour accepté une fois réglé.
-- 4. Le client est prévenu de chaque décision ; la notification ouvre la commande.
begin;

-- 1. Motif de la décision (resolution reste réservé à REFUND / REPLACEMENT / CREDIT).
alter table public.returns add column if not exists decision_note text;
alter table public.returns add column if not exists decided_at timestamptz;
alter table public.returns drop constraint if exists returns_decision_note_length;
alter table public.returns add constraint returns_decision_note_length
  check (decision_note is null or length(decision_note) <= 500);

create index if not exists idx_returns_order_item on public.returns(order_item_id);
create index if not exists idx_returns_status_created on public.returns(status, created_at desc);

-- 2. La boutique est prévenue d'une nouvelle demande de retour.
create or replace function private.notify_seller_return_requested()
returns trigger
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
begin
  if new.order_item_id is null then return null; end if;
  insert into public.notifications(user_id, type, title, body, data)
  select s.user_id, 'seller_return_requested', 'Demande de retour',
         'Un client demande le retour de « ' || oi.product_name || ' ». Acceptez ou refusez dans Espace vendeur > Retours clients.',
         jsonb_build_object('type', 'seller_return_requested', 'seller', true,
                            'order_id', new.order_id::text, 'return_id', new.id::text)
    from public.order_items oi
    join public.order_groups og on og.id = oi.order_group_id
    join public.shops sh on sh.id = og.shop_id
    join public.sellers s on s.id = sh.seller_id
   where oi.id = new.order_item_id;
  return null;
end;
$function$;

revoke all on function private.notify_seller_return_requested() from public, anon, authenticated;

drop trigger if exists returns_notify_seller on public.returns;
create trigger returns_notify_seller
  after insert on public.returns
  for each row execute function private.notify_seller_return_requested();

-- 3. Décision commune (boutique ou équipe) : mise à jour, historique, notifications.
create or replace function private.apply_return_decision(
  p_return_id uuid, p_new_status text, p_note text, p_by text)
returns text
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
  v_note text := left(nullif(trim(coalesce(p_note, '')), ''), 500);
  v_customer uuid;
  v_order uuid;
  v_product text;
  v_seller_user uuid;
  v_title text;
  v_body text;
begin
  update public.returns
     set status = p_new_status,
         decision_note = coalesce(v_note, decision_note),
         decided_at = case when p_new_status in ('APPROVED', 'REJECTED') then now() else decided_at end,
         updated_at = now()
   where id = p_return_id
  returning customer_id, order_id into v_customer, v_order;

  insert into public.return_events(return_id, actor_id, event_type, metadata)
  values (p_return_id, v_user, p_new_status,
          jsonb_build_object('by', p_by, 'note', v_note));

  select oi.product_name, s.user_id into v_product, v_seller_user
    from public.returns r
    join public.order_items oi on oi.id = r.order_item_id
    join public.order_groups og on og.id = oi.order_group_id
    join public.shops sh on sh.id = og.shop_id
    join public.sellers s on s.id = sh.seller_id
   where r.id = p_return_id;

  v_title := case p_new_status
    when 'APPROVED' then 'Retour accepté'
    when 'REJECTED' then 'Retour refusé'
    else 'Retour clos' end;
  v_body := case p_new_status
    when 'APPROVED' then 'Votre demande de retour' || coalesce(' pour « ' || v_product || ' »', '') || ' est acceptée.'
    when 'REJECTED' then 'Votre demande de retour' || coalesce(' pour « ' || v_product || ' »', '') || ' est refusée.'
    else 'Votre retour' || coalesce(' pour « ' || v_product || ' »', '') || ' est clos.' end
    || coalesce(' Motif : ' || v_note, '');

  insert into public.notifications(user_id, type, title, body, data)
  values (v_customer, 'return_decided', v_title, v_body,
          jsonb_build_object('type', 'return_decided', 'order_id', v_order::text,
                             'return_id', p_return_id::text, 'status', p_new_status));

  -- Décision prise par l'équipe : la boutique est prévenue aussi.
  if p_by = 'ADMIN' and v_seller_user is not null then
    insert into public.notifications(user_id, type, title, body, data)
    values (v_seller_user, 'seller_return_decided', v_title,
            'L’équipe a traité le retour' || coalesce(' de « ' || v_product || ' »', '') || '.'
              || coalesce(' Motif : ' || v_note, ''),
            jsonb_build_object('type', 'seller_return_decided', 'seller', true,
                               'order_id', v_order::text, 'return_id', p_return_id::text,
                               'status', p_new_status));
  end if;

  return p_new_status;
end;
$function$;

revoke all on function private.apply_return_decision(uuid, text, text, text) from public, anon, authenticated;

-- 4. Boutique : liste de ses demandes de retour.
create or replace function public.seller_returns(p_shop_id uuid default null)
returns table(
  id uuid, order_id uuid, order_ref text, order_item_id uuid, shop_id uuid, shop_name text,
  product_name text, quantity integer, reason text, status text, resolution text,
  decision_note text, customer_first_name text, created_at timestamptz, decided_at timestamptz)
language plpgsql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
#variable_conflict use_column
declare
  v_user uuid := (select auth.uid());
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated'; end if;
  if p_shop_id is not null and not exists (
    select 1 from public.shops sh join public.sellers s on s.id = sh.seller_id
     where sh.id = p_shop_id
       and (s.user_id = v_user or private.has_active_seller_access(sh.id, 'orders_read'))
  ) then
    raise exception 'shop_not_owned' using errcode = '42501';
  end if;

  return query
  select r.id, r.order_id, public.order_ref(o.order_number), r.order_item_id, sh.id, sh.name,
         oi.product_name, oi.quantity, r.reason, r.status, r.resolution, r.decision_note,
         coalesce(nullif(trim(p.first_name), ''),
                  nullif(split_part(trim(coalesce(p.display_name, '')), ' ', 1), ''), 'Client'),
         r.created_at, r.decided_at
    from public.returns r
    join public.orders o on o.id = r.order_id
    join public.order_items oi on oi.id = r.order_item_id
    join public.order_groups og on og.id = oi.order_group_id
    join public.shops sh on sh.id = og.shop_id
    join public.sellers s on s.id = sh.seller_id
    left join public.profiles p on p.id = r.customer_id
   where (p_shop_id is null or sh.id = p_shop_id)
     and (s.user_id = v_user or private.has_active_seller_access(sh.id, 'orders_read'))
   order by (r.status = 'REQUESTED') desc, r.created_at desc
   limit 300;
end;
$function$;

revoke all on function public.seller_returns(uuid) from public, anon;
grant execute on function public.seller_returns(uuid) to authenticated, service_role;

-- 5. Boutique : accepter ou refuser une demande (propriétaire de la boutique seulement).
create or replace function public.seller_decide_return(p_return_id uuid, p_accept boolean, p_note text default null)
returns text
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
  v_status text;
  v_owner uuid;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated'; end if;
  if p_accept is null then raise exception 'invalid_status'; end if;

  select r.status, s.user_id into v_status, v_owner
    from public.returns r
    join public.order_items oi on oi.id = r.order_item_id
    join public.order_groups og on og.id = oi.order_group_id
    join public.shops sh on sh.id = og.shop_id
    join public.sellers s on s.id = sh.seller_id
   where r.id = p_return_id
     for update of r;
  if not found then raise exception 'return_not_found'; end if;
  if v_owner is distinct from v_user then raise exception 'shop_not_owned' using errcode = '42501'; end if;
  if v_status <> 'REQUESTED' then raise exception 'return_already_decided'; end if;
  if not p_accept and nullif(trim(coalesce(p_note, '')), '') is null then
    raise exception 'return_note_required';
  end if;

  return private.apply_return_decision(
    p_return_id, case when p_accept then 'APPROVED' else 'REJECTED' end, p_note, 'SELLER');
end;
$function$;

revoke all on function public.seller_decide_return(uuid, boolean, text) from public, anon;
grant execute on function public.seller_decide_return(uuid, boolean, text) to authenticated, service_role;

-- 6. Équipe : toutes les demandes de retour.
create or replace function public.admin_returns(p_status text default null)
returns table(
  id uuid, order_id uuid, order_ref text, order_item_id uuid, shop_id uuid, shop_name text,
  product_name text, quantity integer, reason text, status text, resolution text,
  decision_note text, customer_first_name text, created_at timestamptz, decided_at timestamptz)
language plpgsql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
#variable_conflict use_column
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required' using errcode = '42501'; end if;
  if p_status is not null and p_status not in
     ('REQUESTED','APPROVED','REJECTED','PICKUP','RECEIVED','REFUNDED','CLOSED') then
    raise exception 'invalid_status';
  end if;

  return query
  select r.id, r.order_id, public.order_ref(o.order_number), r.order_item_id, sh.id, sh.name,
         oi.product_name, oi.quantity, r.reason, r.status, r.resolution, r.decision_note,
         coalesce(nullif(trim(p.first_name), ''),
                  nullif(split_part(trim(coalesce(p.display_name, '')), ' ', 1), ''), 'Client'),
         r.created_at, r.decided_at
    from public.returns r
    join public.orders o on o.id = r.order_id
    left join public.order_items oi on oi.id = r.order_item_id
    left join public.order_groups og on og.id = oi.order_group_id
    left join public.shops sh on sh.id = og.shop_id
    left join public.profiles p on p.id = r.customer_id
   where p_status is null or r.status = p_status
   order by (r.status = 'REQUESTED') desc, r.created_at desc
   limit 300;
end;
$function$;

revoke all on function public.admin_returns(text) from public, anon;
grant execute on function public.admin_returns(text) to authenticated, service_role;

-- 7. Équipe : décider d'une demande, ou clore un retour accepté (p_accept = true).
create or replace function public.admin_decide_return(p_return_id uuid, p_accept boolean, p_note text default null)
returns text
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_status text;
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required' using errcode = '42501'; end if;
  if p_accept is null then raise exception 'invalid_status'; end if;

  select r.status into v_status from public.returns r where r.id = p_return_id for update;
  if not found then raise exception 'return_not_found'; end if;

  if v_status = 'REQUESTED' then
    if not p_accept and nullif(trim(coalesce(p_note, '')), '') is null then
      raise exception 'return_note_required';
    end if;
    return private.apply_return_decision(
      p_return_id, case when p_accept then 'APPROVED' else 'REJECTED' end, p_note, 'ADMIN');
  elsif v_status in ('APPROVED', 'PICKUP', 'RECEIVED', 'REFUNDED') and p_accept then
    return private.apply_return_decision(p_return_id, 'CLOSED', p_note, 'ADMIN');
  end if;
  raise exception 'return_already_decided';
end;
$function$;

revoke all on function public.admin_decide_return(uuid, boolean, text) from public, anon;
grant execute on function public.admin_decide_return(uuid, boolean, text) to authenticated, service_role;

commit;
