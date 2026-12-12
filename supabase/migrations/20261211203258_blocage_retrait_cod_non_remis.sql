-- Blocage des retraits vendeur tant que le cash d'une commande à la livraison n'est pas remis.
-- Le grand livre ne change pas : seul le montant retirable diminue.

create or replace function private.seller_cod_cash_pending(p_seller_id uuid)
returns numeric
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce(sum(og.subtotal), 0)
    from public.order_groups og
    join public.shops sh on sh.id = og.shop_id
    join public.orders o on o.id = og.order_id
   where sh.seller_id = p_seller_id
     and og.status = 'DELIVERED'
     and o.completed_at is not null
     and exists (
       select 1 from public.payments pa
        where pa.order_id = og.order_id
          and pa.provider = 'CASH_ON_DELIVERY'
          and pa.status in ('PROCESSING', 'SUCCEEDED')
          and coalesce(pa.metadata ->> 'remitted_at', '') = ''
     );
$$;

revoke all on function private.seller_cod_cash_pending(uuid) from public, anon, authenticated;

create or replace function public.my_seller_balance()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_seller uuid := private.owned_seller_id((select auth.uid()));
  v_ledger numeric;
  v_cod_pending numeric;
begin
  perform private.require_active_account();
  if v_seller is null then raise exception 'seller_required'; end if;
  select coalesce(sum(amount), 0) into v_ledger from public.seller_ledger where seller_id = v_seller;
  v_cod_pending := private.seller_cod_cash_pending(v_seller);
  return jsonb_build_object(
    'available', v_ledger,
    'payout_available', greatest(0, v_ledger - v_cod_pending),
    'cod_pending_remittance', v_cod_pending,
    'gross_sales', (select coalesce(sum(amount),0) from public.seller_ledger where seller_id = v_seller and entry_type in ('SALE','SALE_REVERSAL')),
    'commissions', (select coalesce(-sum(amount),0) from public.seller_ledger where seller_id = v_seller and entry_type in ('COMMISSION','COMMISSION_REVERSAL')),
    'refunds', (select coalesce(-sum(amount),0) from public.seller_ledger where seller_id = v_seller and entry_type = 'REFUND'),
    'coupons', (select coalesce(-sum(amount),0) from public.seller_ledger where seller_id = v_seller and entry_type = 'COUPON'),
    'paid_out', (select coalesce(-sum(amount),0) from public.seller_ledger where seller_id = v_seller and entry_type in ('PAYOUT','PAYOUT_REVERSAL')),
    'pending', (select coalesce(sum(og.subtotal - case when og.discount_funded_by = 'SELLER' then og.discount_amount else 0 end),0) from public.order_groups og join public.shops sh on sh.id = og.shop_id and sh.seller_id = v_seller join public.orders o on o.id = og.order_id where og.status in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP','IN_TRANSIT','DELIVERED') and o.completed_at is null),
    'currency', 'XOF'
  );
end;
$$;

create or replace function public.request_seller_payout_secure(p_seller_id uuid, p_amount numeric, p_provider text)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare v_user uuid := auth.uid(); v_balance numeric; v_payout uuid;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated'; end if;
  select s.id into v_payout from public.sellers s where s.id = p_seller_id and s.user_id = v_user and s.verification_status = 'VERIFIED'::public.verification_status for update;
  if v_payout is null then raise exception 'seller_not_eligible'; end if;
  if p_amount is null or p_amount <= 0 then raise exception 'amount_invalid'; end if;
  if p_provider is null or upper(trim(p_provider)) not in ('ORANGE_MONEY','WAVE','MOOV_MONEY') then raise exception 'provider_invalid'; end if;
  if exists ( select 1 from private.refund_accounting_reconciliations ar join public.order_groups og on og.order_id=ar.order_id join public.shops sh on sh.id=og.shop_id where sh.seller_id=p_seller_id and ar.status='PENDING_ALLOCATION' ) then raise exception 'seller_payout_blocked_by_refund_reconciliation'; end if;
  select coalesce(sum(amount), 0) into v_balance from public.seller_ledger where seller_id = p_seller_id;
  if p_amount > v_balance then raise exception 'insufficient_seller_balance'; end if;
  if p_amount > v_balance - private.seller_cod_cash_pending(p_seller_id) then raise exception 'cod_cash_not_remitted'; end if;
  insert into public.seller_payouts( seller_id, amount, currency, provider, status ) values( p_seller_id, p_amount, 'XOF', upper(trim(p_provider)), 'PENDING' ) returning id into v_payout;
  insert into public.seller_ledger( seller_id, entry_type, amount, currency, reference_id ) values( p_seller_id, 'PAYOUT', -p_amount, 'XOF', v_payout );
  return v_payout;
end;
$$;

create or replace function public.request_seller_payout(p_amount numeric)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare v_user uuid := (select auth.uid()); v_seller uuid; v_available numeric; v_id uuid;
begin
  if v_user is null then raise exception 'not_authenticated'; end if;
  if p_amount <= 0 then raise exception 'invalid_amount'; end if;
  select id into v_seller from public.sellers where user_id=v_user;
  if v_seller is null then raise exception 'seller_not_found'; end if;
  select coalesce(sum(case when entry_type in ('SALE','CREDIT') then amount else -abs(amount) end),0) into v_available from public.seller_ledger where seller_id=v_seller;
  v_available:=v_available-coalesce(( select sum(amount) from public.seller_payouts where seller_id=v_seller and status in ('PENDING','PROCESSING') ),0);
  if p_amount > v_available then raise exception 'insufficient_available_balance'; end if;
  if p_amount > v_available - private.seller_cod_cash_pending(v_seller) then raise exception 'cod_cash_not_remitted'; end if;
  insert into public.seller_payouts(seller_id,amount,currency,status) values(v_seller,p_amount,'XOF','PENDING') returning id into v_id;
  return v_id;
end;
$$;
