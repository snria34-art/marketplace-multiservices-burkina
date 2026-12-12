-- Notifications de l'achat groupé (le push suit le circuit existant des notifications).
--  * groupe lancé (paiement du créateur) : « partagez-le, 24 h »
--  * un acheteur payé rejoint : le créateur est prévenu
--  * groupe complet : tous les payés + le fournisseur (commandes à préparer)
--  * groupe non complet à 24 h : chaque payé est prévenu du remboursement intégral

create or replace function private.notify_group_buy_status()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_product text;
  v_seller_user uuid;
begin
  if new.status is not distinct from old.status then
    return null;
  end if;

  select p.name into v_product from public.products p where p.id = new.product_id;
  v_product := coalesce(v_product, 'votre produit');

  if old.status = 'PENDING' and new.status = 'OPEN' and new.created_by is not null then
    insert into public.notifications(user_id, type, title, body, data)
    values (new.created_by, 'group_buy_started', 'Achat groupé lancé',
            'Votre groupe pour « ' || v_product || ' » est ouvert pendant 24 h. '
            || 'Partagez-le : seuls les acheteurs qui paient comptent.',
            jsonb_build_object('group_buy_id', new.id, 'product_id', new.product_id));

  elsif new.status = 'SUCCESS' then
    insert into public.notifications(user_id, type, title, body, data)
    select m.user_id, 'group_buy_success', 'Achat groupé réussi',
           'Le groupe pour « ' || v_product || ' » est complet. Votre commande va être préparée.',
           jsonb_build_object('group_buy_id', new.id, 'product_id', new.product_id, 'order_id', m.order_id)
    from public.group_buy_members m
    where m.group_buy_id = new.id and m.status = 'PAID';

    select s.user_id into v_seller_user from public.sellers s where s.id = new.seller_id;
    if v_seller_user is not null then
      insert into public.notifications(user_id, type, title, body, data)
      values (v_seller_user, 'group_buy_seller_ready', 'Achat groupé complet',
              'Le groupe pour « ' || v_product || ' » est complet : les commandes peuvent être préparées.',
              jsonb_build_object('group_buy_id', new.id, 'product_id', new.product_id));
    end if;

  elsif new.status = 'FAILED' then
    insert into public.notifications(user_id, type, title, body, data)
    select m.user_id, 'group_buy_failed', 'Achat groupé non complété',
           'Le groupe pour « ' || v_product || ' » n''a pas été complété en 24 h. '
           || 'Votre remboursement intégral est en cours de validation.',
           jsonb_build_object('group_buy_id', new.id, 'product_id', new.product_id, 'order_id', m.order_id)
    from public.group_buy_members m
    where m.group_buy_id = new.id and m.status in ('PAID','REFUND_PENDING');
  end if;

  return null;
end;
$$;

create or replace function private.notify_group_buy_member_paid()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_group public.group_buys%rowtype;
  v_product text;
begin
  if new.status <> 'PAID' or old.status is not distinct from new.status then
    return null;
  end if;

  select * into v_group from public.group_buys where id = new.group_buy_id;
  if v_group.created_by is null or v_group.created_by = new.user_id
     or v_group.status = 'SUCCESS' then
    return null;
  end if;
  -- Ce paiement complète le groupe : le message « groupe réussi » suffit.
  if (select count(*) from public.group_buy_members
      where group_buy_id = v_group.id and status = 'PAID') >= v_group.target_quantity then
    return null;
  end if;

  select p.name into v_product from public.products p where p.id = v_group.product_id;
  insert into public.notifications(user_id, type, title, body, data)
  values (v_group.created_by, 'group_buy_joined', 'Un acheteur a rejoint votre groupe',
          'Un nouvel acheteur a payé pour « ' || coalesce(v_product, 'votre produit') || ' ».',
          jsonb_build_object('group_buy_id', v_group.id, 'product_id', v_group.product_id));
  return null;
end;
$$;

revoke all on function private.notify_group_buy_status() from public, anon, authenticated;
revoke all on function private.notify_group_buy_member_paid() from public, anon, authenticated;

drop trigger if exists trg_notify_group_buy_status on public.group_buys;
create trigger trg_notify_group_buy_status
  after update of status on public.group_buys
  for each row execute function private.notify_group_buy_status();

drop trigger if exists trg_notify_group_buy_member_paid on public.group_buy_members;
create trigger trg_notify_group_buy_member_paid
  after update of status on public.group_buy_members
  for each row execute function private.notify_group_buy_member_paid();
