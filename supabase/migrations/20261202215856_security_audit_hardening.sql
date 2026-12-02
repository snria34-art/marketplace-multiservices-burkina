-- Audit interne/externe du 2026-12-02 : corrections de sécurité.

-- 1. spatial_ref_sys (table PostGIS) : l'API publique (anon/authenticated) avait les droits
--    INSERT/UPDATE/DELETE/TRUNCATE, accordés par supabase_admin et non révocables ici.
--    Un inconnu pouvait vider la table et casser le calcul des distances de livraison.
--    On bloque toute écriture venant des rôles de l'API.
create or replace function private.block_api_writes_spatial_ref_sys()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if current_user in ('anon', 'authenticated') then
    raise exception 'read_only_reference_table' using errcode = '42501';
  end if;
  if tg_level = 'ROW' then
    return coalesce(new, old);
  end if;
  return null;
end;
$$;
revoke all on function private.block_api_writes_spatial_ref_sys() from public, anon, authenticated;

drop trigger if exists spatial_ref_sys_block_api_rows on public.spatial_ref_sys;
create trigger spatial_ref_sys_block_api_rows
  before insert or update or delete on public.spatial_ref_sys
  for each row execute function private.block_api_writes_spatial_ref_sys();
drop trigger if exists spatial_ref_sys_block_api_truncate on public.spatial_ref_sys;
create trigger spatial_ref_sys_block_api_truncate
  before truncate on public.spatial_ref_sys
  for each statement execute function private.block_api_writes_spatial_ref_sys();

-- 2. Prix d'achat groupé : même règle que le prix normal (code personnel récent),
--    y compris si le vendeur modifie le produit directement par l'API.
create or replace function private.tg_price_change_requires_code() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is not null
     and (new.price is distinct from old.price
          or new.group_price is distinct from old.group_price) then
    perform private.require_recent_code();
  end if;
  return new;
end $$;
drop trigger if exists products_price_requires_code on public.products;
create trigger products_price_requires_code before update of price, group_price on public.products
  for each row execute function private.tg_price_change_requires_code();

-- 3. Documents vendeur : un vendeur ne peut pas créer un document déjà « vérifié ».
create or replace function private.force_pending_seller_document()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is not null and not private.is_admin() then
    new.verification_status := 'PENDING';
    new.reviewed_by := null;
    new.reviewed_at := null;
  end if;
  return new;
end;
$$;
revoke all on function private.force_pending_seller_document() from public, anon, authenticated;
drop trigger if exists seller_documents_force_pending on public.seller_documents;
create trigger seller_documents_force_pending before insert on public.seller_documents
  for each row execute function private.force_pending_seller_document();

-- 4. Index en double (signalé par Supabase) : idx_group_buys_product existe déjà.
drop index if exists public.group_buys_product_status_idx;
