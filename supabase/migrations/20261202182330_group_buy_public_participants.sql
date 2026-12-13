-- Aperçu public des achats groupés en cours sur un produit.
-- Affiché sur la fiche produit : photo de profil + prénom raccourci
-- (jamais le nom complet, jamais le téléphone ni l'identifiant).
-- Un client peut refuser d'apparaître : il est alors montré comme « Acheteur ».

alter table public.profiles
  add column if not exists group_buy_visible boolean not null default true;

comment on column public.profiles.group_buy_visible is
  'Si false, le client apparaît comme « Acheteur » sans photo dans les achats groupés.';

create or replace function public.group_buy_public_previews(p_product_id uuid)
returns table (
  group_buy_id uuid,
  group_price numeric,
  ends_at timestamptz,
  participants jsonb
)
language sql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
  select
    g.id,
    g.group_price,
    g.ends_at,
    coalesce((
      select jsonb_agg(jsonb_build_object('name', x.name, 'avatar_url', x.avatar_url)
                       order by x.joined_at desc)
      from (
        select
          m.joined_at,
          case
            when coalesce(p.group_buy_visible, true) = false then 'Acheteur'
            else coalesce(
              -- Prénom seul, raccourci à 3 lettres : « Aminata » -> « Ami… »
              nullif(
                case
                  when char_length(split_part(btrim(coalesce(p.first_name, p.display_name, '')), ' ', 1)) > 3
                    then left(split_part(btrim(coalesce(p.first_name, p.display_name, '')), ' ', 1), 3) || '…'
                  else split_part(btrim(coalesce(p.first_name, p.display_name, '')), ' ', 1)
                end, ''),
              'Acheteur')
          end as name,
          case when coalesce(p.group_buy_visible, true) then p.avatar_url end as avatar_url
        from public.group_buy_members m
        left join public.profiles p on p.id = m.user_id
        where m.group_buy_id = g.id
        order by m.joined_at desc
        limit 3
      ) x
    ), '[]'::jsonb)
  from public.group_buys g
  join public.products pr on pr.id = g.product_id and pr.status = 'ACTIVE'
  where g.product_id = p_product_id
    and g.status = 'OPEN'
    and g.starts_at <= now()
    and g.ends_at > now()
  order by g.ends_at
  limit 5;
$$;

revoke all on function public.group_buy_public_previews(uuid) from public;
grant execute on function public.group_buy_public_previews(uuid) to anon, authenticated;
