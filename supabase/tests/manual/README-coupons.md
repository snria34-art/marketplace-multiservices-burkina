# Tests coupons / parrainage (base locale « finance »)

1. Copie vide de la base finance, puis `coupons_stub_extra.sql`, migration coupons
   (hors patch checkout_cart, preview_coupon, product_coupons) → `coupons_scenarios.sql` (22/22).
2. `private_coupons_stub_extra.sql`, migration private_coupons (hors patchs
   checkout/preview) → `private_coupons_scenarios.sql` (18/18).
3. Migration referral_program → `referral_scenarios.sql` (17/17).

Donnée créée en production avec l'accord du propriétaire (2026-12-02) :
coupon plateforme BIENVENUE, −2 %, première commande, sans minimum, 30 jours.
