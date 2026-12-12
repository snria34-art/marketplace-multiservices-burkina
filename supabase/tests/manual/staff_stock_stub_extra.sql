-- Compléments pour tester le stock des employés sur la base locale « finance ».
create table if not exists public.inventory (product_id uuid primary key, quantity integer not null default 0,
  reserved_quantity integer not null default 0, updated_at timestamptz default now());
create table if not exists public.product_variant_inventory (variant_id uuid primary key, product_id uuid,
  quantity integer not null default 0, reserved_quantity integer not null default 0, updated_at timestamptz default now());
create table if not exists public.inventory_movements (id uuid primary key default gen_random_uuid(), product_id uuid,
  quantity_delta integer, reason text, reference_id uuid, created_by uuid, created_at timestamptz default now(), variant_id uuid);
create table if not exists public.seller_staff (id uuid primary key default gen_random_uuid(), seller_id uuid, user_id uuid,
  role_code text, status text default 'ACTIVE');
create table if not exists public.work_sessions (id uuid primary key default gen_random_uuid(), user_id uuid,
  work_date date default (now() at time zone 'Africa/Ouagadougou')::date, ended_at timestamptz);
alter table public.product_variants add column if not exists name text;
alter table public.product_variants add column if not exists sort_order integer default 0;
alter table public.profiles add column if not exists display_name text;
alter table public.profiles add column if not exists last_name text;
alter table public.orders add column if not exists created_at timestamptz default now();
drop function if exists private.agent_membership(uuid) cascade;
drop function if exists private.agent_day_open(uuid) cascade;
create or replace function private.agent_membership(p_user uuid) returns table(seller_id uuid, role_code text)
language sql stable as $$ select st.seller_id, st.role_code from public.seller_staff st where st.user_id = p_user and st.status = 'ACTIVE' limit 1 $$;
create or replace function private.agent_day_open(p_user uuid) returns boolean language sql stable as $$
  select exists (select 1 from public.work_sessions ws where ws.user_id = p_user
    and ws.work_date = (now() at time zone 'Africa/Ouagadougou')::date and ws.ended_at is null) $$;
