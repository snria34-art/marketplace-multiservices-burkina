-- Croissance de la plateforme :
--  1. Communauté WhatsApp : liens officiels (chaîne, groupe, support, réseaux)
--     réglés par l'admin ; WhatsApp de chaque boutique réglé par le vendeur.
--  2. Bannières d'accueil (publicité de la plateforme), gérées par l'admin.
--  3. Annonces : l'admin écrit à tous (ou clients / vendeurs) ; le vendeur
--     écrit à ses abonnés (« Nouveautés de la boutique »).
--  4. Publicité vendeur : produits sponsorisés sur l'accueil, validés par
--     l'admin, avec affichages et clics comptés.
--  5. Caisse : entrées / sorties d'argent (dépense, apport, retrait),
--     prises en compte dans l'argent attendu à la clôture.

-- ---------------------------------------------------------------- 1. WhatsApp
alter table public.shops add column if not exists whatsapp_phone text;
alter table public.shops add column if not exists whatsapp_channel_url text;

create or replace function private.valid_social_url(p_url text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select p_url is null or p_url ~ '^https://(whatsapp\.com/channel/|chat\.whatsapp\.com/|wa\.me/|(www\.|m\.)?facebook\.com/|(www\.)?tiktok\.com/|(www\.)?instagram\.com/|t\.me/)[A-Za-z0-9_@./?=&%-]+$';
$$;

create or replace function public.community_links()
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce((select value from public.platform_settings where key = 'community_links'), '{}'::jsonb);
$$;
revoke all on function public.community_links() from public;
grant execute on function public.community_links() to anon, authenticated;

create or replace function public.admin_set_community_links(p_links jsonb)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  k text;
  v_clean jsonb := '{}'::jsonb;
  v_url text;
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  if p_links is null or jsonb_typeof(p_links) <> 'object' then raise exception 'invalid_links'; end if;
  foreach k in array array['whatsapp_channel', 'whatsapp_group', 'whatsapp_support', 'facebook', 'tiktok', 'instagram', 'telegram'] loop
    v_url := nullif(trim(coalesce(p_links ->> k, '')), '');
    if v_url is not null then
      if not private.valid_social_url(v_url) then raise exception 'invalid_url: %', k; end if;
      v_clean := v_clean || jsonb_build_object(k, v_url);
    end if;
  end loop;
  insert into public.platform_settings(key, value, updated_by, updated_at)
  values ('community_links', v_clean, (select auth.uid()), now())
  on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
end;
$$;
revoke all on function public.admin_set_community_links(jsonb) from public, anon;
grant execute on function public.admin_set_community_links(jsonb) to authenticated;

create or replace function public.seller_set_shop_whatsapp(p_shop_id uuid, p_phone text, p_channel_url text)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_phone text := nullif(regexp_replace(coalesce(p_phone, ''), '[^0-9+]', '', 'g'), '');
  v_url text := nullif(trim(coalesce(p_channel_url, '')), '');
begin
  perform private.require_active_account();
  if not coalesce(private.is_my_shop(p_shop_id), false) then raise exception 'not_allowed' using errcode = '42501'; end if;
  if v_phone is not null and v_phone !~ '^\+?[0-9]{8,15}$' then raise exception 'invalid_phone'; end if;
  if v_url is not null and not private.valid_social_url(v_url) then raise exception 'invalid_url'; end if;
  update public.shops set whatsapp_phone = v_phone, whatsapp_channel_url = v_url, updated_at = now()
   where id = p_shop_id;
end;
$$;
revoke all on function public.seller_set_shop_whatsapp(uuid, text, text) from public, anon;
grant execute on function public.seller_set_shop_whatsapp(uuid, text, text) to authenticated;

-- Contact WhatsApp public d'une boutique active (fiche produit).
create or replace function public.shop_whatsapp(p_shop_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select jsonb_build_object('phone', s.whatsapp_phone, 'channel_url', s.whatsapp_channel_url)
  from public.shops s
  where s.id = p_shop_id and s.status = 'ACTIVE'::public.shop_status
    and (s.whatsapp_phone is not null or s.whatsapp_channel_url is not null);
$$;
revoke all on function public.shop_whatsapp(uuid) from public;
grant execute on function public.shop_whatsapp(uuid) to anon, authenticated;

-- ---------------------------------------------------------------- 2. Bannières
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('marketing-media', 'marketing-media', true, 3145728, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update set public = true, file_size_limit = 3145728,
  allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp'];

drop policy if exists marketing_media_admin_write on storage.objects;
create policy marketing_media_admin_write on storage.objects
  for insert to authenticated
  with check (bucket_id = 'marketing-media' and coalesce(private.is_admin(), false));
drop policy if exists marketing_media_admin_update on storage.objects;
create policy marketing_media_admin_update on storage.objects
  for update to authenticated
  using (bucket_id = 'marketing-media' and coalesce(private.is_admin(), false))
  with check (bucket_id = 'marketing-media' and coalesce(private.is_admin(), false));
drop policy if exists marketing_media_admin_delete on storage.objects;
create policy marketing_media_admin_delete on storage.objects
  for delete to authenticated
  using (bucket_id = 'marketing-media' and coalesce(private.is_admin(), false));
drop policy if exists marketing_media_public_read on storage.objects;
create policy marketing_media_public_read on storage.objects
  for select to anon, authenticated using (bucket_id = 'marketing-media');

create table if not exists public.home_banners (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(title) between 2 and 60),
  subtitle text check (subtitle is null or length(subtitle) <= 120),
  image_url text,
  link_route text check (link_route is null or link_route ~ '^/[A-Za-z0-9/_?=&-]*$'),
  color text not null default '#E5322D' check (color ~ '^#[0-9A-Fa-f]{6}$'),
  starts_at timestamptz not null default now(),
  ends_at timestamptz,
  active boolean not null default true,
  sort_order integer not null default 0,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists home_banners_created_by_idx on public.home_banners(created_by);
alter table public.home_banners enable row level security;
revoke all on public.home_banners from anon, authenticated;

create or replace function public.home_banners()
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', id, 'title', title, 'subtitle', subtitle, 'image_url', image_url,
    'link_route', link_route, 'color', color) order by sort_order, created_at desc), '[]'::jsonb)
  from public.home_banners
  where active and starts_at <= now() and (ends_at is null or ends_at > now());
$$;
revoke all on function public.home_banners() from public;
grant execute on function public.home_banners() to anon, authenticated;

create or replace function public.admin_banners()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(to_jsonb(b) order by b.active desc, b.sort_order, b.created_at desc)
                   from public.home_banners b), '[]'::jsonb);
end;
$$;
revoke all on function public.admin_banners() from public, anon;
grant execute on function public.admin_banners() to authenticated;

create or replace function public.admin_save_banner(
  p_title text, p_subtitle text, p_image_url text, p_link_route text, p_color text,
  p_days integer default null, p_banner_id uuid default null, p_active boolean default true
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_id uuid;
  v_image text := nullif(trim(coalesce(p_image_url, '')), '');
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  if v_image is not null and v_image !~ '^https://[a-z0-9]+\.supabase\.co/storage/v1/object/public/marketing-media/' then
    raise exception 'invalid_image_url';
  end if;
  if p_days is not null and p_days not between 1 and 365 then raise exception 'invalid_days'; end if;
  if p_banner_id is null then
    insert into public.home_banners(title, subtitle, image_url, link_route, color, ends_at, active, created_by)
    values (trim(p_title), nullif(trim(coalesce(p_subtitle, '')), ''), v_image,
            nullif(trim(coalesce(p_link_route, '')), ''), coalesce(nullif(trim(p_color), ''), '#E5322D'),
            case when p_days is null then null else now() + make_interval(days => p_days) end,
            coalesce(p_active, true), (select auth.uid()))
    returning id into v_id;
  else
    update public.home_banners set title = trim(p_title), subtitle = nullif(trim(coalesce(p_subtitle, '')), ''),
      image_url = v_image, link_route = nullif(trim(coalesce(p_link_route, '')), ''),
      color = coalesce(nullif(trim(p_color), ''), '#E5322D'),
      ends_at = case when p_days is null then ends_at else now() + make_interval(days => p_days) end,
      active = coalesce(p_active, true)
    where id = p_banner_id returning id into v_id;
    if v_id is null then raise exception 'banner_not_found'; end if;
  end if;
  return v_id;
end;
$$;
revoke all on function public.admin_save_banner(text, text, text, text, text, integer, uuid, boolean) from public, anon;
grant execute on function public.admin_save_banner(text, text, text, text, text, integer, uuid, boolean) to authenticated;

-- ---------------------------------------------------------------- 3. Annonces
create table if not exists public.announcements (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  body text not null,
  audience text not null check (audience in ('ALL', 'CUSTOMERS', 'SELLERS')),
  link_route text,
  recipients integer not null default 0,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists announcements_created_by_idx on public.announcements(created_by);
alter table public.announcements enable row level security;
revoke all on public.announcements from anon, authenticated;

create or replace function public.admin_broadcast(p_title text, p_body text, p_audience text, p_link_route text default null)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_audience text := upper(trim(coalesce(p_audience, 'ALL')));
  v_link text := nullif(trim(coalesce(p_link_route, '')), '');
  v_id uuid;
  v_count integer;
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  if length(trim(coalesce(p_title, ''))) not between 3 and 80 then raise exception 'invalid_title'; end if;
  if length(trim(coalesce(p_body, ''))) not between 3 and 500 then raise exception 'invalid_body'; end if;
  if v_audience not in ('ALL', 'CUSTOMERS', 'SELLERS') then raise exception 'invalid_audience'; end if;
  if v_link is not null and v_link !~ '^/[A-Za-z0-9/_?=&-]*$' then raise exception 'invalid_link'; end if;
  if exists (select 1 from public.announcements where created_at > now() - interval '10 minutes') then
    raise exception 'broadcast_too_frequent';
  end if;
  insert into public.announcements(title, body, audience, link_route, created_by)
  values (trim(p_title), trim(p_body), v_audience, v_link, (select auth.uid())) returning id into v_id;
  insert into public.notifications(user_id, type, title, body, data)
  select p.id, 'announcement', trim(p_title), trim(p_body),
         jsonb_build_object('announcement_id', v_id, 'link', v_link)
  from public.profiles p
  where p.status = 'ACTIVE'::public.account_status
    and (v_audience = 'ALL'
         or (v_audience = 'SELLERS' and exists (select 1 from public.sellers se where se.user_id = p.id))
         or (v_audience = 'CUSTOMERS' and not exists (select 1 from public.sellers se where se.user_id = p.id)));
  get diagnostics v_count = row_count;
  update public.announcements set recipients = v_count where id = v_id;
  return v_count;
end;
$$;
revoke all on function public.admin_broadcast(text, text, text, text) from public, anon;
grant execute on function public.admin_broadcast(text, text, text, text) to authenticated;

create or replace function public.admin_announcements()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(to_jsonb(a) order by a.created_at desc)
                   from (select * from public.announcements order by created_at desc limit 50) a), '[]'::jsonb);
end;
$$;
revoke all on function public.admin_announcements() from public, anon;
grant execute on function public.admin_announcements() to authenticated;

-- Annonces des boutiques à leurs abonnés.
create table if not exists public.shop_posts (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  title text not null check (length(title) between 3 and 80),
  body text not null check (length(body) between 3 and 500),
  product_id uuid references public.products(id) on delete set null,
  recipients integer not null default 0,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists shop_posts_shop_idx on public.shop_posts(shop_id, created_at desc);
create index if not exists shop_posts_product_idx on public.shop_posts(product_id);
create index if not exists shop_posts_created_by_idx on public.shop_posts(created_by);
alter table public.shop_posts enable row level security;
revoke all on public.shop_posts from anon, authenticated;

create or replace function public.seller_post_to_followers(p_shop_id uuid, p_title text, p_body text, p_product_id uuid default null)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_id uuid;
  v_count integer;
  v_shop text;
begin
  perform private.require_active_account();
  if not coalesce(private.is_my_shop(p_shop_id), false) then raise exception 'not_allowed' using errcode = '42501'; end if;
  if length(trim(coalesce(p_title, ''))) not between 3 and 80 then raise exception 'invalid_title'; end if;
  if length(trim(coalesce(p_body, ''))) not between 3 and 500 then raise exception 'invalid_body'; end if;
  if p_product_id is not null and not exists (select 1 from public.products where id = p_product_id and shop_id = p_shop_id) then
    raise exception 'product_not_in_shop';
  end if;
  if (select count(*) from public.shop_posts where shop_id = p_shop_id and created_at > now() - interval '1 day') >= 3 then
    raise exception 'too_many_posts';
  end if;
  select name into v_shop from public.shops where id = p_shop_id;
  insert into public.shop_posts(shop_id, title, body, product_id, created_by)
  values (p_shop_id, trim(p_title), trim(p_body), p_product_id, (select auth.uid())) returning id into v_id;
  -- Abonnés qui acceptent les messages promotionnels.
  insert into public.notifications(user_id, type, title, body, data)
  select f.user_id, 'shop_post', v_shop || ' : ' || trim(p_title), trim(p_body),
         jsonb_build_object('shop_id', p_shop_id, 'post_id', v_id, 'product_id', p_product_id)
  from public.shop_followers f
  left join public.notification_preferences np on np.user_id = f.user_id
  where f.shop_id = p_shop_id and coalesce(np.promotions, true);
  get diagnostics v_count = row_count;
  update public.shop_posts set recipients = v_count where id = v_id;
  return v_count;
end;
$$;
revoke all on function public.seller_post_to_followers(uuid, text, text, uuid) from public, anon;
grant execute on function public.seller_post_to_followers(uuid, text, text, uuid) to authenticated;

create or replace function public.seller_shop_posts(p_shop_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not coalesce(private.is_my_shop(p_shop_id), false) then raise exception 'not_allowed' using errcode = '42501'; end if;
  return jsonb_build_object(
    'followers', (select count(*) from public.shop_followers where shop_id = p_shop_id),
    'posts', coalesce((select jsonb_agg(to_jsonb(p) order by p.created_at desc)
                       from (select * from public.shop_posts where shop_id = p_shop_id order by created_at desc limit 30) p), '[]'::jsonb));
end;
$$;
revoke all on function public.seller_shop_posts(uuid) from public, anon;
grant execute on function public.seller_shop_posts(uuid) to authenticated;

-- ---------------------------------------------------------------- 4. Publicité vendeur
create table if not exists public.ad_campaigns (
  id uuid primary key default gen_random_uuid(),
  seller_id uuid not null references public.sellers(id) on delete cascade,
  shop_id uuid not null references public.shops(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete cascade,
  placement text not null default 'HOME' check (placement in ('HOME')),
  days integer not null check (days between 1 and 60),
  daily_price numeric not null check (daily_price >= 0),
  total_price numeric not null check (total_price >= 0),
  status text not null default 'PENDING' check (status in ('PENDING', 'ACTIVE', 'REJECTED', 'ENDED', 'CANCELLED')),
  paid boolean not null default false,
  starts_at timestamptz,
  ends_at timestamptz,
  impressions integer not null default 0,
  clicks integer not null default 0,
  admin_note text,
  created_by uuid references auth.users(id) on delete set null,
  reviewed_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists ad_campaigns_active_idx on public.ad_campaigns(status, ends_at);
create index if not exists ad_campaigns_seller_idx on public.ad_campaigns(seller_id);
create index if not exists ad_campaigns_shop_idx on public.ad_campaigns(shop_id);
create index if not exists ad_campaigns_product_idx on public.ad_campaigns(product_id);
create index if not exists ad_campaigns_created_by_idx on public.ad_campaigns(created_by);
create index if not exists ad_campaigns_reviewed_by_idx on public.ad_campaigns(reviewed_by);
alter table public.ad_campaigns enable row level security;
revoke all on public.ad_campaigns from anon, authenticated;

create or replace function public.ad_daily_price()
returns numeric
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce((select (value ->> 'daily_price')::numeric from public.platform_settings where key = 'ads'), 500);
$$;
revoke all on function public.ad_daily_price() from public;
grant execute on function public.ad_daily_price() to anon, authenticated;

create or replace function public.admin_set_ad_price(p_daily_price numeric)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  if p_daily_price is null or p_daily_price < 0 or p_daily_price > 1000000 then raise exception 'invalid_price'; end if;
  insert into public.platform_settings(key, value, updated_by, updated_at)
  values ('ads', jsonb_build_object('daily_price', p_daily_price), (select auth.uid()), now())
  on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
end;
$$;
revoke all on function public.admin_set_ad_price(numeric) from public, anon;
grant execute on function public.admin_set_ad_price(numeric) to authenticated;

create or replace function public.seller_request_ad(p_product_id uuid, p_days integer)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_product record;
  v_price numeric := public.ad_daily_price();
  v_id uuid;
  v_admin uuid;
begin
  perform private.require_active_account();
  if p_days is null or p_days not between 1 and 60 then raise exception 'invalid_days'; end if;
  select p.id, p.name, p.shop_id, sh.seller_id into v_product
  from public.products p join public.shops sh on sh.id = p.shop_id
  where p.id = p_product_id and p.status = 'ACTIVE'::public.product_status;
  if not found or not coalesce(private.is_my_shop(v_product.shop_id), false) then
    raise exception 'product_not_allowed';
  end if;
  if exists (select 1 from public.ad_campaigns where product_id = p_product_id and status in ('PENDING', 'ACTIVE')
             and (ends_at is null or ends_at > now())) then
    raise exception 'ad_already_running';
  end if;
  insert into public.ad_campaigns(seller_id, shop_id, product_id, days, daily_price, total_price, created_by)
  values (v_product.seller_id, v_product.shop_id, p_product_id, p_days, v_price, v_price * p_days, (select auth.uid()))
  returning id into v_id;
  for v_admin in select au.user_id from public.admin_users au where au.active loop
    insert into public.notifications(user_id, type, title, body, data)
    values (v_admin, 'ad_requested', 'Nouvelle demande de publicité',
            v_product.name || ' · ' || p_days || ' jour(s)', jsonb_build_object('campaign_id', v_id));
  end loop;
  return v_id;
end;
$$;
revoke all on function public.seller_request_ad(uuid, integer) from public, anon;
grant execute on function public.seller_request_ad(uuid, integer) to authenticated;

create or replace function public.seller_ad_campaigns()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  return jsonb_build_object(
    'daily_price', public.ad_daily_price(),
    'campaigns', coalesce((select jsonb_agg(jsonb_build_object(
        'id', c.id, 'product_id', c.product_id, 'product_name', p.name, 'days', c.days,
        'total_price', c.total_price, 'status',
          case when c.status = 'ACTIVE' and c.ends_at <= now() then 'ENDED' else c.status end,
        'paid', c.paid, 'starts_at', c.starts_at, 'ends_at', c.ends_at,
        'impressions', c.impressions, 'clicks', c.clicks, 'admin_note', c.admin_note,
        'created_at', c.created_at) order by c.created_at desc)
      from public.ad_campaigns c join public.products p on p.id = c.product_id
      where coalesce(private.is_my_shop(c.shop_id), false)), '[]'::jsonb));
end;
$$;
revoke all on function public.seller_ad_campaigns() from public, anon;
grant execute on function public.seller_ad_campaigns() to authenticated;

create or replace function public.admin_ad_campaigns()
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
    'daily_price', public.ad_daily_price(),
    'campaigns', coalesce((select jsonb_agg(jsonb_build_object(
        'id', c.id, 'product_id', c.product_id, 'product_name', p.name, 'shop_name', sh.name,
        'days', c.days, 'total_price', c.total_price,
        'status', case when c.status = 'ACTIVE' and c.ends_at <= now() then 'ENDED' else c.status end,
        'paid', c.paid, 'starts_at', c.starts_at, 'ends_at', c.ends_at,
        'impressions', c.impressions, 'clicks', c.clicks, 'created_at', c.created_at)
        order by (c.status = 'PENDING') desc, c.created_at desc)
      from (select * from public.ad_campaigns order by created_at desc limit 200) c
      join public.products p on p.id = c.product_id join public.shops sh on sh.id = c.shop_id), '[]'::jsonb));
end;
$$;
revoke all on function public.admin_ad_campaigns() from public, anon;
grant execute on function public.admin_ad_campaigns() to authenticated;

-- Validation : l'admin confirme que la publicité est payée, la campagne démarre.
create or replace function public.admin_review_ad(p_campaign_id uuid, p_approve boolean, p_note text default null)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  c public.ad_campaigns%rowtype;
  v_owner uuid;
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  select * into c from public.ad_campaigns where id = p_campaign_id and status = 'PENDING' for update;
  if not found then raise exception 'campaign_not_pending'; end if;
  select se.user_id into v_owner from public.sellers se where se.id = c.seller_id;
  if p_approve then
    update public.ad_campaigns set status = 'ACTIVE', paid = true, starts_at = now(),
      ends_at = now() + make_interval(days => c.days), reviewed_by = (select auth.uid()),
      admin_note = nullif(trim(coalesce(p_note, '')), '')
    where id = c.id;
    insert into public.notifications(user_id, type, title, body, data)
    values (v_owner, 'ad_approved', 'Votre publicité est en ligne',
            'Votre produit est sponsorisé pendant ' || c.days || ' jour(s).', jsonb_build_object('campaign_id', c.id));
  else
    if length(trim(coalesce(p_note, ''))) < 3 then raise exception 'note_required'; end if;
    update public.ad_campaigns set status = 'REJECTED', reviewed_by = (select auth.uid()), admin_note = trim(p_note)
    where id = c.id;
    insert into public.notifications(user_id, type, title, body, data)
    values (v_owner, 'ad_rejected', 'Publicité refusée', trim(p_note), jsonb_build_object('campaign_id', c.id));
  end if;
end;
$$;
revoke all on function public.admin_review_ad(uuid, boolean, text) from public, anon;
grant execute on function public.admin_review_ad(uuid, boolean, text) to authenticated;

-- Produits sponsorisés en cours (ordre aléatoire pour partager l'affichage).
create or replace function public.sponsored_products(p_limit integer default 6)
returns setof public.products
language sql
volatile
security definer
set search_path = pg_catalog, public
as $$
  select p.* from public.ad_campaigns c
  join public.products p on p.id = c.product_id
  join public.shops sh on sh.id = p.shop_id
  where c.status = 'ACTIVE' and c.starts_at <= now() and c.ends_at > now()
    and p.status = 'ACTIVE'::public.product_status
    and sh.status = 'ACTIVE'::public.shop_status
    and sh.verification_status = 'VERIFIED'::public.verification_status
  order by random()
  limit least(greatest(coalesce(p_limit, 6), 1), 20);
$$;
revoke all on function public.sponsored_products(integer) from public;
grant execute on function public.sponsored_products(integer) to anon, authenticated;

create or replace function public.record_ad_events(p_product_ids uuid[], p_kind text)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if p_product_ids is null or cardinality(p_product_ids) > 20 then return; end if;
  if p_kind = 'impression' then
    update public.ad_campaigns set impressions = impressions + 1
     where product_id = any(p_product_ids) and status = 'ACTIVE' and ends_at > now();
  elsif p_kind = 'click' then
    update public.ad_campaigns set clicks = clicks + 1
     where product_id = any(p_product_ids) and status = 'ACTIVE' and ends_at > now();
  end if;
end;
$$;
revoke all on function public.record_ad_events(uuid[], text) from public;
grant execute on function public.record_ad_events(uuid[], text) to anon, authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    if exists (select 1 from cron.job where jobname = 'end-ad-campaigns') then
      perform cron.unschedule('end-ad-campaigns');
    end if;
    perform cron.schedule('end-ad-campaigns', '7 * * * *',
      $job$update public.ad_campaigns set status = 'ENDED' where status = 'ACTIVE' and ends_at <= now()$job$);
  end if;
end;
$$;

-- ---------------------------------------------------------------- 5. Caisse
create table if not exists public.cash_movements (
  id uuid primary key default gen_random_uuid(),
  cash_session_id uuid not null references public.cash_sessions(id) on delete cascade,
  kind text not null check (kind in ('IN', 'OUT')),
  amount numeric not null check (amount > 0 and amount <= 100000000),
  reason text not null check (length(reason) between 3 and 200),
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists cash_movements_session_idx on public.cash_movements(cash_session_id);
create index if not exists cash_movements_created_by_idx on public.cash_movements(created_by);
alter table public.cash_movements enable row level security;
revoke all on public.cash_movements from anon, authenticated;

create or replace function private.cash_movements_net(p_session_id uuid)
returns numeric
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce(sum(case when kind = 'IN' then amount else -amount end), 0)
  from public.cash_movements where cash_session_id = p_session_id;
$$;
revoke all on function private.cash_movements_net(uuid) from public, anon, authenticated;

-- Entrée (apport de monnaie) ou sortie (dépense, retrait du patron) d'argent
-- dans la caisse ouverte de l'utilisateur.
create or replace function public.record_cash_movement(p_kind text, p_amount numeric, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_session uuid;
  v_kind text := upper(trim(coalesce(p_kind, '')));
begin
  perform private.require_active_account();
  select id into v_session from public.cash_sessions where user_id = (select auth.uid()) and status = 'OPEN' for update;
  if v_session is null then raise exception 'cash_session_not_open'; end if;
  if v_kind not in ('IN', 'OUT') then raise exception 'invalid_kind'; end if;
  if p_amount is null or p_amount <= 0 then raise exception 'invalid_amount'; end if;
  if length(trim(coalesce(p_reason, ''))) < 3 then raise exception 'reason_required'; end if;
  insert into public.cash_movements(cash_session_id, kind, amount, reason, created_by)
  values (v_session, v_kind, round(p_amount), trim(p_reason), (select auth.uid()));
  return private.cash_session_summary(v_session);
end;
$$;
revoke all on function public.record_cash_movement(text, numeric, text) from public, anon;
grant execute on function public.record_cash_movement(text, numeric, text) to authenticated;

create or replace function public.my_cash_movements()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_session uuid;
begin
  perform private.require_active_account();
  select id into v_session from public.cash_sessions where user_id = (select auth.uid()) and status = 'OPEN';
  if v_session is null then return '[]'::jsonb; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', id, 'kind', kind, 'amount', amount, 'reason', reason,
                                                       'created_at', created_at) order by created_at desc)
                   from public.cash_movements where cash_session_id = v_session), '[]'::jsonb);
end;
$$;
revoke all on function public.my_cash_movements() from public, anon;
grant execute on function public.my_cash_movements() to authenticated;

-- L'argent attendu à la clôture tient compte des entrées et sorties.
do $$
declare
  v_def text;
  v_new text;
begin
  v_def := pg_get_functiondef('public.close_cash_session(numeric, text)'::regprocedure);
  if position('cash_movements_net' in v_def) = 0 then
    v_new := replace(v_def,
      $a$and payment_method = 'CASH');
  v_diff$a$,
      $b$and payment_method = 'CASH')
                + private.cash_movements_net(s.id);
  v_diff$b$);
    if v_new = v_def then raise exception 'patch close_cash_session: motif introuvable'; end if;
    execute v_new;
  end if;

  select pg_get_functiondef(p.oid) into v_def from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'private' and p.proname = 'cash_session_summary';
  if position('cash_movements_net' in v_def) = 0 then
    v_new := replace(v_def,
      $a$and c.status = 'COMPLETED' and c.payment_method = 'CASH')),
    'counted_cash'$a$,
      $b$and c.status = 'COMPLETED' and c.payment_method = 'CASH') + private.cash_movements_net(s.id)),
    'cash_in', (select coalesce(sum(amount),0) from public.cash_movements m where m.cash_session_id = s.id and m.kind = 'IN'),
    'cash_out', (select coalesce(sum(amount),0) from public.cash_movements m where m.cash_session_id = s.id and m.kind = 'OUT'),
    'counted_cash'$b$);
    if v_new = v_def then raise exception 'patch cash_session_summary: motif introuvable'; end if;
    execute v_new;
  end if;
end;
$$;
