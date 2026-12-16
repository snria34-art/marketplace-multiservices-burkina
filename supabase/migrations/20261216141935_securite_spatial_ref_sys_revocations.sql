-- Table de référence PostGIS : l'API (anon, authenticated) ne doit ni écrire, ni supprimer.
revoke insert, update, delete, truncate, references, trigger
  on public.spatial_ref_sys from public, anon, authenticated;
revoke insert, update, delete
  on public.geography_columns, public.geometry_columns from public, anon, authenticated;
