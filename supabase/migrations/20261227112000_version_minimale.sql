-- Version Android minimale : les anciennes versions de l'App (numero de build
-- plus petit) affichent un ecran « Mise a jour necessaire ».
-- Reglage range avec la maintenance et la pause des commandes
-- (platform_settings, cle 'app_status'). 0 = personne n'est bloque.

-- 1) Etat de l'App : ajoute min_android_build (0 par defaut).
create or replace function public.get_app_status()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v jsonb;
  v_min integer := 0;
begin
  select value into v from public.platform_settings where key = 'app_status';
  v := coalesce(v, '{}'::jsonb);
  if jsonb_typeof(v -> 'min_android_build') = 'number' then
    v_min := greatest(0, least(2000000000, floor((v ->> 'min_android_build')::numeric)))::integer;
  end if;
  return jsonb_build_object(
    'maintenance', coalesce((v ->> 'maintenance')::boolean, false),
    'checkout_paused', coalesce((v ->> 'checkout_paused')::boolean, false),
    'message', coalesce(v ->> 'message', ''),
    'min_android_build', v_min
  );
end;
$$;
revoke all on function public.get_app_status() from public;
grant execute on function public.get_app_status() to anon, authenticated;

-- 2) Reglage par le proprietaire. Ancienne signature remplacee par une seule
-- fonction (pas de surcharge ambigue) ; sans p_min_android_build, la valeur
-- deja enregistree est gardee (les anciens ecrans d'administration ne
-- l'effacent pas).
drop function if exists public.owner_set_app_status(boolean, boolean, text);

create or replace function public.owner_set_app_status(
  p_maintenance boolean,
  p_checkout_paused boolean,
  p_message text,
  p_min_android_build integer default null
) returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_min integer;
begin
  if not private.is_owner() then
    raise exception 'owner_only';
  end if;
  if p_min_android_build is not null and p_min_android_build < 0 then
    raise exception 'invalid_min_android_build';
  end if;
  v_min := coalesce(
    p_min_android_build,
    (public.get_app_status() ->> 'min_android_build')::integer,
    0);
  insert into public.platform_settings(key, value, updated_by, updated_at)
  values ('app_status',
          jsonb_build_object(
            'maintenance', coalesce(p_maintenance, false),
            'checkout_paused', coalesce(p_checkout_paused, false),
            'message', left(coalesce(p_message, ''), 300),
            'min_android_build', v_min),
          (select auth.uid()), now())
  on conflict (key) do update
    set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
  return public.get_app_status();
end;
$$;
revoke all on function public.owner_set_app_status(boolean, boolean, text, integer) from public, anon;
grant execute on function public.owner_set_app_status(boolean, boolean, text, integer) to authenticated;

-- 3) Valeur par defaut enregistree : 0, personne n'est bloque.
update public.platform_settings
   set value = value || jsonb_build_object('min_android_build', 0)
 where key = 'app_status'
   and not (value ? 'min_android_build');
