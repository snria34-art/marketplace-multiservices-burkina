-- Fonctions « grandes plateformes » :
--  1. Vus récemment (historique de consultation, par compte).
--  2. Recommandations : « Pour vous » personnalisé et « Produits similaires ».
--  3. Recherches récentes (par compte) et recherches populaires (anonymes).
--  4. Alerte « baisse de prix » pour les produits en favoris.
--  5. Questions-réponses sur les produits (le vendeur répond).
-- Les lectures de produits restent en SECURITY INVOKER : les règles d'accès
-- (RLS) du catalogue s'appliquent comme partout ailleurs.

-- ---------------------------------------------------------------- 1. Vus récemment
create table if not exists public.product_views (
  user_id uuid not null references auth.users(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete cascade,
  viewed_at timestamptz not null default now(),
  view_count integer not null default 1,
  primary key (user_id, product_id)
);
create index if not exists product_views_user_recent_idx on public.product_views(user_id, viewed_at desc);
create index if not exists product_views_product_idx on public.product_views(product_id);
alter table public.product_views enable row level security;
revoke all on public.product_views from anon, authenticated;
grant select on public.product_views to authenticated;
drop policy if exists product_views_own_read on public.product_views;
create policy product_views_own_read on public.product_views
  for select to authenticated using (user_id = (select auth.uid()));

create or replace function public.record_product_view(p_product_id uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
begin
  if v_user is null or p_product_id is null then return; end if;
  if not exists (select 1 from public.products where id = p_product_id) then return; end if;
  insert into public.product_views(user_id, product_id) values (v_user, p_product_id)
  on conflict (user_id, product_id)
  do update set viewed_at = now(), view_count = public.product_views.view_count + 1;
  -- On garde les 100 dernières consultations par compte.
  delete from public.product_views
   where user_id = v_user
     and product_id in (select product_id from public.product_views where user_id = v_user
                        order by viewed_at desc offset 100);
end;
$$;
revoke all on function public.record_product_view(uuid) from public, anon;
grant execute on function public.record_product_view(uuid) to authenticated;

create or replace function public.my_recent_products(p_limit integer default 40)
returns setof public.products
language sql
stable
security invoker
set search_path = ''
as $$
  select p.*
  from public.product_views v
  join public.products p on p.id = v.product_id
  where v.user_id = (select auth.uid())
    and p.status = 'ACTIVE'::public.product_status
  order by v.viewed_at desc
  limit least(greatest(coalesce(p_limit, 40), 1), 100);
$$;
revoke all on function public.my_recent_products(integer) from public, anon;
grant execute on function public.my_recent_products(integer) to authenticated;

create or replace function public.clear_my_recent_products()
returns void
language sql
security definer
set search_path = pg_catalog, public
as $$
  delete from public.product_views where user_id = (select auth.uid());
$$;
revoke all on function public.clear_my_recent_products() from public, anon;
grant execute on function public.clear_my_recent_products() to authenticated;

-- ---------------------------------------------------------------- 2. Recommandations
-- Catégories préférées du compte (consultations récentes + favoris), sans
-- exposer l'historique : la fonction ne renvoie que des identifiants de catégorie.
create or replace function private.my_affinity_categories()
returns uuid[]
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce(array_agg(category_id order by score desc), '{}')
  from (
    select p.category_id, sum(s.w) as score
    from (
      select product_id, 2 + least(view_count, 5) as w from public.product_views
       where user_id = (select auth.uid()) and viewed_at > now() - interval '60 days'
      union all
      select product_id, 5 from public.product_favorites where user_id = (select auth.uid())
    ) s
    join public.products p on p.id = s.product_id
    where p.category_id is not null
    group by p.category_id
    order by score desc
    limit 8
  ) t;
$$;
revoke all on function private.my_affinity_categories() from public;
grant execute on function private.my_affinity_categories() to anon, authenticated;

create or replace function public.recommended_products(
  p_product_id uuid default null,
  p_limit integer default 20,
  p_offset integer default 0
)
returns setof public.products
language sql
stable
security invoker
set search_path = ''
as $$
  with target as (
    select p.id, p.category_id, p.shop_id, p.price from public.products p where p.id = p_product_id
  ),
  aff as (
    select case when p_product_id is null then private.my_affinity_categories() else '{}'::uuid[] end as cats
  )
  select p.*
  from public.products p
  left join target t on true
  cross join aff
  where p.status = 'ACTIVE'::public.product_status
    and (p_product_id is null or p.id <> p_product_id)
  order by
    -- Fiche produit : même catégorie, puis même boutique, puis prix proche.
    coalesce(p.category_id = t.category_id, false) desc,
    coalesce(p.shop_id = t.shop_id, false) desc,
    case when t.price is not null and t.price > 0
         then abs(p.price - t.price) / t.price end asc nulls last,
    -- « Pour vous » : catégories préférées du compte d'abord.
    coalesce(array_position(aff.cats, p.category_id), 1000) asc,
    p.created_at desc,
    p.id
  limit least(greatest(coalesce(p_limit, 20), 1), 100)
  offset greatest(coalesce(p_offset, 0), 0);
$$;
revoke all on function public.recommended_products(uuid, integer, integer) from public;
grant execute on function public.recommended_products(uuid, integer, integer) to anon, authenticated;

-- ---------------------------------------------------------------- 3. Recherches
create table if not exists public.search_queries (
  user_id uuid not null references auth.users(id) on delete cascade,
  query_norm text not null,
  query text not null,
  searched_at timestamptz not null default now(),
  primary key (user_id, query_norm)
);
create index if not exists search_queries_recent_idx on public.search_queries(searched_at desc);
alter table public.search_queries enable row level security;
revoke all on public.search_queries from anon, authenticated;

create or replace function public.log_search(p_query text)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  v_query text := left(regexp_replace(trim(coalesce(p_query, '')), '\s+', ' ', 'g'), 80);
  v_norm text := private.search_norm(v_query);
begin
  if v_user is null or length(v_norm) < 2 then return; end if;
  insert into public.search_queries(user_id, query_norm, query) values (v_user, v_norm, v_query)
  on conflict (user_id, query_norm) do update set query = excluded.query, searched_at = now();
  delete from public.search_queries
   where user_id = v_user
     and query_norm in (select query_norm from public.search_queries where user_id = v_user
                        order by searched_at desc offset 20);
end;
$$;
revoke all on function public.log_search(text) from public, anon;
grant execute on function public.log_search(text) to authenticated;

create or replace function public.my_recent_searches()
returns text[]
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce(array_agg(query order by searched_at desc), '{}')
  from (select query, searched_at from public.search_queries
        where user_id = (select auth.uid()) order by searched_at desc limit 10) s;
$$;
revoke all on function public.my_recent_searches() from public, anon;
grant execute on function public.my_recent_searches() to authenticated;

create or replace function public.clear_my_searches(p_query text default null)
returns void
language sql
security definer
set search_path = pg_catalog, public
as $$
  delete from public.search_queries
   where user_id = (select auth.uid())
     and (p_query is null or query_norm = private.search_norm(p_query));
$$;
revoke all on function public.clear_my_searches(text) from public, anon;
grant execute on function public.clear_my_searches(text) to authenticated;

-- Recherches populaires des 30 derniers jours : seules celles faites par au
-- moins 3 comptes différents sont montrées (rien de personnel n'est exposé).
create or replace function public.popular_searches(p_limit integer default 10)
returns text[]
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce(array_agg(label order by users desc, label), '{}')
  from (
    select min(query) as label, count(distinct user_id) as users
    from public.search_queries
    where searched_at > now() - interval '30 days'
    group by query_norm
    having count(distinct user_id) >= 3
    order by count(distinct user_id) desc
    limit least(greatest(coalesce(p_limit, 10), 1), 20)
  ) s;
$$;
revoke all on function public.popular_searches(integer) from public;
grant execute on function public.popular_searches(integer) to anon, authenticated;

-- ---------------------------------------------------------------- 4. Baisse de prix
create or replace function private.notify_price_drop()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if new.status = 'ACTIVE'::public.product_status
     and old.price is not null and new.price is not null
     and new.price < old.price then
    insert into public.notifications(user_id, type, title, body, data)
    select f.user_id, 'price_drop', 'Baisse de prix sur un favori',
           new.name || ' passe de '
             || regexp_replace(round(old.price)::bigint::text, '(\d)(?=(\d{3})+$)', '\1 ', 'g') || ' à '
             || regexp_replace(round(new.price)::bigint::text, '(\d)(?=(\d{3})+$)', '\1 ', 'g') || ' FCFA.',
           jsonb_build_object('product_id', new.id, 'old_price', old.price, 'new_price', new.price)
    from public.product_favorites f
    where f.product_id = new.id
      -- Une seule alerte par produit et par jour.
      and not exists (select 1 from public.notifications n
                      where n.user_id = f.user_id and n.type = 'price_drop'
                        and n.data->>'product_id' = new.id::text
                        and n.created_at > now() - interval '1 day');
  end if;
  return new;
end;
$$;
revoke all on function private.notify_price_drop() from public, anon, authenticated;
drop trigger if exists trg_notify_price_drop on public.products;
create trigger trg_notify_price_drop
  after update of price on public.products
  for each row execute function private.notify_price_drop();

-- ---------------------------------------------------------------- 5. Questions-réponses
create table if not exists public.product_questions (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  question text not null check (length(question) between 5 and 500),
  answer text check (answer is null or length(answer) between 2 and 1000),
  answered_by uuid references auth.users(id) on delete set null,
  answered_at timestamptz,
  status text not null default 'VISIBLE' check (status in ('VISIBLE','HIDDEN')),
  created_at timestamptz not null default now()
);
create index if not exists product_questions_product_idx on public.product_questions(product_id, created_at desc);
create index if not exists product_questions_user_idx on public.product_questions(user_id);
create index if not exists product_questions_answered_by_idx on public.product_questions(answered_by);
alter table public.product_questions enable row level security;
revoke all on public.product_questions from anon, authenticated;

create or replace function public.ask_product_question(p_product_id uuid, p_question text)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  v_text text := trim(coalesce(p_question, ''));
  v_id uuid;
  v_product record;
begin
  if v_user is null then raise exception 'not_authenticated'; end if;
  perform private.require_active_account();
  if length(v_text) < 5 then raise exception 'question_too_short'; end if;
  if length(v_text) > 500 then raise exception 'question_too_long'; end if;
  select p.id, p.name, p.shop_id, se.user_id as seller_user into v_product
  from public.products p join public.shops sh on sh.id = p.shop_id
  join public.sellers se on se.id = sh.seller_id
  where p.id = p_product_id and p.status = 'ACTIVE'::public.product_status;
  if not found then raise exception 'product_not_found'; end if;
  if (select count(*) from public.product_questions
      where user_id = v_user and created_at > now() - interval '1 day') >= 10 then
    raise exception 'too_many_questions';
  end if;
  insert into public.product_questions(product_id, user_id, question)
  values (p_product_id, v_user, v_text) returning id into v_id;
  insert into public.notifications(user_id, type, title, body, data)
  values (v_product.seller_user, 'product_question', 'Nouvelle question d''un client',
          v_product.name || ' : ' || left(v_text, 120),
          jsonb_build_object('product_id', p_product_id, 'question_id', v_id));
  return v_id;
end;
$$;
revoke all on function public.ask_product_question(uuid, text) from public, anon;
grant execute on function public.ask_product_question(uuid, text) to authenticated;

-- Questions d'un produit : celles qui ont une réponse, plus les miennes en attente.
-- L'auteur n'est jamais identifié (seulement « Moi » pour mes propres questions).
create or replace function public.product_questions(p_product_id uuid, p_limit integer default 20)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', q.id, 'question', q.question, 'answer', q.answer,
           'answered_at', q.answered_at, 'created_at', q.created_at,
           'mine', q.user_id = (select auth.uid()))
         order by (q.answer is not null) desc, q.created_at desc), '[]'::jsonb)
  from (
    select * from public.product_questions q
    where q.product_id = p_product_id and q.status = 'VISIBLE'
      and (q.answer is not null or q.user_id = (select auth.uid()))
      and exists (select 1 from public.products p where p.id = q.product_id
                  and p.status = 'ACTIVE'::public.product_status)
    order by (q.answer is not null) desc, q.created_at desc
    limit least(greatest(coalesce(p_limit, 20), 1), 50)
  ) q;
$$;
revoke all on function public.product_questions(uuid, integer) from public;
grant execute on function public.product_questions(uuid, integer) to anon, authenticated;

create or replace function public.seller_product_questions(p_only_pending boolean default true)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', q.id, 'product_id', q.product_id, 'product_name', p.name,
             'question', q.question, 'answer', q.answer,
             'created_at', q.created_at, 'answered_at', q.answered_at)
           order by q.created_at desc)
    from public.product_questions q
    join public.products p on p.id = q.product_id
    where coalesce(private.is_my_shop(p.shop_id), false)
      and q.status = 'VISIBLE'
      and (not p_only_pending or q.answer is null)
  ), '[]'::jsonb);
end;
$$;
revoke all on function public.seller_product_questions(boolean) from public, anon;
grant execute on function public.seller_product_questions(boolean) to authenticated;

create or replace function public.answer_product_question(p_question_id uuid, p_answer text)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_text text := trim(coalesce(p_answer, ''));
  v_q record;
begin
  perform private.require_active_account();
  if length(v_text) < 2 then raise exception 'answer_too_short'; end if;
  if length(v_text) > 1000 then raise exception 'answer_too_long'; end if;
  select q.id, q.user_id, q.product_id, p.shop_id, p.name into v_q
  from public.product_questions q join public.products p on p.id = q.product_id
  where q.id = p_question_id for update of q;
  if not found then raise exception 'question_not_found'; end if;
  -- coalesce : une valeur vide ne doit jamais valoir « autorisé ».
  if not coalesce(private.is_my_shop(v_q.shop_id) or private.is_admin(), false) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  update public.product_questions
     set answer = v_text, answered_by = (select auth.uid()), answered_at = now()
   where id = p_question_id;
  insert into public.notifications(user_id, type, title, body, data)
  values (v_q.user_id, 'product_answer', 'Le vendeur a répondu à votre question',
          v_q.name || ' : ' || left(v_text, 120),
          jsonb_build_object('product_id', v_q.product_id, 'question_id', p_question_id));
end;
$$;
revoke all on function public.answer_product_question(uuid, text) from public, anon;
grant execute on function public.answer_product_question(uuid, text) to authenticated;

-- Modération : l'admin peut masquer une question inappropriée.
create or replace function public.admin_hide_product_question(p_question_id uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  update public.product_questions set status = 'HIDDEN' where id = p_question_id;
end;
$$;
revoke all on function public.admin_hide_product_question(uuid) from public, anon;
grant execute on function public.admin_hide_product_question(uuid) to authenticated;
