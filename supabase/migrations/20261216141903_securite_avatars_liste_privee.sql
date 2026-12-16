-- Photos de profil : le bucket reste public (URL directes inchangées), mais la liste et le
-- téléchargement par l'API ne sont plus ouverts à tous. Chaque utilisateur ne voit que ses
-- propres fichiers ; l'envoi et la suppression restent inchangés.
drop policy if exists avatars_public_read on storage.objects;
drop policy if exists v64_avatars_authenticated_read on storage.objects;
drop policy if exists avatars_owner_select on storage.objects;
create policy avatars_owner_select on storage.objects
  for select to authenticated
  using (
    bucket_id = 'avatars'
    and (
      owner_id = (select auth.uid())::text
      or (storage.foldername(name))[1] = (select auth.uid())::text
    )
  );
