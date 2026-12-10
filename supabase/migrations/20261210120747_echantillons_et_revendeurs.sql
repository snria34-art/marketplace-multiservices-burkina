-- Échantillons (demande d'un échantillon à un vendeur) et sélection de revendeur (marge personnelle).
-- Tout passe par des fonctions : aucune lecture directe des tables, aucun numéro de téléphone échangé.
insert into public.feature_flags(key, enabled) values ('samples', false), ('resellers', false)
on conflict (key) do nothing;

create table if not exists public.product_samples (
  product_id uuid primary key references public.products(id) on delete cascade,
  price numeric not null check (price >= 0),
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create table if not exists public.sample_requests (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  buyer_id uuid not null references auth.users(id) on delete cascade,
  note text check (note is null or char_length(note) <= 300),
  status text not null default 'REQUESTED' check (status in ('REQUESTED','ACCEPTED','REJECTED','SENT','CANCELLED')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (product_id, buyer_id)
);
create index if not exists sample_requests_buyer_idx on public.sample_requests(buyer_id);
create table if not exists public.reseller_picks (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete cascade,
  margin numeric not null check (margin >= 0),
  created_at timestamptz not null default now(),
  unique (user_id, product_id)
);
create index if not exists reseller_picks_product_idx on public.reseller_picks(product_id);
alter table public.product_samples enable row level security;
alter table public.sample_requests enable row level security;
alter table public.reseller_picks enable row level security;
revoke all on public.product_samples, public.sample_requests, public.reseller_picks from anon, authenticated;

create or replace function private.flag_on(p_key text)
returns boolean language sql stable security definer set search_path = pg_catalog, public
as $$ select coalesce((select enabled from public.feature_flags where key = p_key), false) $$;
revoke all on function private.flag_on(text) from public, anon, authenticated;

create or replace function public.seller_set_sample(p_product_id uuid, p_price numeric, p_active boolean)
returns void language plpgsql security definer set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not exists (select 1 from public.products p where p.id = p_product_id and coalesce(private.is_my_shop(p.shop_id), false)) then
    raise exception 'not_your_product';
  end if;
  if p_price is null or p_price < 0 then raise exception 'price_invalid'; end if;
  insert into public.product_samples(product_id, price, active) values (p_product_id, p_price, coalesce(p_active, true))
  on conflict (product_id) do update set price = excluded.price, active = excluded.active;
end; $$;

create or replace function public.product_sample_info(p_product_id uuid)
returns jsonb language sql stable security definer set search_path = pg_catalog, public
as $$
  select case when private.flag_on('samples') then
    (select jsonb_build_object('price', s.price) from public.product_samples s
       join public.products p on p.id = s.product_id
       join public.shops sh on sh.id = p.shop_id
      where s.product_id = p_product_id and s.active and p.status = 'ACTIVE'::public.product_status
        and sh.status = 'ACTIVE'::public.shop_status) end;
$$;

create or replace function public.request_sample(p_product_id uuid, p_note text)
returns uuid language plpgsql security definer set search_path = pg_catalog, public
as $$
declare v_user uuid := (select auth.uid()); v_id uuid; v_seller uuid; v_name text;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated'; end if;
  if not private.flag_on('samples') then raise exception 'feature_disabled'; end if;
  if public.product_sample_info(p_product_id) is null then raise exception 'sample_unavailable'; end if;
  select s.user_id, p.name into v_seller, v_name from public.products p
    join public.shops sh on sh.id = p.shop_id join public.sellers s on s.id = sh.seller_id where p.id = p_product_id;
  if v_seller = v_user then raise exception 'own_product'; end if;
  begin
    insert into public.sample_requests(product_id, buyer_id, note) values (p_product_id, v_user, nullif(btrim(p_note), ''))
    returning id into v_id;
  exception when unique_violation then raise exception 'sample_already_requested';
  end;
  insert into public.notifications(user_id, type, title, body, data)
  values (v_seller, 'sample_request', 'Demande d’échantillon', 'Un acheteur demande un échantillon : ' || v_name,
          jsonb_build_object('sample_request_id', v_id));
  return v_id;
end; $$;

create or replace function public.my_sample_requests()
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  return coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'product_id', r.product_id, 'product_name', p.name,
      'shop_name', sh.name, 'price', ps.price, 'status', r.status, 'created_at', r.created_at) order by r.created_at desc)
    from public.sample_requests r join public.products p on p.id = r.product_id join public.shops sh on sh.id = p.shop_id
    left join public.product_samples ps on ps.product_id = r.product_id
    where r.buyer_id = (select auth.uid())), '[]'::jsonb);
end; $$;

create or replace function public.seller_sample_requests()
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  return coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'product_name', p.name, 'price', ps.price,
      'note', r.note, 'status', r.status, 'buyer_label', 'Acheteur ' || upper(left(r.buyer_id::text, 4)), 'created_at', r.created_at)
      order by (r.status = 'REQUESTED') desc, r.created_at desc)
    from public.sample_requests r join public.products p on p.id = r.product_id
    left join public.product_samples ps on ps.product_id = r.product_id
    where coalesce(private.is_my_shop(p.shop_id), false)), '[]'::jsonb);
end; $$;

create or replace function public.seller_answer_sample(p_id uuid, p_status text)
returns void language plpgsql security definer set search_path = pg_catalog, public
as $$
declare v_buyer uuid; v_name text; v_title text;
begin
  perform private.require_active_account();
  if p_status not in ('ACCEPTED','REJECTED','SENT') then raise exception 'status_invalid'; end if;
  select r.buyer_id, p.name into v_buyer, v_name from public.sample_requests r join public.products p on p.id = r.product_id
   where r.id = p_id and coalesce(private.is_my_shop(p.shop_id), false) and r.status in ('REQUESTED','ACCEPTED');
  if v_buyer is null then raise exception 'request_not_found'; end if;
  update public.sample_requests set status = p_status, updated_at = now() where id = p_id;
  v_title := case p_status when 'ACCEPTED' then 'Échantillon accepté : écrivez à la boutique dans l’application pour convenir de la remise'
    when 'REJECTED' then 'Échantillon refusé' else 'Échantillon remis' end;
  insert into public.notifications(user_id, type, title, body, data)
  values (v_buyer, 'sample_update', v_title, v_name, jsonb_build_object('sample_request_id', p_id));
end; $$;

create or replace function public.cancel_sample_request(p_id uuid)
returns void language plpgsql security definer set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  update public.sample_requests set status = 'CANCELLED', updated_at = now()
   where id = p_id and buyer_id = (select auth.uid()) and status in ('REQUESTED','ACCEPTED');
  if not found then raise exception 'request_not_found'; end if;
end; $$;

create or replace function public.reseller_save_pick(p_product_id uuid, p_margin numeric)
returns void language plpgsql security definer set search_path = pg_catalog, public
as $$
declare v_user uuid := (select auth.uid());
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated'; end if;
  if not private.flag_on('resellers') then raise exception 'feature_disabled'; end if;
  if p_margin is null or p_margin < 0 then raise exception 'margin_invalid'; end if;
  if not exists (select 1 from public.products p join public.shops sh on sh.id = p.shop_id
                  where p.id = p_product_id and p.status = 'ACTIVE'::public.product_status
                    and sh.status = 'ACTIVE'::public.shop_status and not coalesce(private.is_my_shop(p.shop_id), false)) then
    raise exception 'product_not_available';
  end if;
  insert into public.reseller_picks(user_id, product_id, margin) values (v_user, p_product_id, p_margin)
  on conflict (user_id, product_id) do update set margin = excluded.margin;
end; $$;

create or replace function public.reseller_remove_pick(p_product_id uuid)
returns void language plpgsql security definer set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  delete from public.reseller_picks where user_id = (select auth.uid()) and product_id = p_product_id;
end; $$;

create or replace function public.my_reseller_picks()
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  return coalesce((select jsonb_agg(jsonb_build_object('product_id', p.id, 'name', p.name, 'shop_name', sh.name,
      'wholesale_price', p.price, 'min_order_qty', p.min_order_qty, 'margin', k.margin, 'resale_price', p.price + k.margin,
      'available', p.status = 'ACTIVE'::public.product_status) order by k.created_at desc)
    from public.reseller_picks k join public.products p on p.id = k.product_id join public.shops sh on sh.id = p.shop_id
    where k.user_id = (select auth.uid())), '[]'::jsonb);
end; $$;

revoke all on function public.seller_set_sample(uuid, numeric, boolean), public.product_sample_info(uuid),
  public.request_sample(uuid, text), public.my_sample_requests(), public.seller_sample_requests(),
  public.seller_answer_sample(uuid, text), public.cancel_sample_request(uuid),
  public.reseller_save_pick(uuid, numeric), public.reseller_remove_pick(uuid), public.my_reseller_picks()
  from public, anon;
grant execute on function public.seller_set_sample(uuid, numeric, boolean), public.product_sample_info(uuid),
  public.request_sample(uuid, text), public.my_sample_requests(), public.seller_sample_requests(),
  public.seller_answer_sample(uuid, text), public.cancel_sample_request(uuid),
  public.reseller_save_pick(uuid, numeric), public.reseller_remove_pick(uuid), public.my_reseller_picks()
  to authenticated;
