-- Photos des rayons et des catégories (comme Pinduoduo) : l'administrateur
-- les ajoute depuis l'App (Administration → Photos des catégories).
--  * category_types.image_url (les categories avaient déjà image_url) ;
--  * stockage public « category-media » (lecture publique, écriture admin) ;
--  * admin_set_category_image : enregistre ou retire l'adresse de la photo.

alter table public.category_types add column if not exists image_url text;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('category-media', 'category-media', true, 2097152,
        array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update set public = true, file_size_limit = 2097152,
  allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp'];

drop policy if exists category_media_admin_insert on storage.objects;
create policy category_media_admin_insert on storage.objects
  for insert to authenticated
  with check (bucket_id = 'category-media' and coalesce(private.is_admin(), false));

drop policy if exists category_media_admin_update on storage.objects;
create policy category_media_admin_update on storage.objects
  for update to authenticated
  using (bucket_id = 'category-media' and coalesce(private.is_admin(), false))
  with check (bucket_id = 'category-media' and coalesce(private.is_admin(), false));

drop policy if exists category_media_admin_delete on storage.objects;
create policy category_media_admin_delete on storage.objects
  for delete to authenticated
  using (bucket_id = 'category-media' and coalesce(private.is_admin(), false));

drop policy if exists category_media_public_read on storage.objects;
create policy category_media_public_read on storage.objects
  for select to anon, authenticated
  using (bucket_id = 'category-media');

create or replace function public.admin_set_category_image(
  p_kind text,
  p_id uuid,
  p_url text
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_url text := nullif(trim(coalesce(p_url, '')), '');
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then
    raise exception 'admin_required' using errcode = '42501';
  end if;
  -- Seules les photos déposées dans le stockage de la plateforme sont acceptées.
  if v_url is not null and v_url !~ '^https://[a-z0-9]+\.supabase\.co/storage/v1/object/public/category-media/' then
    raise exception 'invalid_image_url';
  end if;
  if p_kind = 'type' then
    update public.category_types set image_url = v_url where id = p_id;
  elsif p_kind = 'category' then
    update public.categories set image_url = v_url, updated_at = now() where id = p_id;
  else
    raise exception 'invalid_kind';
  end if;
  if not found then raise exception 'not_found'; end if;
end;
$$;
revoke all on function public.admin_set_category_image(text, uuid, text) from public, anon;
grant execute on function public.admin_set_category_image(text, uuid, text) to authenticated;
