-- Photos d'exemple : la mention « Photo d'exemple » passe en haut au centre,
-- pour ne plus se cacher sous le bouton retour de la fiche article.
-- Les nouvelles images sont dans assets/demo de la branche main ; seules les
-- photos d'exemple des produits (p01 à p24) et des plats (d01 à d04) changent.
update public.product_images
set storage_path = 'https://raw.githubusercontent.com/snria34-art/marketplace-multiservices-burkina/refs/heads/main/assets/demo/'
                   || substring(storage_path from '/assets/demo/((products/p|dishes/d)[0-9]{2}\.jpg)$')
where storage_path ~ '^https://raw\.githubusercontent\.com/snria34-art/marketplace-multiservices-burkina/refs/heads/claude/app-android-2026-12-03/assets/demo/(products/p|dishes/d)[0-9]{2}\.jpg$';
