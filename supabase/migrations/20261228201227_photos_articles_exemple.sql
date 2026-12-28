-- Photos d'exemple des articles : les dessins sont remplacés par de vraies
-- photos (Wikimedia Commons, crédits dans assets/catalog/credits_articles.json).
-- Les fichiers sont dans assets/demo de la branche main. « ?v=2 » change
-- l'adresse pour que les téléphones ne gardent pas l'ancien dessin en cache.
update public.product_images
set storage_path = 'https://raw.githubusercontent.com/snria34-art/marketplace-multiservices-burkina/refs/heads/main/assets/demo/'
                   || substring(storage_path from '/assets/demo/((products/p|dishes/d)[0-9]{2}\.jpg)')
                   || '?v=2'
where storage_path ~ '^https://raw\.githubusercontent\.com/snria34-art/marketplace-multiservices-burkina/[^?]*/assets/demo/(products/p|dishes/d)[0-9]{2}\.jpg(\?.*)?$';

update public.product_images
set storage_path = 'https://raw.githubusercontent.com/snria34-art/marketplace-multiservices-burkina/refs/heads/main/assets/demo/'
                   || substring(storage_path from '/assets/demo/(v2/products/[a-z0-9-]+-demo-v2\.jpg)')
                   || '?v=2'
where storage_path ~ '^https://raw\.githubusercontent\.com/snria34-art/marketplace-multiservices-burkina/[^?]*/assets/demo/v2/products/[a-z0-9-]+-demo-v2\.jpg(\?.*)?$';
