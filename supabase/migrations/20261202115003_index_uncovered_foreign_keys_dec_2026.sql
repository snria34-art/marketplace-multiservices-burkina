-- Exporté depuis la base en ligne (supabase_migrations.schema_migrations) le 2026-12-02.
-- Migration déjà appliquée en production mais absente du dépôt : ne pas la rejouer à la main.

-- Index des clés étrangères signalées par le conseiller de performance
-- (2 décembre 2026). Accélère les jointures et évite les verrous longs lors
-- des suppressions/mises à jour sur les tables référencées.
create index if not exists idx_cart_items_restaurant_menu_item
  on public.cart_items(restaurant_menu_item_id) where restaurant_menu_item_id is not null;
create index if not exists idx_health_order_requests_product
  on public.health_order_requests(product_id);
create index if not exists idx_health_order_requests_reviewed_by
  on public.health_order_requests(reviewed_by) where reviewed_by is not null;
create index if not exists idx_notification_push_deliveries_device
  on public.notification_push_deliveries(device_id);
create index if not exists idx_order_items_restaurant_menu_item
  on public.order_items(restaurant_menu_item_id) where restaurant_menu_item_id is not null;
create index if not exists idx_refund_allocations_created_by
  on public.refund_allocations(created_by) where created_by is not null;
create index if not exists idx_refund_allocations_order_group
  on public.refund_allocations(order_group_id) where order_group_id is not null;
create index if not exists idx_refund_allocations_order
  on public.refund_allocations(order_id);
;
