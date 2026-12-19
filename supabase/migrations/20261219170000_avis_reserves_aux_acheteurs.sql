-- Avis et étoiles réservés aux vrais clients.
--
-- 1. Un vendeur (ou un membre de son équipe) ne peut jamais noter sa propre
--    boutique ni ses articles, même s'il y a passé une commande.
-- 2. Toute ligne de public.reviews doit correspondre à un achat livré dans
--    cette boutique (et de cet article quand l'avis porte sur un article),
--    quel que soit le chemin d'écriture : contrôle dans create_review ET
--    déclencheur sur la table.
-- 3. Les moyennes et nombres d'avis publics ignorent toute note laissée par
--    le vendeur ou son équipe (défense en profondeur).
-- Un seul avis par client et par article reste garanti par
-- uq_review_customer_product_shop.

-- ---------------------------------------------------------------------------
-- Le compte est-il le vendeur de la boutique, ou dans son équipe ?
-- ---------------------------------------------------------------------------
create or replace function private.is_shop_insider(p_user uuid, p_shop_id uuid)
returns boolean
language sql
stable
security definer
set search_path to ''
as $$
  select p_user is not null and p_shop_id is not null and exists (
    select 1
    from public.shops sh
    join public.sellers s on s.id = sh.seller_id
    where sh.id = p_shop_id
      and (
        s.user_id = p_user
        or exists (
          select 1 from public.seller_staff st
          where st.seller_id = s.id
            and st.user_id = p_user
            and st.status <> 'DECLINED'
        )
      )
  );
$$;

revoke all on function private.is_shop_insider(uuid, uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Création d'un avis : mêmes règles qu'avant + refus du vendeur et de son
-- équipe + l'article doit appartenir à la boutique notée.
-- ---------------------------------------------------------------------------
create or replace function private.create_review(
  p_product_id uuid,
  p_shop_id uuid,
  p_rating integer,
  p_body text default null::text,
  p_issue_codes text[] default '{}'::text[]
)
returns uuid
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_user uuid := (select auth.uid()); v_review uuid; v_issue_codes text[] := coalesce(p_issue_codes,'{}'::text[]);
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated'; end if;
  if p_rating is null or p_rating<1 or p_rating>5 then raise exception 'invalid_rating'; end if;
  if length(coalesce(p_body,''))>2000 then raise exception 'review_too_long'; end if;
  if cardinality(v_issue_codes)>5 or not (v_issue_codes <@ array[
    'NOT_AS_DESCRIBED','DAMAGED','WRONG_ITEM','MISSING_PARTS','QUALITY_ISSUE','PACKAGING_ISSUE','OTHER'
  ]::text[]) then raise exception 'invalid_review_issue_codes'; end if;
  if private.is_shop_insider(v_user, p_shop_id) then
    raise exception 'cannot_review_own_shop';
  end if;
  if p_product_id is not null and not exists(
    select 1 from public.products p where p.id = p_product_id and p.shop_id = p_shop_id
  ) then raise exception 'review_product_not_in_shop'; end if;
  if not exists(
    select 1 from public.order_items oi
    join public.order_groups og on og.id=oi.order_group_id
    join public.orders o on o.id=og.order_id
    join public.order_packages op on op.order_group_id=og.id
    where o.customer_id=v_user and o.review_deadline_at is not null
      and now()<=o.review_deadline_at and op.status::text='DELIVERED'
      and op.delivered_at is not null and op.delivered_at>=now()-interval '7 days'
      and oi.product_id=p_product_id and og.shop_id=p_shop_id
  ) then raise exception 'review_window_expired_or_product_not_delivered'; end if;
  insert into public.reviews(customer_id,product_id,shop_id,rating,body,status,issue_codes)
  values(v_user,p_product_id,p_shop_id,p_rating,nullif(trim(p_body),''),'PENDING',v_issue_codes)
  returning id into v_review;
  return v_review;
exception when unique_violation then raise exception 'review_already_exists';
end;
$function$;

revoke all on function private.create_review(uuid, uuid, integer, text, text[]) from public, anon;
grant execute on function private.create_review(uuid, uuid, integer, text, text[]) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Garde-fou sur la table : quel que soit le chemin d'écriture.
-- ---------------------------------------------------------------------------
create or replace function private.guard_review_author()
returns trigger
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_shop uuid := new.shop_id;
begin
  -- Mise à jour qui ne change ni l'auteur ni la cible (modération, étiquettes,
  -- ou mise à NULL après suppression d'un article ou d'une boutique).
  if tg_op = 'UPDATE'
     and new.customer_id = old.customer_id
     and (new.shop_id is null or new.shop_id is not distinct from old.shop_id)
     and (new.product_id is null or new.product_id is not distinct from old.product_id) then
    return new;
  end if;

  if v_shop is null and new.product_id is not null then
    select p.shop_id into v_shop from public.products p where p.id = new.product_id;
  end if;
  if v_shop is null then
    raise exception 'review_target_required';
  end if;

  if new.product_id is not null and not exists (
    select 1 from public.products p where p.id = new.product_id and p.shop_id = v_shop
  ) then
    raise exception 'review_product_not_in_shop';
  end if;

  if private.is_shop_insider(new.customer_id, v_shop) then
    raise exception 'cannot_review_own_shop';
  end if;

  if not exists (
    select 1
    from public.order_items oi
    join public.order_groups og on og.id = oi.order_group_id
    join public.orders o on o.id = og.order_id
    join public.order_packages op on op.order_group_id = og.id
    where o.customer_id = new.customer_id
      and og.shop_id = v_shop
      and (new.product_id is null or oi.product_id = new.product_id)
      and op.status::text = 'DELIVERED'
      and op.delivered_at is not null
  ) then
    raise exception 'review_requires_delivered_purchase';
  end if;

  return new;
end;
$$;

revoke all on function private.guard_review_author() from public, anon, authenticated;

drop trigger if exists trg_reviews_guard_author on public.reviews;
create trigger trg_reviews_guard_author
  before insert or update of customer_id, shop_id, product_id on public.reviews
  for each row execute function private.guard_review_author();

-- ---------------------------------------------------------------------------
-- Résumés publics : jamais de note du vendeur ou de son équipe.
-- Sans avis publié, rating_avg reste NULL (aucune étoile par défaut).
-- ---------------------------------------------------------------------------
create or replace function public.shop_review_summary(p_shop_id uuid)
returns jsonb
language sql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
  with r as (
    select rv.rating, rv.praise_tags
    from public.reviews rv
    where rv.shop_id = p_shop_id
      and rv.status = 'PUBLISHED'
      and not private.is_shop_insider(rv.customer_id, rv.shop_id)
  )
  select jsonb_build_object(
    'reviews_count', (select count(*) from r),
    'rating_avg', (select round(avg(r.rating)::numeric, 1) from r),
    'sold_total', (select coalesce(sum(s.sold_total), 0) from public.product_sales_stats s
                    join public.products p on p.id = s.product_id where p.shop_id = sh.id),
    'tags', coalesce((select jsonb_agg(jsonb_build_object('code', t.code, 'count', t.n) order by t.n desc, t.code)
                        from (select tag as code, count(*) n
                                from r, unnest(r.praise_tags) tag
                               group by tag) t), '[]'::jsonb))
  from public.shops sh
  where sh.id = p_shop_id and sh.status = 'ACTIVE'::public.shop_status;
$function$;

create or replace function public.product_reviews_public(p_product_id uuid, p_limit integer default 2)
returns table(id uuid, rating smallint, body text, created_at timestamp with time zone, praise_tags text[], author text)
language sql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
  select r.id, r.rating, r.body, r.created_at, r.praise_tags,
         case
           when n.name is null then null
           when length(n.name) <= 2 then left(n.name, 1) || '***'
           else left(n.name, 1) || '***' || right(n.name, 1)
         end
  from public.reviews r
  left join public.profiles pr on pr.id = r.customer_id
  cross join lateral (
    select nullif(trim(coalesce(pr.first_name, pr.display_name, '')), '') as name
  ) n
  where r.product_id = p_product_id and r.status = 'PUBLISHED'
    and not private.is_shop_insider(r.customer_id, r.shop_id)
  order by r.created_at desc
  limit least(greatest(coalesce(p_limit, 2), 1), 50);
$function$;

create or replace function private.refresh_product_sales_stats()
returns integer
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_count integer;
begin
  with sales as (
    select oi.product_id,
           sum(oi.quantity)::integer as sold_total,
           sum(oi.quantity) filter (where og.created_at > now() - interval '7 days')::integer as sold_7d,
           count(distinct o.customer_id)::integer as buyers_total
    from public.order_items oi
    join public.order_groups og on og.id = oi.order_group_id
    join public.orders o on o.id = og.order_id
    where oi.product_id is not null
      and og.status in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP','PARTIALLY_FULFILLED','IN_TRANSIT','DELIVERED')
    group by oi.product_id
  ),
  repeaters as (
    select product_id, count(*)::integer as repeat_buyers
    from (
      select oi.product_id, o.customer_id
      from public.order_items oi
      join public.order_groups og on og.id = oi.order_group_id
      join public.orders o on o.id = og.order_id
      where oi.product_id is not null
        and og.status in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP','PARTIALLY_FULFILLED','IN_TRANSIT','DELIVERED')
      group by oi.product_id, o.customer_id
      having count(distinct o.id) >= 2
    ) r
    group by product_id
  ),
  revs as (
    select product_id, count(*)::integer as reviews_count, round(avg(rating)::numeric, 2) as rating_avg
    from public.reviews
    where product_id is not null and status = 'PUBLISHED'
      and not private.is_shop_insider(customer_id, shop_id)
    group by product_id
  ),
  views as (
    select product_id, count(*)::integer as views_7d
    from public.product_views
    where viewed_at > now() - interval '7 days'
    group by product_id
  ),
  allp as (
    select p.id as product_id,
           coalesce(s.sold_total, 0) as sold_total,
           coalesce(s.sold_7d, 0) as sold_7d,
           coalesce(s.buyers_total, 0) as buyers_total,
           coalesce(r.repeat_buyers, 0) as repeat_buyers,
           coalesce(v.reviews_count, 0) as reviews_count,
           v.rating_avg,
           coalesce(w.views_7d, 0) as views_7d
    from public.products p
    left join sales s on s.product_id = p.id
    left join repeaters r on r.product_id = p.id
    left join revs v on v.product_id = p.id
    left join views w on w.product_id = p.id
    where p.status = 'ACTIVE'::public.product_status
  )
  insert into public.product_sales_stats as t
    (product_id, sold_total, sold_7d, buyers_total, repeat_buyers, reviews_count, rating_avg, views_7d, rank_score, refreshed_at)
  select product_id, sold_total, sold_7d, buyers_total, repeat_buyers, reviews_count, rating_avg, views_7d,
         -- Ventes récentes d'abord, puis ventes totales, avis et consultations.
         sold_7d * 10 + sold_total + reviews_count * 2 + coalesce(rating_avg, 0) + views_7d * 0.5,
         now()
  from allp
  on conflict (product_id) do update set
    sold_total = excluded.sold_total, sold_7d = excluded.sold_7d,
    buyers_total = excluded.buyers_total, repeat_buyers = excluded.repeat_buyers,
    reviews_count = excluded.reviews_count, rating_avg = excluded.rating_avg,
    views_7d = excluded.views_7d, rank_score = excluded.rank_score, refreshed_at = now();
  get diagnostics v_count = row_count;
  return v_count;
end;
$function$;
