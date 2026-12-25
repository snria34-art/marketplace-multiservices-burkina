-- Réglage « Montrer mon prénom dans les achats groupés » (écran Mon profil) :
-- chaque compte peut changer cette colonne de sa propre ligne (règle
-- profiles_update_own déjà en place).
grant update (group_buy_visible) on public.profiles to authenticated;

-- « Code oublié ? » : la réinitialisation sans le code actuel n'est permise
-- que dans les 10 minutes qui suivent une vraie connexion. Avant, l'heure
-- testée était celle du jeton, renouvelé tout seul environ chaque heure :
-- un téléphone resté connecté pouvait donc changer le code sans le connaître.
-- On prend maintenant l'heure de la connexion inscrite dans le jeton (amr),
-- qui ne change pas quand le jeton est renouvelé.
do $$
declare
  v_def text := pg_get_functiondef('public.set_personal_code(text,text)'::regprocedure);
  v_old text := 'v_fresh := v_iat is not null and v_iat > extract(epoch from now())::bigint - 600;';
  v_new text := 'v_fresh := coalesce((select max((a ->> ''timestamp'')::bigint)
                 from jsonb_array_elements(coalesce(auth.jwt() -> ''amr'', ''[]''::jsonb)) a), 0)
               > extract(epoch from now())::bigint - 600;';
begin
  if strpos(v_def, v_old) = 0 then
    raise exception 'set_personal_code a changé : relire la correction';
  end if;
  execute replace(v_def, v_old, v_new);
end $$;
