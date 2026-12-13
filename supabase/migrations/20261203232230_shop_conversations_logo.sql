-- Boîte « Messages » façon Pinduoduo : le logo de la boutique s'affiche à
-- côté de chaque discussion. Aucune donnée personnelle ajoutée.
do $$
declare
  v_def text;
  v_new text;
begin
  v_def := pg_get_functiondef('public.my_shop_conversations()'::regprocedure);
  if position($p$'logo_url'$p$ in v_def) = 0 then
    v_new := replace(v_def,
      $a$'id', c.id, 'last_message_at', c.last_message_at,$a$,
      $b$'id', c.id, 'shop_id', sh.id, 'logo_url', sh.logo_url, 'last_message_at', c.last_message_at,$b$);
    if v_new = v_def then raise exception 'patch my_shop_conversations: motif introuvable'; end if;
    execute v_new;
  end if;
end;
$$;
