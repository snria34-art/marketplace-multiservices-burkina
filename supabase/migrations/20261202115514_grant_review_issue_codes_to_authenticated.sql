-- La page « Avis » du vendeur lit reviews.issue_codes (motifs structurés :
-- article abîmé, retard...). Les droits colonne n'incluaient pas cette
-- colonne : toute la requête échouait avec « permission denied for table
-- reviews ». Les codes ne contiennent aucune donnée identifiante ; les lignes
-- visibles restent limitées par la politique reviews_read (avis publiés ou
-- avis du client lui-même). customer_id reste non lisible.
grant select (issue_codes) on public.reviews to authenticated;
