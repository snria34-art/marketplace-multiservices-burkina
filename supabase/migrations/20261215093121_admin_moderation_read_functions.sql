-- Lecture administrateur (modération) : questions des clients sur les produits
-- et demandes d'accès vendeur. Les tables restent fermées aux rôles anon et
-- authenticated ; seules ces fonctions les lisent, après le contrôle du compte
-- administrateur actif (même garde que les actions existantes).

do $$
begin
  perform q.id, q.question, q.answer, p.name, s.name
  from public.product_questions q
  join public.products p on p.id = q.product_id
  left join public.shops s on s.id = p.shop_id
  where false;

  perform r.id, r.requested_scopes, r.reason, r.owner_message, r.status,
          r.submitted_at, r.conversation_id, pr.display_name,
          coalesce(pr.phone, au.phone)
  from private.seller_access_requests r
  left join public.shops s on s.id = r.owner_shop_id
  left join public.profiles pr on pr.id = r.target_user_id
  left join auth.users au on au.id = r.target_user_id
  where false;
end
$$;

create or replace function public.admin_list_product_questions(
  p_status text default 'VISIBLE',
  p_limit integer default 100
)
returns table (
  question_id uuid,
  product_id uuid,
  product_name text,
  shop_name text,
  question text,
  answer text,
  status text,
  created_at timestamptz,
  answered_at timestamptz
)
language plpgsql
stable
security definer
set search_path = pg_catalog, public, private, pg_temp
as $$
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then
    raise exception 'Accès administrateur requis' using errcode = '42501';
  end if;
  if p_status not in ('VISIBLE', 'HIDDEN') then
    raise exception 'Statut de question invalide' using errcode = '22023';
  end if;
  return query
    select q.id,
           q.product_id,
           p.name::text,
           s.name::text,
           q.question,
           q.answer,
           q.status,
           q.created_at,
           q.answered_at
    from public.product_questions q
    join public.products p on p.id = q.product_id
    left join public.shops s on s.id = p.shop_id
    where q.status = p_status
    order by q.created_at desc
    limit least(greatest(coalesce(p_limit, 100), 1), 200);
end;
$$;

create or replace function public.admin_list_seller_access_requests(
  p_status text default 'PENDING_ADMIN_CALL',
  p_limit integer default 100
)
returns table (
  request_id uuid,
  shop_name text,
  requested_scopes text[],
  reason text,
  owner_message text,
  status text,
  submitted_at timestamptz,
  has_conversation boolean,
  requester_name text,
  requester_phone text
)
language plpgsql
stable
security definer
set search_path = pg_catalog, public, private, pg_temp
as $$
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then
    raise exception 'Accès administrateur requis' using errcode = '42501';
  end if;
  if p_status not in ('PENDING_ADMIN_CALL', 'APPROVED', 'REJECTED', 'EXPIRED', 'REVOKED') then
    raise exception 'Statut de demande invalide' using errcode = '22023';
  end if;
  return query
    select r.id,
           s.name::text,
           r.requested_scopes,
           r.reason,
           r.owner_message,
           r.status,
           r.submitted_at,
           (r.conversation_id is not null),
           pr.display_name::text,
           coalesce(pr.phone, au.phone)::text
    from private.seller_access_requests r
    left join public.shops s on s.id = r.owner_shop_id
    left join public.profiles pr on pr.id = r.target_user_id
    left join auth.users au on au.id = r.target_user_id
    where r.status = p_status
    order by r.submitted_at desc
    limit least(greatest(coalesce(p_limit, 100), 1), 200);
end;
$$;

revoke execute on function public.admin_list_product_questions(text, integer) from public, anon;
grant execute on function public.admin_list_product_questions(text, integer) to authenticated, service_role;

revoke execute on function public.admin_list_seller_access_requests(text, integer) from public, anon;
grant execute on function public.admin_list_seller_access_requests(text, integer) to authenticated, service_role;

comment on function public.admin_list_product_questions(text, integer)
  is 'Lecture administrateur des questions des clients sur les produits (modération).';
comment on function public.admin_list_seller_access_requests(text, integer)
  is 'Lecture administrateur des demandes d''accès vendeur en attente d''appel de confirmation.';
