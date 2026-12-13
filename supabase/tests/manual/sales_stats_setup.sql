-- Schéma minimal pour sales_stats_scenarios.sql (base vide « sales_test »),
-- par-dessus discovery_engagement_setup.sql + la migration discovery_engagement.
create type public.order_status as enum ('PENDING_PAYMENT','PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP','PARTIALLY_FULFILLED','IN_TRANSIT','DELIVERED','CANCELLED','REFUNDED','DISPUTED');
create type public.review_status as enum ('PENDING','PUBLISHED','HIDDEN','REPORTED');
create table public.orders(id uuid primary key default gen_random_uuid(), customer_id uuid, status public.order_status, created_at timestamptz default now());
create table public.order_groups(id uuid primary key default gen_random_uuid(), order_id uuid references public.orders, shop_id uuid, status public.order_status, created_at timestamptz default now());
create table public.order_items(id uuid primary key default gen_random_uuid(), order_group_id uuid references public.order_groups, product_id uuid, quantity int);
create table public.reviews(id uuid primary key default gen_random_uuid(), customer_id uuid, product_id uuid, rating smallint, status public.review_status);
