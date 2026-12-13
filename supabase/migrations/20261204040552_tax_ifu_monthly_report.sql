-- Fiscalité Burkina Faso : IFU des vendeurs et rapport mensuel.
-- L'application ne déclare rien elle-même : elle prépare, par IFU, les
-- chiffres du mois que le comptable reporte sur eSINTAX (TVA et retenues
-- au plus tard le 15 du mois suivant). Taux et modalités à faire valider
-- par un fiscaliste (art. 299-4 et 334-5 du CGI, loi de finances 2025).

-- ---------------------------------------------------------------- Vendeurs
alter table public.sellers add column if not exists ifu text;
alter table public.sellers add column if not exists rccm text;
alter table public.sellers add column if not exists tax_regime text
  check (tax_regime is null or tax_regime in ('RNI', 'RSI', 'CME_DECLARATIF', 'CME_FORFAIT', 'CSE', 'RND'));
alter table public.sellers add column if not exists vat_registered boolean not null default false;
alter table public.sellers add column if not exists tax_office text;
alter table public.sellers add column if not exists ifu_status text not null default 'NONE'
  check (ifu_status in ('NONE', 'FORMAT_OK', 'VERIFIED', 'REJECTED'));
alter table public.sellers add column if not exists ifu_verified_at timestamptz;
alter table public.sellers add column if not exists ifu_verified_by uuid references auth.users(id) on delete set null;
create unique index if not exists sellers_ifu_unique on public.sellers(ifu) where ifu is not null;
create index if not exists sellers_ifu_verified_by_idx on public.sellers(ifu_verified_by);

-- IFU : 8 chiffres + 1 lettre (la lettre de contrôle n'est pas publiée par
-- la DGI : seul le format est vérifié, l'admin confirme ensuite à la main).
create or replace function private.normalize_ifu(p_ifu text)
returns text
language sql
immutable
set search_path = ''
as $$
  select nullif(regexp_replace(upper(regexp_replace(coalesce(p_ifu, ''), '^\s*IFU\s*[:°n]*', '', 'i')), '[^0-9A-Z]', '', 'g'), '');
$$;

create or replace function public.seller_set_tax_info(p_ifu text, p_rccm text, p_regime text,
                                                      p_vat_registered boolean, p_tax_office text)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_seller uuid := private.owned_seller_id((select auth.uid()));
  v_ifu text := private.normalize_ifu(p_ifu);
  v_regime text := nullif(upper(trim(coalesce(p_regime, ''))), '');
  v_old text;
begin
  perform private.require_active_account();
  if v_seller is null then raise exception 'seller_required' using errcode = '42501'; end if;
  if v_ifu is not null and v_ifu !~ '^[0-9]{8}[A-Z]$' then raise exception 'invalid_ifu'; end if;
  if v_regime is not null and v_regime not in ('RNI', 'RSI', 'CME_DECLARATIF', 'CME_FORFAIT', 'CSE', 'RND') then
    raise exception 'invalid_regime';
  end if;
  if v_ifu is not null and exists (select 1 from public.sellers where ifu = v_ifu and id <> v_seller) then
    raise exception 'ifu_taken';
  end if;
  select ifu into v_old from public.sellers where id = v_seller;
  update public.sellers set
    ifu = v_ifu,
    rccm = nullif(upper(trim(coalesce(p_rccm, ''))), ''),
    tax_regime = v_regime,
    vat_registered = coalesce(p_vat_registered, false),
    tax_office = nullif(trim(coalesce(p_tax_office, '')), ''),
    ifu_status = case when v_ifu is null then 'NONE'
                      when v_ifu is distinct from v_old then 'FORMAT_OK'
                      else ifu_status end,
    ifu_verified_at = case when v_ifu is distinct from v_old then null else ifu_verified_at end,
    ifu_verified_by = case when v_ifu is distinct from v_old then null else ifu_verified_by end,
    updated_at = now()
  where id = v_seller;
  return (select jsonb_build_object('ifu', ifu, 'rccm', rccm, 'tax_regime', tax_regime, 'vat_registered', vat_registered,
                                    'tax_office', tax_office, 'ifu_status', ifu_status)
          from public.sellers where id = v_seller);
end;
$$;
revoke all on function public.seller_set_tax_info(text, text, text, boolean, text) from public, anon;
grant execute on function public.seller_set_tax_info(text, text, text, boolean, text) to authenticated;

create or replace function public.my_tax_info()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare v_seller uuid := private.owned_seller_id((select auth.uid()));
begin
  perform private.require_active_account();
  if v_seller is null then return null; end if;
  return (select jsonb_build_object('ifu', ifu, 'rccm', rccm, 'tax_regime', tax_regime, 'vat_registered', vat_registered,
                                    'tax_office', tax_office, 'ifu_status', ifu_status, 'business_name', business_name)
          from public.sellers where id = v_seller);
end;
$$;
revoke all on function public.my_tax_info() from public, anon;
grant execute on function public.my_tax_info() to authenticated;

create or replace function public.admin_verify_seller_ifu(p_seller_id uuid, p_ok boolean)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare v_user uuid;
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  update public.sellers set ifu_status = case when p_ok then 'VERIFIED' else 'REJECTED' end,
         ifu_verified_at = now(), ifu_verified_by = (select auth.uid())
   where id = p_seller_id and ifu is not null
  returning user_id into v_user;
  if v_user is null then raise exception 'ifu_missing'; end if;
  insert into public.notifications(user_id, type, title, body, data)
  values (v_user, case when p_ok then 'ifu_verified' else 'ifu_rejected' end,
          case when p_ok then 'IFU vérifié' else 'IFU à corriger' end,
          case when p_ok then 'Votre IFU a été vérifié par l’administration.'
               else 'Votre IFU n’a pas pu être vérifié : corrigez-le dans Espace vendeur → Informations fiscales.' end,
          jsonb_build_object('seller', true));
end;
$$;
revoke all on function public.admin_verify_seller_ifu(uuid, boolean) from public, anon;
grant execute on function public.admin_verify_seller_ifu(uuid, boolean) to authenticated;

-- ---------------------------------------------------------------- Société (plateforme)
create or replace function public.admin_company_info()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  return coalesce((select value from public.platform_settings where key = 'company'), '{}'::jsonb);
end;
$$;
revoke all on function public.admin_company_info() from public, anon;
grant execute on function public.admin_company_info() to authenticated;

create or replace function public.admin_set_company_info(p_info jsonb)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_ifu text := private.normalize_ifu(p_info ->> 'ifu');
  v_rate numeric := coalesce(nullif(p_info ->> 'vat_rate', '')::numeric, 18);
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  if v_ifu is not null and v_ifu !~ '^[0-9]{8}[A-Z]$' then raise exception 'invalid_ifu'; end if;
  if v_rate < 0 or v_rate > 50 then raise exception 'invalid_vat_rate'; end if;
  insert into public.platform_settings(key, value, updated_by, updated_at)
  values ('company', jsonb_strip_nulls(jsonb_build_object(
      'name', nullif(trim(coalesce(p_info ->> 'name', '')), ''),
      'ifu', v_ifu,
      'rccm', nullif(upper(trim(coalesce(p_info ->> 'rccm', ''))), ''),
      'regime', nullif(upper(trim(coalesce(p_info ->> 'regime', ''))), ''),
      'tax_office', nullif(trim(coalesce(p_info ->> 'tax_office', '')), ''),
      'address', nullif(trim(coalesce(p_info ->> 'address', '')), ''),
      'vat_rate', v_rate)), (select auth.uid()), now())
  on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
end;
$$;
revoke all on function public.admin_set_company_info(jsonb) from public, anon;
grant execute on function public.admin_set_company_info(jsonb) to authenticated;

-- ---------------------------------------------------------------- Rapport mensuel
-- Période en heure de Ouagadougou. Une vente compte le mois où son paiement
-- a réussi ; les ventes en boutique (caisse) le mois de la vente.
create or replace function private.monthly_report(p_month date, p_seller uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_start timestamptz := (date_trunc('month', p_month)::timestamp) at time zone 'Africa/Ouagadougou';
  v_end timestamptz := ((date_trunc('month', p_month) + interval '1 month')::timestamp) at time zone 'Africa/Ouagadougou';
  v_rate numeric := coalesce((select (value ->> 'vat_rate')::numeric from public.platform_settings where key = 'company'), 18);
  v_rows jsonb;
begin
  with paid_orders as (
    select o.id, o.delivery_fee, o.subtotal, max(pa.updated_at) paid_at
    from public.orders o join public.payments pa on pa.order_id = o.id and pa.status = 'SUCCEEDED'
    group by o.id, o.delivery_fee, o.subtotal
    having max(pa.updated_at) >= v_start and max(pa.updated_at) < v_end
  ),
  groups as (
    select sh.seller_id, og.id og_id, og.order_id, og.status::text status,
           og.subtotal - coalesce(og.discount_amount, 0) amount, og.subtotal gross
    from public.order_groups og
    join paid_orders po on po.id = og.order_id
    join public.shops sh on sh.id = og.shop_id
  ),
  refunds_m as (
    select r.order_id, sum(r.amount) amount from public.refunds r
    where coalesce(r.completed_at, r.created_at) >= v_start and coalesce(r.completed_at, r.created_at) < v_end
      and upper(r.status) in ('COMPLETED', 'SUCCEEDED', 'DONE', 'PAID')
    group by r.order_id
  ),
  refunds_seller as (
    -- Remboursement d'une commande multi-boutiques : réparti au prorata.
    select sh.seller_id,
           sum(rm.amount * og.subtotal / nullif((select sum(og2.subtotal) from public.order_groups og2 where og2.order_id = og.order_id), 0)) amount
    from refunds_m rm join public.order_groups og on og.order_id = rm.order_id
    join public.shops sh on sh.id = og.shop_id
    group by sh.seller_id
  ),
  commissions_m as (
    select seller_id, sum(commission_amount) amount from public.commissions
    where created_at >= v_start and created_at < v_end group by seller_id
  ),
  payouts_m as (
    select seller_id, sum(amount) amount from public.seller_payouts
    where paid_at >= v_start and paid_at < v_end group by seller_id
  ),
  counter_m as (
    select seller_id, count(*) n, sum(total) total,
           sum(total) filter (where payment_method = 'CASH') cash,
           sum(total) filter (where payment_method = 'MOBILE_MONEY') mobile
    from public.counter_sales
    where status = 'COMPLETED' and created_at >= v_start and created_at < v_end group by seller_id
  ),
  sellers_m as (
    select seller_id from groups union select seller_id from counter_m
    union select seller_id from commissions_m union select seller_id from payouts_m
    union select seller_id from refunds_seller
  ),
  rows as (
    select se.id seller_id, se.business_name, se.ifu, se.ifu_status, se.rccm, se.tax_regime, se.vat_registered,
           (select count(distinct g.order_id) from groups g where g.seller_id = se.id) orders,
           coalesce((select sum(g.amount) from groups g where g.seller_id = se.id), 0) online_ttc,
           coalesce(c.total, 0) counter_ttc, coalesce(c.n, 0) counter_count,
           coalesce(c.cash, 0) counter_cash, coalesce(c.mobile, 0) counter_mobile,
           coalesce(rs.amount, 0) refunds, coalesce(cm.amount, 0) commissions, coalesce(pm.amount, 0) payouts
    from sellers_m s
    join public.sellers se on se.id = s.seller_id
    left join counter_m c on c.seller_id = se.id
    left join refunds_seller rs on rs.seller_id = se.id
    left join commissions_m cm on cm.seller_id = se.id
    left join payouts_m pm on pm.seller_id = se.id
    where p_seller is null or se.id = p_seller
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'seller_id', seller_id, 'name', business_name, 'ifu', ifu, 'ifu_status', ifu_status, 'rccm', rccm,
      'regime', tax_regime, 'vat_registered', vat_registered, 'orders', orders,
      'online_ttc', round(online_ttc), 'counter_ttc', round(counter_ttc), 'counter_count', counter_count,
      'counter_cash', round(counter_cash), 'counter_mobile', round(counter_mobile),
      'refunds', round(refunds),
      'net_sales_ttc', round(online_ttc + counter_ttc - refunds),
      'ht', round(case when vat_registered then (online_ttc + counter_ttc - refunds) / (1 + v_rate / 100)
                       else online_ttc + counter_ttc - refunds end),
      'vat', round(case when vat_registered then (online_ttc + counter_ttc - refunds) - (online_ttc + counter_ttc - refunds) / (1 + v_rate / 100)
                        else 0 end),
      'commissions', round(commissions), 'payouts', round(payouts))
      order by business_name), '[]'::jsonb)
  into v_rows from rows;

  return jsonb_build_object(
    'month', to_char(date_trunc('month', p_month), 'YYYY-MM'),
    'generated_at', now(),
    'vat_rate', v_rate,
    'company', case when p_seller is null then coalesce((select value from public.platform_settings where key = 'company'), '{}'::jsonb) end,
    'rows', v_rows,
    'totals', jsonb_build_object(
      'orders', (select coalesce(sum((x ->> 'orders')::int), 0) from jsonb_array_elements(v_rows) x),
      'online_ttc', (select coalesce(sum((x ->> 'online_ttc')::numeric), 0) from jsonb_array_elements(v_rows) x),
      'counter_ttc', (select coalesce(sum((x ->> 'counter_ttc')::numeric), 0) from jsonb_array_elements(v_rows) x),
      'refunds', (select coalesce(sum((x ->> 'refunds')::numeric), 0) from jsonb_array_elements(v_rows) x),
      'net_sales_ttc', (select coalesce(sum((x ->> 'net_sales_ttc')::numeric), 0) from jsonb_array_elements(v_rows) x),
      'vat', (select coalesce(sum((x ->> 'vat')::numeric), 0) from jsonb_array_elements(v_rows) x),
      'commissions', (select coalesce(sum((x ->> 'commissions')::numeric), 0) from jsonb_array_elements(v_rows) x),
      'commissions_vat', round((select coalesce(sum((x ->> 'commissions')::numeric), 0) from jsonb_array_elements(v_rows) x) * v_rate / 100),
      'payouts', (select coalesce(sum((x ->> 'payouts')::numeric), 0) from jsonb_array_elements(v_rows) x),
      'delivery_fees', case when p_seller is null then (
          select coalesce(round(sum(o.delivery_fee)), 0) from public.orders o
          where o.id in (select pa.order_id from public.payments pa where pa.status = 'SUCCEEDED'
                         group by pa.order_id having max(pa.updated_at) >= v_start and max(pa.updated_at) < v_end)) end,
      'sellers_without_ifu', (select count(*) from jsonb_array_elements(v_rows) x where x ->> 'ifu' is null)),
    'payments', case when p_seller is null then coalesce((
        select jsonb_object_agg(provider, total) from (
          select provider, round(sum(amount)) total from public.payments
          where status = 'SUCCEEDED' and updated_at >= v_start and updated_at < v_end group by provider) p), '{}'::jsonb) end,
    'deadline', to_char(date_trunc('month', p_month) + interval '1 month' + interval '14 days', 'DD/MM/YYYY'));
end;
$$;
revoke all on function private.monthly_report(date, uuid) from public, anon, authenticated;

create or replace function public.admin_monthly_report(p_month date)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  return private.monthly_report(coalesce(p_month, current_date), null);
end;
$$;
revoke all on function public.admin_monthly_report(date) from public, anon;
grant execute on function public.admin_monthly_report(date) to authenticated;

create or replace function public.seller_monthly_report(p_month date)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare v_seller uuid := private.owned_seller_id((select auth.uid()));
begin
  perform private.require_active_account();
  if v_seller is null then raise exception 'seller_required' using errcode = '42501'; end if;
  return private.monthly_report(coalesce(p_month, current_date), v_seller);
end;
$$;
revoke all on function public.seller_monthly_report(date) from public, anon;
grant execute on function public.seller_monthly_report(date) to authenticated;

-- ---------------------------------------------------------------- Fichiers d'export (privés)
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('reports', 'reports', false, 5242880, array['text/csv', 'text/plain'])
on conflict (id) do update set public = false, file_size_limit = 5242880, allowed_mime_types = array['text/csv', 'text/plain'];

drop policy if exists reports_admin_all on storage.objects;
create policy reports_admin_all on storage.objects for all to authenticated
  using (bucket_id = 'reports' and coalesce(private.is_admin(), false))
  with check (bucket_id = 'reports' and coalesce(private.is_admin(), false));
drop policy if exists reports_seller_own_read on storage.objects;
create policy reports_seller_own_read on storage.objects for select to authenticated
  using (bucket_id = 'reports' and (storage.foldername(name))[1] = 'sellers'
         and (storage.foldername(name))[2] = private.owned_seller_id((select auth.uid()))::text);
drop policy if exists reports_seller_own_insert on storage.objects;
create policy reports_seller_own_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'reports' and (storage.foldername(name))[1] = 'sellers'
              and (storage.foldername(name))[2] = private.owned_seller_id((select auth.uid()))::text);
