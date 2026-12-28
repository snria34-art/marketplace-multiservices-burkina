-- Doublons signalés par l'analyse Supabase (28 déc. 2026).
--
-- 1) Index en double sur returns(order_item_id) : idx_fk_returns_80e67180 et
--    idx_returns_order_item ont exactement la même définition. On garde
--    idx_returns_order_item, on retire l'autre.
-- 2) Deux règles de lecture pour les comptes connectés sur product_attributes,
--    product_images et product_variants (une « publique », une « propriétaire »).
--    Aucune n'est fausse : chacune ouvre des lignes que l'autre n'ouvre pas.
--    On les réunit en une seule règle par rôle, sans rien supprimer ni changer
--    aux droits : les visiteurs gardent la règle publique ; la règle « owner_read » (nom gardé)
--    devient la seule des connectés, qui voient
--    les articles publiés OU ceux de leurs boutiques, exactement comme avant.

drop index if exists public.idx_fk_returns_80e67180;

-- product_attributes
alter policy product_attributes_public on public.product_attributes to anon;
alter policy product_attributes_owner_read on public.product_attributes
  using (
    exists (
      select 1
      from public.products p
      join public.shops s on s.id = p.shop_id
      where p.id = product_attributes.product_id
        and p.status = 'ACTIVE'::public.product_status
        and s.status = 'ACTIVE'::public.shop_status
        and s.verification_status = 'VERIFIED'::public.verification_status
        and not (p.is_expirable and p.expiry_date is not null and p.expiry_date < current_date)
    )
    or exists (
      select 1 from public.products p
      where p.id = product_attributes.product_id and private.is_my_shop(p.shop_id)
    )
  );

-- product_images
alter policy product_images_public_read on public.product_images to anon;
alter policy product_images_owner_read on public.product_images
  using (
    exists (
      select 1
      from public.products p
      join public.shops s on s.id = p.shop_id
      where p.id = product_images.product_id
        and p.status = 'ACTIVE'::public.product_status
        and s.status = 'ACTIVE'::public.shop_status
        and s.verification_status = 'VERIFIED'::public.verification_status
        and not (p.is_expirable and p.expiry_date is not null and p.expiry_date < current_date)
    )
    or exists (
      select 1 from public.products p
      where p.id = product_images.product_id
        and (private.is_my_shop(p.shop_id) or private.has_active_seller_access(p.shop_id, 'products'::text))
    )
  );

-- product_variants
alter policy product_variants_public_read on public.product_variants to anon;
alter policy product_variants_owner_read on public.product_variants
  using (
    exists (
      select 1
      from public.products p
      join public.shops s on s.id = p.shop_id
      where p.id = product_variants.product_id
        and p.status = 'ACTIVE'::public.product_status
        and s.status = 'ACTIVE'::public.shop_status
        and s.verification_status = 'VERIFIED'::public.verification_status
        and not (p.is_expirable and p.expiry_date is not null and p.expiry_date < current_date)
    )
    or exists (
      select 1 from public.products p
      where p.id = product_variants.product_id
        and (private.is_my_shop(p.shop_id) or private.has_active_seller_access(p.shop_id, 'products'::text))
    )
  );
