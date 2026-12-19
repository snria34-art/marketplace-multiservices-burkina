-- Compléments de structure pour les tests finance / refus vendeur
create table if not exists category_types(id uuid primary key default gen_random_uuid(), name text);
create table if not exists categories(id uuid primary key default gen_random_uuid(), category_type_id uuid references category_types, name text);
alter table products add column if not exists category_id uuid;
alter table orders add column if not exists completed_at timestamptz;
alter table payments add column if not exists provider text;
create table if not exists commissions(id uuid primary key default gen_random_uuid(), seller_id uuid, order_group_id uuid, rate numeric, base_amount numeric, commission_amount numeric, currency text, status text, created_at timestamptz default now());
create unique index if not exists uq_commission_order_group on commissions(order_group_id) where order_group_id is not null;
create table if not exists seller_ledger(id bigserial primary key, seller_id uuid, order_group_id uuid, entry_type text, amount numeric check (amount<>0), currency text, reference_id uuid, created_at timestamptz default now());
create table if not exists seller_payouts(id uuid primary key default gen_random_uuid(), seller_id uuid, amount numeric, currency text, provider text, provider_reference text, status text, requested_at timestamptz default now(), paid_at timestamptz);
create table if not exists delivery_assignments(id uuid primary key default gen_random_uuid(), package_id uuid, courier_id uuid, status text);
create table if not exists delivery_assignment_events(id bigserial, assignment_id uuid, actor_id uuid, event_type text, metadata jsonb);
create table if not exists package_inventory_consumptions(id bigserial, package_id uuid);
alter table order_packages add column if not exists updated_at timestamptz;
create or replace function release_variant_inventory(p uuid, v uuid, q int) returns boolean language plpgsql as $$ begin update stock set qty=qty+q where product_id=p; return true; end $$;
create or replace function private.is_admin() returns boolean language sql stable as $$ select coalesce(current_setting('test.admin', true),'') = 'yes' $$;
-- finalize_seller_group : copie conforme de la production
create or replace function public.finalize_seller_group(p_order_group_id uuid, p_commission_rate numeric default 0) returns boolean
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_group public.order_groups%rowtype; v_seller_id uuid; v_commission numeric; v_net numeric;
begin
 if p_commission_rate < 0 or p_commission_rate > 100 then raise exception 'commission_rate_invalid'; end if;
 select * into v_group from public.order_groups where id=p_order_group_id for update;
 if not found then raise exception 'order_group_not_found'; end if;
 if v_group.status <> 'DELIVERED' then raise exception 'group_not_delivered'; end if;
 select s.id into v_seller_id from public.shops sh join public.sellers s on s.id=sh.seller_id where sh.id=v_group.shop_id;
 if v_seller_id is null then raise exception 'seller_not_found'; end if;
 v_commission := round(v_group.subtotal * p_commission_rate / 100,2);
 v_net := v_group.subtotal - v_commission;
 insert into public.commissions(seller_id,order_group_id,rate,base_amount,commission_amount,currency,status)
 values(v_seller_id,p_order_group_id,p_commission_rate,v_group.subtotal,v_commission,'XOF','POSTED')
 on conflict (order_group_id) where order_group_id is not null do nothing;
 if found then
   insert into public.seller_ledger(seller_id,order_group_id,entry_type,amount,currency,reference_id) values(v_seller_id,p_order_group_id,'SALE',v_group.subtotal,'XOF',p_order_group_id);
   if v_commission > 0 then
     insert into public.seller_ledger(seller_id,order_group_id,entry_type,amount,currency,reference_id) values(v_seller_id,p_order_group_id,'COMMISSION',-v_commission,'XOF',p_order_group_id);
   end if;
 end if;
 return true;
end; $$;
