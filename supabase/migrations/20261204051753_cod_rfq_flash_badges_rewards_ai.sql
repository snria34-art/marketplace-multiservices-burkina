-- Fonctions des grandes plateformes, adaptées au Burkina :
--  1. Paiement à la livraison (espèces / Mobile Money remis au livreur).
--  2. Demande de devis en gros (RFQ, comme 1688).
--  3. Ventes flash avec compte à rebours.
--  4. Badge « Fournisseur vérifié ».
--  5. Récompense quotidienne (points → bon d'achat).
--  6. Quotas des assistants IA.

-- =========================================================== 1. Paiement à la livraison
create or replace function public.cod_settings()
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select jsonb_build_object('enabled', true, 'max_amount', 50000, 'max_open_orders', 2)
         || coalesce((select value from public.platform_settings where key = 'cod'), '{}'::jsonb);
$$;
revoke all on function public.cod_settings() from public;
grant execute on function public.cod_settings() to anon, authenticated;

create or replace function public.admin_set_cod(p_enabled boolean, p_max_amount numeric, p_max_open_orders integer default 2)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  if p_max_amount is null or p_max_amount < 1000 or p_max_amount > 5000000 then raise exception 'invalid_amount'; end if;
  if p_max_open_orders is null or p_max_open_orders not between 1 and 20 then raise exception 'invalid_limit'; end if;
  insert into public.platform_settings(key, value, updated_by, updated_at)
  values ('cod', jsonb_build_object('enabled', coalesce(p_enabled, false), 'max_amount', p_max_amount,
                                    'max_open_orders', p_max_open_orders), (select auth.uid()), now())
  on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
end;
$$;
revoke all on function public.admin_set_cod(boolean, numeric, integer) from public, anon;
grant execute on function public.admin_set_cod(boolean, numeric, integer) to authenticated;

-- Le client choisit « payer à la livraison » : la commande part en
-- préparation comme une commande payée ; le paiement reste « en cours »
-- jusqu'à la livraison.
create or replace function public.choose_cash_on_delivery(p_order_id uuid)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  v_order public.orders%rowtype;
  v_settings jsonb := public.cod_settings();
  v_payment uuid;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  if not coalesce((v_settings ->> 'enabled')::boolean, false) then raise exception 'cod_disabled'; end if;
  select * into v_order from public.orders where id = p_order_id and customer_id = v_user for update;
  if not found then raise exception 'order_not_owned'; end if;
  if v_order.status <> 'PENDING_PAYMENT' then raise exception 'order_not_payable'; end if;
  if v_order.total > (v_settings ->> 'max_amount')::numeric then raise exception 'cod_amount_too_high'; end if;
  if (select count(*) from public.order_groups where order_id = p_order_id) <> 1 then
    raise exception 'cod_single_shop_only';
  end if;
  if exists (select 1 from public.group_buy_members where order_id = p_order_id) then
    raise exception 'cod_not_for_group_buy';
  end if;
  if (select count(*) from public.payments pa join public.orders o on o.id = pa.order_id
       where o.customer_id = v_user and pa.provider = 'CASH_ON_DELIVERY' and pa.status = 'PROCESSING')
     >= (v_settings ->> 'max_open_orders')::int then
    raise exception 'cod_too_many_open';
  end if;

  update public.payments set status = 'CANCELLED', updated_at = now()
   where order_id = p_order_id and status = 'PENDING';
  insert into public.payments(order_id, provider, amount, currency, status, metadata)
  values (p_order_id, 'CASH_ON_DELIVERY', v_order.total, 'XOF', 'PROCESSING',
          jsonb_build_object('gateway', 'CASH_ON_DELIVERY', 'chosen_at', now()))
  returning id into v_payment;

  update public.orders set status = 'PAID', updated_at = now() where id = p_order_id;
  update public.order_groups set status = 'PAID' where order_id = p_order_id and status = 'PENDING_PAYMENT';
  insert into public.order_events(order_id, actor_id, status, metadata)
  values (p_order_id, v_user, 'PAID', jsonb_build_object('payment_id', v_payment, 'cash_on_delivery', true));
  return v_payment;
end;
$$;
revoke all on function public.choose_cash_on_delivery(uuid) from public, anon;
grant execute on function public.choose_cash_on_delivery(uuid) to authenticated;

-- Livraison faite → l'argent est encaissé par le livreur.
-- Commande annulée → le paiement à la livraison est annulé (rien à rembourser).
create or replace function private.settle_cash_on_delivery()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_courier uuid;
begin
  if old.status is not distinct from new.status then return null; end if;
  if new.status = 'DELIVERED' then
    select da.courier_id into v_courier
      from public.delivery_assignments da
      join public.order_packages op on op.id = da.package_id
      join public.order_groups og on og.id = op.order_group_id
     where og.order_id = new.id and da.status::text not in ('CANCELLED')
     order by da.completed_at desc nulls last limit 1;
    update public.payments
       set status = 'SUCCEEDED', updated_at = now(),
           metadata = coalesce(metadata, '{}'::jsonb)
             || jsonb_build_object('collected_at', now(), 'collected_by', v_courier)
     where order_id = new.id and provider = 'CASH_ON_DELIVERY' and status = 'PROCESSING';
  elsif new.status = 'CANCELLED' then
    update public.payments set status = 'CANCELLED', updated_at = now()
     where order_id = new.id and provider = 'CASH_ON_DELIVERY' and status = 'PROCESSING';
  end if;
  return null;
end;
$$;
drop trigger if exists trg_settle_cash_on_delivery on public.orders;
create trigger trg_settle_cash_on_delivery after update of status on public.orders
  for each row execute function private.settle_cash_on_delivery();

-- Montant à encaisser par le livreur pour ses colis.
create or replace function public.courier_cash_to_collect(p_package_ids uuid[])
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare v_user uuid := (select auth.uid());
begin
  perform private.require_active_account();
  return coalesce((select jsonb_object_agg(op.id::text, pa.amount)
    from public.order_packages op
    join public.order_groups og on og.id = op.order_group_id
    join public.payments pa on pa.order_id = og.order_id
      and pa.provider = 'CASH_ON_DELIVERY' and pa.status = 'PROCESSING'
    where op.id = any(coalesce(p_package_ids, '{}'))
      and exists (select 1 from public.delivery_assignments da
                  where da.package_id = op.id and da.courier_id = v_user)), '{}'::jsonb);
end;
$$;
revoke all on function public.courier_cash_to_collect(uuid[]) from public, anon;
grant execute on function public.courier_cash_to_collect(uuid[]) to authenticated;

-- Admin : espèces encaissées par les livreurs et pas encore remises.
create or replace function public.admin_cod_cash()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  return jsonb_build_object(
    'settings', public.cod_settings(),
    'pending_delivery', (select coalesce(sum(amount), 0) from public.payments
                          where provider = 'CASH_ON_DELIVERY' and status = 'PROCESSING'),
    'couriers', coalesce((select jsonb_agg(jsonb_build_object(
        'courier_id', x.courier, 'name', x.name, 'orders', x.n, 'amount', x.total) order by x.total desc)
      from (select (pa.metadata ->> 'collected_by') courier,
                   coalesce(nullif(pr.display_name, ''), trim(coalesce(pr.first_name, '') || ' ' || coalesce(pr.last_name, '')), 'Livreur') name,
                   count(*) n, sum(pa.amount) total
            from public.payments pa
            left join public.profiles pr on pr.id::text = pa.metadata ->> 'collected_by'
            where pa.provider = 'CASH_ON_DELIVERY' and pa.status = 'SUCCEEDED'
              and pa.metadata ->> 'remitted_at' is null
            group by 1, 2) x), '[]'::jsonb));
end;
$$;
revoke all on function public.admin_cod_cash() from public, anon;
grant execute on function public.admin_cod_cash() to authenticated;

create or replace function public.admin_mark_cod_remitted(p_courier_id text)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare v_n integer;
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  update public.payments
     set metadata = metadata || jsonb_build_object('remitted_at', now(), 'remitted_to', (select auth.uid()))
   where provider = 'CASH_ON_DELIVERY' and status = 'SUCCEEDED' and metadata ->> 'remitted_at' is null
     and coalesce(metadata ->> 'collected_by', '') = coalesce(p_courier_id, '');
  get diagnostics v_n = row_count;
  return v_n;
end;
$$;
revoke all on function public.admin_mark_cod_remitted(text) from public, anon;
grant execute on function public.admin_mark_cod_remitted(text) to authenticated;

-- Texte de notification : « à payer à la livraison » au lieu de « paiement confirmé ».
do $$
declare v_def text; v_new text;
begin
  select pg_get_functiondef(p.oid) into v_def from pg_proc p
   where p.proname = 'notify_order_status' and p.pronamespace = 'private'::regnamespace;
  if position('CASH_ON_DELIVERY' in v_def) = 0 then
    v_new := replace(v_def,
      $a$v_body := 'Commande ' || public.order_ref(new.order_number)$a$,
      $b$if new.status::text = 'PAID' and exists (select 1 from public.payments
       where order_id = new.id and provider = 'CASH_ON_DELIVERY') then
    v_title := 'Commande confirmée · à payer à la livraison';
  end if;
  v_body := 'Commande ' || public.order_ref(new.order_number)$b$);
    if v_new = v_def then raise exception 'patch notify_order_status COD: motif introuvable'; end if;
    execute v_new;
  end if;
end;
$$;

-- =========================================================== 2. Demande de devis (RFQ)
create table if not exists public.rfq_requests (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references auth.users(id) on delete cascade,
  title text not null check (length(title) between 5 and 100),
  description text not null check (length(description) between 10 and 1000),
  quantity text not null check (length(quantity) between 1 and 60),
  budget numeric check (budget is null or budget > 0),
  city text check (city is null or length(city) <= 60),
  expires_at timestamptz not null,
  status text not null default 'OPEN' check (status in ('OPEN', 'AWARDED', 'CLOSED')),
  created_at timestamptz not null default now()
);
create index if not exists rfq_requests_customer_idx on public.rfq_requests(customer_id, created_at desc);
create index if not exists rfq_requests_open_idx on public.rfq_requests(status, expires_at);
alter table public.rfq_requests enable row level security;
revoke all on public.rfq_requests from anon, authenticated;

create table if not exists public.rfq_quotes (
  id uuid primary key default gen_random_uuid(),
  rfq_id uuid not null references public.rfq_requests(id) on delete cascade,
  seller_id uuid not null references public.sellers(id) on delete cascade,
  shop_id uuid not null references public.shops(id) on delete cascade,
  total_price numeric not null check (total_price > 0),
  delivery_days integer not null check (delivery_days between 0 and 120),
  message text check (message is null or length(message) <= 600),
  product_id uuid references public.products(id) on delete set null,
  status text not null default 'SENT' check (status in ('SENT', 'ACCEPTED', 'DECLINED')),
  created_at timestamptz not null default now(),
  unique (rfq_id, seller_id)
);
create index if not exists rfq_quotes_seller_idx on public.rfq_quotes(seller_id);
create index if not exists rfq_quotes_shop_idx on public.rfq_quotes(shop_id);
create index if not exists rfq_quotes_product_idx on public.rfq_quotes(product_id);
alter table public.rfq_quotes enable row level security;
revoke all on public.rfq_quotes from anon, authenticated;

create or replace function public.create_rfq(p_title text, p_description text, p_quantity text,
                                             p_budget numeric default null, p_city text default null, p_days integer default 7)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare v_user uuid := (select auth.uid()); v_id uuid;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  if p_days is null or p_days not between 1 and 30 then raise exception 'invalid_days'; end if;
  if (select count(*) from public.rfq_requests where customer_id = v_user and created_at > now() - interval '1 day') >= 5 then
    raise exception 'too_many_rfq';
  end if;
  insert into public.rfq_requests(customer_id, title, description, quantity, budget, city, expires_at)
  values (v_user, trim(p_title), trim(p_description), trim(p_quantity), p_budget,
          nullif(trim(coalesce(p_city, '')), ''), now() + make_interval(days => p_days))
  returning id into v_id;
  -- Prévenir les vendeurs actifs (au plus 500).
  insert into public.notifications(user_id, type, title, body, data)
  select distinct se.user_id, 'rfq_new', 'Nouvelle demande de devis', left(trim(p_title), 80) || ' · ' || trim(p_quantity),
         jsonb_build_object('rfq_id', v_id, 'seller', true)
  from public.sellers se join public.shops sh on sh.seller_id = se.id and sh.status = 'ACTIVE'::public.shop_status
  where se.user_id <> v_user
  limit 500;
  return v_id;
end;
$$;
revoke all on function public.create_rfq(text, text, text, numeric, text, integer) from public, anon;
grant execute on function public.create_rfq(text, text, text, numeric, text, integer) to authenticated;

create or replace function public.my_rfqs()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare v_user uuid := (select auth.uid());
begin
  perform private.require_active_account();
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', r.id, 'title', r.title, 'description', r.description, 'quantity', r.quantity, 'budget', r.budget,
      'city', r.city, 'status', case when r.status = 'OPEN' and r.expires_at <= now() then 'CLOSED' else r.status end,
      'expires_at', r.expires_at, 'created_at', r.created_at,
      'quotes', coalesce((select jsonb_agg(jsonb_build_object(
          'id', q.id, 'shop_id', q.shop_id, 'shop_name', sh.name, 'total_price', q.total_price,
          'delivery_days', q.delivery_days, 'message', q.message, 'product_id', q.product_id, 'status', q.status,
          'verified', sh.verification_status = 'VERIFIED' and se.ifu_status = 'VERIFIED', 'created_at', q.created_at)
          order by q.total_price)
        from public.rfq_quotes q join public.shops sh on sh.id = q.shop_id join public.sellers se on se.id = q.seller_id
        where q.rfq_id = r.id), '[]'::jsonb))
      order by r.created_at desc)
    from public.rfq_requests r where r.customer_id = v_user), '[]'::jsonb);
end;
$$;
revoke all on function public.my_rfqs() from public, anon;
grant execute on function public.my_rfqs() to authenticated;

create or replace function public.seller_open_rfqs()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare v_seller uuid := private.owned_seller_id((select auth.uid()));
begin
  perform private.require_active_account();
  if v_seller is null then raise exception 'seller_required' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', r.id, 'title', r.title, 'description', r.description, 'quantity', r.quantity, 'budget', r.budget,
      'city', r.city, 'expires_at', r.expires_at, 'created_at', r.created_at,
      'buyer', coalesce(nullif(pr.first_name, ''), 'Acheteur'),
      'quotes_count', (select count(*) from public.rfq_quotes q where q.rfq_id = r.id),
      'my_quote', (select to_jsonb(q) - 'seller_id' from public.rfq_quotes q where q.rfq_id = r.id and q.seller_id = v_seller))
      order by r.created_at desc)
    from public.rfq_requests r left join public.profiles pr on pr.id = r.customer_id
    where r.status = 'OPEN' and r.expires_at > now() and r.customer_id <> (select auth.uid())
    limit 100), '[]'::jsonb);
end;
$$;
revoke all on function public.seller_open_rfqs() from public, anon;
grant execute on function public.seller_open_rfqs() to authenticated;

create or replace function public.seller_quote_rfq(p_rfq_id uuid, p_shop_id uuid, p_total_price numeric,
                                                   p_delivery_days integer, p_message text default null, p_product_id uuid default null)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_seller uuid := private.owned_seller_id((select auth.uid()));
  v_rfq public.rfq_requests%rowtype;
  v_id uuid;
  v_shop text;
begin
  perform private.require_active_account();
  if v_seller is null or not coalesce(private.is_my_shop(p_shop_id), false) then raise exception 'seller_required' using errcode = '42501'; end if;
  select * into v_rfq from public.rfq_requests where id = p_rfq_id;
  if not found or v_rfq.status <> 'OPEN' or v_rfq.expires_at <= now() then raise exception 'rfq_closed'; end if;
  if p_product_id is not null and not exists (select 1 from public.products where id = p_product_id and shop_id = p_shop_id) then
    raise exception 'product_not_in_shop';
  end if;
  insert into public.rfq_quotes(rfq_id, seller_id, shop_id, total_price, delivery_days, message, product_id)
  values (p_rfq_id, v_seller, p_shop_id, round(p_total_price), p_delivery_days, nullif(trim(coalesce(p_message, '')), ''), p_product_id)
  on conflict (rfq_id, seller_id) do update set shop_id = excluded.shop_id, total_price = excluded.total_price,
    delivery_days = excluded.delivery_days, message = excluded.message, product_id = excluded.product_id, created_at = now()
  returning id into v_id;
  select name into v_shop from public.shops where id = p_shop_id;
  insert into public.notifications(user_id, type, title, body, data)
  values (v_rfq.customer_id, 'rfq_quote', 'Nouveau devis reçu',
          v_shop || ' propose ' || replace(to_char(round(p_total_price), 'FM999,999,999'), ',', ' ') || ' FCFA pour « ' || left(v_rfq.title, 60) || ' »',
          jsonb_build_object('rfq_id', p_rfq_id, 'quote_id', v_id));
  return v_id;
end;
$$;
revoke all on function public.seller_quote_rfq(uuid, uuid, numeric, integer, text, uuid) from public, anon;
grant execute on function public.seller_quote_rfq(uuid, uuid, numeric, integer, text, uuid) to authenticated;

-- L'acheteur accepte un devis : discussion ouverte avec la boutique.
create or replace function public.accept_rfq_quote(p_quote_id uuid)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  q public.rfq_quotes%rowtype;
  r public.rfq_requests%rowtype;
  v_owner uuid;
  v_conv uuid;
begin
  perform private.require_active_account();
  select * into q from public.rfq_quotes where id = p_quote_id;
  if not found then raise exception 'quote_not_found'; end if;
  select * into r from public.rfq_requests where id = q.rfq_id for update;
  if r.customer_id is distinct from v_user then raise exception 'not_allowed' using errcode = '42501'; end if;
  if r.status <> 'OPEN' then raise exception 'rfq_closed'; end if;
  update public.rfq_quotes set status = case when id = p_quote_id then 'ACCEPTED' else 'DECLINED' end where rfq_id = r.id;
  update public.rfq_requests set status = 'AWARDED' where id = r.id;
  select se.user_id into v_owner from public.sellers se where se.id = q.seller_id;
  insert into public.notifications(user_id, type, title, body, data)
  values (v_owner, 'rfq_awarded', 'Votre devis est accepté',
          '« ' || left(r.title, 60) || ' » · ' || replace(to_char(q.total_price, 'FM999,999,999'), ',', ' ') || ' FCFA. Le client vous écrit dans Messages.',
          jsonb_build_object('rfq_id', r.id, 'seller', true));
  v_conv := public.contact_shop(q.shop_id,
    'Bonjour, j’accepte votre devis de ' || replace(to_char(q.total_price, 'FM999,999,999'), ',', ' ')
      || ' FCFA pour « ' || left(r.title, 80) || ' » (' || r.quantity || '). Comment procédons-nous ?',
    q.product_id);
  return v_conv;
end;
$$;
revoke all on function public.accept_rfq_quote(uuid) from public, anon;
grant execute on function public.accept_rfq_quote(uuid) to authenticated;

create or replace function public.close_my_rfq(p_rfq_id uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  update public.rfq_requests set status = 'CLOSED'
   where id = p_rfq_id and customer_id = (select auth.uid()) and status = 'OPEN';
  if not found then raise exception 'not_allowed'; end if;
end;
$$;
revoke all on function public.close_my_rfq(uuid) from public, anon;
grant execute on function public.close_my_rfq(uuid) to authenticated;

-- =========================================================== 3. Ventes flash
create table if not exists public.flash_sales (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  shop_id uuid not null references public.shops(id) on delete cascade,
  flash_price numeric not null check (flash_price > 0),
  original_price numeric,
  original_compare_at numeric,
  starts_at timestamptz not null,
  ends_at timestamptz not null check (ends_at > starts_at),
  status text not null default 'SCHEDULED' check (status in ('SCHEDULED', 'LIVE', 'ENDED', 'CANCELLED')),
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists flash_sales_status_idx on public.flash_sales(status, starts_at, ends_at);
create index if not exists flash_sales_product_idx on public.flash_sales(product_id);
create index if not exists flash_sales_shop_idx on public.flash_sales(shop_id);
create index if not exists flash_sales_created_by_idx on public.flash_sales(created_by);
alter table public.flash_sales enable row level security;
revoke all on public.flash_sales from anon, authenticated;

-- Démarre / termine les ventes flash : le prix du produit est remplacé
-- pendant la vente (ancien prix barré), puis rétabli.
create or replace function private.run_flash_sales()
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare f record;
begin
  for f in select * from public.flash_sales where status = 'LIVE' and ends_at <= now() for update loop
    update public.products set price = f.original_price, compare_at_price = f.original_compare_at, updated_at = now()
     where id = f.product_id and price = f.flash_price;
    update public.flash_sales set status = 'ENDED' where id = f.id;
  end loop;
  for f in select fs.*, p.price cur_price, p.compare_at_price cur_compare from public.flash_sales fs
           join public.products p on p.id = fs.product_id
           where fs.status = 'SCHEDULED' and fs.starts_at <= now() for update of fs loop
    if f.ends_at <= now() or f.flash_price >= f.cur_price then
      update public.flash_sales set status = 'CANCELLED' where id = f.id;
    else
      update public.flash_sales set status = 'LIVE', original_price = f.cur_price, original_compare_at = f.cur_compare where id = f.id;
      update public.products set price = f.flash_price, compare_at_price = f.cur_price, updated_at = now() where id = f.product_id;
    end if;
  end loop;
end;
$$;
revoke all on function private.run_flash_sales() from public, anon, authenticated;

create or replace function public.seller_create_flash_sale(p_product_id uuid, p_flash_price numeric,
                                                           p_starts_at timestamptz, p_hours integer)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  p public.products%rowtype;
  v_start timestamptz := greatest(coalesce(p_starts_at, now()), now());
  v_id uuid;
begin
  perform private.require_active_account();
  select * into p from public.products where id = p_product_id;
  if not found or not coalesce(private.is_my_shop(p.shop_id), false) then raise exception 'product_not_allowed' using errcode = '42501'; end if;
  if p.status <> 'ACTIVE'::public.product_status then raise exception 'product_not_active'; end if;
  if p_hours is null or p_hours not between 1 and 72 then raise exception 'invalid_hours'; end if;
  if v_start > now() + interval '30 days' then raise exception 'invalid_start'; end if;
  if p_flash_price is null or p_flash_price < p.price * 0.1 or p_flash_price > p.price * 0.95 then
    raise exception 'flash_price_out_of_range';
  end if;
  if exists (select 1 from public.product_variants v where v.product_id = p.id and v.price is not null) then
    raise exception 'flash_not_for_variant_prices';
  end if;
  if exists (select 1 from public.flash_sales where product_id = p.id and status in ('SCHEDULED', 'LIVE')) then
    raise exception 'flash_already_planned';
  end if;
  insert into public.flash_sales(product_id, shop_id, flash_price, starts_at, ends_at, created_by)
  values (p.id, p.shop_id, round(p_flash_price), v_start, v_start + make_interval(hours => p_hours), (select auth.uid()))
  returning id into v_id;
  perform private.run_flash_sales();
  return v_id;
end;
$$;
revoke all on function public.seller_create_flash_sale(uuid, numeric, timestamptz, integer) from public, anon;
grant execute on function public.seller_create_flash_sale(uuid, numeric, timestamptz, integer) to authenticated;

create or replace function public.seller_cancel_flash_sale(p_id uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare f public.flash_sales%rowtype;
begin
  perform private.require_active_account();
  select * into f from public.flash_sales where id = p_id for update;
  if not found or not coalesce(private.is_my_shop(f.shop_id), false) then raise exception 'not_allowed' using errcode = '42501'; end if;
  if f.status = 'LIVE' then
    update public.products set price = f.original_price, compare_at_price = f.original_compare_at, updated_at = now()
     where id = f.product_id and price = f.flash_price;
  end if;
  if f.status in ('SCHEDULED', 'LIVE') then
    update public.flash_sales set status = 'CANCELLED' where id = p_id;
  end if;
end;
$$;
revoke all on function public.seller_cancel_flash_sale(uuid) from public, anon;
grant execute on function public.seller_cancel_flash_sale(uuid) to authenticated;

create or replace function public.seller_flash_sales()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', f.id, 'product_id', f.product_id, 'product_name', p.name, 'flash_price', f.flash_price,
      'price', coalesce(f.original_price, p.price), 'starts_at', f.starts_at, 'ends_at', f.ends_at, 'status', f.status)
      order by f.starts_at desc)
    from public.flash_sales f join public.products p on p.id = f.product_id
    where coalesce(private.is_my_shop(f.shop_id), false) and f.created_at > now() - interval '60 days'), '[]'::jsonb);
end;
$$;
revoke all on function public.seller_flash_sales() from public, anon;
grant execute on function public.seller_flash_sales() to authenticated;

-- Accueil : produits en vente flash (et la fin la plus proche pour le compte à rebours).
create or replace function public.flash_sale_products(p_limit integer default 12)
returns setof public.products
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select p.* from public.flash_sales f
  join public.products p on p.id = f.product_id and p.status = 'ACTIVE'::public.product_status
  join public.shops sh on sh.id = p.shop_id and sh.status = 'ACTIVE'::public.shop_status
  where f.status = 'LIVE' and f.ends_at > now()
  order by f.ends_at
  limit least(greatest(coalesce(p_limit, 12), 1), 40);
$$;
revoke all on function public.flash_sale_products(integer) from public;
grant execute on function public.flash_sale_products(integer) to anon, authenticated;

create or replace function public.flash_sales_info()
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select jsonb_build_object(
    'next_end', (select min(ends_at) from public.flash_sales where status = 'LIVE' and ends_at > now()),
    'ends', coalesce((select jsonb_object_agg(product_id::text, ends_at) from public.flash_sales
                      where status = 'LIVE' and ends_at > now()), '{}'::jsonb));
$$;
revoke all on function public.flash_sales_info() from public;
grant execute on function public.flash_sales_info() to anon, authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    if exists (select 1 from cron.job where jobname = 'run-flash-sales') then perform cron.unschedule('run-flash-sales'); end if;
    perform cron.schedule('run-flash-sales', '* * * * *', 'select private.run_flash_sales()');
  end if;
end;
$$;

-- =========================================================== 4. Badge Fournisseur vérifié
create or replace function public.shop_badges(p_shop_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select jsonb_build_object(
    'verified', sh.verification_status = 'VERIFIED'::public.verification_status and se.ifu_status = 'VERIFIED',
    'ifu_verified', se.ifu_status = 'VERIFIED',
    'since_year', extract(year from sh.created_at)::int,
    'orders_delivered', (select count(*) from public.order_groups og where og.shop_id = sh.id and og.status = 'DELIVERED'),
    'followers', (select count(*) from public.shop_followers f where f.shop_id = sh.id),
    'on_vacation', coalesce(sh.vacation_until > now(), false))
  from public.shops sh join public.sellers se on se.id = sh.seller_id
  where sh.id = p_shop_id and sh.status = 'ACTIVE'::public.shop_status;
$$;
revoke all on function public.shop_badges(uuid) from public;
grant execute on function public.shop_badges(uuid) to anon, authenticated;

-- =========================================================== 5. Récompense quotidienne
create table if not exists public.daily_checkins (
  user_id uuid not null references auth.users(id) on delete cascade,
  day date not null,
  streak integer not null,
  points integer not null,
  primary key (user_id, day)
);
alter table public.daily_checkins enable row level security;
revoke all on public.daily_checkins from anon, authenticated;

create table if not exists public.reward_redemptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  points integer not null check (points > 0),
  coupon_id uuid references public.coupons(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists reward_redemptions_user_idx on public.reward_redemptions(user_id);
create index if not exists reward_redemptions_coupon_idx on public.reward_redemptions(coupon_id);
alter table public.reward_redemptions enable row level security;
revoke all on public.reward_redemptions from anon, authenticated;

create or replace function private.reward_balance(p_user uuid)
returns integer
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select (coalesce((select sum(points) from public.daily_checkins where user_id = p_user), 0)
        - coalesce((select sum(points) from public.reward_redemptions where user_id = p_user), 0))::int;
$$;
revoke all on function private.reward_balance(uuid) from public, anon, authenticated;

create or replace function public.my_rewards()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  v_today date := (now() at time zone 'Africa/Ouagadougou')::date;
  v_last public.daily_checkins%rowtype;
begin
  perform private.require_active_account();
  select * into v_last from public.daily_checkins where user_id = v_user order by day desc limit 1;
  return jsonb_build_object(
    'balance', private.reward_balance(v_user),
    'checked_today', v_last.day = v_today,
    'streak', case when v_last.day >= v_today - 1 then v_last.streak else 0 end,
    'schedule', jsonb_build_array(5, 5, 10, 10, 15, 15, 40),
    'redeem_points', 100, 'redeem_value', 500, 'redeem_min_order', 3000);
end;
$$;
revoke all on function public.my_rewards() from public, anon;
grant execute on function public.my_rewards() to authenticated;

create or replace function public.daily_checkin()
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  v_today date := (now() at time zone 'Africa/Ouagadougou')::date;
  v_prev public.daily_checkins%rowtype;
  v_streak integer;
  v_points integer;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  if exists (select 1 from public.daily_checkins where user_id = v_user and day = v_today) then
    raise exception 'already_checked_in';
  end if;
  select * into v_prev from public.daily_checkins where user_id = v_user and day = v_today - 1;
  v_streak := case when found then (v_prev.streak % 7) + 1 else 1 end;
  v_points := (array[5, 5, 10, 10, 15, 15, 40])[v_streak];
  insert into public.daily_checkins(user_id, day, streak, points) values (v_user, v_today, v_streak, v_points);
  return public.my_rewards() || jsonb_build_object('earned', v_points);
end;
$$;
revoke all on function public.daily_checkin() from public, anon;
grant execute on function public.daily_checkin() to authenticated;

-- 100 points = bon de 500 FCFA (dès 3 000 FCFA d'achat), valable 30 jours.
create or replace function public.redeem_reward_points()
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  v_coupon uuid;
  v_code text;
begin
  perform private.require_active_account();
  perform 1 from public.profiles where id = v_user for update;
  if private.reward_balance(v_user) < 100 then raise exception 'not_enough_points'; end if;
  v_code := 'POINTS-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
  insert into public.coupons(seller_id, code, discount_type, discount_value, min_order_amount, max_uses,
                             starts_at, ends_at, active, visibility, first_order_only)
  values (null, v_code, 'FIXED', 500, 3000, 1, now(), now() + interval '30 days', true, 'PRIVATE', false)
  returning id into v_coupon;
  insert into public.coupon_recipients(coupon_id, user_id, granted_by) values (v_coupon, v_user, v_user);
  insert into public.reward_redemptions(user_id, points, coupon_id) values (v_user, 100, v_coupon);
  return jsonb_build_object('code', v_code, 'value', 500, 'balance', private.reward_balance(v_user));
end;
$$;
revoke all on function public.redeem_reward_points() from public, anon;
grant execute on function public.redeem_reward_points() to authenticated;

-- =========================================================== 6. Quotas des assistants IA
create table if not exists public.ai_usage (
  user_id uuid not null references auth.users(id) on delete cascade,
  day date not null,
  calls integer not null default 0,
  primary key (user_id, day)
);
alter table public.ai_usage enable row level security;
revoke all on public.ai_usage from anon, authenticated;

-- Appelée par la fonction serveur « ai-assistant » avec la session de
-- l'utilisateur : compte l'appel et refuse au-delà du quota du jour.
create or replace function public.ai_consume_quota(p_mode text)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  v_today date := (now() at time zone 'Africa/Ouagadougou')::date;
  v_is_seller boolean := private.owned_seller_id(v_user) is not null;
  v_is_admin boolean := coalesce(private.is_admin(), false);
  v_limit integer;
  v_calls integer;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  if p_mode like 'seller_%' and not v_is_seller then raise exception 'seller_required' using errcode = '42501'; end if;
  if p_mode like 'admin_%' and not v_is_admin then raise exception 'admin_required' using errcode = '42501'; end if;
  v_limit := case when v_is_admin then 300 when v_is_seller then 100 else 30 end;
  insert into public.ai_usage(user_id, day, calls) values (v_user, v_today, 1)
  on conflict (user_id, day) do update set calls = public.ai_usage.calls + 1
  returning calls into v_calls;
  if v_calls > v_limit then raise exception 'ai_quota_exceeded'; end if;
  return jsonb_build_object('calls', v_calls, 'limit', v_limit, 'seller', v_is_seller, 'admin', v_is_admin,
    'first_name', (select first_name from public.profiles where id = v_user));
end;
$$;
revoke all on function public.ai_consume_quota(text) from public, anon;
grant execute on function public.ai_consume_quota(text) to authenticated;
