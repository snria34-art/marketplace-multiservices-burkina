-- Centre d'aide : demandes d'assistance des utilisateurs et réponses de l'administration.
-- Le support ne voit ni téléphone ni adresse : seulement le prénom ou le nom affiché.

create or replace function public.open_support_ticket(p_subject text, p_category text, p_body text)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid()); v_id uuid; v_subject text := trim(coalesce(p_subject, ''));
  v_body text := trim(coalesce(p_body, ''));
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  if length(v_subject) < 3 or length(v_subject) > 120 then raise exception 'subject_invalid'; end if;
  if length(v_body) < 5 or length(v_body) > 4000 then raise exception 'message_invalid'; end if;
  if coalesce(p_category, '') not in ('COMMANDE','PAIEMENT','LIVRAISON','COMPTE','VENDEUR','AUTRE') then
    raise exception 'category_invalid';
  end if;
  if (select count(*) from public.support_tickets where requester_id = v_user and status <> 'CLOSED') >= 5 then
    raise exception 'too_many_open_tickets';
  end if;
  insert into public.support_tickets(requester_id, subject, category, priority, status)
  values (v_user, v_subject, p_category, 'NORMAL', 'OPEN') returning id into v_id;
  insert into public.support_messages(ticket_id, sender_id, body) values (v_id, v_user, v_body);
  insert into public.notifications(user_id, type, title, body, data)
  select au.user_id, 'admin_support_ticket', 'Nouvelle demande d''aide', v_subject, jsonb_build_object('ticket_id', v_id)
    from public.admin_users au where au.active;
  return v_id;
end $$;
revoke all on function public.open_support_ticket(text, text, text) from public, anon;
grant execute on function public.open_support_ticket(text, text, text) to authenticated;

create or replace function public.my_support_tickets()
returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'subject', t.subject, 'category', t.category,
           'status', t.status, 'created_at', t.created_at, 'updated_at', t.updated_at) order by t.updated_at desc), '[]'::jsonb)
  from public.support_tickets t where t.requester_id = (select auth.uid());
$$;
revoke all on function public.my_support_tickets() from public, anon;
grant execute on function public.my_support_tickets() to authenticated;

create or replace function public.support_ticket_thread(p_ticket_id uuid)
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v_user uuid := (select auth.uid()); t public.support_tickets%rowtype; v_admin boolean := coalesce(private.is_admin(), false);
begin
  perform private.require_active_account();
  select * into t from public.support_tickets where id = p_ticket_id;
  if not found or (t.requester_id <> v_user and not v_admin) then raise exception 'ticket_not_found'; end if;
  return jsonb_build_object(
    'ticket', jsonb_build_object('id', t.id, 'subject', t.subject, 'category', t.category, 'status', t.status,
                                 'created_at', t.created_at),
    'messages', coalesce((select jsonb_agg(jsonb_build_object('body', m.body, 'created_at', m.created_at,
        'author', case when m.sender_id = t.requester_id then (case when v_admin then 'Client' else 'Vous' end) else 'Support' end)
        order by m.created_at) from public.support_messages m where m.ticket_id = t.id), '[]'::jsonb));
end $$;
revoke all on function public.support_ticket_thread(uuid) from public, anon;
grant execute on function public.support_ticket_thread(uuid) to authenticated;

create or replace function public.support_reply(p_ticket_id uuid, p_body text)
returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare v_user uuid := (select auth.uid()); t public.support_tickets%rowtype;
        v_admin boolean := coalesce(private.is_admin(), false); v_body text := trim(coalesce(p_body, ''));
begin
  perform private.require_active_account();
  if length(v_body) < 1 or length(v_body) > 4000 then raise exception 'message_invalid'; end if;
  select * into t from public.support_tickets where id = p_ticket_id for update;
  if not found or (t.requester_id <> v_user and not v_admin) then raise exception 'ticket_not_found'; end if;
  if t.status = 'CLOSED' then raise exception 'ticket_closed'; end if;
  insert into public.support_messages(ticket_id, sender_id, body) values (t.id, v_user, v_body);
  update public.support_tickets set updated_at = now(),
         status = case when v_admin and t.requester_id <> v_user then 'ANSWERED' else 'OPEN' end
   where id = t.id;
  if v_admin and t.requester_id <> v_user then
    insert into public.notifications(user_id, type, title, body, data)
    values (t.requester_id, 'support_reply', 'Réponse du support', t.subject, jsonb_build_object('ticket_id', t.id));
  end if;
end $$;
revoke all on function public.support_reply(uuid, text) from public, anon;
grant execute on function public.support_reply(uuid, text) to authenticated;

create or replace function public.admin_support_tickets(p_status text default null)
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'subject', t.subject, 'category', t.category,
      'status', t.status, 'created_at', t.created_at, 'updated_at', t.updated_at,
      'requester', (select coalesce(nullif(display_name, ''), first_name) from public.profiles where id = t.requester_id))
      order by case t.status when 'OPEN' then 0 when 'ANSWERED' then 1 else 2 end, t.updated_at desc)
    from public.support_tickets t where p_status is null or t.status = p_status), '[]'::jsonb);
end $$;
revoke all on function public.admin_support_tickets(text) from public, anon;
grant execute on function public.admin_support_tickets(text) to authenticated;

create or replace function public.close_support_ticket(p_ticket_id uuid)
returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare v_user uuid := (select auth.uid());
begin
  perform private.require_active_account();
  update public.support_tickets set status = 'CLOSED', updated_at = now()
   where id = p_ticket_id and (requester_id = v_user or coalesce(private.is_admin(), false));
  if not found then raise exception 'ticket_not_found'; end if;
end $$;
revoke all on function public.close_support_ticket(uuid) from public, anon;
grant execute on function public.close_support_ticket(uuid) to authenticated;
