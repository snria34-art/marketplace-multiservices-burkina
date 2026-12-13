-- Index des clés étrangères ajoutées en décembre (signalés par l'analyseur
-- de performance Supabase). Ajout pur, sans effet sur les données.
create index if not exists cash_sessions_shop_id_idx on public.cash_sessions(shop_id);
create index if not exists conversations_customer_id_idx on public.conversations(customer_id);
create index if not exists counter_sale_items_product_id_idx on public.counter_sale_items(product_id);
create index if not exists counter_sale_items_variant_id_idx on public.counter_sale_items(variant_id);
create index if not exists counter_sales_shop_id_idx on public.counter_sales(shop_id);
create index if not exists counter_sales_sold_by_idx on public.counter_sales(sold_by);
create index if not exists counter_sales_voided_by_idx on public.counter_sales(voided_by);
create index if not exists coupon_recipients_granted_by_idx on public.coupon_recipients(granted_by);
create index if not exists referrals_referee_coupon_id_idx on public.referrals(referee_coupon_id);
create index if not exists referrals_referrer_coupon_id_idx on public.referrals(referrer_coupon_id);
