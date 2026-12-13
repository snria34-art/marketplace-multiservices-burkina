create unique index if not exists uq_delivery_assignments_one_active_per_package
  on public.delivery_assignments (package_id)
  where status not in ('CANCELLED','DELIVERED');
