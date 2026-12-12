create extension if not exists pgcrypto schema extensions;
alter table order_packages add column if not exists pickup_code_hash text, add column if not exists delivery_code_hash text, add column if not exists created_at timestamptz default now();
alter table shops add column if not exists address text;
alter table profiles add column if not exists phone text, add column if not exists status text default 'ACTIVE', add column if not exists display_name text;
do $$ begin create type public.account_status as enum ('ACTIVE','SUSPENDED'); exception when others then null; end $$;
do $$ begin create type public.user_role as enum ('CUSTOMER','COURIER','ADMIN'); exception when others then null; end $$;
alter table profiles alter column status drop default;
alter table profiles alter column status type public.account_status using status::public.account_status;
alter table profiles alter column status set default 'ACTIVE';
create table if not exists user_roles(user_id uuid, role public.user_role);
create or replace function private.has_role(r public.user_role) returns boolean language sql stable as $$ select exists(select 1 from public.user_roles where user_id=auth.uid() and role=r) $$;
alter table delivery_assignments add column if not exists assigned_at timestamptz, add column if not exists accepted_at timestamptz;
create or replace function public.assign_package_to_courier(p_package_id uuid, p_courier_id uuid) returns uuid language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_id uuid; begin
 if not exists (select 1 from public.profiles pr join public.user_roles ur on ur.user_id=pr.id and ur.role='COURIER' where pr.id=p_courier_id and pr.status='ACTIVE') then raise exception 'courier_not_found'; end if;
 if exists (select 1 from public.delivery_assignments where package_id=p_package_id and status not in ('CANCELLED','DELIVERED')) then raise exception 'package_already_assigned'; end if;
 update public.order_packages set status='READY_FOR_PICKUP' where id=p_package_id and status='CREATED' returning id into v_id;
 if v_id is null then raise exception 'package_not_ready_for_assignment'; end if;
 insert into public.delivery_assignments(package_id,courier_id,status,assigned_at) values(p_package_id,p_courier_id,'ASSIGNED',now()) returning id into v_id; return v_id; end $$;
