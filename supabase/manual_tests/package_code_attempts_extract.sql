create table if not exists private.package_code_attempts (
  package_id uuid not null references public.order_packages(id) on delete cascade,
  kind text not null check (kind in ('PICKUP','DELIVERY')),
  failures integer not null default 0,
  locked_until timestamptz,
  last_failed_at timestamptz,
  primary key (package_id, kind)
);
alter table private.package_code_attempts enable row level security;
revoke all on private.package_code_attempts from public, anon, authenticated;

-- Renvoie true si le code est bon ; sinon enregistre l'échec et renvoie false.
create or replace function private.check_package_code(
  p_package_id uuid, p_kind text, p_code text, p_expected_hash text)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public, extensions
as $$
declare
  v_row private.package_code_attempts%rowtype;
begin
  select * into v_row from private.package_code_attempts
  where package_id = p_package_id and kind = p_kind for update;

  if found and v_row.locked_until is not null and v_row.locked_until > now() then
    raise exception 'code_attempts_locked'
      using hint = 'Trop d''essais. Réessayez après ' || to_char(v_row.locked_until at time zone 'UTC', 'HH24:MI') || ' UTC.';
  end if;

  if p_expected_hash is not null
     and encode(extensions.digest(trim(p_code), 'sha256'), 'hex') = p_expected_hash then
    delete from private.package_code_attempts where package_id = p_package_id and kind = p_kind;
    return true;
  end if;

  insert into private.package_code_attempts(package_id, kind, failures, last_failed_at)
  values (p_package_id, p_kind, 1, now())
  on conflict (package_id, kind) do update
     set failures = case when private.package_code_attempts.locked_until is not null
                          and private.package_code_attempts.locked_until <= now()
                         then 1 else private.package_code_attempts.failures + 1 end,
         locked_until = case when private.package_code_attempts.locked_until is not null
                              and private.package_code_attempts.locked_until <= now()
                             then null else private.package_code_attempts.locked_until end,
         last_failed_at = now()
  returning * into v_row;

  if v_row.failures >= 5 then
    update private.package_code_attempts set locked_until = now() + interval '30 minutes'
     where package_id = p_package_id and kind = p_kind;
    insert into public.notifications(user_id, type, title, body, data)
    select au.user_id, 'admin_package_code_locked', 'Codes colis : trop d''essais',
           'Un code de ' || case p_kind when 'PICKUP' then 'retrait' else 'livraison' end
           || ' a été bloqué après 5 essais faux.',
           jsonb_build_object('package_id', p_package_id, 'courier_id', (select auth.uid()))
    from public.admin_users au where au.active;
  end if;
  return false;
end;
$$;
revoke all on function private.check_package_code(uuid, text, text, text) from public, anon, authenticated;
