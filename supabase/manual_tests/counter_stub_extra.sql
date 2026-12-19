alter table public.shops add column if not exists phone text;
alter table public.product_variants add column if not exists active boolean default true;
create table if not exists public.order_events (id uuid primary key default gen_random_uuid(), order_id uuid, actor_id uuid,
  status text, metadata jsonb, created_at timestamptz default now());
alter table public.order_groups add column if not exists created_at timestamptz default now();
alter table public.order_events add column if not exists created_at timestamptz default now();
alter table public.order_events add column if not exists metadata jsonb;
