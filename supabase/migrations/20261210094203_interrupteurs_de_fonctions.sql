-- Interrupteurs de fonctions : le proprietaire peut couper ou ouvrir un module sans publier l'App.
-- Lecture publique (cles et etat seulement), ecriture reservee au proprietaire.

insert into public.feature_flags(key, enabled, config) values
  ('group_buy', true, '{}'), ('flash_sales', true, '{}'), ('coupons', true, '{}'),
  ('referrals', true, '{}'), ('daily_checkin', true, '{}'), ('rfq', true, '{}'),
  ('restaurants', true, '{}'), ('expiry_tab', true, '{}'), ('cash_on_delivery', true, '{}'),
  ('ai_shopping_assistant', false, '{"reason":"cle IA non configuree"}'),
  ('shop_ai_agents', true, '{}'), ('image_search', true, '{}'), ('sponsored_ads', false, '{}'),
  ('price_tiers', true, '{}'), ('samples', false, '{}'), ('pickup_points', false, '{}'),
  ('voice_messages', false, '{}'), ('video_products', false, '{}'), ('live_shopping', false, '{}'),
  ('orchard_game', false, '{}'), ('subscription_plan', false, '{}'), ('delivery_guarantee', false, '{}')
on conflict (key) do nothing;

create or replace function public.get_feature_flags()
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce(jsonb_object_agg(key, enabled), '{}'::jsonb) from public.feature_flags;
$$;
revoke all on function public.get_feature_flags() from public;
grant execute on function public.get_feature_flags() to anon, authenticated;

create or replace function public.owner_set_feature_flag(p_key text, p_enabled boolean)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if not private.is_owner() then raise exception 'owner_only' using errcode = '42501'; end if;
  insert into public.feature_flags(key, enabled, updated_by, updated_at)
  values (left(p_key, 60), coalesce(p_enabled, false), (select auth.uid()), now())
  on conflict (key) do update
    set enabled = excluded.enabled, updated_by = excluded.updated_by, updated_at = now();
  return public.get_feature_flags();
end;
$$;
revoke all on function public.owner_set_feature_flag(text, boolean) from public, anon;
grant execute on function public.owner_set_feature_flag(text, boolean) to authenticated;
