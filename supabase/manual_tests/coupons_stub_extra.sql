-- Compléments pour tester les coupons sur la base « finance » locale.
create table if not exists public.coupons (
  id uuid primary key default gen_random_uuid(), seller_id uuid, code text unique not null,
  discount_type text not null, discount_value numeric not null, min_order_amount numeric not null default 0,
  max_uses integer, used_count integer not null default 0, starts_at timestamptz not null default now(),
  ends_at timestamptz, active boolean not null default true);
create table if not exists public.coupon_usage (
  id uuid primary key default gen_random_uuid(), coupon_id uuid, user_id uuid, order_id uuid,
  used_at timestamptz default now());
alter table public.shops add column if not exists updated_at timestamptz default now();
insert into public.ledger_accounts(code, name, kind) values
  ('PSP_CASH','Prestataires','ASSET'),('CUSTOMER_FUNDS_HELD','Fonds client','LIABILITY'),
  ('SELLER_PAYABLE','Vendeurs','LIABILITY'),('PAYOUTS_IN_TRANSIT','Transit','LIABILITY'),
  ('PLATFORM_COMMISSION','Commissions','REVENUE'),('DELIVERY_FEES','Livraison','LIABILITY'),
  ('PLATFORM_ADJUSTMENTS','Ajustements','EXPENSE')
on conflict (code) do nothing;
