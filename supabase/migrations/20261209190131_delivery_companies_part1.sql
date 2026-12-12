-- Appliquée en production en deux parties (190131 puis 190203) ; regroupée ici.
-- Entreprise de livraison / Chef des livreurs.
-- Le prix de livraison n'est JAMAIS calculé automatiquement ici : il est saisi
-- par le livreur (ou par son chef pour lui).

create table public.delivery_companies (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null unique references public.profiles(id) on delete cascade,
  name text not null check (char_length(trim(name)) between 2 and 120),
  phone text not null check (char_length(trim(phone)) between 6 and 30),
  city text not null check (char_length(trim(city)) between 2 and 80),
  address text,
  rccm text,
  ifu text,
  status text not null default 'PENDING'
    check (status in ('PENDING','APPROVED','REJECTED','SUSPENDED')),
  review_note text,
  reviewed_by uuid,
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.delivery_company_couriers (
  company_id uuid not null references public.delivery_companies(id) on delete cascade,
  courier_id uuid not null references public.profiles(id) on delete cascade,
  status text not null default 'INVITED'
    check (status in ('INVITED','ACTIVE','REFUSED','REMOVED')),
  invited_at timestamptz not null default now(),
  responded_at timestamptz,
  primary key (company_id, courier_id)
);
create index idx_company_couriers_courier on public.delivery_company_couriers(courier_id, status);

create table public.company_delivery_orders (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.delivery_companies(id) on delete cascade,
  created_by uuid not null references public.profiles(id),
  tracking_code text not null unique,
  recipient_name text not null check (char_length(trim(recipient_name)) >= 2),
  recipient_phone text,
  pickup_address jsonb not null,
  delivery_address jsonb not null,
  description text,
  weight_kg numeric check (weight_kg is null or (weight_kg >= 0 and weight_kg <= 100000)),
  cash_to_collect numeric not null default 0 check (cash_to_collect >= 0),
  agreed_fee numeric check (agreed_fee is null or agreed_fee >= 0),
  fee_set_by uuid,
  status text not null default 'CREATED'
    check (status in ('CREATED','ASSIGNED','ACCEPTED','PICKED_UP','DELIVERED','CANCELLED')),
  courier_id uuid references public.profiles(id),
  assigned_at timestamptz,
  accepted_at timestamptz,
  picked_up_at timestamptz,
  delivered_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index idx_company_orders_company on public.company_delivery_orders(company_id, status, created_at desc);
create index idx_company_orders_courier on public.company_delivery_orders(courier_id, status);

alter table public.delivery_companies enable row level security;
alter table public.delivery_company_couriers enable row level security;
alter table public.company_delivery_orders enable row level security;
-- Aucun accès direct : tout passe par les fonctions ci-dessous.
revoke all on public.delivery_companies, public.delivery_company_couriers, public.company_delivery_orders from anon, authenticated;

-- ---------- Aides privées ----------
create or replace function private.courier_code(p_id uuid)
returns text language sql immutable
set search_path to 'pg_catalog'
as $$ select upper(substr(replace(p_id::text, '-', ''), 1, 8)) $$;

create or replace function private.my_approved_company()
returns uuid language plpgsql stable security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v uuid;
begin
  perform private.require_active_account();
  select id into v from public.delivery_companies
   where owner_id = (select auth.uid()) and status = 'APPROVED';
  if v is null then raise exception 'company_not_approved' using errcode = '42501'; end if;
  return v;
end $function$;

create or replace function private.company_notify(p_user uuid, p_type text, p_title text, p_body text, p_data jsonb)
returns void language plpgsql security definer
set search_path to 'pg_catalog', 'public'
as $function$
begin
  insert into public.notifications(user_id, type, title, body, data)
  values (p_user, p_type, p_title, p_body, coalesce(p_data, '{}'::jsonb) || jsonb_build_object('type', p_type));
exception when others then null;
end $function$;

-- ---------- Chef : inscription et fiche ----------
create or replace function public.delivery_company_register(
  p_name text, p_phone text, p_city text, p_address text default null,
  p_rccm text default null, p_ifu text default null)
returns uuid language plpgsql security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_user uuid := (select auth.uid()); v_id uuid; a record;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  if exists (select 1 from public.delivery_companies where owner_id = v_user) then
    raise exception 'company_already_registered';
  end if;
  insert into public.delivery_companies(owner_id, name, phone, city, address, rccm, ifu)
  values (v_user, trim(p_name), trim(p_phone), trim(p_city),
          nullif(trim(p_address), ''), nullif(trim(p_rccm), ''), nullif(trim(p_ifu), ''))
  returning id into v_id;
  for a in select distinct user_id from public.user_roles where role in ('ADMIN'::public.user_role, 'SUPER_ADMIN'::public.user_role) loop
    perform private.company_notify(a.user_id, 'admin_delivery_company_request',
      'Nouvelle entreprise de livraison', trim(p_name) || ' (' || trim(p_city) || ') attend votre validation.',
      jsonb_build_object('company_id', v_id::text));
  end loop;
  return v_id;
end $function$;

create or replace function public.my_delivery_company()
returns table(id uuid, name text, phone text, city text, address text, status text, review_note text, created_at timestamptz)
language plpgsql stable security definer
set search_path to 'pg_catalog', 'public'
as $function$
begin
  perform private.require_active_account();
  return query select c.id, c.name, c.phone, c.city, c.address, c.status, c.review_note, c.created_at
    from public.delivery_companies c where c.owner_id = (select auth.uid());
end $function$;

-- ---------- Chef : ses livreurs ----------
create or replace function public.company_add_courier(p_code text)
returns uuid language plpgsql security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_company uuid := private.my_approved_company(); v_cnt int; v_courier uuid;
begin
  p_code := upper(trim(coalesce(p_code, '')));
  if char_length(p_code) <> 8 then raise exception 'courier_code_invalid'; end if;
  select count(*), min(ur.user_id::text)::uuid into v_cnt, v_courier
    from public.user_roles ur
   where ur.role = 'COURIER'::public.user_role and private.courier_code(ur.user_id) = p_code;
  if v_cnt = 0 then raise exception 'courier_not_found'; end if;
  if v_cnt > 1 then raise exception 'courier_code_ambiguous'; end if;
  insert into public.delivery_company_couriers(company_id, courier_id, status)
  values (v_company, v_courier, 'INVITED')
  on conflict (company_id, courier_id) do update
    set status = case when public.delivery_company_couriers.status = 'ACTIVE' then 'ACTIVE' else 'INVITED' end,
        invited_at = now(), responded_at = null;
  perform private.company_notify(v_courier, 'company_courier_invitation', 'Invitation d''une entreprise de livraison',
    'Une entreprise de livraison vous invite à rejoindre ses livreurs. Ouvrez votre espace livreur pour répondre.',
    jsonb_build_object('company_id', v_company::text));
  return v_courier;
end $function$;

create or replace function public.company_remove_courier(p_courier_id uuid)
returns void language plpgsql security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_company uuid := private.my_approved_company();
begin
  if exists (select 1 from public.company_delivery_orders
              where company_id = v_company and courier_id = p_courier_id
                and status in ('ASSIGNED','ACCEPTED','PICKED_UP')) then
    raise exception 'courier_has_active_orders';
  end if;
  update public.delivery_company_couriers set status = 'REMOVED', responded_at = now()
   where company_id = v_company and courier_id = p_courier_id;
end $function$;

create or replace function public.company_couriers()
returns table(courier_id uuid, name text, phone text, code text, status text, active_orders bigint)
language plpgsql stable security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_company uuid := private.my_approved_company();
begin
  return query
  select dcc.courier_id,
         coalesce(nullif(trim(coalesce(p.display_name, '')), ''), trim(coalesce(p.first_name, '') || ' ' || coalesce(p.last_name, '')), 'Livreur'),
         case when dcc.status = 'ACTIVE' then p.phone else null end,
         private.courier_code(dcc.courier_id), dcc.status,
         (select count(*) from public.company_delivery_orders o
           where o.company_id = v_company and o.courier_id = dcc.courier_id
             and o.status in ('ASSIGNED','ACCEPTED','PICKED_UP'))
    from public.delivery_company_couriers dcc
    join public.profiles p on p.id = dcc.courier_id
   where dcc.company_id = v_company and dcc.status <> 'REMOVED'
   order by dcc.status, dcc.invited_at desc;
end $function$;

-- ---------- Chef : commandes de livraison ----------
create or replace function private.company_order_courier_ok(p_company uuid, p_courier uuid)
returns boolean language sql stable security definer
set search_path to 'pg_catalog', 'public'
as $$ select exists (select 1 from public.delivery_company_couriers
        where company_id = p_company and courier_id = p_courier and status = 'ACTIVE') $$;

create or replace function public.company_create_order(
  p_recipient_name text, p_recipient_phone text,
  p_pickup_address jsonb, p_delivery_address jsonb,
  p_description text default null, p_weight_kg numeric default null,
  p_cash_to_collect numeric default 0, p_agreed_fee numeric default null,
  p_courier_id uuid default null)
returns uuid language plpgsql security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_company uuid := private.my_approved_company(); v_user uuid := (select auth.uid());
        v_id uuid; v_code text;
begin
  if jsonb_typeof(p_pickup_address) <> 'object' or jsonb_typeof(p_delivery_address) <> 'object' then
    raise exception 'invalid_address';
  end if;
  if nullif(trim(coalesce(p_pickup_address->>'address_line', p_pickup_address->>'city', '')), '') is null
     or nullif(trim(coalesce(p_delivery_address->>'address_line', p_delivery_address->>'city', '')), '') is null then
    raise exception 'address_required';
  end if;
  if p_courier_id is not null and not private.company_order_courier_ok(v_company, p_courier_id) then
    raise exception 'courier_not_in_company';
  end if;
  loop
    v_code := 'ENT-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
    exit when not exists (select 1 from public.company_delivery_orders where tracking_code = v_code);
  end loop;
  insert into public.company_delivery_orders(
    company_id, created_by, tracking_code, recipient_name, recipient_phone,
    pickup_address, delivery_address, description, weight_kg, cash_to_collect,
    agreed_fee, fee_set_by, status, courier_id, assigned_at)
  values (v_company, v_user, v_code, trim(p_recipient_name), nullif(trim(p_recipient_phone), ''),
    p_pickup_address, p_delivery_address, nullif(trim(p_description), ''), p_weight_kg,
    coalesce(p_cash_to_collect, 0), p_agreed_fee, case when p_agreed_fee is null then null else v_user end,
    case when p_courier_id is null then 'CREATED' else 'ASSIGNED' end,
    p_courier_id, case when p_courier_id is null then null else now() end)
  returning id into v_id;
  if p_courier_id is not null then
    perform private.company_notify(p_courier_id, 'company_order_assigned', 'Nouvelle course de votre entreprise',
      'Retrait : ' || coalesce(nullif(trim(p_pickup_address->>'address_line'), ''), p_pickup_address->>'city', '?') ||
      ' → Livraison : ' || concat_ws(', ', nullif(trim(p_delivery_address->>'sector'), ''),
        nullif(trim(p_delivery_address->>'city'), ''), nullif(trim(p_delivery_address->>'address_line'), '')),
      jsonb_build_object('order_id', v_id::text));
  end if;
  return v_id;
end $function$;

create or replace function public.company_assign_order(p_order_id uuid, p_courier_id uuid)
returns void language plpgsql security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_company uuid := private.my_approved_company(); o public.company_delivery_orders;
begin
  select * into o from public.company_delivery_orders where id = p_order_id and company_id = v_company for update;
  if o.id is null then raise exception 'order_not_found'; end if;
  if o.status not in ('CREATED','ASSIGNED') then raise exception 'order_not_assignable'; end if;
  if not private.company_order_courier_ok(v_company, p_courier_id) then raise exception 'courier_not_in_company'; end if;
  update public.company_delivery_orders
     set courier_id = p_courier_id, status = 'ASSIGNED', assigned_at = now(), updated_at = now()
   where id = p_order_id;
  perform private.company_notify(p_courier_id, 'company_order_assigned', 'Nouvelle course de votre entreprise',
    'Retrait : ' || coalesce(nullif(trim(o.pickup_address->>'address_line'), ''), o.pickup_address->>'city', '?') ||
    ' → Livraison : ' || concat_ws(', ', nullif(trim(o.delivery_address->>'sector'), ''),
      nullif(trim(o.delivery_address->>'city'), ''), nullif(trim(o.delivery_address->>'address_line'), '')),
    jsonb_build_object('order_id', p_order_id::text));
end $function$;

create or replace function public.company_set_order_fee(p_order_id uuid, p_fee numeric)
returns void language plpgsql security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_company uuid := private.my_approved_company();
begin
  if p_fee is null or p_fee < 0 then raise exception 'invalid_fee'; end if;
  update public.company_delivery_orders
     set agreed_fee = p_fee, fee_set_by = (select auth.uid()), updated_at = now()
   where id = p_order_id and company_id = v_company and status in ('CREATED','ASSIGNED','ACCEPTED');
  if not found then raise exception 'order_not_editable'; end if;
end $function$;

create or replace function public.company_cancel_order(p_order_id uuid)
returns void language plpgsql security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_company uuid := private.my_approved_company();
begin
  update public.company_delivery_orders set status = 'CANCELLED', updated_at = now()
   where id = p_order_id and company_id = v_company and status in ('CREATED','ASSIGNED','ACCEPTED');
  if not found then raise exception 'order_not_cancellable'; end if;
end $function$;

create or replace function public.company_orders()
returns table(id uuid, tracking_code text, status text, recipient_name text, recipient_phone text,
  pickup_address jsonb, delivery_address jsonb, description text, weight_kg numeric,
  cash_to_collect numeric, agreed_fee numeric, courier_id uuid, courier_name text,
  created_at timestamptz, delivered_at timestamptz)
language plpgsql stable security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_company uuid := private.my_approved_company();
begin
  return query
  select o.id, o.tracking_code, o.status, o.recipient_name, o.recipient_phone,
         o.pickup_address, o.delivery_address, o.description, o.weight_kg,
         o.cash_to_collect, o.agreed_fee, o.courier_id,
         coalesce(nullif(trim(coalesce(p.display_name, '')), ''), nullif(trim(coalesce(p.first_name, '') || ' ' || coalesce(p.last_name, '')), '')),
         o.created_at, o.delivered_at
    from public.company_delivery_orders o
    left join public.profiles p on p.id = o.courier_id
   where o.company_id = v_company
   order by o.created_at desc limit 200;
end $function$;

-- ---------- Livreur : invitations et courses de l'entreprise ----------
create or replace function public.courier_my_code()
returns text language plpgsql stable security definer
set search_path to 'pg_catalog', 'public'
as $function$
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then raise exception 'courier_role_required' using errcode = '42501'; end if;
  return private.courier_code((select auth.uid()));
end $function$;

create or replace function public.courier_company_invitations()
returns table(company_id uuid, company_name text, city text, status text)
language plpgsql stable security definer
set search_path to 'pg_catalog', 'public'
as $function$
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then raise exception 'courier_role_required' using errcode = '42501'; end if;
  return query
  select c.id, c.name, c.city, dcc.status
    from public.delivery_company_couriers dcc
    join public.delivery_companies c on c.id = dcc.company_id and c.status = 'APPROVED'
   where dcc.courier_id = (select auth.uid()) and dcc.status in ('INVITED','ACTIVE')
   order by dcc.status desc, dcc.invited_at desc;
end $function$;

create or replace function public.courier_answer_company_invitation(p_company_id uuid, p_accept boolean)
returns void language plpgsql security definer
set search_path to 'pg_catalog', 'public'
as $function$
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then raise exception 'courier_role_required' using errcode = '42501'; end if;
  update public.delivery_company_couriers
     set status = case when p_accept then 'ACTIVE' else 'REFUSED' end, responded_at = now()
   where company_id = p_company_id and courier_id = (select auth.uid()) and status = 'INVITED';
  if not found then raise exception 'invitation_not_found'; end if;
end $function$;

create or replace function public.courier_company_orders()
returns table(id uuid, company_name text, tracking_code text, status text, recipient_name text,
  recipient_phone text, pickup_address jsonb, delivery_address jsonb, description text,
  cash_to_collect numeric, agreed_fee numeric, assigned_at timestamptz)
language plpgsql stable security definer
set search_path to 'pg_catalog', 'public'
as $function$
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then raise exception 'courier_role_required' using errcode = '42501'; end if;
  return query
  select o.id, c.name, o.tracking_code, o.status, o.recipient_name, o.recipient_phone,
         o.pickup_address, o.delivery_address, o.description, o.cash_to_collect, o.agreed_fee, o.assigned_at
    from public.company_delivery_orders o
    join public.delivery_companies c on c.id = o.company_id
   where o.courier_id = (select auth.uid()) and o.status in ('ASSIGNED','ACCEPTED','PICKED_UP')
   order by o.assigned_at desc;
end $function$;

create or replace function public.courier_company_order_step(p_order_id uuid, p_step text)
returns text language plpgsql security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare o public.company_delivery_orders; v_new text; v_owner uuid;
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then raise exception 'courier_role_required' using errcode = '42501'; end if;
  select * into o from public.company_delivery_orders
   where id = p_order_id and courier_id = (select auth.uid()) for update;
  if o.id is null then raise exception 'order_not_found'; end if;
  if p_step = 'accept' and o.status = 'ASSIGNED' then
    v_new := 'ACCEPTED';
    update public.company_delivery_orders set status = v_new, accepted_at = now(), updated_at = now() where id = o.id;
  elsif p_step = 'pickup' and o.status = 'ACCEPTED' then
    v_new := 'PICKED_UP';
    update public.company_delivery_orders set status = v_new, picked_up_at = now(), updated_at = now() where id = o.id;
  elsif p_step = 'deliver' and o.status = 'PICKED_UP' then
    v_new := 'DELIVERED';
    update public.company_delivery_orders set status = v_new, delivered_at = now(), updated_at = now() where id = o.id;
  else
    raise exception 'invalid_step';
  end if;
  select owner_id into v_owner from public.delivery_companies where id = o.company_id;
  perform private.company_notify(v_owner, 'company_order_update', 'Course ' || o.tracking_code,
    case v_new when 'ACCEPTED' then 'Le livreur a accepté la course.'
               when 'PICKED_UP' then 'Le colis a été récupéré.'
               else 'Le colis a été livré.' end,
    jsonb_build_object('order_id', o.id::text, 'status', v_new));
  return v_new;
end $function$;

create or replace function public.courier_set_company_order_fee(p_order_id uuid, p_fee numeric)
returns void language plpgsql security definer
set search_path to 'pg_catalog', 'public'
as $function$
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then raise exception 'courier_role_required' using errcode = '42501'; end if;
  if p_fee is null or p_fee < 0 then raise exception 'invalid_fee'; end if;
  update public.company_delivery_orders
     set agreed_fee = p_fee, fee_set_by = (select auth.uid()), updated_at = now()
   where id = p_order_id and courier_id = (select auth.uid()) and status in ('ASSIGNED','ACCEPTED');
  if not found then raise exception 'order_not_editable'; end if;
end $function$;

-- ---------- Administrateur : validation ----------
create or replace function public.admin_delivery_companies(p_status text default null)
returns table(id uuid, name text, phone text, city text, address text, rccm text, ifu text,
  status text, review_note text, created_at timestamptz, couriers bigint)
language plpgsql stable security definer
set search_path to 'pg_catalog', 'public'
as $function$
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required' using errcode = '42501'; end if;
  return query
  select c.id, c.name, c.phone, c.city, c.address, c.rccm, c.ifu, c.status, c.review_note, c.created_at,
         (select count(*) from public.delivery_company_couriers d where d.company_id = c.id and d.status = 'ACTIVE')
    from public.delivery_companies c
   where p_status is null or c.status = p_status
   order by (c.status = 'PENDING') desc, c.created_at desc limit 200;
end $function$;

create or replace function public.admin_review_delivery_company(p_company_id uuid, p_decision text, p_note text default null)
returns void language plpgsql security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare c public.delivery_companies; v_status text;
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required' using errcode = '42501'; end if;
  v_status := case upper(coalesce(p_decision, ''))
    when 'APPROVE' then 'APPROVED' when 'REJECT' then 'REJECTED' when 'SUSPEND' then 'SUSPENDED'
    else null end;
  if v_status is null then raise exception 'invalid_decision'; end if;
  update public.delivery_companies
     set status = v_status, review_note = nullif(trim(p_note), ''), reviewed_by = (select auth.uid()),
         reviewed_at = now(), updated_at = now()
   where id = p_company_id returning * into c;
  if c.id is null then raise exception 'company_not_found'; end if;
  if v_status = 'APPROVED' then
    insert into public.user_roles(user_id, role) values (c.owner_id, 'DELIVERY_CHIEF'::public.user_role) on conflict do nothing;
  else
    delete from public.user_roles where user_id = c.owner_id and role = 'DELIVERY_CHIEF'::public.user_role;
  end if;
  perform private.company_notify(c.owner_id, 'company_review', 'Votre entreprise de livraison',
    case v_status when 'APPROVED' then 'Votre entreprise est validée : vous pouvez ajouter vos livreurs et créer des commandes.'
                  when 'REJECTED' then 'Votre demande a été refusée.' || coalesce(' Motif : ' || nullif(trim(p_note), ''), '')
                  else 'Votre entreprise est suspendue.' || coalesce(' Motif : ' || nullif(trim(p_note), ''), '') end,
    jsonb_build_object('company_id', c.id::text, 'status', v_status));
end $function$;

-- ---------- Droits ----------
do $g$
declare f text;
begin
  foreach f in array array[
    'delivery_company_register(text,text,text,text,text,text)',
    'my_delivery_company()',
    'company_add_courier(text)', 'company_remove_courier(uuid)', 'company_couriers()',
    'company_create_order(text,text,jsonb,jsonb,text,numeric,numeric,numeric,uuid)',
    'company_assign_order(uuid,uuid)', 'company_set_order_fee(uuid,numeric)',
    'company_cancel_order(uuid)', 'company_orders()',
    'courier_my_code()', 'courier_company_invitations()',
    'courier_answer_company_invitation(uuid,boolean)', 'courier_company_orders()',
    'courier_company_order_step(uuid,text)', 'courier_set_company_order_fee(uuid,numeric)',
    'admin_delivery_companies(text)', 'admin_review_delivery_company(uuid,text,text)']
  loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $g$;
revoke all on function private.courier_code(uuid), private.my_approved_company(),
  private.company_notify(uuid,text,text,text,jsonb), private.company_order_courier_ok(uuid,uuid)
  from public, anon, authenticated;
