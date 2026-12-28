-- Annuaire des partenaires pour l'administration : boutiques (fournisseurs)
-- et livreurs, avec leur statut et les pièces manquantes.
-- Lecture seule, réservée aux administrateurs actifs (même contrôle que
-- admin_pending_sellers). Une pièce manque quand la pièce d'identité (KYC)
-- n'est pas envoyée, ou quand une boutique n'a envoyé aucun document.

create or replace function public.admin_partner_directory()
returns table (
  kind text,
  user_id uuid,
  name text,
  phone text,
  status text,
  missing text[],
  shops jsonb
)
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not private.is_admin() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  return query
  select
    b.kind_v,
    b.user_v,
    b.name_v,
    b.phone_v,
    b.status_v,
    array_remove(array[
      case when b.identity_ok then null else 'pièce d’identité' end,
      case when b.kind_v = 'SELLER' and b.docs_n = 0 then 'documents de boutique' end
    ], null),
    b.shops_v
  from (
    select
      'SELLER'::text as kind_v,
      s.user_id as user_v,
      coalesce(s.business_name, 'Boutique')::text as name_v,
      s.business_phone::text as phone_v,
      s.verification_status::text as status_v,
      exists (
        select 1 from public.kyc_submissions k
        where k.user_id = s.user_id and k.status in ('PENDING', 'APPROVED')
      ) as identity_ok,
      (
        select count(*) from public.seller_documents d
        where d.seller_id = s.id and d.verification_status <> 'REJECTED'
      ) as docs_n,
      coalesce((
        select jsonb_agg(jsonb_build_object(
          'id', sh.id,
          'name', sh.name,
          'status', sh.status::text,
          'verification_status', sh.verification_status::text
        ) order by sh.name)
        from public.shops sh
        where sh.seller_id = s.id
      ), '[]'::jsonb) as shops_v
    from public.sellers s
    union all
    select
      'COURIER'::text,
      pr.id,
      coalesce(
        nullif(trim(coalesce(pr.first_name, '') || ' ' || coalesce(pr.last_name, '')), ''),
        nullif(case when pr.display_name like '%@%' then null else pr.display_name end, ''),
        'Livreur'
      )::text,
      pr.phone::text,
      (case
        when exists (
          select 1 from public.user_roles ur
          where ur.user_id = pr.id and ur.role = 'COURIER'::public.user_role
        ) then 'APPROVED'
        else coalesce(ca.status, 'PENDING')
      end)::text,
      exists (
        select 1 from public.kyc_submissions k
        where k.user_id = pr.id and k.status in ('PENDING', 'APPROVED')
      ),
      0::bigint,
      '[]'::jsonb
    from public.profiles pr
    left join public.courier_applications ca on ca.user_id = pr.id
    where ca.user_id is not null
      or exists (
        select 1 from public.user_roles ur
        where ur.user_id = pr.id and ur.role = 'COURIER'::public.user_role
      )
  ) b
  order by b.kind_v, b.name_v
  limit 1000;
end;
$$;

revoke all on function public.admin_partner_directory() from public, anon;
grant execute on function public.admin_partner_directory() to authenticated;
