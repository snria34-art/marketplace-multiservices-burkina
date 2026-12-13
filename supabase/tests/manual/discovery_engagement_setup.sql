-- Schéma minimal pour discovery_engagement_scenarios.sql (base vide « disc_test »).
create schema auth; create schema extensions; create schema private;
create extension unaccent with schema extensions;
do $$ begin if not exists (select 1 from pg_roles where rolname='anon') then create role anon; create role authenticated; end if; end $$;
grant usage on schema private, extensions, auth to anon, authenticated;
create table auth.users(id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('test.uid', true),'')::uuid $$;
grant execute on function auth.uid() to anon, authenticated;
create type public.product_status as enum ('DRAFT','PENDING_REVIEW','ACTIVE','INACTIVE','REJECTED','ARCHIVED');
create table public.sellers(id uuid primary key default gen_random_uuid(), user_id uuid references auth.users);
create table public.shops(id uuid primary key default gen_random_uuid(), seller_id uuid references public.sellers, name text);
create table public.products(id uuid primary key default gen_random_uuid(), shop_id uuid references public.shops, category_id uuid, name text not null, description text, price numeric not null, status public.product_status default 'ACTIVE', created_at timestamptz default now());
alter table public.products enable row level security;
create policy pr on public.products for select using (status='ACTIVE');
grant select on public.products, public.shops to anon, authenticated;
create table public.product_favorites(product_id uuid references public.products, user_id uuid references auth.users, created_at timestamptz default now(), primary key(user_id,product_id));
create table public.notifications(id uuid primary key default gen_random_uuid(), user_id uuid, type text, title text, body text, data jsonb, created_at timestamptz default now());
create function private.require_active_account() returns void language plpgsql as $$ begin if auth.uid() is null then raise exception 'account_not_active'; end if; end $$;
create function private.is_admin() returns boolean language sql stable as $$ select current_setting('test.admin', true)='1' $$;
create function private.is_my_shop(p uuid) returns boolean language sql stable security definer set search_path=pg_catalog,public as $$ select exists(select 1 from public.shops sh join public.sellers s on s.id=sh.seller_id where sh.id=p and s.user_id=auth.uid()) $$;
create function private.search_norm(p_text text) returns text language sql immutable set search_path='' as $$ select lower(extensions.unaccent('extensions.unaccent'::regdictionary, coalesce(p_text,''))) $$;
grant execute on all functions in schema private to anon, authenticated;
insert into auth.users values ('00000000-0000-0000-0000-00000000000a'),('00000000-0000-0000-0000-00000000000b'),('00000000-0000-0000-0000-00000000000c'),('00000000-0000-0000-0000-00000000000d'),('00000000-0000-0000-0000-0000000000f1');
insert into public.sellers values ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-0000000000f1');
insert into public.shops values ('20000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','Épicerie'),('20000000-0000-0000-0000-000000000002',null,'Électro');
insert into public.products(id,shop_id,category_id,name,price,created_at) values
 ('30000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001','c0000000-0000-0000-0000-00000000000a','Riz parfumé 25 kg',16500, now()-interval '5 day'),
 ('30000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000001','c0000000-0000-0000-0000-00000000000a','Riz local 50 kg',27500, now()-interval '4 day'),
 ('30000000-0000-0000-0000-000000000003','20000000-0000-0000-0000-000000000001','c0000000-0000-0000-0000-00000000000a','Riz brisé 25 kg',12000, now()-interval '3 day'),
 ('30000000-0000-0000-0000-000000000004','20000000-0000-0000-0000-000000000002','c0000000-0000-0000-0000-00000000000b','Téléphone',9500, now()-interval '1 day'),
 ('30000000-0000-0000-0000-000000000005','20000000-0000-0000-0000-000000000002','c0000000-0000-0000-0000-00000000000b','Chargeur',5000, now()),
 ('30000000-0000-0000-0000-000000000006','20000000-0000-0000-0000-000000000002',null,'Sans catégorie',100, now()-interval '2 day');
insert into public.products(id,shop_id,category_id,name,price,status) values ('30000000-0000-0000-0000-000000000009','20000000-0000-0000-0000-000000000001','c0000000-0000-0000-0000-00000000000a','Riz brouillon',1,'DRAFT');
