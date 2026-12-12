-- Les administrateurs sont dans admin_users (pas dans user_roles).
create or replace function public.delivery_company_register(
  p_name text, p_phone text, p_city text, p_address text default null,
  p_rccm text default null, p_ifu text default null)
returns uuid language plpgsql security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_user uuid := (select auth.uid()); v_id uuid; a record;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  if exists (select 1 from public.delivery_companies where owner_id = v_user) then
    raise exception 'company_already_registered';
  end if;
  insert into public.delivery_companies(owner_id, name, phone, city, address, rccm, ifu)
  values (v_user, trim(p_name), trim(p_phone), trim(p_city),
          nullif(trim(p_address), ''), nullif(trim(p_rccm), ''), nullif(trim(p_ifu), ''))
  returning id into v_id;
  for a in select au.user_id from public.admin_users au where au.active loop
    perform private.company_notify(a.user_id, 'admin_delivery_company_request',
      'Nouvelle entreprise de livraison', trim(p_name) || ' (' || trim(p_city) || ') attend votre validation.',
      jsonb_build_object('company_id', v_id::text));
  end loop;
  return v_id;
end $function$;
