-- Limite les colonnes de public.profiles modifiables par le rôle authenticated
-- aux cinq colonnes écrites par l'application (profile_page.dart) : first_name, last_name, display_name, phone, avatar_url.
-- Les statuts passent par des fonctions SECURITY DEFINER (admin_set_account_status, set_account_status, my_referral,
-- admin_process_account_deletion), qui ne dépendent pas de ces privilèges.
-- Retour arrière : grant update on table public.profiles to authenticated;

begin;

revoke update on table public.profiles from authenticated;
grant update (first_name, last_name, display_name, phone, avatar_url)
  on table public.profiles to authenticated;

commit;
