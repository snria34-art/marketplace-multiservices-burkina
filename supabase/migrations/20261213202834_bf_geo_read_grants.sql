-- Lecture des villes, quartiers et secteurs par l'application.
-- Les politiques de lecture (RLS) existaient, mais aucun droit SELECT n'était
-- accordé aux rôles anon et authenticated : l'écran « Villes et secteurs »
-- affichait « Liste des villes indisponible ». Données publiques de référence,
-- lecture seule ; l'écriture reste réservée aux administrateurs par RLS.

grant select on table
  public.bf_regions,
  public.bf_provinces,
  public.bf_communes,
  public.bf_sectors,
  public.bf_quartiers
to anon, authenticated;
