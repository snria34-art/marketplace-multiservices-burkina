-- Termes interdits : un produit actif dont le nom ou la description reçoit un terme interdit
-- (armes, drogues, faux documents, contrefaçons) repasse en examen et un dossier de modération est ouvert.
-- Les administrateurs ne sont pas concernés. La liste est modifiable par le propriétaire en base.

create table if not exists public.prohibited_terms (
  term text primary key check (term = lower(term)),
  reason text not null default 'Produit interdit',
  active boolean not null default true,
  created_at timestamptz not null default now()
);
alter table public.prohibited_terms enable row level security;
revoke all on public.prohibited_terms from anon, authenticated;

insert into public.prohibited_terms(term, reason) values
  ('fusil', 'Arme'), ('pistolet', 'Arme'), ('revolver', 'Arme'), ('kalachnikov', 'Arme'),
  ('arme a feu', 'Arme'), ('munition', 'Arme'), ('munitions', 'Arme'),
  ('explosif', 'Explosif'), ('explosifs', 'Explosif'), ('dynamite', 'Explosif'),
  ('cocaine', 'Drogue'), ('heroine', 'Drogue'), ('cannabis', 'Drogue'), ('marijuana', 'Drogue'),
  ('tramadol', 'Médicament contrôlé'), ('faux billet', 'Faux document'), ('faux billets', 'Faux document'),
  ('faux passeport', 'Faux document'), ('faux documents', 'Faux document'),
  ('contrefacon', 'Contrefaçon'), ('organe humain', 'Interdit')
on conflict (term) do nothing;

create or replace function private.product_prohibited_term(p_text text)
returns text
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select t.term from public.prohibited_terms t
   where t.active
     and translate(lower(coalesce(p_text, '')), 'àâäéèêëîïôöùûüç', 'aaaeeeeiioouuuc')
         ~ ('(^|[^a-z])' || replace(t.term, ' ', '[ ]+') || '([^a-z]|$)')
   order by length(t.term) desc limit 1;
$$;
revoke all on function private.product_prohibited_term(text) from public, anon, authenticated;

create or replace function private.flag_prohibited_product()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare v_term text;
begin
  if auth.uid() is null or public.is_admin_actor() then return new; end if;
  if tg_op = 'UPDATE' and new.name is not distinct from old.name
     and new.description is not distinct from old.description then
    return new;
  end if;
  v_term := private.product_prohibited_term(coalesce(new.name, '') || ' ' || coalesce(new.description, ''));
  if v_term is null then return new; end if;
  if new.status = 'ACTIVE'::public.product_status then
    new.status := 'PENDING_REVIEW'::public.product_status;
  end if;
  insert into public.moderation_cases(entity_type, entity_id, reason, severity, status)
  values ('PRODUCT', new.id, 'Terme interdit détecté : ' || v_term, 'HIGH', 'OPEN');
  return new;
end $$;

drop trigger if exists products_flag_prohibited on public.products;
create trigger products_flag_prohibited
  before insert or update of name, description on public.products
  for each row execute function private.flag_prohibited_product();

-- Gestion de la liste par le propriétaire.
create or replace function public.owner_prohibited_terms()
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  perform private.require_active_account();
  if not private.is_owner() then raise exception 'owner_only' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('term', term, 'reason', reason, 'active', active) order by term)
                   from public.prohibited_terms), '[]'::jsonb);
end $$;
revoke all on function public.owner_prohibited_terms() from public, anon;
grant execute on function public.owner_prohibited_terms() to authenticated;

create or replace function public.owner_set_prohibited_term(p_term text, p_reason text, p_active boolean)
returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare v text := translate(lower(trim(coalesce(p_term, ''))), 'àâäéèêëîïôöùûüç', 'aaaeeeeiioouuuc');
begin
  perform private.require_active_account();
  if not private.is_owner() then raise exception 'owner_only' using errcode = '42501'; end if;
  if length(v) < 3 or length(v) > 60 or v !~ '^[a-z0-9 ]+$' then raise exception 'term_invalid'; end if;
  insert into public.prohibited_terms(term, reason, active)
  values (v, left(coalesce(nullif(trim(p_reason), ''), 'Produit interdit'), 80), coalesce(p_active, true))
  on conflict (term) do update set reason = excluded.reason, active = excluded.active;
end $$;
revoke all on function public.owner_set_prohibited_term(text, text, boolean) from public, anon;
grant execute on function public.owner_set_prohibited_term(text, text, boolean) to authenticated;
