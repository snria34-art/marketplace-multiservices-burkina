-- Mentions légales de l'exploitant dans les CGU et la politique de
-- confidentialité. L'administration les saisit avec les autres
-- informations de la société ; l'application les affiche à tous.

create or replace function public.admin_set_company_info(p_info jsonb)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_ifu text := private.normalize_ifu(p_info ->> 'ifu');
  v_rate numeric := coalesce(nullif(p_info ->> 'vat_rate', '')::numeric, 18);
  v_capital numeric := nullif(regexp_replace(coalesce(p_info ->> 'capital', ''), '[^0-9]', '', 'g'), '')::numeric;
  v_email text := nullif(lower(trim(coalesce(p_info ->> 'email', ''))), '');
  v_dpo_email text := nullif(lower(trim(coalesce(p_info ->> 'dpo_email', ''))), '');
  v_phone text := nullif(trim(coalesce(p_info ->> 'phone', '')), '');
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  if v_ifu is not null and v_ifu !~ '^[0-9]{8}[A-Z]$' then raise exception 'invalid_ifu'; end if;
  if v_rate < 0 or v_rate > 50 then raise exception 'invalid_vat_rate'; end if;
  if v_email is not null and v_email !~ '^[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}$' then
    raise exception 'invalid_company_email';
  end if;
  if v_dpo_email is not null and v_dpo_email !~ '^[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}$' then
    raise exception 'invalid_dpo_email';
  end if;
  if v_phone is not null and v_phone !~ '^[+0-9][0-9 ()-]{5,28}$' then
    raise exception 'invalid_company_phone';
  end if;

  insert into public.platform_settings(key, value, updated_by, updated_at)
  values ('company', jsonb_strip_nulls(jsonb_build_object(
      'name', nullif(trim(coalesce(p_info ->> 'name', '')), ''),
      'legal_form', nullif(trim(coalesce(p_info ->> 'legal_form', '')), ''),
      'capital', v_capital,
      'ifu', v_ifu,
      'rccm', nullif(upper(trim(coalesce(p_info ->> 'rccm', ''))), ''),
      'regime', nullif(upper(trim(coalesce(p_info ->> 'regime', ''))), ''),
      'tax_office', nullif(trim(coalesce(p_info ->> 'tax_office', '')), ''),
      'address', nullif(trim(coalesce(p_info ->> 'address', '')), ''),
      'email', v_email,
      'phone', v_phone,
      'dpo_name', nullif(trim(coalesce(p_info ->> 'dpo_name', '')), ''),
      'dpo_email', v_dpo_email,
      'vat_rate', v_rate)), (select auth.uid()), now())
  on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
end;
$$;

revoke all on function public.admin_set_company_info(jsonb) from public, anon;
grant execute on function public.admin_set_company_info(jsonb) to authenticated;

-- Seules les mentions publiques sortent : pas le régime fiscal, le service
-- des impôts ni le taux de TVA.
create or replace function public.company_legal_notice()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((
    select jsonb_strip_nulls(jsonb_build_object(
      'name', s.value ->> 'name',
      'legal_form', s.value ->> 'legal_form',
      'capital', s.value -> 'capital',
      'rccm', s.value ->> 'rccm',
      'ifu', s.value ->> 'ifu',
      'address', s.value ->> 'address',
      'email', s.value ->> 'email',
      'phone', s.value ->> 'phone',
      'dpo_name', s.value ->> 'dpo_name',
      'dpo_email', s.value ->> 'dpo_email'))
    from public.platform_settings s
    where s.key = 'company'), '{}'::jsonb);
$$;

revoke all on function public.company_legal_notice() from public;
grant execute on function public.company_legal_notice() to anon, authenticated;
