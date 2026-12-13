alter table private.return_policy_rules drop constraint if exists return_policy_rules_return_window_hours_check;
alter table private.return_policy_rules add constraint return_policy_rules_return_window_hours_check check (return_window_hours = any (array[24, 48, 72, 168]));
alter table private.return_policy_audit drop constraint if exists return_policy_audit_new_window_hours_check;
alter table private.return_policy_audit add constraint return_policy_audit_new_window_hours_check check (new_window_hours = any (array[24, 48, 72, 168]));
create or replace function private.admin_set_return_window(p_category_id uuid, p_hours integer)
returns boolean language plpgsql security definer set search_path to ''
as $f$
declare v_actor uuid := (select auth.uid()); v_category uuid; v_previous integer;
begin
  if v_actor is null or not private.is_admin() then raise exception 'admin_access_required' using errcode = '42501'; end if;
  if p_hours not in (24, 48, 72, 168) then raise exception 'return_window_must_be_24_48_72_or_168_hours'; end if;
  v_category := coalesce(p_category_id, '00000000-0000-0000-0000-000000000000'::uuid);
  select return_window_hours into v_previous from private.return_policy_rules where category_id = v_category for update;
  insert into private.return_policy_rules(category_id, return_window_hours, updated_at, updated_by)
  values(v_category, p_hours, now(), v_actor)
  on conflict(category_id) do update set return_window_hours = excluded.return_window_hours, updated_at = now(), updated_by = v_actor;
  insert into private.return_policy_audit(category_id, previous_window_hours, new_window_hours, actor_id)
  values(v_category, v_previous, p_hours, v_actor);
  return true;
end;
$f$;
update private.return_policy_rules set return_window_hours = 168, updated_at = now() where category_id = '00000000-0000-0000-0000-000000000000'::uuid;
