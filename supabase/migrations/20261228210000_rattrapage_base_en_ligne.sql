-- Rattrapage : trois changements faits directement sur la base en ligne, sans
-- migration. Avec ce fichier, une base refaite depuis le dépôt est identique à
-- la base en ligne (même empreinte : tables, colonnes, contraintes, index,
-- règles d'accès, droits, déclencheurs, fonctions).
-- Sur la base en ligne, ce fichier ne change rien : tout y existe déjà.

-- 1) admin_run_agent : colonnes préfixées par la table (g.code, g.name,
--    g.finance, g.sort) dans la boucle de l'orchestrateur, comme en ligne.
create or replace function public.admin_run_agent(p_code text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'pg_catalog', 'public'
as $function$
declare a public.ai_agents; v_owner boolean; r jsonb; c record; v_id uuid;
        v_all jsonb := '[]'::jsonb; v_alerts int := 0; v_orders bigint; v_revenue numeric;
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required' using errcode = '42501'; end if;
  v_owner := private.is_owner();
  select * into a from public.ai_agents where code = upper(coalesce(p_code, ''));
  if a.code is null then raise exception 'agent_not_found'; end if;
  if a.finance and not v_owner then raise exception 'owner_only' using errcode = '42501'; end if;

  if a.code = 'ORCHESTRATEUR' then
    for c in select g.code, g.name, g.finance from public.ai_agents g where g.code <> 'ORCHESTRATEUR' order by g.sort loop
      if c.finance and not v_owner then continue; end if;
      r := private.agent_eval(c.code);
      insert into public.ai_agent_runs(agent_code, status, summary, findings, finance, run_by)
      values (c.code, r->>'status', r->>'summary', r->'findings', c.finance, (select auth.uid()));
      if r->>'status' = 'ALERT' then
        v_alerts := v_alerts + 1;
        v_all := v_all || jsonb_build_array(jsonb_build_object('title', c.name || ' : ' || (r->>'summary'),
                                                              'count', jsonb_array_length(r->'findings')));
      end if;
    end loop;
    select count(*) into v_orders from public.orders
     where created_at >= date_trunc('day', now() - interval '1 day') and created_at < date_trunc('day', now());
    v_all := v_all || jsonb_build_array(jsonb_build_object('title', 'Commandes de la veille', 'count', v_orders));
    if v_owner then
      select coalesce(sum(total), 0) into v_revenue from public.orders
       where status::text not in ('PENDING_PAYMENT','CANCELLED','REFUNDED')
         and created_at >= date_trunc('day', now() - interval '1 day') and created_at < date_trunc('day', now());
      v_all := v_all || jsonb_build_array(jsonb_build_object('title', 'Chiffre d''affaires de la veille (FCFA)', 'count', round(v_revenue)));
    end if;
    r := jsonb_build_object('status', case when v_alerts = 0 then 'OK' else 'ALERT' end,
      'summary', case when v_alerts = 0 then 'Rien à signaler.' else v_alerts || ' agent(s) signalent des points à vérifier.' end,
      'findings', v_all);
  else
    r := private.agent_eval(a.code);
  end if;

  insert into public.ai_agent_runs(agent_code, status, summary, findings, finance, run_by)
  values (a.code, r->>'status', r->>'summary', r->'findings', a.finance, (select auth.uid()))
  returning id into v_id;
  return r || jsonb_build_object('id', v_id, 'agent', a.code);
end $function$;

-- 2) et 3) Index sur deux clés étrangères, créés en ligne pour les jointures.
create index if not exists idx_work_sessions_seller on public.work_sessions using btree (seller_id);
create index if not exists idx_company_orders_created_by on public.company_delivery_orders using btree (created_by);
