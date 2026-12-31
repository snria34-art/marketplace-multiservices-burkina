-- Inscription : prénom, nom et adresse du client (31 déc. 2026).
--
-- 1. À la création du compte, le prénom et le nom saisis vont dans le profil,
--    et l'adresse saisie devient l'adresse par défaut (« Maison »).
-- 2. Le « Nom affiché » n'est plus rempli d'office avec l'e-mail : il reste
--    vide tant que le client n'en choisit pas un (prénom et nom s'affichent).
-- 3. Les comptes existants dont le « Nom affiché » est leur e-mail le perdent
--    (l'e-mail n'est pas un nom et ne doit pas être montré comme tel).

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path to 'pg_catalog', 'public', 'pg_temp'
as $function$
declare
  v_meta jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
  v_first text := nullif(left(btrim(coalesce(v_meta->>'first_name', '')), 80), '');
  v_last text := nullif(left(btrim(coalesce(v_meta->>'last_name', '')), 80), '');
  v_display text := nullif(left(btrim(coalesce(v_meta->>'display_name', '')), 120), '');
  v_city text := nullif(left(btrim(coalesce(v_meta->>'address_city', '')), 120), '');
  v_line text := nullif(left(btrim(coalesce(v_meta->>'address_line', '')), 300), '');
  v_phone text := nullif(left(btrim(coalesce(v_meta->>'address_phone', '')), 30), '');
  v_recipient text;
begin
  -- Un e-mail n'est jamais un nom affiché.
  if v_display is not null and position('@' in v_display) > 0 then
    v_display := null;
  end if;

  insert into public.profiles(id, first_name, last_name, display_name)
  values (new.id, v_first, v_last, v_display);
  insert into public.user_roles(user_id, role) values (new.id, 'CUSTOMER');

  -- Adresse saisie à l'inscription : jamais bloquante pour la création du compte.
  if v_city is not null and v_line is not null then
    v_recipient := nullif(btrim(concat_ws(' ', v_first, v_last)), '');
    begin
      insert into public.delivery_addresses(
        customer_id, label, recipient_name, phone, address_line, city,
        region, province, sector, is_default)
      values (
        new.id, 'Maison', coalesce(v_recipient, 'Client'), v_phone, v_line, v_city,
        nullif(left(btrim(coalesce(v_meta->>'address_region', '')), 120), ''),
        nullif(left(btrim(coalesce(v_meta->>'address_province', '')), 120), ''),
        nullif(left(btrim(coalesce(v_meta->>'address_sector', '')), 120), ''),
        true);
    exception when others then
      -- L'adresse pourra être ajoutée ensuite (écran « Complétez votre profil »).
      null;
    end;
  end if;

  return new;
end
$function$;

revoke all on function public.handle_new_user() from public, anon, authenticated;
grant execute on function public.handle_new_user() to service_role;

-- Comptes existants : le « Nom affiché » égal à l'e-mail est retiré.
update public.profiles p
set display_name = null
from auth.users u
where u.id = p.id
  and p.display_name is not null
  and lower(btrim(p.display_name)) = lower(btrim(u.email));
