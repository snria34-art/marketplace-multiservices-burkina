-- Discussion client-boutique, reçu de commande, arbitrage des litiges.
--
-- 1. Discussion client-boutique (avant ou après achat) : une conversation par
--    client et par boutique. Côté boutique : propriétaire, gérants et vendeurs
--    (journée ouverte). Notification à l'autre partie.
-- 2. Reçu d'une commande en ligne (client, boutique, admin).
-- 3. Litiges : liste et détail admin, message de l'admin, mise en examen avec
--    la boutique, décision (remboursement total/partiel ou rejet) avec code
--    personnel ; correction : « UNDER_REVIEW » bloque un second litige.

-- 1. Discussion client-boutique -----------------------------------------------------
alter table public.conversations add column if not exists shop_id uuid references public.shops(id) on delete cascade;
alter table public.conversations add column if not exists customer_id uuid references auth.users(id) on delete cascade;
alter table public.conversations add column if not exists last_message_at timestamptz;
alter table public.conversations drop constraint if exists conversations_type_check;
alter table public.conversations add constraint conversations_type_check
  check (type in ('GENERAL','ORDER','SUPPORT','ADMINISTRATION','SHOP'));
create unique index if not exists conversations_shop_customer_key on public.conversations(shop_id, customer_id)
  where type = 'SHOP';

-- Membre côté boutique ? (propriétaire, ou gérant / vendeur avec journée ouverte)
create or replace function private.shop_side_user(p_shop_id uuid, p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select exists (select 1 from public.shops sh join public.sellers se on se.id = sh.seller_id
                 where sh.id = p_shop_id and se.user_id = p_user)
      or exists (select 1 from public.shops sh join public.seller_staff st on st.seller_id = sh.seller_id
                 where sh.id = p_shop_id and st.user_id = p_user and st.status = 'ACTIVE'
                   and st.role_code in ('MANAGER','VENDEUR') and private.agent_day_open(p_user));
$$;
revoke all on function private.shop_side_user(uuid, uuid) from public, anon, authenticated;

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
  v_preview text := left(coalesce(p_body, 'Pièce jointe'), 120);
begin
  select * into c from public.conversations where id = p_conv;
  select name into v_shop from public.shops where id = c.shop_id;
  if p_sender = c.customer_id then
    -- vers la boutique : propriétaire, gérants, vendeurs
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

-- Le client écrit à une boutique (crée la conversation au besoin).
create or replace function public.contact_shop(p_shop_id uuid, p_body text, p_product_id uuid default null)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  v_conv uuid;
  v_body text := trim(coalesce(p_body, ''));
  v_product text;
begin
  perform private.require_active_account();
  if length(v_body) = 0 or length(v_body) > 2000 then raise exception 'message_invalid'; end if;
  if not exists (select 1 from public.shops where id = p_shop_id and status::text = 'ACTIVE') then
    raise exception 'shop_unavailable';
  end if;
  if private.shop_side_user(p_shop_id, v_user) then raise exception 'own_shop'; end if;
  -- Anti-abus : 30 messages par heure au plus vers les boutiques.
  if (select count(*) from public.messages m join public.conversations c on c.id = m.conversation_id
      where c.type = 'SHOP' and m.sender_id = v_user and m.created_at > now() - interval '1 hour') >= 30 then
    raise exception 'too_many_messages';
  end if;

  select id into v_conv from public.conversations where type = 'SHOP' and shop_id = p_shop_id and customer_id = v_user;
  if v_conv is null then
    insert into public.conversations(type, shop_id, customer_id) values ('SHOP', p_shop_id, v_user)
    returning id into v_conv;
    insert into public.conversation_members(conversation_id, user_id) values (v_conv, v_user) on conflict do nothing;
  end if;
  if p_product_id is not null then
    select name into v_product from public.products where id = p_product_id and shop_id = p_shop_id;
    if v_product is not null then v_body := '[' || v_product || '] ' || v_body; end if;
  end if;
  insert into public.messages(conversation_id, sender_id, body) values (v_conv, v_user, v_body);
  update public.conversations set last_message_at = now() where id = v_conv;
  perform private.notify_shop_message(v_conv, v_user, v_body);
  return v_conv;
end;
$$;
revoke all on function public.contact_shop(uuid, text, uuid) from public, anon;
grant execute on function public.contact_shop(uuid, text, uuid) to authenticated;

-- Réponse (client ou boutique) dans une conversation existante.
create or replace function public.send_shop_message(p_conversation_id uuid, p_body text)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  c public.conversations%rowtype;
  v_body text := trim(coalesce(p_body, ''));
  v_id uuid;
begin
  perform private.require_active_account();
  select * into c from public.conversations where id = p_conversation_id and type = 'SHOP';
  if not found then raise exception 'conversation_not_found'; end if;
  if length(v_body) = 0 or length(v_body) > 2000 then raise exception 'message_invalid'; end if;
  if v_user <> c.customer_id then
    if not private.shop_side_user(c.shop_id, v_user) then raise exception 'conversation_not_found'; end if;
    insert into public.conversation_members(conversation_id, user_id) values (c.id, v_user) on conflict do nothing;
  end if;
  insert into public.messages(conversation_id, sender_id, body) values (c.id, v_user, v_body) returning id into v_id;
  update public.conversations set last_message_at = now() where id = c.id;
  perform private.notify_shop_message(c.id, v_user, v_body);
  return v_id;
end;
$$;
revoke all on function public.send_shop_message(uuid, text) from public, anon;
grant execute on function public.send_shop_message(uuid, text) to authenticated;

-- Messages d'une conversation boutique (et marquage comme lu).
create or replace function public.shop_conversation(p_conversation_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  c public.conversations%rowtype;
  v_side text;
begin
  perform private.require_active_account();
  select * into c from public.conversations where id = p_conversation_id and type = 'SHOP';
  if not found then raise exception 'conversation_not_found'; end if;
  if v_user = c.customer_id then v_side := 'CUSTOMER';
  elsif private.shop_side_user(c.shop_id, v_user) then v_side := 'SHOP';
  else raise exception 'conversation_not_found'; end if;

  insert into public.conversation_reads(conversation_id, user_id, last_read_at) values (c.id, v_user, now())
  on conflict (conversation_id, user_id) do update set last_read_at = now();

  return jsonb_build_object(
    'id', c.id, 'side', v_side,
    'shop_id', c.shop_id, 'shop_name', (select name from public.shops where id = c.shop_id),
    'customer_name', case when v_side = 'SHOP' then
        (select coalesce(nullif(display_name,''), first_name, 'Client') from public.profiles where id = c.customer_id) end,
    'messages', coalesce((select jsonb_agg(jsonb_build_object(
        'id', m.id, 'body', m.body, 'created_at', m.created_at,
        'mine', m.sender_id = v_user,
        'from_shop', m.sender_id <> c.customer_id,
        'author', case when m.sender_id = c.customer_id then 'Client'
                       else coalesce((select coalesce(nullif(display_name,''), first_name) from public.profiles where id = m.sender_id), 'Boutique') end)
        order by m.created_at)
      from (select * from public.messages where conversation_id = c.id order by created_at desc limit 200) m), '[]'::jsonb));
end;
$$;
revoke all on function public.shop_conversation(uuid) from public, anon;
grant execute on function public.shop_conversation(uuid) to authenticated;

-- Liste des conversations : côté client (mes boutiques) ou côté boutique (mes clients).
create or replace function public.my_shop_conversations()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
begin
  perform private.require_active_account();
  return coalesce((select jsonb_agg(x order by x->>'last_message_at' desc nulls last) from (
    select jsonb_build_object(
      'id', c.id, 'last_message_at', c.last_message_at,
      'side', case when c.customer_id = v_user then 'CUSTOMER' else 'SHOP' end,
      'title', case when c.customer_id = v_user then sh.name
                    else coalesce((select coalesce(nullif(display_name,''), first_name) from public.profiles where id = c.customer_id), 'Client')
                         || ' · ' || sh.name end,
      'last_message', (select left(body, 100) from public.messages where conversation_id = c.id order by created_at desc limit 1),
      'unread', (select count(*) from public.messages m where m.conversation_id = c.id and m.sender_id <> v_user
                 and m.created_at > coalesce((select last_read_at from public.conversation_reads r
                                              where r.conversation_id = c.id and r.user_id = v_user), '-infinity'))) x
    from public.conversations c join public.shops sh on sh.id = c.shop_id
    where c.type = 'SHOP' and (c.customer_id = v_user or private.shop_side_user(c.shop_id, v_user))
    order by c.last_message_at desc nulls last
    limit 200) s), '[]'::jsonb);
end;
$$;
revoke all on function public.my_shop_conversations() from public, anon;
grant execute on function public.my_shop_conversations() to authenticated;

-- 2. Reçu de commande ------------------------------------------------------------------
create or replace function public.order_receipt(p_order_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  o public.orders%rowtype;
  v_seller uuid;
  v_full boolean;
begin
  perform private.require_active_account();
  select * into o from public.orders where id = p_order_id;
  if not found then raise exception 'order_not_found'; end if;
  v_full := o.customer_id = v_user or private.is_admin();
  if not v_full then
    v_seller := coalesce(private.owned_seller_id(v_user),
                         (select m.seller_id from private.agent_membership(v_user) m
                          where m.role_code in ('MANAGER','VENDEUR','CAISSIER') and private.agent_day_open(v_user)));
    if v_seller is null or not exists (select 1 from public.order_groups og join public.shops sh on sh.id = og.shop_id
                                       where og.order_id = o.id and sh.seller_id = v_seller) then
      raise exception 'order_not_found';
    end if;
  end if;
  return jsonb_build_object(
    'ref', public.order_ref(o.order_number), 'created_at', o.created_at, 'status', o.status,
    'customer_name', (select coalesce(nullif(display_name,''), trim(coalesce(first_name,'') || ' ' || coalesce(last_name,'')))
                      from public.profiles where id = o.customer_id),
    'city', o.delivery_address->>'city',
    'shops', coalesce((select jsonb_agg(jsonb_build_object(
        'shop_name', sh.name, 'subtotal', og.subtotal, 'discount', og.discount_amount, 'status', og.status,
        'items', (select jsonb_agg(jsonb_build_object('name', oi.product_name, 'quantity', oi.quantity,
                    'unit_price', oi.unit_price, 'total', oi.total_price)) from public.order_items oi where oi.order_group_id = og.id))
        order by sh.name)
      from public.order_groups og join public.shops sh on sh.id = og.shop_id
      where og.order_id = o.id and (v_full or sh.seller_id = v_seller)), '[]'::jsonb),
    'subtotal', case when v_full then o.subtotal end,
    'delivery_fee', case when v_full then o.delivery_fee end,
    'discount', case when v_full then o.discount_total end,
    'total', case when v_full then o.total end,
    'payment', (select jsonb_build_object('provider', p.provider, 'status', p.status, 'reference', p.provider_reference,
                                          'paid_at', p.updated_at)
                from public.payments p where p.order_id = o.id and p.status = 'SUCCEEDED'
                order by p.created_at desc limit 1));
end;
$$;
revoke all on function public.order_receipt(uuid) from public, anon;
grant execute on function public.order_receipt(uuid) to authenticated;

-- 3. Litiges -------------------------------------------------------------------------
do $patch$
declare
  v_def text := pg_get_functiondef('public.open_dispute(uuid,text,uuid)'::regprocedure);
begin
  if strpos(v_def, $s$'UNDER_REVIEW'$s$) > 0 then return; end if;
  if strpos(v_def, $s$('OPEN','IN_REVIEW','ESCALATED')$s$) = 0 then raise exception 'open_dispute_pattern_not_found'; end if;
  v_def := replace(v_def, $s$('OPEN','IN_REVIEW','ESCALATED')$s$, $s$('OPEN','UNDER_REVIEW')$s$);
  execute v_def;
end
$patch$;

-- Le client est prévenu des messages de l'admin ; l'admin des messages du client.
create or replace function private.notify_dispute_message()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  d public.disputes%rowtype;
  v_user uuid;
begin
  select * into d from public.disputes where id = new.dispute_id;
  for v_user in
    select x from (select d.opened_by x union select d.against_user_id) s
    where x is not null and x <> new.sender_id
  loop
    insert into public.notifications(user_id, type, title, body, data)
    values (v_user, 'dispute_message', 'Nouveau message sur votre litige', left(coalesce(new.body, 'Pièce jointe'), 120),
            jsonb_build_object('order_id', d.order_id, 'dispute_id', d.id));
  end loop;
  return null;
end;
$$;
revoke all on function private.notify_dispute_message() from public, anon, authenticated;
drop trigger if exists trg_notify_dispute_message on public.dispute_messages;
create trigger trg_notify_dispute_message after insert on public.dispute_messages
  for each row execute function private.notify_dispute_message();

create or replace function public.admin_disputes(p_status text default null)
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
      'id', d.id, 'order_id', d.order_id, 'order_ref', public.order_ref(o.order_number),
      'status', d.status, 'reason', d.reason, 'created_at', d.created_at, 'resolved_at', d.resolved_at,
      'customer', (select coalesce(nullif(display_name,''), first_name) from public.profiles where id = d.opened_by),
      'total', o.total,
      'messages', (select count(*) from public.dispute_messages where dispute_id = d.id),
      'evidence', (select count(*) from public.dispute_evidence where dispute_id = d.id),
      'shops', (select string_agg(sh.name, ', ') from public.order_groups og join public.shops sh on sh.id = og.shop_id
                where og.order_id = o.id))
      order by case d.status when 'OPEN' then 0 when 'UNDER_REVIEW' then 1 else 2 end, d.created_at desc)
    from public.disputes d join public.orders o on o.id = d.order_id
    where p_status is null or d.status = p_status
    limit 300), '[]'::jsonb);
end;
$$;
revoke all on function public.admin_disputes(text) from public, anon;
grant execute on function public.admin_disputes(text) to authenticated;

create or replace function public.admin_dispute_detail(p_dispute_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  d public.disputes%rowtype;
  v_paid numeric;
  v_refunded numeric;
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required'; end if;
  select * into d from public.disputes where id = p_dispute_id;
  if not found then raise exception 'dispute_not_found'; end if;
  select coalesce(sum(amount),0) into v_paid from public.payments where order_id = d.order_id and status = 'SUCCEEDED';
  select coalesce(sum(amount),0) into v_refunded from public.refunds
  where order_id = d.order_id and status not in ('REJECTED','CANCELLED','FAILED');
  return jsonb_build_object(
    'dispute', to_jsonb(d),
    'customer', (select jsonb_build_object('name', coalesce(nullif(display_name,''), first_name), 'phone', phone)
                 from public.profiles where id = d.opened_by),
    'receipt', public.order_receipt(d.order_id),
    'paid', v_paid, 'refunded', v_refunded, 'refundable', greatest(v_paid - v_refunded, 0),
    'messages', coalesce((select jsonb_agg(jsonb_build_object('body', m.body, 'created_at', m.created_at,
                   'attachment_path', m.attachment_path,
                   'author', case when m.sender_id = d.opened_by then 'Client'
                                  when m.sender_id = d.against_user_id then 'Boutique'
                                  else 'Administration' end) order by m.created_at)
                 from public.dispute_messages m where m.dispute_id = d.id), '[]'::jsonb),
    'evidence', coalesce((select jsonb_agg(jsonb_build_object('path', e.storage_path, 'type', e.evidence_type,
                   'created_at', e.created_at,
                   'author', case when e.submitted_by = d.opened_by then 'Client' else 'Autre' end) order by e.created_at)
                 from public.dispute_evidence e where e.dispute_id = d.id), '[]'::jsonb),
    'refunds', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'amount', r.amount, 'status', r.status,
                   'reason', r.reason, 'created_at', r.created_at) order by r.created_at)
                 from public.refunds r where r.order_id = d.order_id), '[]'::jsonb));
end;
$$;
revoke all on function public.admin_dispute_detail(uuid) from public, anon;
grant execute on function public.admin_dispute_detail(uuid) to authenticated;

create or replace function public.admin_dispute_message(p_dispute_id uuid, p_body text)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required'; end if;
  if length(trim(coalesce(p_body,''))) = 0 then raise exception 'message_invalid'; end if;
  if not exists (select 1 from public.disputes where id = p_dispute_id) then raise exception 'dispute_not_found'; end if;
  insert into public.dispute_messages(dispute_id, sender_id, body) values (p_dispute_id, (select auth.uid()), trim(p_body));
end;
$$;
revoke all on function public.admin_dispute_message(uuid, text) from public, anon;
grant execute on function public.admin_dispute_message(uuid, text) to authenticated;

-- Mise en examen : la boutique (propriétaire de la 1re boutique de la commande,
-- ou celle choisie) peut voir et répondre au litige.
create or replace function public.admin_review_dispute(p_dispute_id uuid, p_shop_id uuid default null)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  d public.disputes%rowtype;
  v_owner uuid;
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required'; end if;
  select * into d from public.disputes where id = p_dispute_id for update;
  if not found then raise exception 'dispute_not_found'; end if;
  if d.status not in ('OPEN','UNDER_REVIEW') then raise exception 'dispute_closed'; end if;
  select se.user_id into v_owner
  from public.order_groups og join public.shops sh on sh.id = og.shop_id join public.sellers se on se.id = sh.seller_id
  where og.order_id = d.order_id and (p_shop_id is null or sh.id = p_shop_id)
  order by og.created_at limit 1;
  update public.disputes set status = 'UNDER_REVIEW', against_user_id = coalesce(v_owner, against_user_id)
  where id = d.id;
  if v_owner is not null then
    insert into public.notifications(user_id, type, title, body, data)
    values (v_owner, 'dispute_opened', 'Litige sur une de vos commandes',
            'Un client a ouvert un litige. Répondez avec vos explications et preuves.',
            jsonb_build_object('order_id', d.order_id, 'dispute_id', d.id));
  end if;
end;
$$;
revoke all on function public.admin_review_dispute(uuid, uuid) from public, anon;
grant execute on function public.admin_review_dispute(uuid, uuid) to authenticated;

-- Décision : REFUND (montant, plafonné au remboursable) ou REJECT. Code personnel.
-- Le remboursement est créé « REQUESTED » puis suit le circuit habituel
-- (validation admin, paiement par le prestataire, comptabilité).
create or replace function public.admin_resolve_dispute(
  p_dispute_id uuid, p_decision text, p_amount numeric default null, p_resolution text default null)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  d public.disputes%rowtype;
  v_decision text := upper(trim(coalesce(p_decision,'')));
  v_payment record;
  v_refundable numeric;
  v_refund uuid;
  v_text text := trim(coalesce(p_resolution,''));
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required'; end if;
  perform private.require_recent_code();
  if v_decision not in ('REFUND','REJECT') then raise exception 'decision_invalid'; end if;
  if length(v_text) < 5 then raise exception 'resolution_required'; end if;
  select * into d from public.disputes where id = p_dispute_id for update;
  if not found then raise exception 'dispute_not_found'; end if;
  if d.status not in ('OPEN','UNDER_REVIEW') then raise exception 'dispute_closed'; end if;

  if v_decision = 'REFUND' then
    select id, amount into v_payment from public.payments
    where order_id = d.order_id and status = 'SUCCEEDED' order by created_at desc limit 1;
    if not found then raise exception 'order_not_paid'; end if;
    select v_payment.amount - coalesce(sum(amount),0) into v_refundable from public.refunds
    where payment_id = v_payment.id and status not in ('REJECTED','CANCELLED','FAILED');
    if p_amount is null or p_amount <= 0 then raise exception 'amount_invalid'; end if;
    if p_amount > v_refundable then raise exception 'amount_above_refundable' using hint = v_refundable::text; end if;
    insert into public.refunds(payment_id, order_id, amount, currency, reason, status)
    values (v_payment.id, d.order_id, round(p_amount, 0), 'XOF', 'Litige : ' || left(v_text, 300), 'REQUESTED')
    returning id into v_refund;
  end if;

  update public.disputes set status = case when v_decision = 'REFUND' then 'RESOLVED' else 'REJECTED' end,
    resolution = v_text, resolved_at = now()
  where id = d.id;
  insert into public.dispute_messages(dispute_id, sender_id, body)
  values (d.id, (select auth.uid()),
          case when v_decision = 'REFUND' then 'Décision : remboursement de ' || round(p_amount,0)::bigint || ' FCFA. '
               else 'Décision : litige rejeté. ' end || v_text);
  return jsonb_build_object('status', case when v_decision = 'REFUND' then 'RESOLVED' else 'REJECTED' end,
                            'refund_id', v_refund);
end;
$$;
revoke all on function public.admin_resolve_dispute(uuid, text, numeric, text) from public, anon;
grant execute on function public.admin_resolve_dispute(uuid, text, numeric, text) to authenticated;
