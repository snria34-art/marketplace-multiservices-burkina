-- Paiement à la livraison réservé aux clients dont la pièce d'identité
-- (CNIB, passeport…) a été vérifiée par l'équipe (kyc_submissions APPROVED).
-- Réglage « cod.require_kyc » (vrai par défaut) dans platform_settings pour
-- le couper sans nouvelle version.

-- 1. Réglages : require_kyc par défaut + l'état du client connecté.
create or replace function public.cod_settings()
returns jsonb
language sql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
  select jsonb_build_object('enabled', true, 'max_amount', 50000, 'max_open_orders', 2, 'require_kyc', true)
         || coalesce((select value from public.platform_settings where key = 'cod'), '{}'::jsonb)
         || jsonb_build_object(
              'identity_verified',
              exists (select 1 from public.kyc_submissions k
                      where k.user_id = (select auth.uid()) and k.status = 'APPROVED')
            );
$function$;

-- 2. Contrôle côté serveur, au même endroit que les autres règles.
do $$
declare v text; n text;
begin
  v := pg_get_functiondef('public.choose_cash_on_delivery(uuid)'::regprocedure);
  if strpos(v, 'cod_identity_required') > 0 then return; end if;
  n := replace(v,
    '  if not exists (select 1 from public.orders where id = p_order_id and customer_id = v_user) then' || chr(10),
    '  if coalesce((v_settings ->> ''require_kyc'')::boolean, true)' || chr(10) ||
    '     and not coalesce((v_settings ->> ''identity_verified'')::boolean, false) then' || chr(10) ||
    '    raise exception ''cod_identity_required'';' || chr(10) ||
    '  end if;' || chr(10) ||
    '  if not exists (select 1 from public.orders where id = p_order_id and customer_id = v_user) then' || chr(10));
  if n = v then raise exception 'choose_cash_on_delivery_patch_failed'; end if;
  execute n;
end $$;
