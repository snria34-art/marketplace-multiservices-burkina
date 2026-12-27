-- Petits défauts (27 déc. 2026) : un article archivé pendant sa validation.
--
--   • seller_archive_product(id, true) : un article « en attente de
--     validation » archivé n'a plus de demande ouverte chez l'équipe (la
--     demande AI_PRODUCT_REVIEW est close). Sorti des archives, il redemande
--     une validation (private.queue_product_review), sauf si l'équipe l'a
--     refusé entre-temps : il reste alors « Retiré de la vente ».
--   • private.admin_decide_catalog_finding et le masquage automatique
--     (private.auto_suppress_high_risk_listing) ne changent plus le statut
--     d'un article ARCHIVED : la décision est notée, l'article reste dans les
--     archives. Une restriction éventuelle garde le statut d'avant l'archive.
begin;

-- 1. Archiver / sortir des archives.
create or replace function public.seller_archive_product(
  p_product_id uuid,
  p_archived boolean
)
returns text
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
declare
  v_user uuid := (select auth.uid());
  v_product public.products%rowtype;
  v_previous public.product_status;
  v_status public.product_status;
  v_restricted boolean;
begin
  perform private.require_active_account();
  if v_user is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if p_archived is null then
    raise exception 'archived_required' using errcode = '22023';
  end if;

  select * into v_product from public.products where id = p_product_id for update;
  if v_product.id is null then
    raise exception 'product_not_found' using errcode = 'P0002';
  end if;
  if not private.seller_can_edit_product(p_product_id) then
    raise exception 'product_not_owned' using errcode = '42501';
  end if;

  if p_archived then
    if v_product.status = 'ARCHIVED'::public.product_status then
      return 'ARCHIVED';
    end if;
    insert into private.seller_archived_products(product_id, previous_status, archived_by, archived_at)
    values (p_product_id, v_product.status, v_user, now())
    on conflict (product_id) do update
      set previous_status = excluded.previous_status,
          archived_by = excluded.archived_by,
          archived_at = excluded.archived_at;
    -- Un article en vente devient « retiré par le vendeur » : il pourra
    -- revenir en vente sans nouvelle validation.
    if v_product.status = 'ACTIVE'::public.product_status then
      insert into private.seller_paused_products(product_id, paused_by, paused_at, needs_review)
      values (p_product_id, v_user, now(), false)
      on conflict (product_id) do update
        set paused_by = excluded.paused_by, paused_at = excluded.paused_at;
    end if;
    -- En attente de validation : la demande à l'équipe est annulée (elle
    -- sera refaite à la sortie des archives).
    if v_product.status = 'PENDING_REVIEW'::public.product_status then
      update private.catalog_moderation_findings
         set status = 'CLEARED',
             reviewed_by = null,
             reviewed_at = now(),
             review_notes = 'Demande annulée : article archivé par le vendeur.'
       where product_id = p_product_id
         and rule_code = 'AI_PRODUCT_REVIEW'
         and status in ('OPEN', 'UNDER_REVIEW');
    end if;
    update public.products set status = 'ARCHIVED', updated_at = now()
     where id = p_product_id;
    return 'ARCHIVED';
  end if;

  if v_product.status <> 'ARCHIVED'::public.product_status then
    raise exception 'product_not_archived' using errcode = '22023';
  end if;

  select previous_status into v_previous
  from private.seller_archived_products where product_id = p_product_id;
  -- Archivé hors de cette fonction (équipe, ancienne version) : brouillon.
  v_previous := coalesce(v_previous, 'DRAFT'::public.product_status);

  v_restricted := exists (select 1 from private.product_listing_restrictions r
                          where r.product_id = p_product_id and r.active);

  if v_previous = 'ACTIVE'::public.product_status then
    v_status := 'INACTIVE';
  elsif v_previous = 'PENDING_REVIEW'::public.product_status and v_restricted then
    -- Refusé ou mis en attente par l'équipe pendant l'archive.
    v_status := 'INACTIVE';
  else
    v_status := v_previous;
  end if;

  update public.products set status = v_status, updated_at = now()
   where id = p_product_id;
  delete from private.seller_archived_products where product_id = p_product_id;

  if v_status = 'PENDING_REVIEW'::public.product_status then
    -- La demande annulée à l'archivage est refaite.
    perform private.queue_product_review(p_product_id);
  end if;

  if v_previous = 'ACTIVE'::public.product_status
     and exists (select 1 from private.seller_paused_products sp
                 where sp.product_id = p_product_id)
     and not v_restricted
     and not (v_product.is_expirable and v_product.expiry_date is not null
              and v_product.expiry_date < current_date) then
    -- Mêmes règles que la remise en vente (nouvelle validation si besoin).
    return public.seller_set_product_on_sale(p_product_id, true);
  end if;

  return v_status::text;
end;
$function$;

revoke all on function public.seller_archive_product(uuid, boolean) from public, anon;
grant execute on function public.seller_archive_product(uuid, boolean) to authenticated;

-- 2. Décision de l'équipe : un article archivé reste archivé.
create or replace function private.admin_decide_catalog_finding(
  p_finding_id uuid,
  p_decision text,
  p_note text
) returns boolean
language plpgsql
security definer
set search_path=''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_product uuid;
  v_previous text;
  v_target_status text;
  v_decision text := upper(trim(p_decision));
  v_seller_user uuid;
begin
  if v_uid is null or not private.is_active_account() or not public.is_admin_actor() then
    raise exception 'admin_access_required';
  end if;
  if length(trim(coalesce(p_note,''))) < 3 or length(p_note)>2000 then
    raise exception 'decision_note_required';
  end if;
  select f.product_id,s.user_id into v_product,v_seller_user
  from private.catalog_moderation_findings f
  join public.products p on p.id=f.product_id
  join public.shops sh on sh.id=p.shop_id
  join public.sellers s on s.id=sh.seller_id
  where f.id=p_finding_id for update of f;
  if v_product is null then raise exception 'finding_not_found'; end if;

  if v_decision='REQUEST_INFO' then
    update private.catalog_moderation_findings
    set status='UNDER_REVIEW',reviewed_by=v_uid,reviewed_at=now(),review_notes=trim(p_note)
    where id=p_finding_id;
    -- Article archivé : on garde le statut d'avant l'archive.
    select case when p.status='ARCHIVED'
                then coalesce(a.previous_status::text,'DRAFT')
                else p.status::text end
      into v_previous
    from public.products p
    left join private.seller_archived_products a on a.product_id=p.id
    where p.id=v_product for update of p;
    insert into private.product_listing_restrictions(product_id,finding_id,previous_status,reason,applied_by)
    values(v_product,p_finding_id,v_previous,trim(p_note),v_uid)
    on conflict (product_id) where active do nothing;
    update public.products set status='INACTIVE',updated_at=now()
    where id=v_product and status not in ('INACTIVE','ARCHIVED');
    insert into private.catalog_moderation_audit(finding_id,product_id,actor_id,action,note)
    values(p_finding_id,v_product,v_uid,'LISTING_SUPPRESSED',trim(p_note));
    insert into public.notifications(user_id,type,title,body,data)
    values(v_seller_user,'CATALOG_MODERATION','Explication demandée pour votre annonce',trim(p_note),
      jsonb_build_object('finding_id',p_finding_id,'product_id',v_product,'action','SELLER_RESPONSE'));

  elsif v_decision='CLEAR' then
    update private.catalog_moderation_findings
    set status='CLEARED',reviewed_by=v_uid,reviewed_at=now(),review_notes=trim(p_note)
    where id=p_finding_id;
    if not exists(
      select 1 from private.catalog_moderation_findings f
      where f.product_id=v_product and f.id<>p_finding_id
        and f.status in ('OPEN','UNDER_REVIEW','REJECTED')
    ) then
      update private.product_listing_restrictions
      set active=false,restored_by=v_uid,restored_at=now()
      where product_id=v_product and active=true
      returning previous_status into v_previous;
      if v_previous is not null then
        v_target_status := case
          when v_previous in ('ACTIVE','PENDING_REVIEW','DRAFT') then 'ACTIVE'
          else v_previous
        end;
        -- Un article archivé n'est pas touché (status = 'INACTIVE').
        update public.products
        set status=v_target_status::public.product_status,updated_at=now()
        where id=v_product and status='INACTIVE';
        insert into private.catalog_moderation_audit(finding_id,product_id,actor_id,action,note)
        values(p_finding_id,v_product,v_uid,'LISTING_RESTORED',trim(p_note));
      else
        update public.products set status='ACTIVE',updated_at=now()
        where id=v_product and status='PENDING_REVIEW';
      end if;
    end if;
    insert into public.notifications(user_id,type,title,body,data)
    values(v_seller_user,'CATALOG_MODERATION','Votre annonce a été validée',trim(p_note),
      jsonb_build_object('finding_id',p_finding_id,'product_id',v_product,'action','CLEARED'));

  elsif v_decision='REJECT' then
    update private.catalog_moderation_findings
    set status='REJECTED',reviewed_by=v_uid,reviewed_at=now(),review_notes=trim(p_note)
    where id=p_finding_id;
    select case when p.status='ARCHIVED'
                then coalesce(a.previous_status::text,'DRAFT')
                else p.status::text end
      into v_previous
    from public.products p
    left join private.seller_archived_products a on a.product_id=p.id
    where p.id=v_product for update of p;
    insert into private.product_listing_restrictions(product_id,finding_id,previous_status,reason,applied_by)
    values(v_product,p_finding_id,v_previous,trim(p_note),v_uid)
    on conflict (product_id) where active do nothing;
    update public.products set status='INACTIVE',updated_at=now()
    where id=v_product and status not in ('INACTIVE','ARCHIVED');
    insert into private.catalog_moderation_audit(finding_id,product_id,actor_id,action,note)
    values(p_finding_id,v_product,v_uid,'LISTING_SUPPRESSED',trim(p_note));
    insert into public.notifications(user_id,type,title,body,data)
    values(v_seller_user,'CATALOG_MODERATION','Votre annonce a été retirée temporairement des listings',trim(p_note),
      jsonb_build_object('finding_id',p_finding_id,'product_id',v_product,'action','REJECTED'));
  else
    raise exception 'invalid_decision';
  end if;

  insert into private.catalog_moderation_audit(finding_id,product_id,actor_id,action,note)
  values(p_finding_id,v_product,v_uid,
    case v_decision when 'REQUEST_INFO' then 'REQUEST_INFO' when 'CLEAR' then 'CLEARED' else 'REJECTED' end,
    trim(p_note));
  return true;
end;
$$;

revoke all on function private.admin_decide_catalog_finding(uuid,text,text) from public,anon;
grant execute on function private.admin_decide_catalog_finding(uuid,text,text) to authenticated;

-- 3. Masquage automatique d'un risque élevé : un article archivé reste archivé.
create or replace function private.auto_suppress_high_risk_listing()
returns trigger language plpgsql security definer set search_path='' as $$
declare v_seller_user uuid; v_previous_status text; v_inserted integer;
begin
  if new.status <> 'OPEN' or new.severity not in ('HIGH','CRITICAL') then return new; end if;
  select case when p.status='ARCHIVED'
              then coalesce(a.previous_status::text,'DRAFT')
              else p.status::text end,
         s.user_id
    into v_previous_status,v_seller_user
  from public.products p
  join public.shops sh on sh.id=p.shop_id
  join public.sellers s on s.id=sh.seller_id
  left join private.seller_archived_products a on a.product_id=p.id
  where p.id=new.product_id
  for update of p;
  if v_seller_user is null then return new; end if;
  insert into private.product_listing_restrictions(
    product_id,finding_id,previous_status,reason,applied_by,applied_source
  ) values (
    new.product_id,new.id,v_previous_status,
    left(coalesce(new.explanation,'Risque élevé détecté; contrôle administratif requis.'),2000),
    null,'AUTOMATED_GUARD'
  )
  on conflict (product_id) where active do nothing;
  get diagnostics v_inserted = row_count;
  if v_inserted > 0 then
    update public.products set status='INACTIVE',updated_at=now()
    where id=new.product_id and status not in ('INACTIVE','ARCHIVED');
    insert into public.notifications(user_id,type,title,body,data)
    values(
      v_seller_user,'CATALOG_MODERATION','Annonce temporairement masquée pour vérification',
      'Une vérification est nécessaire avant la remise en vente de cet article. Votre boutique, vos commandes, vos données et votre solde ne sont pas supprimés ni bloqués. Motif : ' || left(coalesce(new.explanation,''),500),
      jsonb_build_object('finding_id',new.id,'product_id',new.product_id,'action','AUTO_LISTING_SUPPRESSED')
    );
  end if;
  return new;
end;
$$;
revoke all on function private.auto_suppress_high_risk_listing() from public,anon,authenticated;

commit;
