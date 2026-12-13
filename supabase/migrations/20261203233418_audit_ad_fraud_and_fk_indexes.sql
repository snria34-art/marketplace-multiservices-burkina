-- Audit du 3 décembre 2026.
-- 1. Publicité : un affichage ou un clic ne compte qu'une fois par personne
--    connectée, par campagne et par jour (sinon n'importe qui pouvait gonfler
--    les chiffres en appelant la fonction en boucle).
create table if not exists public.ad_event_marks (
  campaign_id uuid not null references public.ad_campaigns(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  kind text not null check (kind in ('impression', 'click')),
  day date not null default current_date,
  primary key (campaign_id, user_id, kind, day)
);
create index if not exists ad_event_marks_user_idx on public.ad_event_marks(user_id);
alter table public.ad_event_marks enable row level security;
revoke all on public.ad_event_marks from anon, authenticated;

create or replace function public.record_ad_events(p_product_ids uuid[], p_kind text)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
begin
  if v_user is null or p_kind not in ('impression', 'click')
     or p_product_ids is null or cardinality(p_product_ids) > 20 then
    return;
  end if;
  with fresh as (
    insert into public.ad_event_marks(campaign_id, user_id, kind)
    select c.id, v_user, p_kind from public.ad_campaigns c
    where c.product_id = any(p_product_ids) and c.status = 'ACTIVE' and c.ends_at > now()
    on conflict do nothing
    returning campaign_id
  )
  update public.ad_campaigns a
     set impressions = a.impressions + case when p_kind = 'impression' then 1 else 0 end,
         clicks = a.clicks + case when p_kind = 'click' then 1 else 0 end
   where a.id in (select campaign_id from fresh);
end;
$$;
revoke all on function public.record_ad_events(uuid[], text) from public, anon;
grant execute on function public.record_ad_events(uuid[], text) to authenticated;

-- 2. Index des clés étrangères signalées par Supabase.
create index if not exists cash_sessions_shop_idx on public.cash_sessions(shop_id);
create index if not exists conversations_customer_idx on public.conversations(customer_id);
create index if not exists counter_sale_items_product_idx on public.counter_sale_items(product_id);
create index if not exists counter_sale_items_variant_idx on public.counter_sale_items(variant_id);
create index if not exists counter_sales_shop_idx on public.counter_sales(shop_id);
create index if not exists counter_sales_sold_by_idx on public.counter_sales(sold_by);
create index if not exists counter_sales_voided_by_idx on public.counter_sales(voided_by);
create index if not exists coupon_recipients_granted_by_idx on public.coupon_recipients(granted_by);
create index if not exists referrals_referee_coupon_idx on public.referrals(referee_coupon_id);
create index if not exists referrals_referrer_coupon_idx on public.referrals(referrer_coupon_id);

-- 3. Table système PostGIS : retirer l'écriture aux visiteurs si possible.
do $$
begin
  revoke insert, update, delete, truncate on public.spatial_ref_sys from anon, authenticated;
exception when others then
  raise notice 'spatial_ref_sys : droits non modifiables (%).', sqlerrm;
end;
$$;
